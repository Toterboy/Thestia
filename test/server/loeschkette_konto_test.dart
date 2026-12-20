// Die Löschketten der Edge Functions (Sicherheits-Review 20.12.2026).
//
// WAS HIER FESTGEHALTEN WIRD:
//
//   * F2a: der Bucket 'reported-images' gehört in JEDE
//     nutzerbezogene Bucket-Liste - die gemeldeten Chat-Bilder liegen
//     im Ordner des gemeldeten Kontos und überlebten die Löschung.
//   * F3: die Foto-Wiedererkennung (profile_photo_hashes /
//     profile_photo_reuse) überlebte die Kontolöschung nicht mehr -
//     explizite Löschzeilen PLUS Fremdschlüssel mit CASCADE.
//   * F6: die selektive Datenlöschung verlangt denselben
//     Schritt-Nachweis wie die Kontolöschung (AAL2 oder frische
//     Sitzung) - ein gestohlener Token darf keine Kategorie löschen.
//   * F7: fcm_tokens gehört in die Kategorie "Geräte".
//   * F8: keine toten Löschpfade mehr - public.messages existiert
//     nicht mehr, und match_bucket_list hat andere Spalten.
//   * F14: keine Rohtexte von PostgREST/Storage in der Antwort.
//   * F15: Bremse für beide Löschwege (5/h je Konto).
//
// Der Test ist statisch: er liest die Funktionen wie sie sind.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const pfade = [
    'supabase/functions/delete-account/index.ts',
    'supabase/functions/delete-user-data/index.ts',
    'supabase/functions/cancel-registration/index.ts',
  ];

  group('F2a: reported-images in jeder Bucket-Liste', () {
    for (final pfad in pfade) {
      test('$pfad räumt den Bucket der gemeldeten Bilder mit', () {
        final quelle = File(pfad).readAsStringSync();
        final anfang = quelle.indexOf('USER_SCOPED_BUCKETS');
        expect(anfang, greaterThan(0), reason: 'Bucket-Liste fehlt.');
        final liste = quelle.substring(anfang, anfang + 300);
        expect(
          liste.contains('"reported-images"'),
          isTrue,
          reason:
              'Ohne den Eintrag überleben die gemeldeten Chat-Bilder '
              'die Kontolöschung (Ordner = User-ID).',
        );
      });
    }
  });

  group('F3: Foto-Hashes überleben die Kontolöschung nicht', () {
    test('delete-account löscht Hashes und Wiederverwendungen', () {
      final quelle =
          File('supabase/functions/delete-account/index.ts')
              .readAsStringSync();
      expect(quelle.contains('"profile_photo_hashes"'), isTrue);
      expect(quelle.contains('"profile_photo_reuse"'), isTrue);
      expect(quelle.contains('.eq("user_id", userId)'), isTrue);
      expect(quelle.contains('.eq("first_user", userId)'), isTrue);
      expect(quelle.contains('.eq("second_user", userId)'), isTrue);
    });

    test('delete-user-data löscht sie in der Kategorie Fotos', () {
      final quelle =
          File('supabase/functions/delete-user-data/index.ts')
              .readAsStringSync();
      expect(quelle.contains('"profile_photo_hashes"'), isTrue);
      expect(quelle.contains('"profile_photo_reuse"'), isTrue);
      final fotos = quelle.indexOf('will("fotos")');
      expect(fotos, greaterThan(0));
      final block = quelle.substring(fotos, fotos + 1600);
      expect(block.contains('profile_photo_hashes'), isTrue,
          reason: 'Die Hash-Zuordnung gehört zu den Fotos.');
    });

    test('Migration 260 zieht ON DELETE CASCADE nach', () {
      final m =
          File('supabase/migrations/260_photo_hash_retention.sql')
              .readAsStringSync();
      expect(
        m.contains('REFERENCES auth.users(id) ON DELETE CASCADE'),
        isTrue,
      );
      expect(m.contains('cleanup-profile-photo-hashes'), isTrue,
          reason: 'Der Bestands-Cron führt die Frist aus.');
      expect(m.contains("interval '365 days'"), isTrue);
      // Der Altbestand ohne Konto wird vor der Schlüssel-Anlage
      // bereinigt - sonst scheitert der Fremdschlüssel.
      expect(m.contains('NOT EXISTS'), isTrue);
    });
  });

  group('F6: Schritt-Nachweis vor der selektiven Löschung', () {
    late String quelle;

    setUpAll(() {
      quelle = File('supabase/functions/delete-user-data/index.ts')
          .readAsStringSync();
    });

    test('die Funktion nutzt den gemeinsamen Schritt-Nachweis', () {
      expect(
        quelle.contains('from "../_shared/auth_step_up.ts"'),
        isTrue,
        reason: 'MFA und Sitzungsfrische werden gemeinsam geprüft.',
      );
      expect(quelle.contains('schrittNachweis('), isTrue);
    });

    test('der Nachweis steht VOR jeder Löschung', () {
      final nachweis = quelle.indexOf('schrittNachweis(');
      final ersteLoeschung = quelle.indexOf('await loesche(');
      expect(nachweis, greaterThan(0));
      expect(
        nachweis,
        lessThan(ersteLoeschung),
        reason:
            'Erst prüfen, dann löschen - sonst hat ein gestohlener '
            'Token schon gelöscht, wenn die Prüfung fällt.',
      );
    });

    test('der gemeinsame Helfer ist fail-closed', () {
      final helfer = File('supabase/functions/_shared/auth_step_up.ts')
          .readAsStringSync();
      expect(helfer.contains('typeof listFactors !== "function"'), isTrue);
      expect(helfer.contains('return false;'), isTrue);
      expect(helfer.contains('sitzungIstFrisch'), isTrue);
      expect(helfer.contains('10 * 60 * 1000'), isTrue,
          reason: 'Die Frist für eine frische Sitzung: 10 Minuten.');
      expect(helfer.contains('mfa_required'), isTrue);
      expect(helfer.contains('reauth_required'), isTrue);
    });
  });

  group('F7/F8: keine toten Löschpfade', () {
    late String quelle;

    setUpAll(() {
      quelle = File('supabase/functions/delete-user-data/index.ts')
          .readAsStringSync();
    });

    test('fcm_tokens ist in der Kategorie Geräte', () {
      final geraete = quelle.indexOf('will("geraete")');
      expect(geraete, greaterThan(0));
      final block = quelle.substring(geraete, geraete + 1200);
      expect(block.contains('"fcm_tokens"'), isTrue);
      expect(block.contains('.eq("user_id", uid)'), isTrue);
    });

    test('public.messages wird nicht mehr gelöscht (Tabelle weg)', () {
      expect(
        quelle.contains('tabelle: "messages"'),
        isFalse,
        reason:
            'Die Tabelle ist seit Migration 108 gedroppt - der Pfad '
            'quittierte "Löschen fehlgeschlagen", ohne etwas zu tun.',
      );
    });

    test('match_bucket_list wird über die echten Spalten gelöscht', () {
      // Nur der Block dieser Tabelle zählt - beim Funke selbst sind
      // user_one_id/user_two_id die RICHTIGEN Spalten.
      final anfang = quelle.indexOf('tabelle: "match_bucket_list"');
      final ende = quelle.indexOf('tabelle: "match_question_response"');
      expect(anfang, greaterThan(0));
      expect(ende, greaterThan(anfang));
      final block = quelle.substring(anfang, ende);
      expect(block.contains('user_one_id.eq'), isFalse,
          reason: 'Die Spalten heissen match_id, created_by, done_by.');
      expect(block.contains(r'created_by.eq.${uid}'), isFalse);
      expect(block.contains('.eq("created_by", uid)'), isTrue);
      expect(block.contains('.eq("done_by", uid)'), isTrue);
    });

    test('die bestehenden Bezüge bleiben korrekt', () {
      expect(quelle.contains(r'sender.eq.${uid},recipient.eq.${uid}'), isTrue);
      expect(quelle.contains('from_user_id.eq'), isFalse);
    });
  });

  group('F14/F15: generische Fehler, Bremse', () {
    test('delete-account nennt keine Rohtexte in der Antwort', () {
      final quelle = File('supabase/functions/delete-account/index.ts')
          .readAsStringSync();
      expect(quelle.contains('listError.message'), isFalse,
          reason: 'Storage-Rohtexte gehören ins Log, nicht in die Antwort.');
      expect(quelle.contains('rlError.message'), isFalse);
      expect(quelle.contains('list_failed'), isTrue);
      expect(quelle.contains('delete_failed'), isTrue);
    });

    test('delete-account ist gebremst (5/h je Konto)', () {
      final quelle = File('supabase/functions/delete-account/index.ts')
          .readAsStringSync();
      expect(quelle.contains('consume_rate_limit'), isTrue);
      expect(
        quelle.contains(r'p_key: `delete-account:${user.id}`'),
        isTrue,
      );
      expect(quelle.contains('p_max_hits: 5'), isTrue);
    });

    test('delete-user-data ist gebremst (5/h je Konto)', () {
      final quelle = File('supabase/functions/delete-user-data/index.ts')
          .readAsStringSync();
      expect(quelle.contains('consume_rate_limit'), isTrue);
      expect(
        quelle.contains(r'p_key: `delete-user-data:${uid}`'),
        isTrue,
      );
      expect(quelle.contains('p_max_hits: 5'), isTrue);
    });
  });
}
