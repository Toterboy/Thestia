// Die Rest-Wege des Transit-Radar-Bildschirms.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/swipe/transit_radar_screen.dart und die Teile
// transitradarvorbereitung.dart offene Zeilen: der Moduswechsel
// (Bahn/Café vs. Messe), die Karte mit der eigenen Ergänzung, der
// "Ja"-Knopf der Namensfrage und der komplette Hinweis nach dem Radar
// ("Bluetooth/Standort manuell ausschalten").
//
// DER GRUND: Der Hinweis nach dem Radar ist der Nutzerwunsch
// "Erinnerung fehlt" - und er hat drei Wege (Später, Bluetooth,
// Standort) plus einen Nachfrage-Dialog, damit der Nutzer nach dem
// Sprung in die Einstellungen nicht alles neu eingeben muss. Jeder
// dieser Knöpfe muss etwas tun. Und die Erinnerung selbst ist ein
// Schalter, der sich merken muss - sonst fragt die App jedes Mal neu.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Modus lässt sich wechseln (nur inaktiv),
//   * die eigene Ergänzung erscheint als Karte,
//   * die Namensfrage lässt sich mit "Ja, mein Name darf sichtbar
//     sein" beantworten (die Entscheidung wird gespeichert),
//   * nach dem Radar: "Später" schließt den Hinweis,
//   * "Bluetooth" versucht das Ausschalten und fragt danach auch nach
//     dem Standort (mit Abbruch und mit Weitermachen),
//   * "Standort" führt in die Standort-Einstellungen,
//   * der Erinnerungs-Schalter merkt sich die Entscheidung.
//
// OHNE FUNK: Der Radar läuft über den Fake-Notifier aus
// test/transit_radar_screen/hilfen.dart. Geöffnete Einstellungen
// zeichnen Attrappen der Plattform-Interfaces auf.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// Die Plattform-Interfaces kommen als Transitivum mit - der Test setzt
// Attrappen darüber (wie in test/profile/location_verification_test.dart).
// ignore: depend_on_referenced_packages
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
import 'package:go_router/go_router.dart';
// ignore: depend_on_referenced_packages
import 'package:permission_handler_platform_interface/permission_handler_platform_interface.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/transit/transit_models.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/providers/transit/transit_provider.dart';
import 'package:thestia/screens/swipe/transit_radar_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/utils/common/constants.dart';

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
  late _FakeGeolocator geolocator;
  late _FakeBerechtigungen berechtigungen;
  late FakeBlePlattform funk;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    mockKeystore();
    mockTransitKanal();
    funk = FakeBlePlattform();
    FlutterBluePlusPlatform.instance = funk;
    geolocator = _FakeGeolocator();
    GeolocatorPlatform.instance = geolocator;
    berechtigungen = _FakeBerechtigungen();
    PermissionHandlerPlatform.instance = berechtigungen;
  });

  tearDown(() {
    unmockTransitKanal();
  });

  /// Baut den Radar und gibt alles her, was der Test prüft: den
  /// Fake-Radar, den Speicher und den Provider-Behälter.
  ///
  /// DER WEG: Der eigene Aufbau (statt `transitRadarScreenContainer`),
  /// weil der Schalter "Nach Radar erinnern" im Speicher landet - und
  /// der Test genau das prüfen will.
  Future<
    ({
      FakeTransit transit,
      FakeLocalStorage speicher,
      ProviderContainer container,
    })
  >
  zeigeRadar(WidgetTester tester, {bool namensfrageErledigt = true}) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final transit = FakeTransit();
    final speicher = FakeLocalStorage();
    if (namensfrageErledigt) {
      await speicher.saveString(
        AppConstants.prefsSettingsKey,
        '{"transitShowNameSet": true}',
      );
    }
    final profilNotifier = ProfileNotifier(speicher, FakeSecureProfileStore());
    profilNotifier.setProfile(volljaehrig());
    final container = ProviderContainer(
      overrides: [
        localStorageProvider.overrideWithValue(speicher),
        secureProfileStoreProvider.overrideWithValue(FakeSecureProfileStore()),
        profileProvider.overrideWith((ref) => profilNotifier),
        transitProvider.overrideWith((ref) => transit),
      ],
    );
    addTearDown(container.dispose);
    final router = GoRouter(
      initialLocation: '/radar',
      routes: [
        // DER WEG (NUTZERRUECKMELDUNG 21.12.2026): das Radar liegt als
        // KIND-Route über einer Startseite. Wer es über den
        // Verlassen-Dialog mit "Radar stoppen" verlässt, landet wieder
        // auf der Startseite - ein Pop ins Leere wäre ein Absturz.
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('STARTSEITE')),
          routes: [
            GoRoute(
              path: 'radar',
              builder: (_, _) => const TransitRadarScreen(),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await aufbauen(tester, container, router);
    return (transit: transit, speicher: speicher, container: container);
  }

  group('Die Einstellungen am Radar', () {
    testWidgets('der Modus laesst sich wechseln', (tester) async {
      final aufbau = await zeigeRadar(tester);

      expect(
        aufbau.transit.state.mode,
        TransitMode.transit,
        reason: 'Der Ausgangsmodus ist "Normal".',
      );

      await knopfTippen(
        tester,
        L10n.tWithoutContext('transit.mode.convention'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(
        aufbau.transit.state.mode,
        TransitMode.convention,
        reason:
            'Der Modus muss beim Tippen wirklich wechseln - er '
            'entscheidet über die Signalschwelle.',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('die eigene Ergaenzung steht als Karte', (tester) async {
      final aufbau = await zeigeRadar(tester);

      aufbau.transit.state = aufbau.transit.state.copyWith(
        selfNote: 'Ich trage einen roten Schal',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(
        find.text('Ich trage einen roten Schal'),
        findsOneWidget,
        reason:
            'Die eigene Ergänzung muss sichtbar sein - sonst glaubt '
            'der Nutzer, sie wäre verloren.',
      );
      expect(find.byIcon(Icons.edit_note_outlined), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('die Namensfrage wird mit "Ja" beantwortet', (tester) async {
      final aufbau = await zeigeRadar(tester, namensfrageErledigt: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('transit.nameDecisionTitle')),
        findsOneWidget,
        reason:
            'Beim ersten Öffnen fragt die App nach der '
            'Namenssichtbarkeit.',
      );

      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('transit.nameDecisionShow'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      final einstellungen = aufbau.container.read(settingsProvider);
      expect(einstellungen.transitShowName, isTrue);
      expect(
        einstellungen.transitShowNameSet,
        isTrue,
        reason:
            'Die Entscheidung gilt als gefallen - der Dialog kommt '
            'nicht wieder.',
      );

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Der Hinweis nach dem Radar', () {
    /// Startet den Radar und stoppt ihn wieder - danach steht der
    /// Hinweis zum Ausschalten an.
    ///
    /// NUTZERRUECKMELDUNG 21.12.2026 (Punkt 1+2): der EINE
    /// Aktionsknopf ("Transit aus") ist der Panik-Knopf - er stoppt
    /// SOFORT und ohne Dialog. Die Radio-Erinnerung ("Nach Radar
    /// erinnern") bleibt deshalb beim bewussten Verlassen mit
    /// "Radar stoppen" - dort und nur dort bietet sie die App an.
    Future<void> startenUndStoppen(WidgetTester tester) async {
      await radarStarten(tester);
      // Verlassen anstoßen: der PopScope fragt nach, weil das Radar
      // läuft (canPop: !active).
      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      await navigator.maybePop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // Im Verlassen-Dialog bewusst "Radar stoppen" wählen.
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('transit.exitStop'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(L10n.tWithoutContext('transit.cleanupTitle')),
        findsOneWidget,
      );
    }

    testWidgets('"Spaeter" schliesst den Hinweis', (tester) async {
      await zeigeRadar(tester);
      await startenUndStoppen(tester);

      await tester.tap(
        find.widgetWithText(
          TextButton,
          L10n.tWithoutContext('transit.cleanupLater'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        berechtigungen.appEinstellungen,
        0,
        reason: 'Nichts wird geöffnet - "Später" heißt später.',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('"Bluetooth" versucht das Ausschalten und fragt weiter', (
      tester,
    ) async {
      await zeigeRadar(tester);
      await startenUndStoppen(tester);

      // Das direkte Ausschalten ist auf neuen Android-Versionen
      // privilegiert - dann fällt die App auf die Einstellungen zurück.
      funk.turnOffWirft = true;
      await tester.tap(
        find.text(L10n.tWithoutContext('transit.cleanupOpenBluetooth')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        berechtigungen.appEinstellungen,
        1,
        reason:
            'Direktes Ausschalten ist auf neuen Android-Versionen '
            'privilegiert - dann führt die App in die Einstellungen.',
      );
      // Danach fragt die App auch nach dem Standort.
      expect(
        find.text(L10n.tWithoutContext('transit.cleanupBody')),
        findsWidgets,
      );

      // Der Nachfrage-Dialog lässt sich abbrechen.
      await tester.tap(
        find.widgetWithText(
          TextButton,
          L10n.tWithoutContext('transit.cleanupLater'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(AlertDialog), findsNothing);
      expect(geolocator.standortEinstellungen, 0);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('im Nachfrage-Dialog fuehrt "Standort" in die '
        'Einstellungen', (tester) async {
      await zeigeRadar(tester);
      await startenUndStoppen(tester);

      funk.turnOffWirft = true;
      await tester.tap(
        find.text(L10n.tWithoutContext('transit.cleanupOpenBluetooth')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(
        find.text(L10n.tWithoutContext('transit.cleanupOpenLocation')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        geolocator.standortEinstellungen,
        1,
        reason:
            'Auch der Standort muss sich ausschalten lassen - ohne '
            'ihn bleibt ein Funk an, den niemand mehr sieht.',
      );
      expect(find.byType(AlertDialog), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('"Standort" aus dem ersten Dialog fuehrt direkt in die '
        'Einstellungen', (tester) async {
      await zeigeRadar(tester);
      await startenUndStoppen(tester);

      await tester.tap(
        find.text(L10n.tWithoutContext('transit.cleanupOpenLocation')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(geolocator.standortEinstellungen, 1);
      expect(find.byType(AlertDialog), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('der Schalter merkt sich die Entscheidung', (tester) async {
      final aufbau = await zeigeRadar(tester);

      // Der Vorgabewert ist AN (Nutzerwunsch: opt-out statt opt-in).
      expect(
        await aufbau.speicher.getBool(kTransitRadioCleanupKey),
        isNull,
        reason: 'Ohne gespeicherten Wert gilt der Vorgabewert.',
      );
      final schalter = find.text(L10n.tWithoutContext('transit.cleanupToggle'));
      await tester.ensureVisible(schalter);
      await tester.pump();
      await tester.tap(schalter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        await aufbau.speicher.getBool(kTransitRadioCleanupKey),
        isFalse,
        reason:
            'Die Entscheidung muss gespeichert werden - sonst fragt '
            'die App jedes Mal neu.',
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.ancestor(
                of: schalter,
                matching: find.byType(SwitchListTile),
              ),
            )
            .value,
        isFalse,
        reason: 'Der Schalter zeigt auch AUS.',
      );

      await tester.pumpWidget(const SizedBox());
    });
  });
}
