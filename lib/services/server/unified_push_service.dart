import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:unifiedpush/unifiedpush.dart';

import 'package:thestia/services/server/notification_service.dart';
import 'package:thestia/services/server/supabase_database_service.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/utils/common/best_effort.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Google-freier Push über UnifiedPush (F-Droid-Variante, Roadmap-Spike).
///
/// Funktionsweise:
///  1. Nutzer aktiviert den Schalter in den Einstellungen und braucht eine
///     "Distributor"-App (z. B. ntfy) auf dem Gerät.
///  2. [UnifiedPushService.enable] meldet die App beim Distributor an; der
///     Distributor liefert einen Endpunkt (z. B. `https://ntfy.sh/up-xyz`),
///     der serverseitig im Profil gespeichert wird (`profiles.up_endpoint`,
///     Migration 054).
///  3. Die Edge Function `notify-user` POSTet Metadaten (`{title, message}`)
///     an diesen Endpunkt; der Distributor reicht sie an onMessage weiter.
///  4. Diese Klasse zeigt die lokale Benachrichtigung (gleiches Icon/Channel
///     wie bei FCM) - Inhalte selbst bleiben weiterhin E2E im Chat.
class UnifiedPushService {
  UnifiedPushService._();

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _pluginReady = false;
  static const String _channelId = 'messages';

  /// Letzter Registrierungsfehler für die UI (z. B. „kein Distributor").
  static String? lastError;

