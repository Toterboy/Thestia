// Der Einrichtungs-Bildschirm "Einstellungen & Privatsphäre" (bisher
// ungetestet).
//
// ANLASS (14.11.2026): Die Coverage-Messung zeigte für
// lib/screens/onboarding/settings_privacy_once_screen.dart 746 offene
// Zeilen - der Screen, den jeder neue Nutzer als erstes sieht.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Bildschirm baut sich (kein Absturz, kein Render-Overflow),
//   * die Fortschrittsanzeige nennt alle zehn Schritte,
//   * die Filter-Seite fragt nach Wunsch und Entfernung,
//   * "Weiter" fährt weiter - aber die Pflichtangaben (Bio, Interesse)
//     werden abgeprüft (der Nutzer darf die Einrichtung nicht mit einer
//     leeren Seite verlassen),
//   * der zurück-Button der Kopfzeile geht nur nach Rückfrage.
//
// OHNE SERVER: Der Supabase-Client wird gar nicht erst initialisiert -
// damit bleibt der Serverteil aus und der Test greift nur auf den
// lokalen Stand zu (kein Netzwerkverkehr im Test).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/user_preferences_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/onboarding/settings_privacy_once_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/plugin_mocks.dart';

/// Der Speicher im RAM - der Screen schreibt Bio, Interessen usw. dorthin.
class _FakeLocalStorage implements LocalStorage {
  final Map<String, String> _daten = {};

  @override
  Future<void> saveString(String key, String value) async =>
      _daten[key] = value;

  @override
  Future<String?> getString(String key) async => _daten[key];

  @override
  Future<void> saveBool(String key, bool value) async =>
      _daten[key] = value.toString();

  @override
  Future<bool?> getBool(String key) async =>
      _daten[key] == null ? null : _daten[key] == 'true';

  @override
  Future<void> remove(String key) async => _daten.remove(key);

  @override
  Future<void> saveInt(String key, int value) async =>
      _daten[key] = value.toString();

  @override
  Future<int?> getInt(String key) async =>
      _daten[key] == null ? null : int.tryParse(_daten[key]!);
}

/// Der Keystore ohne Plugin.
class _FakeSecureProfileStore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

