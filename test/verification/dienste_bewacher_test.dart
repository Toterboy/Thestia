// Die elterliche Freigabe - Transport zum Server und Fehlerwege.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/verification/guardian_service.dart 58 offene Zeilen.
// Getestet war nichts: nicht der Statusabruf, nicht die Freigabe-
// Anfrage, nicht die PIN-Prüfung.
//
// DER GRUND: Die Regeln sitzen in der Datenbank, diese Klasse ist der
// Transport - aber genau DER muss sauber sein: Fehler dürfen nicht in
// "unbekannt" verwandelt werden (sonst hängt der Elternbereich am
// Ladekreis), die Zeitzone muss VOR dem Status gemeldet werden (sonst
// blockiert der Server fail-closed), und die Fehlermeldungen des
// Servers müssen als lesbare Codes ankommen (gleiche Adresse, falsche
// PIN, Rate-Limit).
//
// DER WEG: Der Server ist der [FakeSupabaseServer] (test/support/
// fake_supabase_server.dart); die Zeitzone kommt aus dem
// Zeitzone-Ersatz der Plugin-Attrappen (test/support/plugin_mocks.dart).
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne laufenden Client meldet der Dienst "not_ready" (das ist eine
//     Lage, KEIN Fehler),
//   * der Status kommt vom Server, die Zeitzone geht VORHER raus,
//   * eine leere Antwort wird als "empty_response" gemeldet,
//   * die Aktionen melden Erfolg oder einen maschinelbaren Code,
//   * die PIN-Prüfung unterscheidet wahr/falsch/fehlgeschlagen,
//   * alle Fehlercodes der Migration 165 werden übersetzt.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Präfix, weil supabase_flutter ein eigenes LocalStorage mitbringt.
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/verification/guardian_status.dart';
import 'package:thestia/services/verification/guardian_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSupabaseServer server;
  late GuardianService dienst;

  /// Der Server wurde in diesem Prozess noch nicht gestartet.
  var serverGestartet = false;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
  });

  /// Startet den Fake-Server (einmal pro Prozess).
  Future<void> serverStarten() async {
    if (serverGestartet) return;
    serverGestartet = true;
    server = FakeSupabaseServer(userId: 'jugendlich');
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
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'jugendlich');
  }

  /// Passt der Fehler zum Code?
  Matcher hatCode(String code) => predicate<GuardianServiceException>(
    (e) => e.code == code,
    'eine GuardianServiceException mit dem Code "$code"',
  );

  group('Ohne laufenden Client', () {
    test('der Status meldet "not_ready" statt eines Fehlers', () async {
      // Der Client ist hier ein leerer Eigener - der Dienst wirft, BEVOR
      // er ihn benutzt. Genau so unterscheidet der Bildschirm "läuft
      // noch" von "gescheitert".
      final leererDienst = GuardianService(
        supabase.SupabaseClient('https://example.supabase.co', 'test-key'),
      );

      await expectLater(
        leererDienst.fetchStatus(),
        throwsA(hatCode('not_ready')),
      );
    });
  });

  group('Der Status mit Server', () {
    setUp(() async {
      await serverStarten();
      dienst = GuardianService(supabase.Supabase.instance.client);
      server.rpcAufrufe.clear();
      server.rpcAntworten.clear();
      server.rpcFehler.clear();
      server.fehlerAntworten.clear();
    });

    test('kommt vom Server - die Zeitzone geht vorher raus', () async {
      mockZeitzone('Europe/Berlin');
      server.rpcAntworten['get_my_guardian_status'] = <String, dynamic>{
        'consentState': 'active',
        'status': 'active',
        'supervised': true,
        'hasPin': true,
        'age': 17,
        'guardianEmailMasked': 'm***@example.com',
        'notifyFrequency': 'weekly',
        'accessPolicy': 'grace',
        'graceMonths': 3,
        'usageLimitEnabled': true,
        'usageStartMin': 480,
        'usageEndMin': 1320,
        'notifyEnabled': true,
      };

      final GuardianStatus status = await dienst.fetchStatus();

      expect(status.loaded, isTrue);
      expect(status.consentState, 'active');
      expect(status.supervised, isTrue);
      expect(status.hasPin, isTrue);
      expect(status.age, 17);
      expect(status.graceMonths, 3);

      final reihenfolge = server.rpcAufrufe
          .map((a) => a['funktion'] as String)
          .toList();
      expect(
        reihenfolge.first,
        'report_my_timezone',
        reason:
            'Die Zeitzone muss VOR dem Status gemeldet werden - sonst '
            'bewertet der Server die Nutzungszeit falsch (fail-closed).',
      );
      expect(reihenfolge.last, 'get_my_guardian_status');
      expect(
        server.rpcAufrufe.first['p_timezone'],
        'Europe/Berlin',
        reason: 'Der Server braucht den IANA-Namen, nicht eine Offset-Zahl.',
      );
    });

    test('eine leere Antwort wird als Fehler gemeldet', () async {
      mockZeitzone('Europe/Berlin');
      server.rpcAntworten['get_my_guardian_status'] = <dynamic>[];

      await expectLater(
        dienst.fetchStatus(),
        throwsA(hatCode('empty_response')),
      );
    });

    test('eine kaputte Zeitzone hält den Status nicht auf', () async {
      // Die Zeitzone ist eine Verbesserung - schlägt ihr Meldeweg fehl,
      // wird trotzdem gelesen.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(zeitzoneKanal, (anfrage) async {
            throw Exception('Zeitzone weg');
          });
      server.rpcAntworten['get_my_guardian_status'] = <String, dynamic>{
        'consentState': 'none',
        'status': 'none',
      };

      final status = await dienst.fetchStatus();

      expect(status.loaded, isTrue);
    });

    test('eine leere Zeitzone wird nicht gemeldet', () async {
      mockZeitzone('');
      server.rpcAntworten['get_my_guardian_status'] = <String, dynamic>{
        'consentState': 'none',
      };

      await dienst.fetchStatus();

      expect(
        server.rpcAufrufe.map((a) => a['funktion']),
        isNot(contains('report_my_timezone')),
        reason: 'Ohne Namen darf nichts gemeldet werden.',
      );
    });
  });

  group('Die Aktionen', () {
    setUp(() async {
      await serverStarten();
      dienst = GuardianService(supabase.Supabase.instance.client);
      server.rpcAufrufe.clear();
      server.rpcAntworten.clear();
      server.rpcFehler.clear();
      server.fehlerAntworten.clear();
    });

    test('die Freigabe-Anfrage geht normalisiert raus', () async {
      final ergebnis = await dienst.requestConsent('  Mutter@Example.COM ');

      expect(ergebnis.code, isNull, reason: 'Ohne Fehlercode ist alles gut.');
      final aufruf = server.rpcAufrufe.single;
      expect(aufruf['funktion'], 'request_guardian_consent');
      expect(
        aufruf['p_guardian_email'],
        'mutter@example.com',
        reason: 'Adresse klein und ohne Leerzeichen - so prüft der Server.',
      );
    });

    test('ein Serverfehler wird zum lesbaren Code', () async {
      server.fehlerAntworten['request_guardian_consent'] = (
        status: 400,
        body: '{"message": "same_email"}',
      );

      final ergebnis = await dienst.requestConsent('mutter@example.com');

      expect(
        ergebnis.code,
        'same_email',
        reason:
            'Der Bildschirm zeigt "das darf nicht die eigene Adresse sein".',
      );
    });

    test('die Aufsicht enden lassen meldet den Akteur', () async {
      final ergebnis = await dienst.revoke();

      expect(ergebnis.code, isNull);
      expect(server.rpcAufrufe.single['p_actor'], 'youth');
    });

    test('die Entscheidung mit 18 trägt die Karenzmonate', () async {
      final ergebnis = await dienst.setAccessPolicy('grace', graceMonths: 6);

      expect(ergebnis.code, isNull);
      expect(server.rpcAufrufe.single['p_policy'], 'grace');
      expect(server.rpcAufrufe.single['p_grace_months'], 6);
    });

    test('ein ungültiger Wert wird als Code gemeldet', () async {
      server.fehlerAntworten['set_guardian_access_policy'] = (
        status: 400,
        body: '{"message": "invalid_grace"}',
      );

      final ergebnis = await dienst.setAccessPolicy('grace', graceMonths: -1);

      expect(ergebnis.code, 'invalid_grace');
    });

    test('die PIN-Prüfung unterscheidet wahr und falsch', () async {
      server.rpcAntworten['verify_guardian_pin'] = true;
      expect(await dienst.verifyPin('1234'), isTrue);

      server.rpcAntworten['verify_guardian_pin'] = false;
      expect(await dienst.verifyPin('0000'), isFalse);

      expect(server.rpcAufrufe.first['p_pin'], '1234');
    });

    test('ein Fehler bei der PIN-Prüfung liefert kein Ja', () async {
      server.rpcFehler.add('verify_guardian_pin');

      expect(
        await dienst.verifyPin('1234'),
        isFalse,
        reason: 'Bei einem Fehler darf die PIN niemals bestätigt werden.',
      );
    });

    test(
      'der gesehene Übergang wird gemeldet - auch bei einem Fehler',
      () async {
        await dienst.markTransitionDone();
        expect(
          server.rpcAufrufe.map((a) => a['funktion']),
          contains('mark_guardian_transition_done'),
        );

        server.rpcAufrufe.clear();
        server.rpcFehler.add('mark_guardian_transition_done');
        await dienst.markTransitionDone();
        expect(
          server.rpcAufrufe.map((a) => a['funktion']),
          contains('mark_guardian_transition_done'),
          reason: 'Der Versuch geht auch im Fehlerfall raus - und wirft nicht.',
        );
      },
    );

    test('die Einstellungen gehen mit der PIN raus', () async {
      final ergebnis = await dienst.updateSettingsWithPin(
        pin: '1234',
        notifyFrequency: 'daily',
        usageLimitEnabled: true,
        usageStartMin: 480,
        usageEndMin: 1320,
      );

      expect(ergebnis.code, isNull);
      final aufruf = server.rpcAufrufe.single;
      expect(aufruf['funktion'], 'set_guardian_settings_with_pin');
      expect(aufruf['p_pin'], '1234');
      expect(aufruf['p_notify_frequency'], 'daily');
      expect(aufruf['p_usage_limit_enabled'], isTrue);
    });

    test('eine falsche PIN kommt als Code zurück', () async {
      server.rpcAntworten['set_guardian_settings_with_pin'] = <String, dynamic>{
        'error': 'wrong_pin',
      };

      final ergebnis = await dienst.updateSettingsWithPin(pin: '0000');

      expect(ergebnis.code, 'wrong_pin');
    });

    test('ein Serverfehler wird zur Meldung', () async {
      server.rpcFehler.add('set_guardian_settings_with_pin');

      final ergebnis = await dienst.updateSettingsWithPin(pin: '1234');

      expect(ergebnis.code, isNull, reason: 'Kein bekannter Code.');
      expect(
        ergebnis.message,
        isNotNull,
        reason: 'Die Ursache bleibt für das Log erhalten.',
      );
    });
  });

  group('Die Fehlercodes', () {
    setUp(() async {
      await serverStarten();
      dienst = GuardianService(supabase.Supabase.instance.client);
      server.fehlerAntworten.clear();
    });

    test('alle Codes der Migration 165 werden übersetzt', () async {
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
        server.fehlerAntworten['request_guardian_consent'] = (
          status: 400,
          body: '{"message": "$code"}',
        );
        final ergebnis = await dienst.requestConsent('x@example.com');
        expect(
          ergebnis.code,
          code,
          reason: 'Der Code "$code" muss unübersetzt durchkommen.',
        );
      }

      server.fehlerAntworten['request_guardian_consent'] = (
        status: 500,
        body: '{"message": "etwas völlig anderes"}',
      );
      final unbekannt = await dienst.requestConsent('x@example.com');
      expect(
        unbekannt.code,
        isNull,
        reason: 'Unbekannte Meldungen dürfen keinen Code vortäuschen.',
      );
    });

    test('die Ausnahme ist lesbar', () {
      expect(
        const GuardianServiceException('netz').toString(),
        'GuardianServiceException(netz)',
      );
      expect(
        const GuardianServiceException('netz', 'Ursache').toString(),
        contains('Ursache'),
        reason: 'Die Ursache bleibt für das Log sichtbar.',
      );
    });
  });
}
