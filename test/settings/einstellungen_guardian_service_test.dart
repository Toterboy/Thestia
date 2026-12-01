// Die Aufrufe rund um die elterliche Freigabe (GuardianService).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/verification/guardian_service.dart 27 offene Zeilen - die
// Fehlerpfade und die Übersetzung der Server-Fehlermeldungen in Codes.
//
// DER WEG: Der Dienst wird direkt gegen den Fake-Server gestellt. Die
// Fehlermeldungen der Datenbank-Ausnahmen (Migration 165) kommen als
// Text zurück - der Dienst übersetzt sie in Codes, und genau das wird
// hier geprüft.
//
// WAS HIER GEPRÜFT WIRD:
//   * Anfrage, Widerruf, Zugriffsentscheidung und Einstellungen gehen
//     mit den richtigen Angaben an den Server,
//   * jeder Fehlercode der Datenbank wird als Code zurückgegeben,
//   * eine gescheiterte PIN-Prüfung und ein gescheiterter Übergang
//     brechen nicht ab, sondern liefern ihren Wert.
//
// WARUM DIE CODES WICHTIG SIND: Der Bildschirm übersetzt sie in
// verständliche Meldungen ("falsche PIN", "zu oft versucht") - ohne
// Code bliebe nur eine technische Zeichenkette übrig.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/verification/guardian_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

