// Die Aufräum-Crons für Speicherobjekte (Sicherheits-Review 20.12.2026).
//
// WAS HIER FESTGEHALTEN WIRD:
//
//   * F1: Die Crons löschen Speicherobjekte NICHT mehr mit
//     `DELETE FROM storage.objects` - das weist die aktuelle
//     Supabase-Version ab ("Use the Storage API instead"), ältere
//     hinterließen Orphan-Bytes. Gelöscht wird über die Edge
//     Function `storage-cleanup` (Storage-API, service_role), die der
//     Cron per net.http_post mit dem internen Secret anruft.
//   * Misserfolge dürfen nicht still bleiben: fehlendes Secret,
//     gescheitertes HTTP und "der Lauf hat nichts bewegt" landen als
//     Sicherheits-Ereignis (Migration 254) und im Log.
//   * F2b: der Lauf für gemeldete Bilder hängt NICHT mehr an einer
//     photo_moderation-Zeile - die kann per CASCADE weg sein. Es gilt
//     das OBJEKTALTER: 90 Tage nach Eingang, 365 Tage harte Grenze.
//   * F5/F12/F13: die neuen Fristen (security_events 30 Tage,
//     rate_limit_hits 7 Tage, profiles_age_audit 180 Tage,
//     deleted_users 365 Tage) und der gesalzene Tombstone-Hash.
//
// Der Test ist statisch: er liest die Dateien wie sie sind. Die
// Aufruf-Kette selbst ist in tool/db/pruefe_storage_cleanup.sql als
// Verfahren dokumentiert (mit Zwei-Transaktions-Nachweis, dass nichts
// ungefragt rausgeht).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Migration 259: löschen über die Storage-API', () {
    late String migration;

    setUpAll(() {
      migration = File('supabase/migrations/259_storage_cleanup_via_api.sql')
          .readAsStringSync();
    });

    test(
      'der alte Weg (DELETE FROM storage.objects) ist aus den Jobs raus',
      () {
        expect(
          migration.contains('DELETE FROM storage.objects'),
          isTrue,
          reason:
              'Der Befund steht als Text in den Kommentaren und im '
              'Selbsttest - dort muss er genannt werden.',
        );
        // In den drei Löschrouten darf er nicht mehr als ANWEISUNG
        // stehen: dort würde er erneut scheitern.
        for (final routine in [
          'cleanup_verification_previews',
          'cleanup_verification_videos',
          'cleanup_reported_images',
        ]) {
          final anfang = migration.indexOf('FUNCTION public.$routine');
          final ende = migration.indexOf(r'$$;', anfang);
          final koerper = migration.substring(
            anfang,
            ende < 0 ? migration.length : ende,
          );
          expect(
            koerper.contains('DELETE FROM storage.objects'),
            isFalse,
            reason: '$routine löscht noch direkt in storage.objects.',
          );
        }
      },
    );

    test('die Kandidaten kommen aus SQL, das Löschen aus der Function', () {
      expect(migration.contains('FROM storage.objects'), isTrue);
      expect(
        migration.contains('net.http_post('),
        isTrue,
        reason: 'Der Weg zur Storage-API führt über pg_net.',
      );
      expect(migration.contains('/functions/v1/storage-cleanup'), isTrue);
      expect(
        migration.contains("'x-thestia-internal', v_secret"),
        isTrue,
        reason: 'Der Aufruf trägt das interne Secret.',
      );
    });

    test('Misserfolge werden gemeldet (Sicherheits-Ereignis + Exception)', () {
      expect(migration.contains('log_security_event'), isTrue);
      expect(migration.contains("'storage_cleanup_ohne_secret'"), isTrue);
      expect(migration.contains("'storage_cleanup_fehlgeschlagen'"), isTrue);
      expect(
        migration.contains("'storage_cleanup_wirkungslos'"),
        isTrue,
        reason:
            'Objekte, die nach einem Lauf weiter über der Frist liegen, '
            'sind ein gescheiterter Lauf - und müssen auffallen.',
      );
      expect(
        migration.contains('RAISE EXCEPTION'),
        isTrue,
        reason:
            'Ein Cron ohne Secret oder ohne pg_net muss als gescheitert '
            'in cron.job_run_details stehen.',
      );
    });

    test('die drei Fristen sind als Job angelegt (gleiche Namen)', () {
      expect(migration.contains('cleanup-verification-previews'), isTrue);
      expect(migration.contains('cleanup-verification-videos'), isTrue);
      expect(migration.contains('cleanup-reported-images'), isTrue);
      expect(migration.contains('cron.unschedule'), isTrue);
      expect(migration.contains("interval '20 minutes'"), isTrue);
      expect(migration.contains("interval '30 days'"), isTrue);
      expect(migration.contains("interval '90 days'"), isTrue);
    });

    test('gemeldete Bilder: harte Grenze ohne Abhängigkeit von der Zeile', () {
      expect(migration.contains("interval '365 days'"), isTrue);
      // Die photo_moderation-Zeile darf das Löschen nicht mehr
      // VERHINDERN: sie wird nur noch per EXISTS abgefragt - fehlt sie,
      // greift die 90-Tage-Regel.
      expect(
        migration.contains('JOIN photo_moderation'),
        isFalse,
        reason:
            'Ein JOIN würde bei einer per CASCADE gelöschten Zeile das '
            'Objekt unlösbar machen - genau der BEFUND F2b.',
      );
      expect(migration.contains('status = '), isTrue);
      expect(migration.contains('pending_review'), isTrue);
    });
  });

  group('Edge Function storage-cleanup: der Ausführer', () {
    late String quelle;

    setUpAll(() {
      quelle = File('supabase/functions/storage-cleanup/index.ts')
          .readAsStringSync();
    });

    test('nur mit dem internen Secret', () {
      expect(quelle.contains('x-thestia-internal'), isTrue);
      expect(quelle.contains('timingSafeEqual'), isTrue);
    });

    test('feste Buckets, feste Pfadform, kein Pfad vom Namen her offen', () {
      expect(quelle.contains('verification-videos'), isTrue);
      expect(quelle.contains('reported-images'), isTrue);
      final jobsBlock = quelle.substring(
        quelle.indexOf('const JOBS'),
        quelle.indexOf('};', quelle.indexOf('const JOBS')),
      );
      expect(
        jobsBlock.contains('avatars'),
        isFalse,
        reason:
            'Für Avatars gibt es keinen Alters-Cron - die '
            'Kontolöschung räumt dort selbst auf.',
      );
      expect(quelle.contains('pfadGueltig'), isTrue);
      expect(quelle.contains('MAX_PFADE'), isTrue);
    });

    test('Nebenwirkungen nur für wirklich entfernte Objekte', () {
      expect(quelle.contains('verification_video_keys'), isTrue);
      expect(quelle.contains('reported_image_path'), isTrue);
      for (final marke in [
        'if (job === "verification-videos"',
        'if (job === "reported-images"',
      ]) {
        final stelle = quelle.indexOf(marke);
        expect(stelle, greaterThan(0), reason: '$marke fehlt.');
        expect(
          quelle.substring(stelle, stelle + 120).contains('entfernt.length'),
          isTrue,
          reason:
              'Schlüssel-/Pfad-Aufräumung hängt an entfernten Objekten - '
              'erst wenn remove() bestätigt hat.',
        );
      }
    });

    test('Misserfolge werden zum Sicherheits-Ereignis', () {
      expect(quelle.contains('merkeSecurityEvent'), isTrue);
      expect(quelle.contains('storage_cleanup_fehlgeschlagen'), isTrue);
    });
  });

  group('Fristen F5/F12/F13: Betriebsdaten, Audit, Tombstone', () {
    test('security_events 30 Tage, rate_limit_hits 7 Tage', () {
      final m = File('supabase/migrations/261_ip_retention_crons.sql')
          .readAsStringSync();
      expect(
        m.contains("interval '30 days'"),
        isTrue,
        reason: 'Die IP-Adresse in den Sicherheits-Ereignissen.',
      );
      expect(
        m.contains("interval '7 days'"),
        isTrue,
        reason: 'Die Zähler-Schlüssel tragen Nutzerdaten.',
      );
      expect(m.contains('cleanup-security-events'), isTrue);
      expect(m.contains('cleanup-rate-limit-hits'), isTrue);
      expect(m.contains('cron.schedule'), isTrue);
    });

    test('profiles_age_audit 180 Tage', () {
      final m = File('supabase/migrations/262_profiles_age_audit_retention.sql')
          .readAsStringSync();
      expect(m.contains("interval '180 days'"), isTrue);
      expect(m.contains('cleanup-profiles-age-audit'), isTrue);
      expect(m.contains('cron.schedule'), isTrue);
    });

    test('Tombstone: SHA-256 MIT Salt und Frist', () {
      final m = File('supabase/migrations/263_tombstone_salt_and_retention.sql')
          .readAsStringSync();
      expect(m.contains('deleted_users_salt'), isTrue);
      // Der FUNKTIONSKÖRPER zählt - im Selbsttest steht der Befund
      // selbst als Text ("kein md5").
      final anfang = m.indexOf(
        'FUNCTION public.record_deleted_user_tombstone()',
      );
      final ende = m.indexOf(r'$$;', anfang);
      final koerper = m.substring(anfang, ende);
      expect(
        koerper.contains('sha256(convert_to('),
        isTrue,
        reason: 'Der Salt fließt in den Hash ein (Muster Migration 248).',
      );
      expect(
        koerper.contains('md5('),
        isFalse,
        reason:
            'Kommentar und Code müssen übereinstimmen - md5 war die '
            'Abweichung aus BEFUND F13.',
      );
      expect(m.contains("interval '365 days'"), isTrue);
      expect(m.contains('cleanup-deleted-users'), isTrue);
    });

    test('pg_net: Lese-Rechte weg, TTL verkürzt', () {
      final m = File('supabase/migrations/264_pg_net_hardening.sql')
          .readAsStringSync();
      expect(
        m.contains('REVOKE ALL ON ALL TABLES IN SCHEMA net'),
        isTrue,
        reason:
            'Die Anfrage-Header enthalten das interne Secret - die '
            'net-Tabellen dürfen für Clients nicht lesbar sein.',
      );
      expect(m.contains('pg_net.ttl'), isTrue);
    });
  });
}
