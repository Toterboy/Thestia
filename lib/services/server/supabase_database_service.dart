import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:thestia/models/profile/gender.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/services/auth/auth_exception.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/utils/chat/peer_id.dart';
import 'package:thestia/utils/common/app_log.dart';

// Der Dienst ist nach Themen geteilt (Grenze: 1000 Zeilen, siehe
// test/code_datei_groessen_test.dart). Jeder Teil ist ein Mixin über
// [SupabaseDbBasis] - warum Mixins und keine Erweiterungen: eine
// Erweiterung ist statisch gebunden, ein Test-Attrappendienst könnte
// eine ueberschriebene Methode dann nie erreichen. Ein Mixin lässt
// die Methode eine Methode.
part 'parts/supabase_db_profil.dart';
part 'parts/supabase_db_setup.dart';
part 'parts/supabase_db_sozial.dart';
part 'parts/supabase_db_transit.dart';

/// Die gemeinsame Grundlage der Teile: der Zugang zum Server.
///
/// DER WEG (01.12.2026): Die Teile des Dienstes sind Mixins über diese
/// Klasse. So greifen sie auf [_client] und [_currentUser] zu, ohne dass
/// sich die Schnittstelle von [SupabaseDatabaseService] ändert - die
/// Aufrufer merken von der Teilung nichts.
abstract class SupabaseDbBasis {
  SupabaseDbBasis(this._client);

  final SupabaseClient _client;

  User? get _currentUser => SupabaseService.currentUser;
}

/// Datenbankzugriff über Supabase PostgREST, abgesichert durch Row Level Security (RLS).
///
/// WICHTIG:
/// - Alle Tabellen, auf die zugegriffen wird, MÜSSEN in Supabase RLS-Policies haben.
/// - Die Policies legen fest, welche Zeilen ein Nutzer lesen/schreiben/löschen darf.
/// - Clientseitig brauchst du KEINE zusätzlichen Berechtigungsprüfungen, weil Supabase
///   die Policies auf Basis der eingeloggten Supabase-Auth-User-ID erzwingt.
///
/// Beispiel-Policies (Supabase SQL Editor):
/// ```sql
/// -- Eigenes Profil lesen/bearbeiten
/// CREATE POLICY "Users can read own profile"
///   ON profiles FOR SELECT TO authenticated
///   USING (auth.uid() = user_id);
///
/// CREATE POLICY "Users can update own profile"
///   ON profiles FOR UPDATE TO authenticated
///   USING (auth.uid() = user_id);
///
/// -- Alle Profile lesen (z.B. für Swipe - hier ggf. eingeschränkten View nutzen)
/// CREATE POLICY "Users can read all public profiles"
///   ON profiles FOR SELECT TO authenticated
///   USING (true);
/// ```
class SupabaseDatabaseService extends SupabaseDbBasis
    with
        SupabaseDbProfil,
        SupabaseDbTransit,
        SupabaseDbSetup,
        SupabaseDbSozial {
  SupabaseDatabaseService(super.client);

  // =========================================================================
  // Transit Spark: die reinen Funktionen
  //
  // WARUM DIESE BEIDEN HIER STEHEN: Statische Member werden nicht
  // vererbt. Die Tests rufen sie als
  // `SupabaseDatabaseService.buildTransitSparkParams(...)` auf - das
  // geht nur, wenn sie in dieser Klasse selbst stehen. Der Transit-Teil
  // (parts/supabase_db_transit.dart) ruft sie von hier.
  // =========================================================================

  /// Baut die Parameter für den Transit-Spark-Aufruf.
  ///
  /// Getrennt aus [matchProximitySpark], damit der Test prüfen kann,
  /// was tatsächlich gesendet wird - ohne einen Server.
  ///
  /// BEFUND (07.11.2026, Betreiber): "Beide Geräte suchen eine Person
  /// bei Transit Spark ... aber gibt keinen Funken." Der Grund war, dass
  /// der eigene Token nie zum Server kam. Die RPC verglich zwei
  /// Sichtungslisten - und die sind bei zwei Personen, die nur einander
  /// sehen, disjunkt. Mit genau zwei Geräten war ein Match
  /// mathematisch unmöglich (Migration 185).
  ///
  /// Deshalb ist [selfToken] Pflicht: ohne ihn kann der Server nicht
  /// beantworten, ob der andere einen gesehen hat.
  static Map<String, dynamic> buildTransitSparkParams({
    required List<String> tokens,
    required List<String> tags,
    required String mode,
    List<String> selfTags = const [],
    String? selfNote,
    String? selfToken,
    String? placeKind,
    String? placeText,
  }) {
    final eigener = selfToken?.trim() ?? '';
    if (eigener.isEmpty) {
      throw StateError('transit_own_token_missing');
    }
    return <String, dynamic>{
      'p_tokens': tokens,
      'p_tags': tags,
      'p_mode': mode,
      'p_self_tags': selfTags,
      'p_self_note': selfNote?.trim() ?? '',
      'p_self_token': eigener,
      // BEFUND (11.11.2026): Der ungefähre Ort, den der Nutzer selbst
      // nennt ("Zug, Wagen 3"). Frei eingegeben - das ist kein Standort.
      'p_place_kind': placeKind?.trim() ?? '',
      'p_place_text': placeText?.trim() ?? '',
    };
  }

  /// True, wenn ein RPC-Fehler ein Signatur-Fehlmatch ist (eine Stufe
  /// absteigen), statt eines echten Fachfehlers (sofort weiterwerfen):
  /// - PGRST202 / "could not find the function" = Signatur fehlt
  ///   (Server älter als der Client).
  /// - PGRST203 / "could not choose the best candidate" = MEHRERE
  ///   Überladungen matchen (alte Signaturen wurden nie gedroppt,
  ///   erst Migration 097) - ebenfalls absteigen statt aufgeben.
  /// Reine Funktion (testbar).
  static bool isRpcSignatureMismatch(Object e) {
    final text = e.toString().toLowerCase();
    return text.contains('pgrst202') ||
        text.contains('pgrst203') ||
        text.contains('could not find the function') ||
        text.contains('could not choose the best candidate') ||
        text.contains('function public.match_proximity_spark');
  }

  // =========================================================================
  // Realtime (optional)
  // =========================================================================

  /// Hinweis: Supabase Realtime (Broadcast / PostgresChanges) hängt von der
  /// konkreten SDK-Version ab. Falls benötigt, den entsprechenden Channel-
  /// Listener direkt über `SupabaseService.client.channel(...)` aufsetzen.
}

/// Provider für den [SupabaseDatabaseService].
final supabaseDatabaseServiceProvider = Provider<SupabaseDatabaseService>((
  ref,
) {
  final client = SupabaseService.client;
  return SupabaseDatabaseService(client);
});
