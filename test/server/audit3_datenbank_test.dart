// Regressionstest für Security-Audit Teil 3 (Datenbank, 11.12.2026).
//
// BEFUNDE, die hier festgehalten werden:
//
//   [MEDIUM] create_match_if_mutual zählte auch abgelehnte Likes als
//            gegenseitigen Like - eine Absage erzeugte einen Funken.
//   [MEDIUM] Beendete Funken wurden als "Ihr habt schon einen Funken"
//            gemeldet und bei create_match_if_mutual sogar als Funke
//            zurückgegeben. Absagen bleiben Absagen.
//   [MEDIUM] block_user sperrte nicht paarweise (Wettlauf mit like_user)
//            und liess die Relay-Nachrichten des Paares liegen.
//   [HIGH]   matches.user_two_id, match_bucket_list.match_id und
//            transit_signals.user_id ohne Index (Hot Paths).
//   [HIGH]   verification_integrity_nonces und guardian_consent_audit
//            ohne Fremdschlüssel - Orphans nach Kontolöschung.
//   [MEDIUM] delete-user-data löschte transit_soft_pings über Spalten,
//            die es nicht gibt (from_user_id/to_user_id statt
//            sender/recipient), und liess bei "Alle Daten löschen"
//            mehrere Tabellen aus.
//
// DER TEST ist statisch: er liest die Migrationsdatei und die
// Edge-Function wie sie sind. Fehler hier sind Deploy-Fehler, die sonst
// erst ein Nutzer oder ein Auditor findet.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Migration 239: Datenbank-Integrität', () {
    late String migration;

    setUpAll(() {
      migration = File(
        'supabase/migrations/239_audit3_integrity.sql',
      ).readAsStringSync();
    });

    /// Der Rumpf einer Funktion (ohne Kommentare - die erwähnen alte
    /// Zustände nur in der Erklärung).
    String rumpf(String funktion) {
      final start = migration.toLowerCase().indexOf(
        'function public.$funktion',
      );
      expect(start, greaterThan(-1), reason: '$funktion fehlt');
      final asMarker = migration.toLowerCase().indexOf(r'as $$', start);
      expect(
        asMarker,
        greaterThan(start),
        reason: '$funktion ist nicht zu Ende',
      );
      final ende = migration.indexOf(r'$$;', asMarker);
      expect(
        ende,
        greaterThan(asMarker),
        reason: '$funktion ist nicht zu Ende',
      );
      return migration
          .substring(asMarker, ende)
          .replaceAll(RegExp(r'--[^\n]*'), '');
    }

    test('create_match_if_mutual zählt nur offene und angenommene Likes', () {
      final koerper = rumpf('create_match_if_mutual');
      expect(
        koerper.contains("l.status IN ('pending', 'accepted')"),
        isTrue,
        reason:
            'Ohne Status-Filter erzeugt ein ABGELEHNTER Like einen Funke - '
            'genau das soll "Absagen bleiben Absagen" verhindern.',
      );
    });

    test('create_match_if_mutual meldet beendete Funken als beendet', () {
      final koerper = rumpf('create_match_if_mutual');
      expect(koerper.contains("'match_ended', true"), isTrue);
      expect(
        koerper.contains("v_match_status = 'ended'"),
        isTrue,
        reason: 'Der ended-Zweig muss explizit behandelt werden.',
      );
      expect(
        koerper.contains("v_match_status = 'cooled'"),
        isTrue,
        reason: 'Gekühlte Funken werden reaktiviert (wie in like_user).',
      );
    });

    test('like_user meldet beendete Funken als beendet', () {
      final koerper = rumpf('like_user');
      expect(koerper.contains("'match_ended', true"), isTrue);
      expect(koerper.contains("v_funke_status = 'ended'"), isTrue);
    });

    test('block_user sperrt paarweise und räumt das Relay auf', () {
      final koerper = rumpf('block_user');
      expect(
        koerper.contains('pg_advisory_xact_lock'),
        isTrue,
        reason:
            'Ohne Paar-Lock kann ein gleichzeitiger Like den Block '
            'überholen - die Zeilen des Blockierten sind wieder da.',
      );
      expect(
        koerper.contains('DELETE FROM public.direct_message_relay'),
        isTrue,
        reason: 'Die Relay-Nachrichten des Paares dürfen nicht liegen bleiben.',
      );
    });

    test('die Hot-Path-Indizes sind da', () {
      expect(migration.contains('idx_matches_user_two'), isTrue);
      expect(migration.contains('idx_match_bucket_list_match'), isTrue);
      expect(migration.contains('idx_transit_signals_user'), isTrue);
    });

    test('die Orphan-Tabellen bekommen Fremdschlüssel mit CASCADE', () {
      expect(migration.contains('vin_user_fk'), isTrue);
      expect(migration.contains('gca_child_fk'), isTrue);
      final fkStellen = RegExp(
        r'ADD CONSTRAINT (?:vin_user_fk|gca_child_fk)[\s\S]{0,200}?ON DELETE CASCADE',
      ).allMatches(migration).length;
      expect(
        fkStellen,
        2,
        reason: 'Beide Fremdschlüssel müssen ON DELETE CASCADE haben.',
      );
    });

    test('die Paarungs-Historie bekommt eine Retention', () {
      expect(
        migration.contains("'cleanup_old_random_chat_sessions'"),
        isTrue,
        reason:
            'random_chat_sessions blieb unbegrenzt liegen - beendete '
            'Sitzungen sind nach 30 Tagen nicht mehr interessant.',
      );
    });

    test('die Nachrichtenzähler dürfen nicht negativ werden', () {
      expect(migration.contains('messages_nonneg'), isTrue);
    });
  });

  group('delete-user-data: vollständige Löschung', () {
    late String quelle;

    setUpAll(() {
      quelle = File(
        'supabase/functions/delete-user-data/index.ts',
      ).readAsStringSync();
    });

    test('transit_soft_pings wird über die echten Spalten gelöscht', () {
      expect(
        quelle.contains('from_user_id.eq'),
        isFalse,
        reason: 'Die Spalte from_user_id gibt es nicht (Migration 083).',
      );
      expect(
        quelle.contains(r'sender.eq.${uid},recipient.eq.${uid}'),
        isTrue,
        reason: 'Die Tabelle hat die Spalten sender und recipient.',
      );
    });

    test('bei "Alle Daten löschen" bleibt keine der Nebentabellen liegen', () {
      for (final tabelle in [
        'chat_image_hashes',
        'random_chat_sessions',
        'dating_hour_last_prefs',
        'dating_hour_participant',
        'match_question_response',
        'verification_integrity_nonces',
        'guardian_consent_audit',
      ]) {
        expect(
          quelle.contains('"$tabelle"'),
          isTrue,
          reason: '$tabelle fehlt in der selektiven Löschung.',
        );
      }
    });
  });
}
