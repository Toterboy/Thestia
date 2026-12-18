// Das Security-Alerting (Nutzerwunsch 18.12.2026).
//
// WAS HIER FESTGEHALTEN WIRD:
//
//   * Die Edge Function `security-digest` fasst die security_events
//     (Migration 254) seit dem letzten Lauf zusammen und schickt sie
//     als Mail an den Betreiber - NUR wenn es Ereignisse gibt.
//   * Sie ist ausschließlich intern erreichbar (x-thestia-internal +
//     THESTIA_INTERNAL_SECRET), genau wie guardian-digest.
//   * Die Migration 258 hängt den täglichen Lauf an pg_cron und ruft
//     die Function per net.http_post mit dem Vault-Secret auf.
//   * Die Rate-Limit-Treffer in prekeys und notify-user tragen sich
//     seit demselben Durchgang selbst ein (log_security_event).
//
// Der Test ist statisch: er liest die betroffenen Dateien wie sie sind.
// Der Digest läuft auf dem Server gegen die Produktionsdatenbank -
// statisch bleibt das Beweisbar, was der Code zusagt.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('security-digest: das Alerting', () {
    late String quelle;

    setUpAll(() {
      quelle = File('supabase/functions/security-digest/index.ts')
          .readAsStringSync();
    });

    test('die Funktion ist nur intern erreichbar', () {
      expect(
        quelle.contains('x-thestia-internal'),
        isTrue,
        reason: 'Der interne Weg trägt das Secret im eigenen Header.',
      );
      expect(
        quelle.contains('THESTIA_INTERNAL_SECRET'),
        isTrue,
        reason: 'Geprüft wird gegen das interne Secret.',
      );
      expect(
        quelle.contains('timingSafeEqual'),
        isTrue,
        reason: 'Der Vergleich muss zeitkonstant sein.',
      );
    });

    test('die Mail geht an den Betreiber und nicht an Dritte', () {
      expect(quelle.contains('BETREIBER_EMAIL'), isTrue);
      expect(quelle.contains('api.brevo.com'), isTrue);
      expect(
        quelle.contains('https://esm.sh/@supabase/supabase-js@2.120.1'),
        isTrue,
        reason: 'Der feste supabase-js-Stand wie in allen Funktionen.',
      );
    });

    test('ohne Ereignisse wird geschwiegen', () {
      expect(
        quelle.contains('skipped: true'),
        isTrue,
        reason: 'Ohne Ereignisse geht keine Mail raus - nur Lärm.',
      );
      // Der Ausweg muss VOR dem Versand kommen: erst zählen, dann
      // entscheiden, dann senden.
      expect(
        quelle.indexOf('skipped: true') < quelle.indexOf('api.brevo.com'),
        isTrue,
        reason: 'Die Schweigeregel greift vor dem Mailversand.',
      );
    });

    test('der Betreff nennt die Anzahl', () {
      expect(quelle.contains('Thestia Security-Digest'), isTrue);
      expect(quelle.contains('Ereignisse'), isTrue);
    });

    test('PII bleibt draußen: IPs nur gekürzt, keine Nutzerdaten', () {
      expect(
        quelle.contains('ipGekuerzt('),
        isTrue,
        reason: 'Die IP geht nur gekürzt in die Mail.',
      );
      expect(
        quelle.contains('user_id'),
        isFalse,
        reason: 'Die Mail nennt keine Nutzer-IDs.',
      );
      expect(
        quelle.contains('.slice(0, 120)'),
        isTrue,
        reason: 'Auch der Ereignistext ist begrenzt.',
      );
    });

    test('die Fehlerantworten bleiben generisch', () {
      expect(quelle.contains('"Unauthorized"'), isTrue);
      expect(quelle.contains('"Method not allowed"'), isTrue);
      expect(quelle.contains('"Invalid JSON"'), isTrue);
    });
  });

  group('Migration 258: der tägliche Lauf', () {
    late String migration;

    setUpAll(() {
      migration = File('supabase/migrations/258_security_digest_cron.sql')
          .readAsStringSync();
    });

    test('der Cron-Job ist angelegt', () {
      expect(migration.contains('security-digest-daily'), isTrue);
      expect(migration.contains('cron.schedule'), isTrue);
      expect(
        migration.contains("'20 6 * * *'"),
        isTrue,
        reason: 'Ein täglicher Lauf zu einer ruhigen Uhrzeit (UTC).',
      );
    });

    test('der Aufruf geht wie bei 165 per net.http_post mit Vault-Secret', () {
      expect(migration.contains('net.http_post'), isTrue);
      expect(migration.contains('vault.decrypted_secrets'), isTrue);
      expect(migration.contains('thestia_internal_secret'), isTrue);
      expect(migration.contains('x-thestia-internal'), isTrue);
      expect(migration.contains('functions/v1/security-digest'), isTrue);
    });

    test('die Funktion ist für Clients gesperrt', () {
      expect(
        migration.contains(
          'REVOKE ALL ON FUNCTION public.run_security_digest()',
        ),
        isTrue,
        reason: 'Kein Aufruf für anon oder authenticated.',
      );
      expect(
        migration.contains(
          'GRANT EXECUTE ON FUNCTION public.run_security_digest() TO service_role',
        ),
        isTrue,
      );
    });

    test('die Gegenprobe steht im Selbsttest der Migration', () {
      expect(migration.contains(r'$check$'), isTrue);
      expect(migration.contains('has_function_privilege'), isTrue);
      expect(migration.contains('security-digest-daily fehlt'), isTrue);
    });
  });

  group('die neuen Schreibstellen', () {
    test('prekeys protokolliert seine Rate-Limit-Treffer', () {
      final quelle = File('supabase/functions/prekeys/index.ts')
          .readAsStringSync();
      expect(quelle.contains('log_security_event'), isTrue);
      expect(quelle.contains('rate_limit_prekeys'), isTrue);
      expect(
        quelle.contains('Promise.resolve'),
        isTrue,
        reason: 'Feuer-und-vergiss: der Protokolleintrag hält nichts auf.',
      );
    });

    test('notify-user protokolliert seine Rate-Limit-Treffer', () {
      final quelle = File('supabase/functions/notify-user/index.ts')
          .readAsStringSync();
      expect(quelle.contains('log_security_event'), isTrue);
      expect(quelle.contains('rate_limit_notify'), isTrue);
      expect(
        quelle.contains('Promise.resolve'),
        isTrue,
        reason: 'Feuer-und-vergiss: der Protokolleintrag hält nichts auf.',
      );
    });
  });

  group('config.toml: der interne Weg', () {
    test('security-digest ist ohne JWT aufrufbar', () {
      final config = File('supabase/config.toml')
          .readAsStringSync()
          .replaceAll('\r\n', '\n');
      expect(config.contains('[functions.security-digest]'), isTrue);
      expect(
        config.contains('[functions.security-digest]\nverify_jwt = false'),
        isTrue,
        reason:
            'Der Aufruf kommt per net.http_post mit dem internen Secret - '
            'ein JWT hat die Datenbank nicht.',
      );
    });
  });

  group('CI: die Selbsttests laufen mit', () {
    test('der Pin-Rotations-Lauf prüft sich in der CI selbst', () {
      final ci = File('.github/workflows/ci.yml')
          .readAsStringSync()
          .replaceAll('\r\n', '\n');
      expect(
        ci.contains('tool/release/pin_rotation_lauf.py --selbsttest'),
        isTrue,
        reason: 'Die Phasen-Logik ohne Test wäre eine stille Fehlerquelle.',
      );
      expect(
        ci.contains('tool/scripts/rotate_cert_pins.dart --selftest'),
        isTrue,
        reason: 'Das Rotations-Werkzeug prüft seinen Testvektor "abc".',
      );
    });

    test('der lokale Spiegel führt dieselben Selbsttests aus', () {
      final spiegel = File('tool/checks/check_local_ci.ps1')
          .readAsStringSync()
          .replaceAll('\r\n', '\n');
      expect(
        spiegel.contains('tool/release/pin_rotation_lauf.py'),
        isTrue,
        reason: 'Was die CI prüft, muss auch lokal prüfbar sein.',
      );
      expect(
        spiegel.contains('tool/scripts/rotate_cert_pins.dart'),
        isTrue,
        reason: 'Was die CI prüft, muss auch lokal prüfbar sein.',
      );
    });
  });
}
