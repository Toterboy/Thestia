// Der Ausstiegs-Dialog des Transit-Radars (confirmTransitExit).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/swipe/transit_radar_screen.dart 52 offene Zeilen - die
// komplette Funktion `confirmTransitExit` (Zeilen 493-564) und der
// PopScope-Haken beim Verlassen (Zeilen 153-157).
//
// DER GRUND: Das Radar läuft 45 Minuten weiter, auch wenn man die
// Seite verlässt (asynchrones Funken ist das Feature). Verlässt der
// Nutzer die Seite mit laufendem Radar, fragt die App, ob der Scan
// gestoppt werden soll - mit Merk-Checkbox. Genau dieser Dialog war
// ungetestet: ohne ihn würde der Testlauf nichts merken, wenn die
// Frage ausbliebe und der Funk unbemerkt weiterliefe (oder umgekehrt
// der Radar ohne Nachfrage stumm gestoppt würde).
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne laufendes Radar geht das Verlassen sofort,
//   * eine gemerkte Entscheidung wird ohne Dialog angewendet
//     ("stoppen" stoppt wirklich, "weiterlaufen" lässt laufen),
//   * der Dialog fragt, die Merk-Checkbox speichert die Entscheidung,
//   * "weiterlaufen" stoppt den Radar NICHT, "stoppen" schon,
//   * das System-Zurück mit laufendem Radar fragt erst und verlässt
//     danach die Seite (PopScope).
//
// OHNE SERVER, OHNE FUNK: Der Radar läuft über den Fake-Notifier aus
// test/transit_radar_screen/hilfen.dart - geprüft wird der Dialog der
// App, nicht das Bluetooth.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/providers/transit/transit_provider.dart';
import 'package:thestia/screens/swipe/transit_radar_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/utils/common/constants.dart';

