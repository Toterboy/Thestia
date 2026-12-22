import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/models/dating_hour/dating_hour_models.dart';
import 'package:thestia/services/server/server_time_service.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Service für die Dating-Hour-Logik.
///
/// Alle Business-Operationen (Opt-in/Opt-out, Matching, Entscheidungen) werden
/// serverseitig in Supabase durch SECURITY DEFINER-RPCs ausgeführt. Der Client
/// hält keinen lokalen State-Reset mehr vor (keine Hive-Boxen). Zeitprüfungen
/// verwenden ausschließlich [ServerTimeService.instance.getVerifiedNow()].
///
/// Siehe supabase/migrations/018-023_dating_hour_*.sql.
class DatingHourService {
  /// Liefert die verifizierte Serverzeit.
  ///
  /// V: Wird für alle clientseitigen Zeitberechnungen verwendet, damit eine
  /// verstellte Geräte-Uhr das Dating-Hour-Fenster nicht umgehen kann.
  DateTime getServerTime() => ServerTimeService.instance.getVerifiedNow();

  /// Exception-sicherer Wrapper für Supabase-Aufrufe.
  Future<T> _safeCall<T>(String operation, Future<T> Function() call) async {
    try {
      return await call();
    } catch (e) {
      appLog('[DatingHourService] $operation fehlgeschlagen: $e');
      // SECURITY: Die Exception-Meldung kann in der Oberfläche landen -
      // der Rohfehler bleibt deshalb im internen Log.
      throw DatingHourException('$operation fehlgeschlagen');
    }
  }

  /// Ruft das aktuelle oder nächste Dating-Hour-Event vom Server ab.
  Future<DatingHourEvent?> getCurrentOrNextEvent() async {
    return _safeCall('getCurrentOrNextEvent', () async {
      final response = await SupabaseService.client.rpc(
        'get_current_or_next_dating_hour',
      );
      final rows = response is List ? response : <dynamic>[];
      if (rows.isEmpty) return null;
      return DatingHourEvent.fromJson(rows.first as Map<String, dynamic>);
    });
  }

  /// Prüft, ob der aktuelle User für das Event opt-in hat.
  ///
  /// V: RLS erlaubt nur das Lesen der eigenen Teilnehmerzeile, daher kann der
  /// Client hier keine fremden Teilnahmen sehen.
  Future<bool> isUserParticipating(String eventId) async {
    return _safeCall('isUserParticipating', () async {
      final rows = await SupabaseService.client
          .from('dating_hour_participant')
          .select('left_at')
          .eq('event_id', eventId)
          .eq('user_id', AppConstants.currentUserId)
          .limit(1);
      if (rows.isEmpty) return false;
      return rows.first['left_at'] == null;
    });
  }

  /// Opt-in für das aktuelle/nächste Event.
  ///
  /// [userId] wird aus Kompatibilitätsgründen akzeptiert, die eigentliche
  /// Autorisierung läuft serverseitig über `auth.uid()` in der RPC.
  Future<void> joinEvent(
    String userId,
    DatingHourPreferences preferences,
  ) async {
    final event = await getCurrentOrNextEvent();
    if (event == null) throw DatingHourException('Kein Event verfügbar');
    if (!event.canJoin) throw DatingHourException('Event ist nicht beitretbar');

    await _safeCall('joinEvent', () async {
      await SupabaseService.client.rpc(
        'join_dating_hour',
        params: {'p_event_id': event.id, 'p_preferences': preferences.toJson()},
      );

      // BEFUND (07.11.2026, Betreiber): "Bei Dating Hour finden sich die
      // Partner nicht ... Es steht, dass die sich suchen, aber finden
      // niemanden."
      //
      // Die Paarung lief nur über den Cron (alle 30 Minuten), das
      // Event dauert aber nur 60. Wer in der ersten halben Stunde
      // beitritt, bekam keine Paarungsrunde mehr - der nächste Cron
      // kam erst beim Ende des Events. Die beiden Teilnehmer blieben
      // also ewig "auf der Suche".
      //
      // Deshalb läuft die Runde jetzt direkt nach dem Beitritt. Die
      // Funktion ist SECURITY DEFINER und für angemeldete Nutzer
      // freigegeben (Migration 176); sie macht nichts, wenn es noch
      // nicht genug Teilnehmer oder keine passende Paarung gibt.
      await SupabaseService.client.rpc(
        'match_dating_hour_round',
        params: {'p_event_id': event.id},
      );
    });
  }

  /// Speichert NUR die Präferenzen - ohne beizutreten.
  ///
  /// Wichtig: Vorher wurde dafür join_dating_hour verwendet, wodurch das
  /// bloße Speichern automatisch zum Opt-in führte. Die neue RPC ändert nur
  /// die Präferenzen; die Teilnahme bleibt unverändert.
  Future<void> savePreferences(
    String eventId,
    DatingHourPreferences preferences,
  ) async {
    return _safeCall('savePreferences', () async {
      await SupabaseService.client.rpc(
        'save_dating_hour_preferences',
        params: {'p_event_id': eventId, 'p_preferences': preferences.toJson()},
      );
    });
  }

  /// Anzahl aktiver Teilnehmer eines Events (für die "X von N"-Anzeige).
  /// Liefert 0 bei Fehlern (Best effort - die Anzeige darf nicht hängen).
  Future<int> getParticipantCount(String eventId) async {
    try {
      final result = await SupabaseService.client.rpc(
        'get_dating_hour_participant_count',
        params: {'p_event_id': eventId},
      );
      return (result as num?)?.toInt() ?? 0;
    } catch (e) {
      if (kDebugMode) {
        appLog('[DatingHourService] Teilnehmer-Zähler fehlgeschlagen: $e');
      }
      return 0;
    }
  }