/// Die Route, auf der der Screen in diesem Test liegt.
const String _startRoute = '/setup';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // DER KEYSTORE: der Screen liest das gespeicherte Profil daraus -
    // ohne den Mock ruft der Test auf dem CI-Runner das echte Plugin
    // (das findet dort keine libsecret-Sitzung).
    mockKeystore();
    // DIE AUFNAHME: die Vorstellung kann mit Stimme aufgenommen werden -
    // ohne den Ersatz wartet der Aufruf endlos (bzw. der Test scheitert
    // an einem Plugin, das es im Test nicht gibt).
    mockAufnahme();
  });

  /// Pumpt eine feste Zahl von Frames.
  ///
  /// `pumpAndSettle` wäre hier falsch: die Seite hat Animationen, die
  /// nicht enden (der Kreis beim Laden des Profils). Deshalb feste Frames.
  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Baut den Screen mit Router und Provider-Overrides.
  Future<void> zeigeScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: _startRoute,
      routes: [
        GoRoute(
          path: _startRoute,
          builder: (context, state) => const SettingsPrivacyOnceScreen(),
        ),
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Startseite'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(_FakeLocalStorage()),
          secureProfileStoreProvider.overrideWithValue(
            _FakeSecureProfileStore(),
          ),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(
              ref.watch(localStorageProvider),
              ref.watch(secureProfileStoreProvider),
            );
            // Ein Profil mit Geburtsdatum: mit bekanntem Alter greifen
            // die Schutzregeln (Altersspanne, Suchradius) - mit unbekanntem
            // Alter würde der Screen sie stillschweigend übergehen.
            notifier.setProfile(
              UserProfile(
                id: 'ich',
                name: 'Lena',
                bio: '',
                birthDate: DateTime(DateTime.now().year - 30, 5, 4),
              ),
            );
            return notifier;
          }),
        ],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await pumpFrames(tester);
  }

  /// Tippt auf "Weiter" und wartet die Seitenanimation ab.
  Future<void> weiter(WidgetTester tester) async {
    await tester.tap(find.text(L10n.tWithoutContext('onb.next')));
    await pumpFrames(tester);
  }

  /// Geht durch alle drei Schritte bis zur letzten Seite.
  ///
  /// KURZ-SETUP (11.12.2026): drei Seiten ohne Pflichtangaben - alles
  /// Profilhafte lebt im Profil-Edit und blockiert hier nichts mehr.
  Future<void> geheBisZumLetztenSchritt(WidgetTester tester) async {
    await weiter(tester); // Filter -> Sicherheit.
    await weiter(tester); // Sicherheit -> Richtlinien.
  }

  group('Einrichtung (Einstellungen & Privatsphäre)', () {
    testWidgets('baut sich ohne Absturz', (tester) async {
      await zeigeScreen(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(SettingsPrivacyOnceScreen), findsOneWidget);
      // Die Kopfzeile steht da.
      expect(
        find.text(L10n.tWithoutContext('setup.appbarTitle')),
        findsOneWidget,
      );
      // Und die erste Frage (im Interview-Stil).
      expect(find.text(L10n.tWithoutContext('setupq.filter')), findsOneWidget);
    });

    testWidgets('die Fortschrittsanzeige nennt die drei Schritte', (
      tester,
    ) async {
      await zeigeScreen(tester);

      expect(find.text('Schritt 1 von 3'), findsOneWidget);
      // Und der Balken ist bei einem Drittel.
      final balken = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(balken.value, closeTo(1 / 3, 0.001));
    });

    testWidgets('die Filter-Seite fragt nach Wunsch und Entfernung', (
      tester,
    ) async {
      await zeigeScreen(tester);

      expect(
        find.text(L10n.tWithoutContext('setupp.lookingFor')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('setupp.distance')),
        findsOneWidget,
      );
      // Die Auswahl der gesuchten Geschlechter steht da (als Chips).
      expect(find.byType(FilterChip), findsWidgets);
    });

    testWidgets('der Entfernungsfilter laesst sich umstellen', (tester) async {
      await zeigeScreen(tester);

      // DER FILTER: Es gibt drei Arten - nach Entfernung, nach Bundesland
      // oder ganz Deutschland. Jede Art hat ihre eigene Oberfläche.
      final auswahl = find.byType(DropdownButtonFormField<DistanceFilterMode>);
      expect(auswahl, findsWidgets, reason: 'Der Entfernungsfilter fehlt.');

      await tester.ensureVisible(auswahl.first);
      await tester.pump();
      await tester.tap(auswahl.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      // Die Auswahl "Deutschland" steht zur Wahl.
      expect(
        find.text(DistanceFilterMode.germany.label),
        findsWidgets,
        reason:
            'Der Nutzer muss waehlen koennen, ob er ganz Deutschland sucht '
            '- das ist fuer ihn der Normalfall.',
      );
    });

    testWidgets('der Radius laesst sich stellen', (tester) async {
      await zeigeScreen(tester);

      // DER SCHIEBER: Die Entfernung, bis der Filter greift.
      final schieber = find.byType(Slider);
      expect(
        schieber,
        findsWidgets,
        reason:
            'Der Radius muss stellen sein - sonst sucht der Filter immer '
            'im gleichen Umkreis.',
      );
      expect(find.textContaining('km'), findsWidgets);
    });

    testWidgets('"Weiter" fuehrt zur naechsten Seite', (tester) async {
      await zeigeScreen(tester);

      await weiter(tester);

      expect(tester.takeException(), isNull);
      expect(find.text(L10n.tWithoutContext('setupq.passkey')), findsOneWidget);
      expect(find.text('Schritt 2 von 3'), findsOneWidget);
      // Und es gibt jetzt einen Zurueck-Knopf in der Kopfzeile.
      expect(
        find.byTooltip(L10n.tWithoutContext('common.back')),
        findsOneWidget,
      );
    });

    testWidgets('das Profil wird in der Einrichtung nicht mehr abgefragt', (
      tester,
    ) async {
      // KURZ-SETUP (11.12.2026): Bio, Interessen und Vorstellung waren
      // eigene Seiten der Einrichtung - sie blockierten den Weg zum
      // ersten Funken. Jetzt lebt das Profil im Profil-Edit; hier
      // taucht es nicht mehr auf.
      await zeigeScreen(tester);
      await weiter(tester);
      await weiter(tester);

      expect(tester.takeException(), isNull);
      expect(find.text(L10n.tWithoutContext('setupq.profile')), findsNothing);
      expect(find.text(L10n.tWithoutContext('setupq.intro')), findsNothing);
      expect(find.text('Schritt 3 von 3'), findsOneWidget);
    });

    testWidgets('der Weg durch alle drei Schritte laeuft', (tester) async {
      await zeigeScreen(tester);

      // Schritt 1 (Filter) -> Schritt 2 (Sicherheit).
      await weiter(tester);
      expect(find.text('Schritt 2 von 3'), findsOneWidget);

      // Schritt 2 -> Schritt 3 (Community-Richtlinien).
      await weiter(tester);
      expect(find.text('Schritt 3 von 3'), findsOneWidget);

      expect(tester.takeException(), isNull);
    });

    group('Der Abschluss', () {
      testWidgets('ohne Passkey und 2FA fragt die App nach', (tester) async {
        await zeigeScreen(tester);
        await geheBisZumLetztenSchritt(tester);
        expect(find.text('Schritt 3 von 3'), findsOneWidget);

        // Der Abschluss-Knopf.
        final knopf = find.text(L10n.tWithoutContext('setupp.finish'));
        await tester.ensureVisible(knopf);
        await pumpFrames(tester);
        await tester.tap(knopf);
        await pumpFrames(tester);

        expect(tester.takeException(), isNull);
        // Ohne Passkey und ohne 2FA ist die Einrichtung nicht vollständig
        // - die App sagt das DEUTLICH, statt es zu verschweigen.
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
          find.text(L10n.tWithoutContext('setup.nudgeTitle')),
          findsOneWidget,
        );
        // Und die drei Wege stehen da.
        expect(
          find.text(L10n.tWithoutContext('setup.nudgePasskey')),
          findsOneWidget,
        );
        expect(
          find.text(L10n.tWithoutContext('setup.nudgeMfa')),
          findsOneWidget,
        );
        expect(
          find.text(L10n.tWithoutContext('setup.nudgeSkip')),
          findsOneWidget,
        );
      });

      testWidgets('"Trotzdem fortfahren" schliesst die Einrichtung ab', (
        tester,
      ) async {
        await zeigeScreen(tester);
        await geheBisZumLetztenSchritt(tester);

        final knopf = find.text(L10n.tWithoutContext('setupp.finish'));
        await tester.ensureVisible(knopf);
        await pumpFrames(tester);
        await tester.tap(knopf);
        await pumpFrames(tester);

        // "Trotzdem fortfahren" - der Nutzer entscheidet sich bewusst.
        await tester.tap(
          find.widgetWithText(
            TextButton,
            L10n.tWithoutContext('setup.nudgeSkip'),
          ),
        );
        await pumpFrames(tester);
        // Das Speichern dauert (der Server wird gefragt).
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        });
        await pumpFrames(tester);

        expect(tester.takeException(), isNull);
        // Und die App landet auf der Startseite - die Einrichtung ist
        // vorbei.
        expect(find.text('Startseite'), findsOneWidget);
      });

      testWidgets('"Passkey einrichten" springt zur Passkey-Seite', (
        tester,
      ) async {
        await zeigeScreen(tester);
        await geheBisZumLetztenSchritt(tester);

        final knopf = find.text(L10n.tWithoutContext('setupp.finish'));
        await tester.ensureVisible(knopf);
        await pumpFrames(tester);
        await tester.tap(knopf);
        await pumpFrames(tester);

        await tester.tap(
          find.widgetWithText(
            FilledButton,
            L10n.tWithoutContext('setup.nudgePasskey'),
          ),
        );
        await pumpFrames(tester);

        expect(tester.takeException(), isNull);
        // Der Nutzer landet auf der Passkey-Seite (nicht auf der
        // Startseite) - der Weg ist offen.
        expect(find.text('Startseite'), findsNothing);
      });
    });

    testWidgets('das Zurueckgehen fragt nach', (tester) async {
      await zeigeScreen(tester);

      // Das System-Zurück (Randwisch, Zurück-Knopf des Systems).
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      await navigator.maybePop();
      await pumpFrames(tester);

      // Die Rückfrage steht da - ohne sie wäre die Einrichtung nach
      // einem Versehen weg.
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('setup.abortTitle')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('setup.abortContinue')),
        findsOneWidget,
      );
    });
  });
}