import '../support/plugin_mocks.dart';
import '../transit_radar_screen/hilfen.dart';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Der Begegnungs-Cache des Notifiers liegt im Keystore.
    mockKeystore();
  });

  /// Der aufgezeichnete Ausstieg: Ergebnis und wie oft gestoppt wurde.
  late Future<bool> ausstieg;
  var stoppAufrufe = 0;

  /// Baut die kleinste Oberfläche, die die App baut: ein Knopf, der
  /// `confirmTransitExit` über denselben Weg ruft wie der Bildschirm.
  ///
  /// DER WEG: Direkt aufrufen statt über den Bildschirm - die Zweige
  /// der Funktion (gemerkte Entscheidung, Dialog, Merken) sind so
  /// einzeln und ohne Umwege erreichbar.
  ({
    FakeTransit transit,
    FakeLocalStorage speicher,
    ProviderContainer container,
  })
  baueDialog({FakeTransit? transit, FakeLocalStorage? speicher}) {
    final t = transit ?? FakeTransit();
    final s = speicher ?? FakeLocalStorage();
    final container = ProviderContainer(
      overrides: [
        transitProvider.overrideWith((ref) => t),
        localStorageProvider.overrideWithValue(s),
      ],
    );
    addTearDown(container.dispose);
    return (transit: t, speicher: s, container: container);
  }

  Future<void> zeigeKnopf(
    WidgetTester tester,
    ProviderContainer container,
  ) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () {
                  ausstieg = confirmTransitExit(
                    context,
                    ref,
                    onStopped: () async {
                      stoppAufrufe++;
                    },
                  );
                },
                child: const Text('gehen'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  group('Der Ausstiegs-Dialog', () {
    testWidgets('ohne laufendes Radar geht das Verlassen sofort', (
      tester,
    ) async {
      stoppAufrufe = 0;
      final aufbau = baueDialog();
      await zeigeKnopf(tester, aufbau.container);

      await tester.tap(find.text('gehen'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        await ausstieg,
        isTrue,
        reason: 'Ohne laufenden Radar gibt es nichts zu fragen.',
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(aufbau.transit.stops, 0);
    });

    testWidgets('die gemerkte Entscheidung "stoppen" stoppt ohne Frage', (
      tester,
    ) async {
      stoppAufrufe = 0;
      final aufbau = baueDialog();
      await aufbau.transit.activate();
      await aufbau.speicher.saveString(kTransitExitPolicyKey, 'stop');
      await zeigeKnopf(tester, aufbau.container);

      await tester.tap(find.text('gehen'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(await ausstieg, isTrue);
      expect(
        find.byType(AlertDialog),
        findsNothing,
        reason: 'Eine gemerkte Entscheidung wird ohne Nachfrage angewendet.',
      );
      expect(
        aufbau.transit.stops,
        1,
        reason: '"Stoppen" muss den Radar wirklich stoppen.',
      );
      expect(stoppAufrufe, 1);
    });

    testWidgets('die gemerkte Entscheidung "weiterlaufen" fragt nicht', (
      tester,
    ) async {
      final aufbau = baueDialog();
      await aufbau.transit.activate();
      await aufbau.speicher.saveString(kTransitExitPolicyKey, 'keep');
      await zeigeKnopf(tester, aufbau.container);

      await tester.tap(find.text('gehen'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(await ausstieg, isTrue);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        aufbau.transit.stops,
        0,
        reason: '"Weiterlaufen" darf den Radar nicht anhalten.',
      );
    });

    testWidgets('"weiterlaufen" im Dialog laesst den Radar laufen', (
      tester,
    ) async {
      stoppAufrufe = 0;
      final aufbau = baueDialog();
      await aufbau.transit.activate();
      await zeigeKnopf(tester, aufbau.container);

      await tester.tap(find.text('gehen'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Der Dialog steht mit Frage, Merk-Checkbox und beiden Wegen.
      expect(
        find.text(L10n.tWithoutContext('transit.exitTitle')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('transit.exitBody')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('transit.exitRemember')),
        findsOneWidget,
        reason:
            'Ohne Merk-Checkbox muesste der Nutzer beim naechsten Mal '
            'wieder gefragt werden.',
      );

      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(
            TextButton,
            L10n.tWithoutContext('transit.exitKeep'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(await ausstieg, isTrue);
      expect(
        aufbau.transit.stops,
        0,
        reason:
            'Der Radar muss weiterlaufen - asynchrones Funken ist das '
            'Feature.',
      );
      expect(stoppAufrufe, 0);
    });

    testWidgets('mit Merken wird die Entscheidung gespeichert und gestoppt', (
      tester,
    ) async {
      stoppAufrufe = 0;
      final aufbau = baueDialog();
      await aufbau.transit.activate();
      await zeigeKnopf(tester, aufbau.container);

      await tester.tap(find.text('gehen'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Erst merken, dann stoppen.
      await tester.tap(find.text(L10n.tWithoutContext('transit.exitRemember')));
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(
            FilledButton,
            L10n.tWithoutContext('transit.exitStop'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(await ausstieg, isTrue);
      expect(
        aufbau.transit.stops,
        1,
        reason: 'Stoppen muss den Radar wirklich beenden.',
      );
      expect(stoppAufrufe, 1);
      expect(
        await aufbau.speicher.getString(kTransitExitPolicyKey),
        'stop',
        reason:
            'Die gemerkte Entscheidung muss beim naechsten Mal ohne '
            'Nachfrage greifen.',
      );
    });

    testWidgets('ohne Bestaetigung bleibt man auf der Seite', (tester) async {
      final aufbau = baueDialog();
      await aufbau.transit.activate();
      await zeigeKnopf(tester, aufbau.container);

      await tester.tap(find.text('gehen'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // Wegtippen außerhalb des Dialogs.
      await tester.tapAt(const Offset(4, 4));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        await ausstieg,
        isFalse,
        reason: 'Ohne Entscheidung bleibt der Nutzer auf der Seite.',
      );
      expect(aufbau.transit.stops, 0);
    });
  });

  group('Das System-Zurueck mit laufendem Radar', () {
    /// Baut den Radar-Bildschirm auf einer ZWEITEN Route - nur so kann
    /// das Verlassen ("pop") überhaupt stattfinden.
    Future<({FakeTransit transit, FakeLocalStorage speicher})> zeigeRadar(
      WidgetTester tester,
    ) async {
      final transit = FakeTransit();
      final speicher = FakeLocalStorage();
      // Die Erinnerung nach dem Radar ist hier nicht das Thema.
      await speicher.saveBool(kTransitRadioCleanupKey, false);
      // Die Namensfrage ist erledigt - sie würde den Dialog überdecken.
      await speicher.saveString(
        AppConstants.prefsSettingsKey,
        '{"transitShowNameSet": true}',
      );
      final profilNotifier = ProfileNotifier(
        speicher,
        FakeSecureProfileStore(),
      );
      profilNotifier.setProfile(volljaehrig());
      final container = ProviderContainer(
        overrides: [
          localStorageProvider.overrideWithValue(speicher),
          secureProfileStoreProvider.overrideWithValue(
            FakeSecureProfileStore(),
          ),
          profileProvider.overrideWith((ref) => profilNotifier),
          transitProvider.overrideWith((ref) => transit),
        ],
      );
      addTearDown(container.dispose);
      final router = GoRouter(
        initialLocation: '/start',
        routes: [
          GoRoute(
            path: '/start',
            builder: (_, _) =>
                const Scaffold(body: Center(child: Text('Startseite'))),
          ),
          GoRoute(
            path: '/radar',
            builder: (_, _) => const TransitRadarScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);

      // DER WEG: Die Einstellungen laden, bevor der Bildschirm steht -
      // sonst fragt die Namens-Entscheidung und blockiert jeden
      // Ausstiegs-Versuch.
      await container.read(settingsProvider.notifier).whenLoaded();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: ThemeData(useMaterial3: true),
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      router.push('/radar');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await transit.activate();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      return (transit: transit, speicher: speicher);
    }

    testWidgets('das Verlassen fragt erst und verlaesst danach', (
      tester,
    ) async {
      final aufbau = await zeigeRadar(tester);
      expect(find.byType(TransitRadarScreen), findsOneWidget);

      // Das System-Zurück (Wischen vom Rand) landet beim PopScope.
      final navigator = Navigator.of(
        tester.element(find.byType(TransitRadarScreen)),
      );
      await navigator.maybePop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('transit.exitTitle')),
        findsOneWidget,
        reason: 'Mit laufendem Radar muss vor dem Verlassen gefragt werden.',
      );

      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(
            FilledButton,
            L10n.tWithoutContext('transit.exitStop'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        find.byType(TransitRadarScreen),
        findsNothing,
        reason: 'Nach der Entscheidung wird die Seite wirklich verlassen.',
      );
      expect(find.text('Startseite'), findsOneWidget);
      expect(
        aufbau.transit.stops,
        1,
        reason: 'Der Radar muss beim Verlassen gestoppt worden sein.',
      );
    });

    testWidgets('bei "weiterlaufen" wird verlassen, der Radar laeuft weiter', (
      tester,
    ) async {
      final aufbau = await zeigeRadar(tester);

      final navigator = Navigator.of(
        tester.element(find.byType(TransitRadarScreen)),
      );
      await navigator.maybePop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(
            TextButton,
            L10n.tWithoutContext('transit.exitKeep'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.byType(TransitRadarScreen), findsNothing);
      expect(
        aufbau.transit.state.active,
        isTrue,
        reason:
            'Der Radar läuft weiter - das 45-Minuten-Fenster endet '
            'von selbst.',
      );
    });
  });
}