  /// Lädt die zuletzt gespeicherten Dating-Hour-Präferenzen (Migration 067).
  ///
  /// Diese bleiben über Events und Neuinstallationen hinweg erhalten und
  /// vorbelegen den Präferenzen-Screen. `null`/leere Map = keine gespeicherten.
  Future<Map<String, dynamic>?> getMyLastPreferences() async {
    return _safeCall('getMyLastPreferences', () async {
      final result = await SupabaseService.client.rpc(
        'get_last_dating_hour_preferences',
      );
      if (result is Map<String, dynamic>) return result;
      if (result is Map && result.isNotEmpty) {
        return Map<String, dynamic>.from(result);
      }
      return null;
    });
  }

  /// Opt-out für das aktuelle/nächste Event.
  Future<void> leaveEvent(String userId) async {
    final event = await getCurrentOrNextEvent();
    if (event == null) throw DatingHourException('Kein Event verfügbar');

    return _safeCall('leaveEvent', () async {
      await SupabaseService.client.rpc(
        'leave_dating_hour',
        params: {'p_event_id': event.id},
      );
    });
  }

  /// Beendet das Gespräch einer Session (v0.10.0, Migration 177).
  ///
  /// NUTZERWUNSCH 04.11.2026: "Wenn man das aber nicht will, kann
  /// die eine Seite ja jederzeit das Gespräch beenden und es gibt
  /// keinen automatischen Funke von beiden Seiten."
  ///
  /// Das Beenden ist ein aktives "ich will das nicht" - deshalb
  /// bekommt eine so beendete Session auch keinen automatischen
  /// Funke. Der Server prüft das (der Cron nimmt nur Sessions ohne
  /// ended_at).
  Future<bool> endConversation(String sessionId) async {
    return _safeCall('endConversation', () async {
      final result = await SupabaseService.client.rpc(
        'end_dating_hour_conversation',
        params: {'p_session_id': sessionId},
      );
      if (result is Map && result['ok'] == true) return true;
      return false;
    });
  }

  /// Die einmalige Rückfrage zum automatischen Funke (Migration 177).
  ///
  /// [keep] = true: der Hinweis verschwindet, der Funke bleibt.
  /// [keep] = false: der Funke (und damit die Person) wird entfernt.
  Future<bool> resolveAutoMatch(String partnerId, {required bool keep}) async {
    return _safeCall('resolveAutoMatch', () async {
      final result = await SupabaseService.client.rpc(
        'resolve_dating_hour_auto_match',
        params: {'p_partner_id': partnerId, 'p_keep': keep},
      );
      if (result is Map && result['ok'] == true) return true;
      return false;
    });
  }

  /// Liefert die aktive Session des aktuellen Users für ein Event.
  Future<DatingHourSession?> getMyActiveSession(String eventId) async {
    return _safeCall('getMyActiveSession', () async {
      final response = await SupabaseService.client.rpc(
        'get_my_active_dating_hour_session',
        params: {'p_event_id': eventId},
      );
      final rows = response is List ? response : <dynamic>[];
      if (rows.isEmpty) return null;
      // BEFUND (22.11.2026, Fuzzing): parse gibt null zurück, wenn die
      // Zeile unbrauchbar ist (fehlende Zeiten) - eine Session mit
      // erfundenem Datum würde einen falschen Zustand anzeigen.
      return DatingHourSession.parse(
        Map<String, dynamic>.from(rows.first as Map),
      );
    });
  }

  /// Lädt eine Session anhand ihrer ID.
  Future<DatingHourSession?> getSession(String sessionId) async {
    return _safeCall('getSession', () async {
      final rows = await SupabaseService.client
          .from('dating_hour_session')
          .select()
          .eq('id', sessionId)
          .limit(1);
      if (rows.isEmpty) return null;
      // BEFUND (22.11.2026, Fuzzing): Siehe getMyActiveSession.
      return DatingHourSession.parse(
        Map<String, dynamic>.from(rows.first as Map),
      );
    });
  }

  /// Speichert die Entscheidung (Annehmen/Ablehnen) für eine Session.
  ///
  /// [userId] wird aus Kompatibilitätsgründen akzeptiert; die RPC verwendet
  /// `auth.uid()` um sicherzustellen, dass nur der eigene Entscheidungswert
  /// geschrieben wird.
  Future<DatingHourSession?> recordDecision(
    String sessionId,
    String userId,
    bool accepted,
  ) async {
    return _safeCall('recordDecision', () async {
      final decision = accepted ? 'accept' : 'reject';
      final result = await SupabaseService.client.rpc(
        'record_dating_hour_decision',
        params: {'p_session_id': sessionId, 'p_decision': decision},
      );

      if (kDebugMode) {
        appLog('[DatingHourService] recordDecision result: $result');
      }

      // Aktuellen Session-Status vom Server holen.
      return getSession(sessionId);
    });
  }

  /// Hilfsmethode: Prüft, ob der 5-Minuten-Chat einer Session abgelaufen ist.
  bool isSessionExpired(DatingHourSession session) => session.isExpired;

  /// Hilfsmethode: Verbleibende Sekunden einer Session.
  int remainingSeconds(DatingHourSession session) => session.remainingSeconds;
}

/// Provider für den [DatingHourService].
final datingHourServiceProvider = Provider<DatingHourService>((ref) {
  return DatingHourService();
});

/// Spezifische Exception für Dating-Hour-Fehler.
class DatingHourException implements Exception {
  final String message;
  DatingHourException(this.message);

  @override
  String toString() => 'DatingHourException: $message';
}
