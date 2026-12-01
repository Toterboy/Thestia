// Die Rest-Wege des Funken-Dialogs (Transit Spark).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/swipe/parts/transitradarfunke.dart 50 offene Zeilen:
// die KNÖPFE der Dialoge (bisher nur "der Dialog steht da" geprüft),
// die Fehler-Dialoge rund um Standort/Berechtigung/Bluetooth und der
// Lauscher auf den späten Funken.
//
// DER GRUND: Genau diese Knöpfe entscheiden, was der Nutzer nach einem
// gescheiterten Radar-Start tut: "Einstellungen öffnen", "Jetzt
// aktivieren", "Abbrechen". Ein Knopf, der nichts auslöst, sieht aus
// wie ein Fehler der App - und ein Dialog, der nach "Einstellungen
// öffnen" ohne Rückkehr-Frage weiterarbeitet, verliert die Eingaben
// des Nutzers (deshalb der Bestätigungsdialog).
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Fehlergrund meldet die App den Fehlschlag OHNE Kürzel,
//   * beim bestehenden Funken führt "Zu den Funken" in die Liste und
//     "Später" schließt nur den Dialog,
//   * hat der Server Transit Spark abgeschaltet, sagt die App warum,
//   * Standortdienst aus: Abbrechen bricht ab, "Einstellungen öffnen"
//     führt zum Bestätigungsdialog (mit Abbruch und mit Weitermachen),
//   * fehlende Bluetooth-Berechtigung: der Dialog nennt den genauen
//     Grund (auch "Werbe-Berechtigung"), "App-Einstellungen öffnen"
//     wird versucht und danach neu gestartet,
//   * Bluetooth aus: abbrechen oder "Jetzt aktivieren",
//   * der Lauscher auf den späten Funken gibt nach 15 Prüfungen auf
//     (sonst tickt er alle 3 Sekunden - für immer).
//
// OHNE ECHTES FUNK: Der Radar läuft über den Fake-Notifier aus
// test/transit_radar_screen/hilfen.dart. Die Fehlergründe kommen vom
// echten TransitBleService.lastError - genau so liest sie der
// Bildschirm aus.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// Die Plattform-Interfaces kommen als Transitivum mit - der Test setzt
// Attrappen darüber (wie in test/profile/location_verification_test.dart).
// ignore: depend_on_referenced_packages
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:permission_handler_platform_interface/permission_handler_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/transit/transit_models.dart';
import 'package:thestia/screens/swipe/transit_radar_screen.dart';
import 'package:thestia/services/transit/transit_ble_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import '../transit_radar_screen/hilfen.dart';
import 'transit_scan_hilfen.dart';

/// Der Geolocator als Ersatz: er merkt sich, ob die App die
/// Standort-Einstellungen öffnen wollte.
class _FakeGeolocator extends GeolocatorPlatform {
  int standortEinstellungen = 0;

  @override
  Future<bool> openLocationSettings() async {
    standortEinstellungen++;
    return true;
  }
}

/// Die Berechtigungen als Ersatz: er merkt sich den Weg in die
/// App-Einstellungen.
class _FakeBerechtigungen extends PermissionHandlerPlatform {
  int appEinstellungen = 0;

  @override
  Future<bool> openAppSettings() async {
    appEinstellungen++;
    return true;
  }
}

