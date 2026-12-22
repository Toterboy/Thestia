/// Blockier-Logik mit Transit-Token-Abbruch (Punkt 4 der Härtung
/// "Transit-Schutz").
///
/// DER BEFUND: Blockieren hat bisher nur serverseitig gewirkt (Likes
/// und Matches weg, künftige Paarungen verhindert). Der BLE-Funk lief
/// aber unverändert weiter: der Blockierende sendete weiterhin
/// DASSELBE ephemere Token, und der Blockierte konnte ihn am Signal
/// wiedererkennen - "gefunden" wird man mit Blockierung also doch noch.
///
/// DER WEG: Beim Blockieren wird der eigene Ephemeral-Token SOFORT
/// gewechselt und die alte Präsenz verworfen. Der Blockierte hält nur
/// noch einen toten Token in seiner Begegnungsliste. Zusätzlich prüfen
/// die Begegnungs- und Like-Flüsse die Block-Liste auch clientseitig -
/// als zweite Verteidigungslinie neben den Server-Prüfungen
/// (blocked_users in like_user, match_proximity_spark, send_soft_ping,
/// accept_soft_ping - alle beidseitig).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/services/server/supabase_database_service.dart';
import 'package:thestia/services/transit/transit_ble_service.dart';
import 'package:thestia/services/transit/transit_encounter_service.dart';
import 'package:thestia/utils/common/best_effort.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Die Blockier-Logik: Blockieren mit Token-Abbruch und die
/// Block-Liste-Prüfung für die Begegnungs-/Like-Logik.
class BlockService {
  BlockService({SupabaseClient? client, TransitBleService? ble})
    : _client = client ?? SupabaseService.client,
      _ble = ble ?? TransitBleService.instance;

  final SupabaseClient _client;
  final TransitBleService _ble;

  /// Kurzlebiger Cache der Block-Liste.
  ///
  /// DER GRUND: Die Kandidatenliste fragt pro Person nach der
  /// Block-Liste - bei 20 Kandidaten wären das 20 Abfragen. Die Liste
  /// ändert sich selten, ein Fenster von 30 Sekunden reicht und hält
  /// die Flüsse schnell.
  Set<String>? _blockiertCache;
  DateTime? _cacheStand;
  static const Duration _cacheGueltig = Duration(seconds: 30);

  /// Blockiert eine Person: serverseitig, MIT sofortigem
  /// Token-Abbruch (Punkt 4).
  ///
  /// Die serverseitige Wirkung ist wie immer (Migration 043/239):
  /// Likes und Matches weg, künftige Paarungen verhindert. NEU ist,
  /// dass der eigene BLE-Token ab diesem Moment ein anderer ist - der
  /// Blockierte kann den Blockierenden an seinem alten Signal nicht
  /// weiterverfolgen.
  Future<void> blockUser(String personId) async {
    await SupabaseDatabaseService(_client).blockUser(personId);
    // Frisch gemerkt: die Person ist blockiert (ohne Neuladen).
    _blockiertCache ??= <String>{};
    _blockiertCache!.add(personId);
    _cacheStand = DateTime.now();
    await _tokenAbbruch();
  }

  /// Hebt eine Blockierung auf (serverseitig, ohne Token-Wechsel -
  /// der Token rotiert ohnehin von selbst weiter).
  Future<void> unblockUser(String personId) async {
    await SupabaseDatabaseService(_client).unblockUser(personId);
    _blockiertCache?.remove(personId);
    _cacheStand = DateTime.now();
  }

  /// Sofortige Token-Rotation: der eigene Ephemeral-Token wird
  /// gewechselt und die alte Präsenz serverseitig verworfen.
  ///
  /// ZWEI Stellen müssen zusammenpassen:
  ///  * der BLE-Werbeblock sendet ab jetzt das NEUE Token
  ///    ([TransitBleService.rotateToken] startet das Advertising neu),
  ///  * die serverseitige Präsenz (transit_presence) zeigt nur noch
  ///    das neue Token - das alte löst keine Zuordnung mehr auf.
  ///
  /// Best-effort: Ein Fehler hier darf das Blockieren selbst nie
  /// scheitern lassen (die serverseitige Sperre ist die Hauptsache).
  Future<void> _tokenAbbruch() async {
    final neuerToken = TransitEncounterService.generateToken();
    await bestEffort('TransitBleService.rotateToken', () async {
      await _ble.rotateToken(newToken: neuerToken);
    });
    // Die Präsenz mitziehen: nur wenn gerade gefunkt wird. Ohne Radar
    // gibt es keine Präsenz, die man umbiegen müsste - und eine
    // Heartbeat-Zeile ohne Werbung wäre eine Phantom-Anwesenheit.
    if (!_ble.isActive || !SupabaseService.isInitialized) return;
    await bestEffort('transitPresenceHeartbeat', () async {
      await SupabaseDatabaseService(_client)
          .transitPresenceHeartbeat(neuerToken);
    });
  }

  /// Ist die Person von mir blockiert?
  ///
  /// Fail-OPEN: Kann die Liste nicht gelesen werden, gilt sie als
  /// nicht blockiert. Die serverseitigen Prüfungen greifen weiter -
  /// ein Lesefehler darf die Begegnungs-Flüsse nicht lahmlegen.
  Future<bool> istBlockiert(String personId) async {
    if (personId.isEmpty) return false;
    return (await blockierteIds()).contains(personId);
  }

  /// Alle von mir blockierten Personen-IDs (mit Kurzzeit-Cache).
  Future<Set<String>> blockierteIds() async {
    final jetzt = DateTime.now();
    final stand = _cacheStand;
    if (_blockiertCache != null &&
        stand != null &&
        jetzt.difference(stand) < _cacheGueltig) {
      return Set<String>.of(_blockiertCache!);
    }
    try {
      final antwort = await _client.from('blocked_users').select('blocked');
      final ids = <String>{};
      for (final zeile in antwort as List<dynamic>) {
        final id = zeile is Map ? zeile['blocked'] : null;
        if (id is String && id.isNotEmpty) ids.add(id);
      }
      _blockiertCache = ids;
      _cacheStand = jetzt;
      return Set<String>.of(ids);
    } catch (e) {
      // Fail-OPEN, aber nicht still: der Lesefehler bleibt im Log.
      appLog('[BlockService] Block-Liste nicht lesbar: $e');
      return <String>{};
    }
  }
}

/// Der Block-Dienst für die Flüsse (Begegnungs-, Like-Logik).
final blockServiceProvider = Provider<BlockService>((ref) {
  return BlockService();
});
