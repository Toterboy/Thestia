// Admin-Funktionen, Mail-Wege und Konfiguration (Sicherheits-Review
// 20.12.2026).
//
// WAS HIER FESTGEHALTEN WIRD:
//
//   * F11: die admin-nahen Funktionen (admin-ban, verify-account im
//     Review-Pfad, admin-reported-image, verification-media) verlangen
//     denselben Schritt-Nachweis wie die Kontolöschung: AAL2 bei
//     MFA-Konten ODER eine frische Sitzung. Ein gestohlener
//     Admin-Token genügt nicht mehr.
//   * F17: send-confirmation-email gibt keine Anbieter-Rohtexte mehr
//     heraus, und ein Absturz antwortet nicht mehr mit 200.
//   * F18: mail-ingest wertet DKIM/SPF/DMARC aus und verwirft
//     Fehlschläge, bevor sie im Admin-Postfach landen.
//   * F21: CAPTCHA-Fehlschläge bei cancel-registration werden als
//     Sicherheits-Ereignis protokolliert.
//   * F16/F22: die Kommentare in config.toml beschreiben den Code
//     (notify-new-login läuft intern, ice-config kann TURN ausgeben).
//   * F23: die Befund-Kommentare in der .htaccess und im Mail-Worker
//     sind kurz gefasst.
//
// Der Test ist statisch: er liest die Dateien wie sie sind.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('F11: Schritt-Nachweis in den Admin-Funktionen', () {
    for (final pfad in [
      'supabase/functions/admin-ban/index.ts',
      'supabase/functions/admin-reported-image/index.ts',
      'supabase/functions/verification-media/index.ts',
      'supabase/functions/verify-account/index.ts',
    ]) {
      test('$pfad verlangt AAL2 oder eine frische Sitzung', () {
        final quelle = File(pfad).readAsStringSync();
        expect(
          quelle.contains('from "../_shared/auth_step_up.ts"'),
          isTrue,
          reason: 'Der gemeinsame Helfer wird genutzt.',
        );
        expect(
          quelle.contains('schrittNachweis('),
          isTrue,
          reason:
              'Ohne den Nachweis genügt ein gestohlener Token für '
              'Admin-Handlungen.',
        );
      });
    }

    test(
      'verify-account verlangt ihn im Review-Pfad, nicht beim Einreichen',
      () {
        final quelle = File('supabase/functions/verify-account/index.ts')
            .readAsStringSync();
        final review = quelle.indexOf('Aktion: Review');
        final nachweis = quelle.indexOf('schrittNachweis(');
        final einreichen = quelle.indexOf('action === "submit"');
        expect(review, greaterThan(0));
        expect(nachweis, greaterThan(review));
        expect(einreichen, greaterThan(0));
        expect(
          nachweis,
          greaterThan(einreichen),
          reason:
              'Die Prüfung gehört an die Admin-Handlung, nicht an den '
              'Weg des Nutzers.',
        );
      },
    );
  });

  group('F17: send-confirmation-email', () {
    late String quelle;

    setUpAll(() {
      quelle = File('supabase/functions/send-confirmation-email/index.ts')
          .readAsStringSync();
    });

    test('keine Anbieter-Rohtexte in der Antwort', () {
      expect(
        quelle.contains('mailjet: mailjetError'),
        isFalse,
        reason: 'Die Fehlerobjekte der Anbieter gehen niemanden an.',
      );
      expect(quelle.contains('brevo: brevoError'), isFalse);
      expect(quelle.contains('"mail_failed"'), isTrue);
      expect(quelle.contains('"internal"'), isTrue);
    });

    test('der Absturz antwortet nicht mit 200', () {
      final stelle = quelle.indexOf('Hook crash');
      expect(stelle, greaterThan(0));
      final block = quelle.substring(stelle, stelle + 400);
      expect(
        block.contains('status: 500'),
        isTrue,
        reason: 'Ein Absturz darf die Mail nicht als versendet quittieren.',
      );
      expect(block.contains('status: 200'), isFalse);
    });

    test('auch ohne Versand kein 200', () {
      final stelle = quelle.indexOf('"mail_failed"');
      expect(stelle, greaterThan(0));
      final block = quelle.substring(stelle, stelle + 200);
      expect(block.contains('status: 502'), isTrue);
    });
  });

  group('F18: mail-ingest wertet die Auth-Ergebnisse aus', () {
    late String quelle;

    setUpAll(() {
      quelle = File('supabase/functions/mail-ingest/index.ts')
          .readAsStringSync();
    });

    test('DKIM, SPF und DMARC werden gelesen', () {
      expect(quelle.contains('leseAuthErgebnis'), isTrue);
      expect(quelle.contains('"dkim"'), isTrue);
      expect(quelle.contains('"spf"'), isTrue);
      expect(quelle.contains('"dmarc"'), isTrue);
    });

    test('Fehlschläge werden verworfen, nicht gespeichert', () {
      expect(quelle.contains('istFehlschlag'), isTrue);
      expect(quelle.contains('verworfen: "auth_fehlgeschlagen"'), isTrue);
      final stelle = quelle.indexOf('istFehlschlag(befund)');
      expect(stelle, greaterThan(0));
      final block = quelle.substring(stelle, stelle + 700);
      expect(block.contains('return json({ ok: true, verworfen'), isTrue);
    });

    test('ohne jeden Nachweis faellt es auf', () {
      expect(quelle.contains('mail_ohne_auth_nachweis'), isTrue);
    });

    test('der alte "offen"-Kommentar ist weg', () {
      expect(quelle.contains('Offen bleibt der Auth-Results-Check'), isFalse);
    });
  });

  group('F21: CAPTCHA-Fehlschläge als Sicherheits-Ereignis', () {
    test('cancel-registration protokolliert den Fall', () {
      final quelle = File('supabase/functions/cancel-registration/index.ts')
          .readAsStringSync();
      expect(quelle.contains('merkeSecurityEvent'), isTrue);
      expect(quelle.contains('captcha_fehlgeschlagen'), isTrue);
      expect(quelle.contains('log_security_event'), isTrue);
    });

    test('die Rate-Limit-Bremse bleibt fail-closed', () {
      final quelle = File('supabase/functions/cancel-registration/index.ts')
          .readAsStringSync();
      final muster = RegExp(
        r'consume_rate_limit (?:error|exception)[^;]*;?\s*return true;',
        dotAll: true,
      );
      expect(
        muster.hasMatch(quelle),
        isTrue,
        reason: 'Ein gestörtes Limit darf nicht ins Offene drehen.',
      );
    });
  });

  group('F16/F22: die Kommentare beschreiben den Code', () {
    late String config;

    setUpAll(() {
      config = File('supabase/config.toml').readAsStringSync();
    });

    test('notify-new-login wird intern mit dem Secret aufgerufen', () {
      final block = config.substring(
        config.indexOf('# notify-new-login'),
        config.indexOf('[functions.mail-ingest]'),
      );
      expect(block.contains('x-thestia-internal'), isTrue);
      expect(block.contains('verify_jwt = false'), isTrue);
      expect(
        block.contains('Die App ruft die Funktion nach jedem Login'),
        isFalse,
        reason: 'Diese Schilderung stimmte nicht - die App ruft nichts auf.',
      );
    });

    test('ice-config kann TURN-Credentials ausgeben', () {
      final block = config.substring(0, config.indexOf('project_id'));
      expect(block.contains('TURN_SHARED_SECRET'), isTrue);
      expect(block.contains('STUN'), isTrue);
    });

    test('storage-cleanup ist eingetragen', () {
      expect(config.contains('[functions.storage-cleanup]'), isTrue);
    });
  });

  group('F23: die Befund-Kommentare sind kurz', () {
    test('die .htaccess (und ihr Erzeuger) reden knapp', () {
      final erzeuger = File('tool/web/make_htaccess.py').readAsStringSync();
      final htaccess = File('webhosting/.htaccess').readAsStringSync();
      for (final text in [erzeuger, htaccess]) {
        expect(text.contains('DirectorySlash Off'), isTrue);
        expect(
          text.contains('leitet Apache eine Adresse wie /en/eltern auf'),
          isTrue,
          reason: 'Der kurze Hinweis bleibt.',
        );
        expect(
          text.contains('Sitemap'),
          isFalse,
          reason:
              'Die lange Fallgeschichte gehört nicht in die Datei - '
              'sie ist öffentlich einsehbar.',
        );
      }
    });

    test('der Mail-Worker redet knapp', () {
      final worker = File('deploy/cloudflare/email-worker.js')
          .readAsStringSync();
      expect(
        worker.contains('URIError'),
        isFalse,
        reason: 'Der Befund-Kommentar ist gekürzt.',
      );
      expect(
        worker.contains('decodeURIComponent wirft bei kaputtem'),
        isTrue,
        reason: 'Der Hinweis bleibt - nur kürzer.',
      );
    });
  });
}