void main() {
  late FakeSupabaseServer server;
  late GuardianService dienst;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Der Ersatz muss schon vor Supabase bereitstehen - der Client
    // legt seine Sitzung dort ab.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();

    server = FakeSupabaseServer(userId: 'ich');
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
    dienst = GuardianService(supabase.Supabase.instance.client);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    server.rpcAntworten.clear();
    server.rpcFehler.clear();
    server.fehlerAntworten.clear();
    server.rpcAufrufe.clear();
  });

  /// Stellt einen Serverfehler mit einer Ausnahmemeldung der Datenbank.
  void serverMeldet(String funktion, String code) {
    server.fehlerAntworten[funktion] = (
      status: 400,
      body: jsonEncode(<String, dynamic>{'message': code}),
    );
  }

  group('Die Anfrage', () {
    test('die Adresse des Elternteils geht an den Server', () async {
      final result = await dienst.requestConsent('  Eltern@Example.DE ');

      expect(result.isOk, isTrue, reason: 'Der Versuch muss ankommen.');
      expect(
        server.rpcAufrufe.any(
          (a) =>
              a['funktion'] == 'request_guardian_consent' &&
              a['p_guardian_email'] == 'eltern@example.de',
        ),
        isTrue,
        reason:
            'Die Adresse wird bereinigt geschickt - der Server prüft '
            'sie gegen die eigene Kontoadresse.',
      );
    });

    test('jeder Fehlercode der Datenbank wird übersetzt', () async {
      // DIE CODES kommen aus den Ausnahmetexten der Migration 165. Für
      // jeden Code wird einmal ein Fehler gestellt - wer durch die
      // Kette fällt, bekommt null zurück.
      const codes = <String>[
        'not_authenticated',
        'not_eligible',
        'same_email',
        'invalid_email',
        'rate_limited',
        'invalid_policy',
        'invalid_grace',
        'no_consent',
        'wrong_pin',
        'no_pin',
        'invalid_pin',
      ];
      for (final code in codes) {
        serverMeldet('request_guardian_consent', code);
        final result = await dienst.requestConsent('eltern@example.de');
        expect(
          result.code,
          code,
          reason: 'Die Meldung "$code" muss als Code $code ankommen.',
        );
      }
    });
  });

  group('Der Widerruf', () {
    test('der Jugendliche widerruft selbst', () async {
      final result = await dienst.revoke();

      expect(result.isOk, isTrue);
      expect(
        server.rpcAufrufe.any(
          (a) =>
              a['funktion'] == 'revoke_guardian_consent' &&
              a['p_actor'] == 'youth',
        ),
        isTrue,
        reason: 'Der Server muss wissen, wer widerruft.',
      );
    });

    test('ein Fehler wird als Code gemeldet', () async {
      serverMeldet('revoke_guardian_consent', 'no_consent');

      final result = await dienst.revoke();

      expect(result.isOk, isFalse);
      expect(result.code, 'no_consent');
    });
  });

  group('Die Zugriffsentscheidung', () {
    test('die Entscheidung mit Nachfrist geht an den Server', () async {
      final result = await dienst.setAccessPolicy('grace', graceMonths: 6);

      expect(result.isOk, isTrue);
      expect(
        server.rpcAufrufe.any(
          (a) =>
              a['funktion'] == 'set_guardian_access_policy' &&
              a['p_policy'] == 'grace' &&
              a['p_grace_months'] == 6,
        ),
        isTrue,
        reason: 'Die Nachfrist braucht die Monatszahl - sonst gilt nichts.',
      );
    });

    test('eine ungültige Entscheidung wird gemeldet', () async {
      serverMeldet('set_guardian_access_policy', 'invalid_policy');

      final result = await dienst.setAccessPolicy('was_auch_immer');

      expect(result.isOk, isFalse);
      expect(result.code, 'invalid_policy');
    });
  });

  group('Die PIN', () {
    test('die Prüfung läuft auf dem Server', () async {
      server.rpcAntworten['verify_guardian_pin'] = true;
      expect(await dienst.verifyPin('1234'), isTrue);

      server.rpcAntworten['verify_guardian_pin'] = false;
      expect(await dienst.verifyPin('1234'), isFalse);
    });

    test(
      'eine gescheiterte Prüfung liefert false statt eines Absturzes',
      () async {
        server.rpcFehler.add('verify_guardian_pin');

        expect(
          await dienst.verifyPin('1234'),
          isFalse,
          reason:
              'Der Vergleich läuft auf dem Server - fällt er aus, darf '
              'die PIN nicht als richtig gelten.',
        );
      },
    );
  });

  group('Der Übergang', () {
    test('der Screen zum 18. Geburtstag wird als gesehen markiert', () async {
      await dienst.markTransitionDone();

      expect(
        server.rpcAufrufe.any(
          (a) => a['funktion'] == 'mark_guardian_transition_done',
        ),
        isTrue,
      );
    });

    test('ein Fehler beim Markieren wird verschluckt', () async {
      server.rpcFehler.add('mark_guardian_transition_done');

      await dienst.markTransitionDone();

      expect(
        server.rpcAufrufe.any(
          (a) => a['funktion'] == 'mark_guardian_transition_done',
        ),
        isTrue,
        reason: 'Der Versuch muss trotzdem stattgefunden haben.',
      );
    });
  });

  group('Die Einstellungen der Aufsicht', () {
    test('die Werte gehen mit der PIN an den Server', () async {
      final result = await dienst.updateSettingsWithPin(
        pin: '1234',
        notifyFrequency: 'weekly',
        usageLimitEnabled: true,
        usageStartMin: 480,
        usageEndMin: 1320,
      );

      expect(result.isOk, isTrue);
      expect(
        server.rpcAufrufe.any(
          (a) =>
              a['funktion'] == 'set_guardian_settings_with_pin' &&
              a['p_pin'] == '1234' &&
              a['p_notify_frequency'] == 'weekly' &&
              a['p_usage_start_min'] == 480 &&
              a['p_usage_end_min'] == 1320,
        ),
        isTrue,
        reason: 'Ohne PIN und ohne Werte würde die Änderung ins Leere gehen.',
      );
    });

    test('ein Fehlercode des Servers wird durchgereicht', () async {
      server.rpcAntworten['set_guardian_settings_with_pin'] = <String, dynamic>{
        'error': 'wrong_pin',
      };

      final result = await dienst.updateSettingsWithPin(pin: '0000');

      expect(result.isOk, isFalse);
      expect(result.code, 'wrong_pin');
    });

    test('ein Serverfehler wird als Code gemeldet', () async {
      serverMeldet('set_guardian_settings_with_pin', 'rate_limited');

      final result = await dienst.updateSettingsWithPin(pin: '1234');

      expect(result.isOk, isFalse);
      expect(result.code, 'rate_limited');
    });
  });
}