void main() {
  late FakeSupabaseServer server;
  late _FakeGeolocator geolocator;
  late _FakeBerechtigungen berechtigungen;
  late FakeBlePlattform funk;
  late TransitPlattform originalPlattform;

  setUpAll(() async {
    // Der Lauscher auf den späten Funken fragt den Server (die Funken-
    // Liste). Ohne Server kann der Test nicht zählen, wie oft gefragt
    // wurde.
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
        detectSessionInUri: false,
        persistSession: false,
        autoRefreshToken: false,
      ),
    );
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    mockKeystore();
    // Das Funk-Radio als Attrappe: sie beantwortet auch die
    // Bluetooth-Ein/Aus-Aufrufe der Fehler-Dialoge.
    mockTransitKanal();
    funk = FakeBlePlattform();
    FlutterBluePlusPlatform.instance = funk;
    originalPlattform = TransitPlattform.instance;
    geolocator = _FakeGeolocator();
    GeolocatorPlatform.instance = geolocator;
    berechtigungen = _FakeBerechtigungen();
    PermissionHandlerPlatform.instance = berechtigungen;
    server.rpcAntworten['list_my_matches_with_state'] = <dynamic>[];
    server.rpcAufrufe.clear();
    // Die Fehlergründe des Dienstes sind RESTLICH - jeder Test setzt
    // den seinen.
    TransitBleService.instance.lastError = null;
  });

  tearDown(() {
    TransitPlattform.instance = originalPlattform;
    unmockTransitKanal();
  });

  /// Baut den Radar mit einem Fake-Radar und liefert ihn zurück.
  Future<FakeTransit> zeigeRadar(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final transit = FakeTransit();
    final container = transitRadarScreenContainer(transit: transit);
    addTearDown(container.dispose);
    final router = transitRadarScreenRouter();
    addTearDown(router.dispose);
    await aufbauen(tester, container, router);
    return transit;
  }

  /// Der Weg "Radar starten" bis zum Fehler-Dialog: Selbstbeschreibung
  /// auswählen, dann scheitert der Start mit [grund].
  Future<void> startBisFehlerDialog(
    WidgetTester tester,
    FakeTransit transit,
    String grund,
  ) async {
    transit.startFehler = 'kaputt';
    TransitBleService.instance.lastError = grund;
    await startTippen(tester);
    await merkmaleWaehlen(tester, ['Haarfarbe', 'Haarlänge']);
    await sendenTippen(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Der Weg "Blicke getauscht": Merkmale wählen und senden.
  Future<void> funken(WidgetTester tester) async {
    await knopfTippen(tester, L10n.tWithoutContext('transit.exchanged'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await merkmaleWaehlen(tester, ['Haarfarbe', 'Haarlänge']);
    await sendenTippen(tester);
  }

  group('Die Fehlermeldungen beim Senden', () {
    testWidgets('ohne Fehlergrund nennt die App nur den Fehlschlag', (
      tester,
    ) async {
      final transit = await zeigeRadar(tester);
      // Kein Ergebnis, KEIN Fehlergrund - der Normalfall bei einem
      // unbekannten Serverfehler.
      transit.sparkErgebnis = null;
      transit.sendFehler = null;
      await radarStarten(tester);
      await funken(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('transit.sendFailed')),
        findsOneWidget,
        reason:
            'Ohne Grund steht die Meldung OHNE Kürzel da - ein '
            'Klammerzusatz mit null wäre Unsinn.',
      );

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Die Knoepfe beim bestehenden Funken', () {
    testWidgets('"Zu den Funken" fuehrt in die Liste', (tester) async {
      final transit = await zeigeRadar(tester);
      transit.sparkErgebnis = const TransitSparkResult(
        matched: true,
        partnerId: 'sie',
        alreadySpark: true,
      );
      await radarStarten(tester);
      await funken(tester);

      expect(
        find.text(L10n.tWithoutContext('transit.alreadySparkTitle')),
        findsOneWidget,
      );

      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('transit.openSparks'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text('Funken-Liste'),
        findsOneWidget,
        reason: 'Der Weg zum bestehenden Funken muss in die Liste führen.',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('"Spaeter" schliesst nur den Dialog', (tester) async {
      final transit = await zeigeRadar(tester);
      transit.sparkErgebnis = const TransitSparkResult(
        matched: true,
        partnerId: 'sie',
        alreadySpark: true,
      );
      await radarStarten(tester);
      await funken(tester);

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('transit.later')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.byType(TransitRadarScreen),
        findsOneWidget,
        reason: 'Der Dialog schließt nur - der Radar bleibt offen.',
      );

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Der abgeschaltete Server', () {
    testWidgets('die App sagt, warum der Start nicht geht', (tester) async {
      final transit = await zeigeRadar(tester);
      // Die Notbremse des Servers (Migration 159).
      transit.state = transit.state.copyWith(featureDisabled: true);

      await startTippen(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('transit.featureDisabled')),
        findsOneWidget,
        reason:
            'Der Nutzer braucht die Begründung - eine Alters-Meldung '
            'wäre hier falsch.',
      );
      // Die Selbstbeschreibung wird gar nicht erst abgefragt.
      expect(
        find.text(L10n.tWithoutContext('transit.self.title')),
        findsNothing,
      );

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Der fehlende Standortdienst', () {
    testWidgets('Abbrechen bricht den Start ab', (tester) async {
      final transit = await zeigeRadar(tester);
      await startBisFehlerDialog(tester, transit, 'location_service');

      expect(
        find.text(L10n.tWithoutContext('transit.locationTitle')),
        findsOneWidget,
      );
      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('transit.startFailed')),
        findsOneWidget,
        reason: 'Nach dem Abbruch sagt die App, dass der Start nicht ging.',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('nach den Einstellungen bestaetigt der Nutzer und der '
        'Radar startet', (tester) async {
      final transit = await zeigeRadar(tester);
      await startBisFehlerDialog(tester, transit, 'location_service');

      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('transit.locationOpen'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        geolocator.standortEinstellungen,
        1,
        reason: 'Die App muss die Standort-Einstellungen wirklich öffnen.',
      );
      // Der Bestätigungsdialog - damit der Nutzer nicht alles neu
      // eingeben muss.
      expect(
        find.text(L10n.tWithoutContext('transit.locationActiveTitle')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('transit.locationActiveBody')),
        findsOneWidget,
      );

      // Beim Weitermachen startet das Radar mit den gewählten Angaben.
      transit.startFehler = null;
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('transit.locationActiveBtn'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('transit.active')),
        findsOneWidget,
        reason: 'Nach der Bestätigung startet der Radar direkt neu.',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('der Bestaetigungsdialog laesst sich abbrechen', (
      tester,
    ) async {
      final transit = await zeigeRadar(tester);
      await startBisFehlerDialog(tester, transit, 'location_service');

      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('transit.locationOpen'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('transit.startFailed')),
        findsOneWidget,
        reason: 'Ohne Bestätigung wird nicht weitergemacht.',
      );

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Die fehlende Bluetooth-Berechtigung', () {
    testWidgets('ohne Werbe-Berechtigung nennt die App den genauen Grund', (
      tester,
    ) async {
      final transit = await zeigeRadar(tester);
      await startBisFehlerDialog(tester, transit, 'bluetooth_advertise');

      expect(
        find.text(L10n.tWithoutContext('transit.advertiseBody')),
        findsOneWidget,
        reason:
            'Für ADVERTISE braucht die App eine eigene Begründung - '
            'die allgemeine Berechtigungs-Meldung wäre irreführend.',
      );
      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('nach den App-Einstellungen wird neu gestartet', (
      tester,
    ) async {
      final transit = await zeigeRadar(tester);
      await startBisFehlerDialog(tester, transit, 'bluetooth_scan');

      // Der erneute Start soll diesmal klappen - der Nutzer hat die
      // Berechtigung inzwischen erteilt.
      transit.startFehler = null;
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('transit.permissionOpen'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        berechtigungen.appEinstellungen,
        1,
        reason: 'Der Weg in die App-Einstellungen muss wirklich gehen.',
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('transit.active')),
        findsOneWidget,
        reason: 'Nach den Einstellungen wird der Start erneut versucht.',
      );

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Das ausgeschaltete Bluetooth', () {
    testWidgets('Abbrechen bricht auch hier ab', (tester) async {
      final transit = await zeigeRadar(tester);
      await startBisFehlerDialog(tester, transit, 'bluetooth_off');

      expect(
        find.text(L10n.tWithoutContext('transit.btTitle')),
        findsOneWidget,
      );
      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('transit.startFailed')),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('"Jetzt aktivieren" versucht es und startet neu', (
      tester,
    ) async {
      final transit = await zeigeRadar(tester);
      await startBisFehlerDialog(tester, transit, 'bluetooth_off');

      transit.startFehler = null;
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('transit.btEnable'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        funk.einschaltVersuche,
        1,
        reason:
            'Das Einschalten von Bluetooth muss wirklich versucht '
            'werden - nicht nur ein Dialog gezeigt.',
      );
      expect(
        find.text(L10n.tWithoutContext('transit.active')),
        findsOneWidget,
        reason: 'Nach dem Einschalten läuft der Radar.',
      );

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Der Lauscher auf den spaeten Funken', () {
    testWidgets('er gibt nach 15 Pruefungen auf', (tester) async {
      final transit = await zeigeRadar(tester);
      // Signal gespeichert (kein Match) - danach lauscht die App auf
      // einen Funken, der durch das gleichzeitige Drücken entsteht.
      transit.sparkErgebnis = const TransitSparkResult(matched: false);
      await radarStarten(tester);
      await funken(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Der Lauscher tickt alle drei Sekunden - 16 Ticks lang.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(seconds: 3));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await serverAntwortAbwarten(tester);

      final fragen = server.rpcAufrufe
          .where((c) => c['funktion'] == 'list_my_matches_with_state')
          .length;
      expect(
        fragen,
        15,
        reason:
            'Nach 15 Prüfungen gibt der Lauscher auf - sonst fragt '
            'er alle 3 Sekunden den Server, für immer.',
      );

      // Und er fragt nicht weiter.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(seconds: 3));
      }
      await serverAntwortAbwarten(tester);
      expect(
        server.rpcAufrufe
            .where((c) => c['funktion'] == 'list_my_matches_with_state')
            .length,
        15,
      );

      await tester.pumpWidget(const SizedBox());
    });
  });
}
