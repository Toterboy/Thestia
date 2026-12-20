// Der Datenexport des Servers (Sicherheits-Review 20.12.2026, F9 Teil 1).
//
// WAS HIER FESTGEHALTEN WIRD:
//
//   * Die SECURITY DEFINER-RPC export_my_data() (Migration 265) liefert
//     JEDE eigene Zeile der nutzerbezogenen Tabellen als JSON - die
//     Grundlage für Auskunft (Art. 15) und Datenübertragbarkeit
//     (Art. 20). Die UI-Anbindung kommt aus einem anderen Arbeitsgang.
//   * NUR EIGENE DATEN: jeder Block filtert auf die Kontokennung des
//     Aufrufers. Es gibt keine Admin-Ausnahme - auch ein Admin sieht
//     ausschließlich sein eigenes Konto.
//   * REPORT-SCHUTZ: wo eine eigene Zeile die Identität eines
//     Meldenden oder eines Admins trägt, ist diese Spalte entfernt
//     (Migration 069/246/255). Der Auskunftsweg darf kein Umgehungsweg
//     rund um den Meldenden-Schutz sein.
//   * GEHEIMNISSE: Token-Hash und PIN-Hash der Elternfreigabe bleiben
//     draußen - das sind die Berechtigungsmittel der Eltern.
//   * Der Parameter p_user ist nur für service_role ausführbar.
//
// Der Test ist statisch: er liest die Migration wie sie ist. Der
// Lebendnachweis "nur eigene Zeilen" ist in
// tool/db/pruefe_datenexport.sql als Verfahren dokumentiert (zwei
// Testkonten, Querschnittsprüfung).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String migration;
  late List<String> bloecke;

  setUpAll(() {
    migration = File('supabase/migrations/265_export_my_data.sql')
        .readAsStringSync();
    // Nur der FUNKTIONSKÖRPER zählt: im Selbsttest weiter unten steht
    // der Marker ebenfalls als Text (dort wird er zum Prüfen benutzt).
    final anfang = migration.indexOf(r'AS $$');
    final ende = migration.indexOf(r'$$;', anfang);
    final koerper = migration.substring(anfang, ende);
    // Das erste Stück ist der Kopf - die Blöcke danach tragen je einen
    // Tabellen-Kommentar.
    bloecke = koerper.split('-- Tabelle:').skip(1).toList();
  });

  group('F9: die RPC liefert die eigenen Zeilen', () {
    test('die Funktion ist angelegt und freigegeben', () {
      expect(migration.contains('export_my_data'), isTrue);
      expect(migration.contains('RETURNS jsonb'), isTrue);
      expect(migration.contains('SECURITY DEFINER'), isTrue);
      expect(
        migration.contains('REVOKE ALL ON FUNCTION public.export_my_data'),
        isTrue,
      );
      expect(migration.contains('TO authenticated, service_role'), isTrue);
    });

    test('der Datenkatalog ist grob vollständig', () {
      for (final tabelle in [
        'profiles',
        'profile_locations',
        'prekeys',
        'likes',
        'matches',
        'match_bucket_list',
        'match_question_response',
        'match_quiz_attempts',
        'match_quiz_state',
        'match_message_events',
        'meet_intents',
        'sync_dates',
        'blocked_users',
        'direct_message_relay',
        'chat_image_hashes',
        'photo_moderation',
        'user_reports_als_meldender',
        'user_reports_als_gemeldeter',
        'bug_reports',
        'profile_photo_appeals',
        'profile_photo_hashes',
        'profile_photo_reuse',
        'banned_emails',
        'user_mood',
        'auth_devices',
        'fcm_tokens',
        'qr_share_codes',
        'dating_hour_participant',
        'dating_hour_last_prefs',
        'dating_hour_session',
        'random_chat_sessions',
        'transit_signals',
        'transit_presence',
        'transit_soft_pings',
        'guardian_consents',
        'guardian_consent_audit',
        'guardian_notification_events',
        'verification_video_keys',
        'verification_integrity_nonces',
        'verification_media_access_log',
        'profiles_age_audit',
        'rate_limit_hits',
      ]) {
        expect(
          migration.contains("'$tabelle'"),
          isTrue,
          reason: '$tabelle fehlt im Export - die Auskunft wäre lückenhaft.',
        );
      }
    });

    test('keine Admin-Ausnahme, kein Blick auf fremde Konten', () {
      // Der FUNKTIONSKÖRPER zählt - im Kommentar und im Selbsttest
      // steht der Befund selbst ("keine Admin-Ausnahme").
      final anfang = migration.indexOf(r'AS $$');
      final ende = migration.indexOf(r'$$;', anfang);
      final koerper = migration.substring(anfang, ende);
      expect(koerper.contains('is_current_user_admin'), isFalse);
      expect(
        koerper.contains('is_admin'),
        isFalse,
        reason:
            'Selbst einem Admin darf der Export nur sein eigenes '
            'Konto zeigen.',
      );
      expect(
        bloecke.length,
        greaterThanOrEqualTo(42),
        reason: 'So viele Tabellen-Blöcke gehören in den Export.',
      );
    });

    test('JEDER Tabellen-Block filtert auf die eigene Kontokennung', () {
      for (final block in bloecke) {
        expect(
          block.contains('WHERE') && block.contains('v_me'),
          isTrue,
          reason:
              'Ein Block ohne Filter auf v_me liefert fremde Daten: '
              '${block.split('\n').first}',
        );
      }
    });

    test('Report-Spalten und Geheimnisse bleiben draußen', () {
      // Die Entfernungen stehen als "- 'spalte'" am Zeilen-Jsonb.
      for (final spalte in [
        'reporter_id',
        'report_reason',
        'report_details',
        'reported_image_path',
        'reviewed_by',
        'decided_by',
        'admin_id',
        'changed_by',
        'banned_by',
        'token_hash',
        'pin_hash',
      ]) {
        expect(
          migration.contains("- '$spalte'"),
          isTrue,
          reason: '$spalte gehört nicht in die Auskunft.',
        );
      }
    });

    test('der Parameter ist Clients gesperrt', () {
      expect(migration.contains('p_user uuid DEFAULT NULL'), isTrue);
      expect(migration.contains("v_rolle = 'service_role'"), isTrue);
      expect(migration.contains('not_authenticated'), isTrue);
      expect(
        migration.contains('rate_limited'),
        isTrue,
        reason: 'Der Export ist gebremst.',
      );
    });

    test('der Selbsttest der Migration prüft dasselbe', () {
      expect(migration.contains('v_ohne_filter'), isTrue);
      expect(migration.contains("ILIKE '%is_admin%'"), isTrue);
    });
  });
}
