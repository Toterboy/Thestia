// Die Ersteinrichtung: Sichtbarkeit, Erscheinungsbild, Farbschema,
// Zwei-Faktor.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für die
// Einstellungs-Seite der Ersteinrichtung offene Zeilen - die Auswahl
// der Sichtbarkeit, der Modus des Erscheinungsbildes (hell, dunkel,
// System), die Wahl des Farbschemas und der Weg zur
// Zwei-Faktor-Einrichtung.
//
// DER GRUND: Diese Auswahl wird GESPEICHERT - wer in der Einrichtung
// "dunkel" wählt und nach dem Start wieder auf Hell zurückspringt,
// dem ist die Wahl abhandengekommen. Und die Sichtbarkeit entscheidet,
// ob das Profil überhaupt gesehen wird - sie darf nicht still am
// Auswahl-Knopf vorbeigehen.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Sichtbarkeit wird übernommen,
//   * der Modus (hell / dunkel / System) wird übernommen - auch die
//     Rückkehr zu "System",
//   * das Farbschema wird übernommen,
//   * die Zwei-Faktor-Einrichtung ist von hier erreichbar.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/profile_visibility.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/onboarding/settings_privacy_once_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Speicher im RAM (mit einem Anfangsstand für die Einstellungen).
class _FakeLocalStorage implements LocalStorage {
  _FakeLocalStorage([String? einstellungen]) {
    if (einstellungen != null) _daten['app_settings'] = einstellungen;
  }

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
class _FakeSecureProfileStore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockAufnahme();
    mockZeitzone();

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

    final tempDir = await Directory.systemTemp.createTemp(
      'thesia_rest_ansicht',
    );
    Hive.init(tempDir.path);
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  tearDownAll(() async {
    await Hive.close();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    mockKeystore();
  });

  /// Baut die Ersteinrichtung (mit einem Anfangsstand der Einstellungen).
  Future<ProviderContainer> zeigeEinrichtung(
    WidgetTester tester, {
    String einstellungen = '{}',
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/einrichtung',
      routes: [
        GoRoute(
          path: '/einrichtung',
          builder: (context, state) => const SettingsPrivacyOnceScreen(),
        ),
        GoRoute(
          path: AppRoutes.mfaSetup,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('ZWEI-FAKTOR'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    final container = ProviderContainer(
      overrides: [
        localStorageProvider.overrideWithValue(
          _FakeLocalStorage(einstellungen),
        ),
        secureProfileStoreProvider.overrideWithValue(_FakeSecureProfileStore()),
        profileProvider.overrideWith((ref) {
          final notifier = ProfileNotifier(
            ref.watch(localStorageProvider),
            ref.watch(secureProfileStoreProvider),
          );
          notifier.setProfile(
            const UserProfile(id: 'ich', name: 'Lena', bio: ''),
          );
          return notifier;
        }),
      ],
    );
    addTearDown(container.dispose);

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
    await container.read(settingsProvider.notifier).whenLoaded();
    return container;
  }

  /// Blättert einen Schritt weiter.
  Future<void> weiter(WidgetTester tester) async {
    await tester.tap(find.text(L10n.tWithoutContext('onb.next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
  }

  /// Blättert bis zum Schritt [nummer] (1-basiert wie die Anzeige).
  Future<void> bisSchritt(WidgetTester tester, int nummer) async {
    await weiter(tester);
    await tester.enterText(
      find.byType(TextFormField).first,
      'Ich mag lange Spaziergänge.',
    );
    await tester.pump();
    final chip = find.widgetWithText(FilterChip, 'Sport');
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await tester.pump();
    for (var i = 2; i < nummer; i++) {
      await weiter(tester);
    }
  }

  /// Tippt ein Element (mit Sichtbarmachen).
  Future<void> tippe(WidgetTester tester, Finder ziel) async {
    await tester.ensureVisible(ziel);
    await tester.pump();
    await tester.tap(ziel);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('Die Sichtbarkeit', () {
    testWidgets('wird übernommen', (tester) async {
      final container = await zeigeEinrichtung(tester);
      await bisSchritt(tester, 7);

      // DIE ZWEITE OPTION: Die erste ist der voreingestellte Zustand.
      final zweite = ProfileVisibility.values[1];
      await tippe(tester, find.text(L10n.tWithoutContext(zweite.labelKey)));

      // DER SERVER-SYNC ist entprellt (ein Timer) - er muss
      // ablaufen dürfen, bevor der Test endet.
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        await tester.pump(const Duration(seconds: 1));
      }

      expect(tester.takeException(), isNull);
      expect(
        container.read(settingsProvider).profileVisibility,
        zweite,
        reason:
            'Die gewählte Sichtbarkeit wird gespeichert - sie '
            'entscheidet, ob das Profil gesehen wird.',
      );
    });
  });

  group('Das Erscheinungsbild', () {
    testWidgets('dunkel und zurück zu System werden übernommen', (
      tester,
    ) async {
      // DER ANFANGSSTAND: bereits entschieden (nicht "System") - sonst
      // wäre die Anzeige der Wahl nicht ausgedrückt.
      final container = await zeigeEinrichtung(
        tester,
        einstellungen: '{"useDarkMode": false}',
      );
      await bisSchritt(tester, 7);

      await tippe(tester, find.text(L10n.tWithoutContext('appearance.dark')));
      expect(
        container.read(settingsProvider).useDarkMode,
        isTrue,
        reason: 'Die Wahl "dunkel" wird gespeichert.',
      );

      await tippe(tester, find.text(L10n.tWithoutContext('appearance.light')));
      expect(container.read(settingsProvider).useDarkMode, isFalse);

      // UND ZURÜCK: "System" hebt die Entscheidung auf - die App folgt
      // wieder dem Gerät.
      await tippe(tester, find.text(L10n.tWithoutContext('appearance.system')));
      expect(
        container.read(settingsProvider).useDarkMode,
        isNull,
        reason: '"System" darf nicht als "hell" gespeichert werden.',
      );
    });
  });

  group('Das Farbschema', () {
    testWidgets('wird übernommen', (tester) async {
      final container = await zeigeEinrichtung(tester);
      await bisSchritt(tester, 7);

      await tippe(tester, find.text('Ozean'));

      expect(tester.takeException(), isNull);
      expect(
        container.read(settingsProvider).themeName,
        'ocean',
        reason:
            'Das gewählte Farbschema wird gespeichert - sonst steht '
            'nach dem Start wieder das voreingestellte da.',
      );
    });
  });

  group('Die Zwei-Faktor-Einrichtung', () {
    testWidgets('ist von hier erreichbar', (tester) async {
      await zeigeEinrichtung(tester);
      await bisSchritt(tester, 9);

      await tippe(tester, find.text(L10n.tWithoutContext('setupp.mfaStart')));

      expect(tester.takeException(), isNull);
      expect(
        find.text('ZWEI-FAKTOR'),
        findsOneWidget,
        reason:
            'Der Weg zur Zwei-Faktor-Einrichtung muss von hier '
            'erreichbar sein.',
      );
    });
  });
}
