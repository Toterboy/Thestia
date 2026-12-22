// Der Versand eines Bug-Reports (per E-Mail über Brevo).
//
// ANLASS (22.11.2026): Die Coverage-Messung zeigte für
// lib/services/profile/brevo_bug_report_service.dart offene Zeilen. Der
// Versand ist der einzige Weg, mit dem der Nutzer der App einen Fehler
// melden kann - und er schickt dabei Bildschirmshots mit.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Report geht an die Edge Function (mit der Beschreibung und den
//     Geräteinformationen),
//   * die Bilder kommen an - aber höchstens fünf,
//   * eine zu lange Beschreibung wird abgelehnt (der Server würde sie
//     ohnehin ablehnen - der Client soll es sofort sagen),
//   * ein Serverfehler wird als "nicht gesendet" gemeldet (nicht als
//     Erfolg),
//   * der Ausschnitt des internen Protokolls geht NUR mit bestätigtem
//     Einverständnis raus - ohne Einverständnis bleibt er draußen
//     (Sparsamkeits-Prüfung 22.12.2026, Punkt A4).
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:thestia/services/profile/brevo_bug_report_service.dart';
import 'package:thestia/utils/common/app_log.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

void main() {
  late FakeSupabaseServer server;
  late BrevoBugReportService dienst;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    // DIE VERSION: Ohne sie bleibt die Geräteinformation leer - der
    // Report wäre dann nicht zuzuordnen.
    mockPackageInfo();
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
    // DER DIENST: Die Klasse hat einen privaten Konstruktor - der Test
    // holt sie sich über den Provider (so wie die App).
    final container = ProviderContainer();
    addTearDown(container.dispose);
    dienst = container.read(brevoBugReportServiceProvider);
  });

  setUp(() {
    server.funktionsAufrufe.clear();
    server.funktionsAntworten.clear();
    // BEFUND (22.12.2026): Auch die Fehler-Antworten. Ein Test, der
    // eine 500er-Antwort für den Versand registriert, ließ sie sonst
    // stehen - der nächste Test bekam sie ab, und der Fake-Server
    // zeichnete den Aufruf gar nicht erst auf.
    server.fehlerAntworten.clear();
  });

  group('Der Bug-Report-Versand', () {
    test('der Report geht an die Edge Function', () async {
      final ok = await dienst.submitBugReport(
        summary: 'Zusammenfassung',
        description: 'Die App stuerzt beim Chat ab.',
      );

      expect(ok, isTrue);
      final aufruf = server.funktionsAufrufe.firstWhere(
        (c) => c['funktion'] == 'send-bug-report',
        orElse: () => <String, dynamic>{},
      );
      expect(aufruf, isNotEmpty, reason: 'Der Report muss raus.');
      expect(
        aufruf['description'],
        'Die App stuerzt beim Chat ab.',
        reason: 'Die Beschreibung ist das, was der Nutzer getippt hat.',
      );
      expect(
        aufruf['deviceInfo'],
        isNotNull,
        reason:
            'Ohne Geraeteinformation ist der Report nicht zuzuordnen - der '
            'Fehler kann an einer bestimmten App-Version haengen.',
      );
    });

    test('die Bilder kommen an - aber hoechstens fuenf', () async {
      await dienst.submitBugReport(
        summary: 'Zusammenfassung',
        description: 'Mit Bildern',
        base64Images: List<String>.filled(8, 'BASE64'),
      );

      final aufruf = server.funktionsAufrufe.firstWhere(
        (c) => c['funktion'] == 'send-bug-report',
      );
      final bilder = aufruf['images'] as List<dynamic>;
      expect(
        bilder.length,
        5,
        reason:
            'Mehr als fuenf Bilder nimmt der Server nicht an - der Client '
            'schickt auch nicht mehr.',
      );
    });

    test('eine zu lange Beschreibung wird abgelehnt', () async {
      final ok = await dienst.submitBugReport(
        summary: 'Zusammenfassung',
        description: 'x' * 5001,
      );

      expect(
        ok,
        isFalse,
        reason: 'Eine zu lange Beschreibung wird nicht verschickt.',
      );
      expect(
        server.funktionsAufrufe.any((c) => c['funktion'] == 'send-bug-report'),
        isFalse,
        reason:
            'Der Client muss gar nicht erst fragen - die Funktion wuerde die '
            'Beschreibung ohnehin ablehnen.',
      );
    });

    test('eine leere Beschreibung nutzt die Zusammenfassung', () async {
      await dienst.submitBugReport(
        summary: 'Nur die Zusammenfassung',
        description: '   ',
      );

      final aufruf = server.funktionsAufrufe.firstWhere(
        (c) => c['funktion'] == 'send-bug-report',
      );
      expect(
        aufruf['description'],
        'Nur die Zusammenfassung',
        reason:
            'Ohne Beschreibung soll die Zusammenfassung den Report tragen - '
            'sonst geht er leer raus.',
      );
    });

    test('ein Serverfehler wird als "nicht gesendet" gemeldet', () async {
      // DER SERVER LEHNT AB: Die Funktion antwortet mit einem Fehler.
      server.fehlerAntworten['/functions/v1/send-bug-report'] = (
        status: 500,
        body: '{"error":"kaputt"}',
      );

      final ok = await dienst.submitBugReport(
        summary: 'Zusammenfassung',
        description: 'Irgendetwas',
      );

      expect(
        ok,
        isFalse,
        reason:
            'Ein Fehler darf NICHT als Erfolg gemeldet werden - sonst '
            'glaubt der Nutzer, sein Report sei unterwegs.',
      );
    });

    test('der Protokoll-Auszchnitt geht NUR mit Einverständnis raus', () async {
      // DER PUFFER: Eine interne Diagnose-Meldung, wie sie im Release
      // über appLog anfällt (Sparsamkeits-Prüfung Punkt A4).
      await DiagnosePuffer.setzeZurueck();
      appLog('[TEST] interne Diagnose-Meldung');

      await dienst.submitBugReport(
        summary: 'Zusammenfassung',
        description: 'Etwas ist kaputt.',
      );
      final ohne = server.funktionsAufrufe.firstWhere(
        (c) => c['funktion'] == 'send-bug-report',
      );
      expect(
        ohne['description'],
        isNot(contains('Internes Protokoll')),
        reason:
            'Ohne bestätigtes Einverständnis verlässt kein Ausschnitt des '
            'internen Protokolls das Gerät.',
      );
      expect(ohne['description'], isNot(contains('interne Diagnose-Meldung')));

      server.funktionsAufrufe.clear();
      await dienst.submitBugReport(
        summary: 'Zusammenfassung',
        description: 'Etwas ist kaputt.',
        mitDiagnose: true,
      );
      final mit = server.funktionsAufrufe.firstWhere(
        (c) => c['funktion'] == 'send-bug-report',
      );
      expect(
        mit['description'],
        contains('Internes Protokoll'),
        reason:
            'Mit bestätigtem Einverständnis geht der Ausschnitt als '
            'abgesetzter Block mit.',
      );
      expect(mit['description'], contains('interne Diagnose-Meldung'));
      await DiagnosePuffer.setzeZurueck();
    });

    test('der Ausschnitt kürzt die ältesten Zeilen, nie den Nutzertext', () {
      final ausschnitt = [
        for (var i = 0; i < 10; i++) '2026-12-22 10:0$i:00  Zeile $i',
      ].join('\n');

      final text = BrevoBugReportService.haengeDiagnoseAn(
        'Der Nutzertext bleibt unangetastet.',
        ausschnitt,
        maxLaenge: 150,
      );

      expect(text, startsWith('Der Nutzertext bleibt unangetastet.'));
      expect(
        text,
        isNot(contains('Zeile 0')),
        reason:
            'Die Ältesten fallen raus - die jüngsten Meldungen erklären '
            'den Fehler. Die Grenze von 5000 Zeichen gilt für den '
            'gesamten Text.',
      );
      expect(text, contains('Zeile 9'));
    });
  });
}
