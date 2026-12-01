// Die Absage der Report-Funktion (Brevo-E-Mail).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/profile/brevo_bug_report_service.dart die Zeilen der
// Ablehnung offen: der Zweig, in dem die Edge Function antwortet, aber
// NICHT mit 200 (Zeilen 70-73).
//
// DER GRUND: Bisher endete jeder Fehlschlag in der Ausnahme-Behandlung -
// der Dienst hielt jede 2xx-Antwort für einen Erfolg. Genau das ist der
// Unterschied zwischen "der Melder meldet, dass nichts ankam" und einem
// Nutzer, der auf eine Bestätigung wartet, die nie kommt.
//
// DER WEG: Der Server ist der [FakeSupabaseServer] (test/support/
// fake_supabase_server.dart); über `fehlerAntworten` liefert er genau
// diesen Status - 201 und 204 sind ERFOLGE (2xx) und werden vom
// Function-Client NICHT als Ausnahme geworfen, der Dienst muss sie
// selbst bewerten. Das Protokoll wird über einen gefangenen
// [debugPrint] geprüft (die Meldung ist die einzige Ausgabe des
// Ablehnungs-Zweigs).
//
// WAS HIER GEPRÜFT WIRD:
//   * eine 201-Antwort mit Fehlerfeld wird als Ablehnung gemeldet und
//     der Servergrund landet in der Ausgabe,
//   * eine 204-Antwort ohne Fehlerobjekt nennt den Status statt "unbekannt",
//   * keiner der beiden Fälle wird als Erfolg weitergegeben,
//   * der Report geht trotzdem raus (die Absage ändert nur die Bewertung).
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/profile/brevo_bug_report_service.dart';

import 'support/fake_supabase_server.dart';
import 'support/plugin_mocks.dart';

/// Führt [aufgabe] aus und zeichnet dabei die [debugPrint]-Ausgabe auf.
///
/// DER GRUND: Der Ablehnungs-Zweig verrät seinen Grund nur über
/// [debugPrint] - ohne Aufzeichnung ließe sich nicht unterscheiden, ob
/// der Dienst das Fehlerfeld oder den Status weitergegeben hat.
Future<T> mitAusgabe<T>(
  List<String> zeilen,
  Future<T> Function() aufgabe,
) async {
  final vorher = debugPrint;
  debugPrint = (nachricht, {wrapWidth}) {
    if (nachricht != null) zeilen.add(nachricht);
  };
  try {
    return await aufgabe();
  } finally {
    debugPrint = vorher;
  }
}

void main() {
  late FakeSupabaseServer server;
  late BrevoBugReportService dienst;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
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
    final container = ProviderContainer();
    addTearDown(container.dispose);
    dienst = container.read(brevoBugReportServiceProvider);
  });

  setUp(() {
    server.pfade.clear();
    server.funktionsAufrufe.clear();
    server.funktionsAntworten.clear();
    server.fehlerAntworten.clear();
  });

  /// Nur die Zeilen des Dienstes (sonst stünde auch das Protokoll der
  /// Nachbarschaft in der Auswertung).
  List<String> brevoZeilen(List<String> zeilen) =>
      zeilen.where((z) => z.startsWith('[BREVO]')).toList();

  group('Die Absage der Report-Funktion', () {
    test(
      'eine 201-Antwort mit Fehlerfeld wird als Ablehnung gemeldet',
      () async {
        // DER SONDERFALL: 201 ist ein ERFOLGS-STATUS (2xx) - der
        // Function-Client wirft hier keine Ausnahme, und trotzdem ist
        // kein Report rausgegangen.
        server.fehlerAntworten['/functions/v1/send-bug-report'] = (
          status: 201,
          body: '{"error":"Bild zu groß für den Versand"}',
        );

        final zeilen = <String>[];
        final ok = await mitAusgabe(
          zeilen,
          () => dienst.submitBugReport(
            summary: 'Zusammenfassung',
            description: 'Irgendetwas stimmt nicht.',
          ),
        );

        expect(
          ok,
          isFalse,
          reason:
              'Eine Antwort, die keinen Report bestätigt, darf NICHT als '
              'Erfolg weitergegeben werden - sonst glaubt der Nutzer, sein '
              'Fehler wäre unterwegs.',
        );
        expect(
          brevoZeilen(zeilen).single,
          contains('Bild zu groß für den Versand'),
          reason:
              'Der Grund des Servers muss in der Ausgabe stehen - ohne ihn '
              'wüsste niemand, warum der Report abgelehnt wurde.',
        );
      },
    );

    test('eine 204-Antwort ohne Fehlerobjekt nennt den Status', () async {
      // KEIN FEHLERFELD: Die Antwort ist eine Liste - der Dienst greift
      // auf den Status zurück, statt ihn als "unbekannt" zu verschlucken.
      server.fehlerAntworten['/functions/v1/send-bug-report'] = (
        status: 204,
        body: '["kein","Fehlerobjekt"]',
      );

      final zeilen = <String>[];
      final ok = await mitAusgabe(
        zeilen,
        () => dienst.submitBugReport(
          summary: 'Zusammenfassung',
          description: 'Irgendetwas stimmt nicht.',
        ),
      );

      final meldung = brevoZeilen(zeilen).single;
      expect(ok, isFalse);
      expect(
        meldung,
        contains('204'),
        reason:
            'Ohne Fehlerobjekt soll der Status genannt werden - er ist das '
            'Einzige, was der Server geliefert hat.',
      );
      expect(
        meldung,
        isNot(contains('Unbekannter Fehler')),
        reason:
            'Ein nicht auswertbarer Körper ist kein "unbekannter Fehler" - '
            'der Status ist die genauere Aussage.',
      );
    });

    test('der Versandweg bleibt unberührt, wenn der Server ablehnt', () async {
      server.fehlerAntworten['/functions/v1/send-bug-report'] = (
        status: 201,
        body: '{"error":"abgelehnt"}',
      );

      final ok = await dienst.submitBugReport(
        summary: 'Zusammenfassung',
        description: 'Irgendetwas stimmt nicht.',
      );

      expect(ok, isFalse);
      // DER WEG ZUM SERVER: Die Absage-Antwort wird vor dem
      // Aufzeichnen der Funktion beantwortet (siehe FakeServer) - die
      // Pfad-Liste zeigt deshalb, was tatsächlich rausgegangen ist.
      expect(
        server.pfade.where((p) => p.contains('/functions/v1/send-bug-report')),
        hasLength(1),
        reason:
            'Der Report geht raus - nur die Antwort wird anders bewertet. '
            'Ein stiller Abbruch würde den Nutzer um sein Feedback bringen.',
      );
    });
  });
}
