// Der Mindest-Build aus der Server-Konfiguration und die Versionsprüfung
// beim Start.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/storage/app_config_service.dart noch offene Zeilen: die
// Version der eigenen App ([AppConfigService.currentBuildNumber]), die
// Startprüfung [isAppUpdateRequired] und der Fehlerpfad beim Lesen der
// Mindest-Build-Nummer waren nie gelaufen.
//
// DER GRUND: Das Versions-Gate ist die Stelle, die dem Nutzer sagt
// "bitte aktualisieren". Zwei Fallszenarien sind dabei besonders:
//   * der Admin-Build trägt einen Aufschlag von 9000 - vergleicht man
//     die rohe Zahl, ist er IMMER aktuell und wird nie gesperrt,
//   * schlägt die Abfrage fehl, darf NIEMAND gesperrt werden
//     (Fail-open: lieber ein veraltetes Interface als eine App, die
//     nicht mehr startet).
//
// DER WEG: Der Server ist der [FakeSupabaseServer] (test/support/
// fake_supabase_server.dart), die Versionsangaben beantwortet der
// Kanal-Ersatz aus test/support/plugin_mocks.dart.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Installierte-Build-Nummer kommt aus dem Paket (hier: 56),
//   * ein zu kleiner Mindest-Build löst die Update-Meldung aus,
//   * ohne serverseitige Vorgabe gibt es KEINE Sperre,
//   * ein Lesefehler liefert null statt einer Zahl - die App startet,
//   * der zweite Versionsabruf kommt aus dem Zwischenspeicher.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/storage/app_config_service.dart';

import 'support/fake_supabase_server.dart';
import 'support/plugin_mocks.dart';

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    // DIE VERSION: Ohne diesen Ersatz bricht der Paket-Aufruf im Test ab
    // - die Build-Nummer wäre 0 und jede Prüfung fiele still aus.
    mockPackageInfo(build: '56');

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
  });

  setUp(() {
    server.zeilen.clear();
    server.antwortetMitFehler = false;
    server.fehlerAntworten.clear();
  });

  group('Die eigene Build-Nummer', () {
    test('kommt aus dem Paket der App', () async {
      final build = await AppConfigService.currentBuildNumber();

      // DER BEWEIS: Die 56 steht im Paket, nicht in einer Konstanten -
      // sonst könnte ein frischer Build nie als veraltet erkannt werden.
      expect(build, 56);
    });

    test('der zweite Abruf kommt aus dem Zwischenspeicher', () async {
      final erste = await AppConfigService.currentBuildNumber();

      // DER WEG: Das Paket würde jetzt eine ANDERE Zahl liefern - der
      // Dienst antwortet trotzdem mit dem gemerkten Wert. Das Auslesen
      // des Pakets ist ein Plattform-Aufruf, der nicht in die Schleife
      // eines Startpfads gehört.
      mockPackageInfo(build: '99');

      final zweite = await AppConfigService.currentBuildNumber();

      expect(
        zweite,
        erste,
        reason:
            'Die Installierte-Build-Nummer ändert sich während des '
            'Laufs nicht - der zweite Abruf darf nicht ins Paket greifen.',
      );
      expect(zweite, 56);
    });
  });

  group('Die Prüfung beim Start', () {
    test(
      'ein kleinerer Build als der Mindest-Build meldet das Update',
      () async {
        server.zeilen['app_config'] = <String, dynamic>{'value': '57'};

        final noetig = await isAppUpdateRequired();

        expect(
          noetig,
          isTrue,
          reason:
              'Liegt das eigene Build (56) unter dem serverseitigen '
              'Mindest-Build (57), muss die Aktualisierung gemeldet werden - '
              'sonst läuft die App gegen einen Server, der sie ablehnt.',
        );
      },
    );

    test('ohne serverseitige Vorgabe wird nichts gesperrt', () async {
      server.zeilen.clear();

      expect(
        await isAppUpdateRequired(),
        isFalse,
        reason:
            'Ohne Wert gibt es keine Sperre - ein unhaltbarer Zahlen-Wert '
            'darf niemanden aus der App werfen.',
      );
    });

    test('ein Lesefehler liefert keine Zahl und sperrt niemanden', () async {
      // DER FEHLER: Der Server antwortet mit 500 - derselbe Fall wie ein
      // Netzabbruch oder ein nicht vorhandener Tabellen-Eintrag.
      server.fehlerAntworten['/rest/v1/app_config'] = (
        status: 500,
        body: '{"message":"Serverfehler"}',
      );

      final mindest = await AppConfigService.fetchMinAppVersionBuild();

      expect(
        mindest,
        isNull,
        reason:
            'Ein Lesefehler darf nicht als Mindest-Build gedeutet werden - '
            'er kommt als null raus und lässt die App normal starten.',
      );
      expect(
        await isAppUpdateRequired(),
        isFalse,
        reason: 'Nach dem Fehlschlag startet die App ganz normal weiter.',
      );
    });
  });
}
