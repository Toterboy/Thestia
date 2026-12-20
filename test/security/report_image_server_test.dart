// Die serverseitige Bild-Meldung (Nutzerwunsch 17.12.2026).
//
// WAS HIER FESTGEHALTEN WIRD:
//
//   * Die Cloud-NSFW-Prüfung (HuggingFace) ist aus report-image
//     ENTFERNT - Nutzerbilder gehen nicht mehr an Dritte. Die Prüfung
//     erfolgt lokal beim Betreiber im Admin-Screen.
//   * Dafür legt report-image das gemeldete Bild serverseitig im
//     PRIVATEN Bucket "reported-images" ab (nur service_role).
//   * Der Admin kommt über die neue Edge Function `admin-reported-image`
//     an die Bytes (JWT + profiles.is_admin, fail-closed).
//
// Der Test ist statisch: er liest die betroffenen Dateien wie sie sind.
// Die Wege sind Serverpfade, die sich erst mit einem gepatchten Client
// ausnutzen lassen - statisch bleibt das Beweisbar.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('report-image: keine Cloud-Prüfung mehr', () {
    late String quelle;

    setUpAll(() {
      quelle = File('supabase/functions/report-image/index.ts')
          .readAsStringSync();
    });

    test('es geht kein Bild mehr an Dritte (HuggingFace ist raus)', () {
      expect(
        quelle.contains('HF_API_TOKEN'),
        isFalse,
        reason: 'Kein Cloud-Token, kein Cloud-Aufruf.',
      );
      expect(
        quelle.toLowerCase().contains('huggingface'),
        isFalse,
        reason: 'Der Datentransfer an HuggingFace muss aufhören.',
      );
      expect(
        quelle.contains('scanImage'),
        isFalse,
        reason: 'Der Cloud-Scanner darf nicht mehr aufrufbar sein.',
      );
    });

    test('der Status ist immer pending_review (manuelle Prüfung)', () {
      expect(
        quelle.contains('const status = "pending_review";'),
        isTrue,
        reason:
            'Ohne Cloud-Befund gibt es keine Auto-Entscheidung - jede '
            'Meldung wartet auf die Prüfung durch den Betreiber.',
      );
      expect(
        quelle.contains('ai.available'),
        isFalse,
        reason: 'Die alte Statuslogik mit dem KI-Ergebnis muss weg sein.',
      );
    });

    test(
      'die hf_-Spalten bleiben leer (Dokumentation des entfernten Scans)',
      () {
        expect(quelle.contains('hf_categories: null'), isTrue);
        expect(quelle.contains('hf_label: null'), isTrue);
      },
    );

    test('das Bild wird für den Admin abgelegt', () {
      expect(
        quelle.contains('from("reported-images")'),
        isTrue,
        reason: 'Der private Bucket ist der Ablageort.',
      );
      expect(quelle.contains('.upload('), isTrue);
      expect(
        quelle.contains('reported_image_path'),
        isTrue,
        reason: 'Der Pfad muss in die photo_moderation-Zeile.',
      );
    });

    test('die Antwort an den Client bleibt in ihrer Form', () {
      expect(quelle.contains('available: false'), isTrue);
      expect(quelle.contains('"local_admin_review"'), isTrue);
      expect(quelle.contains('notified'), isTrue);
    });

    test('die Mail bleibt - mit dem Hinweis auf die lokale Prüfung', () {
      expect(
        quelle.contains('api.brevo.com'),
        isTrue,
        reason: 'Der Betreiber wird weiterhin per Mail informiert.',
      );
      expect(
        quelle.contains('attachment'),
        isTrue,
        reason: 'Der Anhang bleibt die Evidenzreserve.',
      );
      expect(
        quelle.contains(
          'Die NSFW-Prüfung erfolgt lokal beim Betreiber im Admin-Screen.',
        ),
        isTrue,
        reason: 'Der Text der Prüf-Zeile muss den neuen Weg nennen.',
      );
    });

    test('die Schutzmaßnahmen bleiben bestehen', () {
      expect(
        quelle.contains('consume_rate_limit'),
        isTrue,
        reason: 'Das persistente Rate-Limit (Cold-Start-resistent) bleibt.',
      );
      expect(
        quelle.contains('pruefeAufBild'),
        isTrue,
        reason: 'Die Magic-Bytes-Prüfung bleibt.',
      );
      expect(
        quelle.contains('.eq("sender_id", reportedUserId)'),
        isTrue,
        reason: 'Der Herkunftsnachweis in der richtigen Richtung bleibt.',
      );
    });
  });

  group('admin-reported-image: der Zugriff des Admins', () {
    late String quelle;

    setUpAll(() {
      quelle = File('supabase/functions/admin-reported-image/index.ts')
          .readAsStringSync();
    });

    test('der Server prüft den Admin-Status (fail-closed)', () {
      expect(quelle.contains('isAdminUser'), isTrue);
      expect(
        quelle.contains('is_admin'),
        isTrue,
        reason: 'Der Check liest profiles.is_admin - wie in verify-account.',
      );
    });

    test('es gibt ein Rate-Limit wie bei den anderen Admin-Funktionen', () {
      expect(quelle.contains('consume_rate_limit'), isTrue);
    });

    test('der Pfad kommt aus der Datenbank, nicht vom Client', () {
      expect(
        quelle.contains('.select("reported_image_path")'),
        isTrue,
        reason:
            'Der Client gibt nur die Zeilen-ID an - sonst könnte er '
            'beliebige Bucket-Dateien abrufen.',
      );
      expect(
        quelle.contains('body.path'),
        isFalse,
        reason: 'Ein Pfad aus dem Request wäre ein beliebiger Lesezugriff.',
      );
      expect(
        quelle.contains('PFAD_REGEX'),
        isTrue,
        reason: 'Der Pfad aus der DB wird zusätzlich auf seine Form geprüft.',
      );
    });
  });

  group('Migration 255: Spalte, Bucket, Report-Schutz', () {
    late String migration;

    setUpAll(() {
      migration = File('supabase/migrations/255_reported_images.sql')
          .readAsStringSync();
    });

    test('die Spalte liegt auf photo_moderation', () {
      expect(
        migration.contains('ADD COLUMN IF NOT EXISTS reported_image_path'),
        isTrue,
      );
    });

    test('der Bucket ist privat und ohne Client-Policy', () {
      expect(migration.contains("'reported-images'"), isTrue);
      expect(migration.contains('false'), isTrue, reason: 'public = false.');
      expect(
        migration.contains('pg_policies'),
        isTrue,
        reason:
            'Die Gegenprobe verlangt, dass KEINE Policy auf den Bucket '
            'zeigt - ohne Policy kein Client-Zugriff.',
      );
    });

    test('reported_image_path ist eine Report-Spalte (M9)', () {
      expect(
        migration.contains('REVOKE SELECT (reported_image_path)'),
        isTrue,
        reason:
            'Der Gemeldete darf den Pfad seiner Meldung nicht lesen - '
            'wie reporter_id und report_reason in Migration 246.',
      );
    });

    test('der Aufräum-Hinweis (Retention) steht in der Migration', () {
      expect(
        migration.contains('AUFBEWAHRUNG'),
        isTrue,
        reason:
            'Gemeldete Bilder sind Evidenz UND personenbezogene Daten - '
            'die Aufbewahrungsfrist darf nicht vergessen werden.',
      );
    });
  });

  group('Migration 256: der Aufräum-Lauf (Retention)', () {
    // Lücke 18.12.2026 geschlossen: Der Cron räumt die gemeldeten
    // Bilder nach der Sichtung ab - bisher hatte er keinen Test, obwohl
    // er personenbezogene Daten endlich wieder löscht.
    late String migration;

    setUpAll(() {
      migration = File('supabase/migrations/256_cleanup_reported_images.sql')
          .readAsStringSync();
    });

    test('die Regeln aus 255 sind übernommen', () {
      expect(
        migration.contains("interval '90 days'"),
        isTrue,
        reason:
            'Nach Abschluss der Prüfung wird das Bild 90 Tage später '
            'gelöscht - so steht es in der Aufbewahrung von 255.',
      );
      expect(
        migration.contains("interval '365 days'"),
        isTrue,
        reason: 'Die harte Grenze auch für nie gesichtete Meldungen.',
      );
    });

    test('der Pfad wird mit geleert, die Zeile bleibt', () {
      expect(
        migration.contains('SET reported_image_path = NULL'),
        isTrue,
        reason:
            'Sonst zeigt die Admin-Zeile auf ein verschwundenes Bild - '
            'die Meldung selbst bleibt als Nachweis erhalten.',
      );
    });

    test(
      'der Lauf von 256 ist abgelöst - gelöscht wird über die Storage-API',
      () {
        // BEFUND 20.12.2026 (F1): "DELETE FROM storage.objects" weist die
        // aktuelle Supabase-Version ab ("Use the Storage API instead"),
        // ältere hinterließen dabei die Bytes im Bucket. Migration 256
        // bleibt als Historie bestehen - AUSGEFÜHRT wird der Lauf ab
        // Migration 259 über die Edge Function storage-cleanup.
        expect(migration.contains('DELETE FROM storage.objects'), isTrue);
        expect(migration.contains("bucket_id = 'reported-images'"), isTrue);
        final neue = File('supabase/migrations/259_storage_cleanup_via_api.sql')
            .readAsStringSync();
        expect(neue.contains('cleanup-reported-images'), isTrue);
        expect(neue.contains('/functions/v1/storage-cleanup'), isTrue);
      },
    );

    test('der Lauf ist täglich angelegt', () {
      expect(migration.contains('cleanup-reported-images'), isTrue);
      expect(migration.contains('cron.schedule'), isTrue);
      expect(
        migration.contains("'15 4 * * *'"),
        isTrue,
        reason: 'Ein täglicher Lauf (04:15 UTC) - kein einmaliger Job.',
      );
    });
  });
}