  static Future<void> _ensurePlugin() async {
    if (_pluginReady) return;
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('notification_icon'),
      ),
    );
    _pluginReady = true;
  }

  /// Ist UnifiedPush aktuell aktiv? (Serverstand = Endpunkt vorhanden.)
  static Future<bool> isEnabled() async {
    if (!SupabaseService.isInitialized) return false;
    try {
      final raw = await SupabaseService.client
          .from('profiles')
          .select('up_endpoint')
          .eq('user_id', SupabaseService.currentUser?.id ?? '')
          .maybeSingle();
      final endpoint = (raw?['up_endpoint'] as String?) ?? '';
      return endpoint.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Aktiviert UnifiedPush: Registriert beim Distributor, speichert den
  /// Endpunkt serverseitig und zeigt eingehende Pushes lokal an.
  ///
  /// Wirft [StateError] mit nutzerlesbarer Meldung, wenn kein Distributor
  /// installiert ist (Fehlermeldung für die UI).
  static Future<void> enable() async {
    lastError = null;
    await _ensurePlugin();

    final hasDistributor = await UnifiedPush.initialize(
      onNewEndpoint: _onNewEndpoint,
      onUnregistered: (_) {},
      onMessage: _onMessage,
    );

    // BEFUND (15.12.2026, CI auf Linux): Die Paket-Fassade gibt auf
    // LINUX ohne Linux-Optionen SOFORT false zurück (Desktop-Schutz
    // des Pakets), OHNE den gespeicherten Distributor zu prüfen. Auf
    // der CI (Linux-Runner) fiel die App damit in die Neuauswahl und
    // scheiterte an "mehrere Distributoren" - obwohl einer gespeichert
    // war (der Test "mit bereits gespeichertem Distributor" war nur
    // unter Windows grün). Die Paket-Doku sagt: "if getDistributor
    // is not null, you should register directly" - genau das prüft
    // der Dienst deshalb jetzt SELBST, plattformunabhängig.
    final gespeichert = hasDistributor
        ? true
        : await UnifiedPush.getDistributor() != null;

    if (!gespeichert) {
      final distributors = await UnifiedPush.getDistributors();
      if (distributors.isEmpty) {
        lastError =
            'Keine Push-Distributor-App gefunden (z. B. ntfy von F-Droid '
            'installieren).';
        throw StateError(lastError!);
      }
      // AUDIT 4 (M-04): Der Distributor wurde still als "der erste"
      // gewählt - eine bösartige App konnte sich als Distributor
      // vordrängeln. Jetzt: die dokumentierte ntfy-App gewinnt; sind
      // mehrere UNBEKANNT installiert, wird nicht ins Blaue gewählt.
      const bekannt = 'io.heckel.ntfy';
      final wahl = distributors.contains(bekannt)
          ? bekannt
          : (distributors.length == 1 ? distributors.first : null);
      if (wahl == null) {
        lastError =
            'Mehrere Push-Distributor installiert - bitte in den '
            'Einstellungen die ntfy-App nutzen (andere könnten Pushes '
            'mitlesen).';
        throw StateError(lastError!);
      }
      await UnifiedPush.saveDistributor(wahl);
    }

    await UnifiedPush.register();
  }

  /// Deaktiviert: Abmeldung + Endpunkt serverseitig entfernen.
  static Future<void> disable() async {
    await bestEffort('unregister', () async {
      await UnifiedPush.unregister();
    });
    if (SupabaseService.isInitialized) {
      await bestEffort('SupabaseDatabaseService.updateOwnProfile', () async {
        await SupabaseDatabaseService(SupabaseService.client)
            .updateOwnProfile({'up_endpoint': null});
      });
    }
  }

  static Future<void> _onNewEndpoint(
    PushEndpoint endpoint,
    String instance,
  ) async {
    final url = endpoint.url;
    if (url.isEmpty || !SupabaseService.isInitialized) return;

    // SICHERHEIT (03.11.2026): Der Endpunkt muss HTTPS sein.
    //
    // Der UnifiedPush-Connector bringt exportierte Komponenten mit, die
    // jede App ansprechen kann. Der Export bleibt (ohne ihn käme kein
    // Push an), deshalb wird die Annahme hier geprüft: ein Endpunkt
    // auf http:// würde die Push-Metadaten im Klartext übertragen -
    // und kännte von einer fremden App gesetzt werden.
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      appLog('[UnifiedPush] Endpunkt nicht HTTPS - verworfen.');
      return;
    }
    try {
      await SupabaseDatabaseService(SupabaseService.client)
          .updateOwnProfile({'up_endpoint': url});
      appLog('[UnifiedPush] Endpunkt gespeichert.');
    } catch (e) {
      appLog('[UnifiedPush] Endpunkt-Sync fehlgeschlagen: $e');
    }
  }

  /// TESTING-NAHT (02.12.2026): Liefert einen Endpunkt so an, wie es die
  /// Distributor-App täte.
  ///
  /// WARUM: `unifiedpush` 6.2.0 kehrt in `initialize()` auf LINUX vor
  /// `initializeCallback` zurück (`linuxOptions == null` -> `return
  /// false`). Die CI läuft auf Linux - dort bleibt der Plattform-Stecker
  /// leer, `_onNewEndpoint` wäre nur noch über diese Naht erreichbar.
  /// Auf Android (dem echten Gerät) läuft derselbe Weg über den Stecker;
  /// der Test nutzt die Naht nur, wenn der Stecker leer ist.
  @visibleForTesting
  static Future<void> liefereEndpunkt(String url) =>
      _onNewEndpoint(PushEndpoint(url, null), 'default');

  /// Optionaler Unterdrückungs-Hook (NUTZERWUNSCH: keine Benachrichtigung,
  /// wenn der Absender-Chat gerade offen ist). Wird von [App] mit dem
  /// Riverpod-Ref verdrahtet. AUDIT 4 (L-4): die Metadaten tragen nur
  /// noch `from_hash` (Kurzform der Absender-ID), nicht die rohe UUID.
  static bool Function(String fromHash)? suppressCheck;

  /// Die vom Server erlaubten Texte (Spiegel der Erlaubnisliste in
  /// notify-user/index.ts).
  ///
  /// AUDIT 4 (M-04): Dieser Weg zeigte den Notification-Text ROH aus
  /// dem Payload - ein Angreifer (fremde App als Distributor oder
  /// jeder, der die Bearer-URL des ntfy-Topics kennt) konnte
  /// Thestia-stilisierte Phishing-Texte aufs Gerät bringen ("Dein Konto
  /// ist kompromittiert, tippe hier"). Der FCM-Weg ist serverseitig
  /// durch dieselbe Liste geschützt; hier gilt sie CLIENTSEITIG. Alles
  /// Unbekannte fällt auf den neutralen Ersatztext.
  static const Set<String> _erlaubteTexte = {
    'Thestia|Du hast eine neue Nachricht erhalten.',
    'Thestia|Jemand hat deine Vorstellung entdeckt.',
    'Neuer Funke!|Du hast einen neuen Funken - schau in deine Funken!',
    'Transit Spark|Jemand hat dir nach einer Begegnung gegrüßt. '
        'Schau in dein Radar.',
    'Alles geprüft!|Deine Altersprüfung wurde freigegeben - alle Modi '
        'sind jetzt offen.',
    'Profilbild-Prüfung|Dein Einspruch wurde geprüft: Das Bild ist '
        'freigegeben.',
    'Profilbild-Prüfung|Dein Einspruch wurde geprüft: Das Bild wurde '
        'abgelehnt.',
  };

  static Future<void> _onMessage(PushMessage message, String instance) async {
    String title = 'Thestia';
    String body = 'Du hast eine neue Nachricht erhalten.';
    String? kind;
    String? from;
    await bestEffort('PushMessage.decode', () async {
      final text = utf8.decode(message.content);
      if (text.startsWith('{')) {
        final map = jsonDecode(text) as Map<String, dynamic>;
        title = map['title'] as String? ?? title;
        body = map['message'] as String? ?? body;
        kind = map['kind'] as String?;
        from = map['from_hash'] as String?;
      } else {
        body = text;
      }
    });
    // AUDIT 4 (M-04): Nur Texte aus der Erlaubnisliste anzeigen.
    if (!_erlaubteTexte.contains('$title|$body')) {
      title = 'Thestia';
      body = 'Du hast eine neue Benachrichtigung.';
    }
    // Chat offen + Vordergrund -> unterdrücken (wie im FCM-Pfad).
    //
    // Der Absender wird in eine eigene Variable geholt: "from" wird
    // oben in einer Closure zugewiesen, und eine Variable, die in
    // einer Closure zugewiesen wird, lässt sich nicht mehr auf
    // "nicht null" hochrechnen.
    final absender = from;
    if (kind == 'messages' &&
        absender != null &&
        suppressCheck?.call(absender) == true) {
      return;
    }
    await _showLocalNotification(title: title, message: body);
  }

  static Future<void> _showLocalNotification({
    required String title,
    required String message,
  }) async {
    await _ensurePlugin();
    await _plugin.show(
      id: DateTime.now().millisecondsSinceEpoch % 0x7fffffff,
      title: title,
      body: message,
      notificationDetails: NotificationDetails(
        // Dieselben Kanal-/Icon-Einstellungen wie der FCM-Pfad: die
        // Versionierung des Kanals steckt in
        // NotificationService.androidDetails (siehe dort).
        android: NotificationService.androidDetails(
          channelId: _channelId,
          body: message,
          visibility: NotificationVisibility.private,
        ),
      ),
    );
  }
}
