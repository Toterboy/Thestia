// Die Einstellungen: die Schalter, das Erscheinungsbild und das Konto.
//
// ANLASS (25.11.2026): Die Coverage-Messung zeigte für
// lib/screens/settings/settings_screen.dart 64 offene Zeilen - die
// Schalter, die Dialoge und die Versionsangabe.
//
// DER WEG: Der Bildschirm ist eine lange Liste - der Test benutzt einen
// hohen Bildschirm (3000 px), damit alle Einträge auf einmal gebaut
// werden. Die Versionsangaben bekommen ihre Ersatzteile.
//
// DER UMZUG (19.12.2026): Das Backup der Ende-zu-Ende-Identität ist
// unter Datenschutz & Account - die Tests dafür stehen in
// test/privacy/e2e_backup_test.dart.
//
// WAS HIER GEPRÜFT WIRD:
//   * die einzelnen Schalter werden wirklich gespeichert (nicht nur
//     angezeigt),
//   * das Erscheinungsbild und die Farbe lassen sich umstellen,
//   * die Versionsangabe steht da (der Support braucht sie),
//   * die Gefahrenzone steht hier nicht mehr (nur noch unter
//     Datenschutz & Account),
//   * der Zwei-Faktor-Stand steht an der Kachel.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/settings/settings_screen.dart';
import 'package:thestia/services/auth/mfa_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/widgets/settings/theme_picker.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Speicher im RAM - die Einstellungen werden daraus gelesen.
class _Speicher implements LocalStorage {
  final Map<String, String> _daten = <String, String>{};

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
class _Keystore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

void main() {
  late _Speicher speicher;
  late ProviderContainer container;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    // DIE VERSIONSANGABEN: Ohne den Ersatz wartet der Aufruf im Test
    // endlos - der Bildschirm bleibt beim Lade-Spinner.
    mockPackageInfo(version: '0.10.2', build: '58');
    // DIE VERSIONSANGABE VORAB: Der Bildschirm fragt sie über den
    // Plattform-Kanal ab. Holt man sie erst beim Aufbau, kommt die
    // Antwort im Test erst danach - und die Versionszeile fehlt.
    await PackageInfo.fromPlatform();
    // HIVE: der Abschnitt "Ende-zu-Ende-Verschlüsselung" liest die
    // gesicherten Schlüssel aus einer Hive-Box.
    final tempDir = await Directory.systemTemp.createTemp('thesia_settings2');
    Hive.init(tempDir.path);

    final server = FakeSupabaseServer(userId: 'ich');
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
  });

  tearDownAll(() async {
    await Hive.close();
  });

  setUp(() {
    speicher = _Speicher();
  });

  tearDown(() {
    container.dispose();
  });

  /// Pumpt eine feste Zahl von Frames.
  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Baut den Einstellungs-Bildschirm.
  ///
  /// [mitRouter] baut ihn in einem Router mit einer Startseite - so
  /// lässt sich der Zurück-Knopf prüfen.
  Future<ProviderContainer> zeigeScreen(
    WidgetTester tester, {
    bool mitRouter = false,
    MfaStatus? mfa,
  }) async {
    // GROSSER Bildschirm: die Liste ist lang. Mit einem hohen
    // Bildschirm baut sie mehr Einträge auf einmal - das Scrollen
    // durch die lange Liste wäre im Test zäh und fehleranfällig.
    await tester.binding.setSurfaceSize(const Size(390, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final secure = _Keystore();
    container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(speicher),
        secureProfileStoreProvider.overrideWithValue(secure),
        if (mfa != null) mfaStatusProvider.overrideWith((ref) => mfa),
        profileProvider.overrideWith((ref) {
          final notifier = ProfileNotifier(speicher, secure);
          notifier.setProfile(
            const UserProfile(id: 'ich', name: 'Lena', bio: ''),
          );
          return notifier;
        }),
      ],
    );

    if (mitRouter) {
      final router = GoRouter(
        initialLocation: AppRoutes.home,
        routes: [
          GoRoute(
            path: AppRoutes.home,
            builder: (context, state) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => context.push(AppRoutes.settings),
                  child: const Text('Startseite'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: AppRoutes.settings,
            builder: (context, state) => const SettingsScreen(),
          ),
          GoRoute(
            path: AppRoutes.login,
            builder: (context, state) =>
                const Scaffold(body: Center(child: Text('Login'))),
          ),
        ],
      );
      addTearDown(router.dispose);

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
      await tester.pump(const Duration(milliseconds: 400));
      // DER WEG ZU DEN EINSTELLUNGEN:
      await tester.tap(find.text('Startseite'));
      await pumpFrames(tester);
      return container;
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return container;
  }

  /// Scrollt zu einem Text (die Liste baut nur die sichtbaren Einträge).
  ///
  /// DER HINWEIS: "timedDrag" statt "drag". Ein einfacher Zug kommt
  /// erstaunlich wenig weiter - bei über 7000 Pixel Liste wäre der
  /// Eintrag am Ende nie erreicht worden.
  Future<void> scrolleZu(WidgetTester tester, String text) async {
    final ziel = find.text(text);
    for (var i = 0; i < 60 && ziel.evaluate().isEmpty; i++) {
      await tester.timedDrag(
        find.byType(Scrollable).first,
        const Offset(0, -300),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Wartet, bis der entprellte Server-Sync der UI-Einstellungen durch ist.
  ///
  /// DER HINWEIS: Das Schreiben zum Server ist entprellt (1,5 s). Ohne
  /// diese Wartezeit bleibt am Ende des Tests ein Timer übrig - der
  /// Test wäre dann rot, obwohl die App richtig arbeitet.
  Future<void> warteAufSync(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 1600));
    await pumpFrames(tester);
  }

  /// Tippt auf einen Schalter (an seinem Titel).
  Future<void> tippeSchalter(WidgetTester tester, String titel) async {
    await scrolleZu(tester, titel);
    final schalter = find.ancestor(
      of: find.text(titel),
      matching: find.byType(SwitchListTile),
    );
    expect(
      schalter,
      findsOneWidget,
      reason: 'Der Schalter $titel muss da sein.',
    );
    await tester.ensureVisible(schalter);
    await tester.pump();
    // DER SCHALTER SELBST: Der Titel kann am Rand liegen - der Schalter
    // ist das sichere Tippziel.
    final knopf = find.descendant(of: schalter, matching: find.byType(Switch));
    expect(knopf, findsOneWidget, reason: 'Der Schalter $titel muss da sein.');
    await tester.tap(knopf);
    await pumpFrames(tester);
    await warteAufSync(tester);
  }

  // DIESE GRUPPE STEHT VORN (25.11.2026): Die Versionsangaben kommen
  // über den Plattform-Kanal - die Antwort kommt erst nach dem
  // Bildaufbau. Der Bildschirm fragt sie nur EINMAL (der Wert ändert
  // sich während der Sitzung nicht). Steht dieser Test nicht an
  // erster Stelle, ist die Abfrage schon im ersten Test gelaufen und
  // die Antwort kommt dann nicht mehr an.
  group('Die Versionsangabe', () {
    testWidgets('die Version und der Build stehen da', (tester) async {
      await zeigeScreen(tester);

      // DIE VERSION STEHT GANZ UNTEN: Der Bildschirm ist sehr lang,
      // also wird Stück für Stück gescrollt.
      for (var i = 0; i < 40; i++) {
        if (find.textContaining('Version 0.10.2').evaluate().isNotEmpty) break;
        await tester.timedDrag(
          find.byType(Scrollable).first,
          const Offset(0, -600),
          const Duration(milliseconds: 200),
        );
        await tester.pump(const Duration(milliseconds: 120));
      }
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('Version 0.10.2'),
        findsOneWidget,
        reason:
            'Ohne die Versionsangabe kann der Support nicht sagen, welche '
            'Fassung der Nutzer hat.',
      );
    });
  });

  group('Die Schalter', () {
    testWidgets('der Schalter fuer Nachrichten wird gespeichert', (
      tester,
    ) async {
      await zeigeScreen(tester);

      final vorher = container.read(settingsProvider).notifyMessages;
      await tippeSchalter(
        tester,
        L10n.tWithoutContext('settings.notifyMessages'),
      );

      expect(
        container.read(settingsProvider).notifyMessages,
        isNot(vorher),
        reason:
            'Der Schalter muss das Speichern ausloesen - sonst glaubt der '
            'Nutzer, die Benachrichtigungen waeren aus, und sie kommen '
            'trotzdem.',
      );
    });

    testWidgets('der Schalter fuer die Dating Hour wird gespeichert', (
      tester,
    ) async {
      await zeigeScreen(tester);

      final vorher = container.read(settingsProvider).notifyDatingHour;
      await tippeSchalter(
        tester,
        L10n.tWithoutContext('settings.notifyDatingHour'),
      );

      expect(container.read(settingsProvider).notifyDatingHour, isNot(vorher));
    });

    testWidgets('der Schalter fuer unscharfe Bilder wird gespeichert', (
      tester,
    ) async {
      await zeigeScreen(tester);

      final vorher = container.read(settingsProvider).blurChatImages;
      await tippeSchalter(tester, L10n.tWithoutContext('settings.blur'));

      expect(container.read(settingsProvider).blurChatImages, isNot(vorher));
    });
  });

  group('Das Erscheinungsbild', () {
    testWidgets('"Hell" stellt das Erscheinungsbild um', (tester) async {
      await zeigeScreen(tester);

      await scrolleZu(tester, L10n.tWithoutContext('settings.appearance'));

      // DER KNOPF "HELL": Das Symbol des hellen Modus.
      final symbol = find.byIcon(Icons.light_mode_outlined);
      expect(symbol, findsOneWidget, reason: 'Der Modus "Hell" muss da sein.');
      final segment = find.ancestor(of: symbol, matching: find.byType(InkWell));
      await tester.ensureVisible(segment);
      await tester.pump();
      await tester.tap(segment);
      await pumpFrames(tester);
      await warteAufSync(tester);

      expect(
        container.read(settingsProvider).useDarkMode,
        isFalse,
        reason:
            'Der Nutzer will ein helles Bild - das muss gespeichert '
            'werden, sonst ist es beim naechsten Start weg.',
      );
    });

    testWidgets('die Farbe laesst sich waehlen', (tester) async {
      await zeigeScreen(tester);

      await scrolleZu(tester, L10n.tWithoutContext('settings.colors'));

      // DIE FARBFELDER: Der zweite Kreis ist eine andere Farbe.
      final circles = find.descendant(
        of: find.byType(ThemePicker),
        matching: find.byType(InkWell),
      );
      expect(circles, findsWidgets, reason: 'Die Farben muessen da sein.');
      await tester.ensureVisible(circles.at(1));
      await tester.pump();
      await tester.tap(circles.at(1));
      await pumpFrames(tester);

      expect(
        container.read(settingsProvider).themeName,
        isNot('classic'),
        reason: 'Die gewaehlte Farbe muss gespeichert werden.',
      );
    });
  });

  group('Das Konto', () {
    testWidgets('die Gefahrenzone steht hier nicht mehr', (tester) async {
      await zeigeScreen(tester);

      // UMBEZUG (19.12.2026, NUTZERWUNSCH): "Die Gefahrenzone aus den
      // normalen Einstellungen raus - 'Abmelden' ist der letzte
      // Button, darunter nur noch die Version. Die Gefahrenzone kommt
      // unter Datenschutz -> Account." Das Nachfragen beim Löschen ist
      // dort geprüft (test/settings/gefahrenzone_test.dart und
      // test/privacy/delete_account_flow_test.dart).
      await scrolleZu(tester, L10n.tWithoutContext('settings.logout'));
      expect(
        find.text(L10n.tWithoutContext('privacy.dangerZone')),
        findsNothing,
        reason: 'Die Gefahrenzone lebt nur noch im Datenschutz-Bereich.',
      );
      expect(
        find.text(L10n.tWithoutContext('privacy.deleteAccount')),
        findsNothing,
      );
    });
  });

  group('Der Zwei-Faktor', () {
    testWidgets('die Kachel sagt, dass er aktiv ist', (tester) async {
      await zeigeScreen(
        tester,
        mfa: const MfaStatus(
          currentAal: 'aal2',
          hasVerifiedFactors: true,
          hasAnyFactor: true,
          loaded: true,
        ),
      );

      expect(
        find.text(L10n.tWithoutContext('settings.twoFactorActive')),
        findsOneWidget,
        reason:
            'Nach dem Einrichten muss die Kachel den Stand zeigen - sonst '
            'wuerde der Nutzer denken, es sei nichts passiert.',
      );
    });
  });

  group('Das Zurueck', () {
    testWidgets('der Zurueck-Knopf geht zurueck', (tester) async {
      await zeigeScreen(tester, mitRouter: true);

      expect(tester.takeException(), isNull);
      expect(find.byType(SettingsScreen), findsOneWidget);

      await tester.tap(find.byTooltip(L10n.tWithoutContext('common.back')));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text('Startseite'),
        findsOneWidget,
        reason:
            'Der Zurueck-Knopf muss zum aufrufenden Screen zurueck - sonst '
            'ist der Nutzer im Bildschirm gefangen.',
      );
    });
  });
}
