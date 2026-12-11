// Die Ersteinrichtung: der Weg zur Zwei-Faktor-Einrichtung.
//
// KURZ-SETUP (11.12.2026): Sichtbarkeit, Erscheinungsbild und
// Farbschema waren eigene Seiten der Einrichtung - sie leben jetzt
// in den Einstellungen. Hier bleibt geprüft, dass die
// Zwei-Faktor-Einrichtung von der Sicherheits-Seite erreichbar ist.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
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
  /// Blättert bis zum Schritt [nummer] (1-basiert wie die Anzeige).
  Future<void> bisSchritt(WidgetTester tester, int nummer) async {
    for (var i = 1; i < nummer; i++) {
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

  // KURZ-SETUP (11.12.2026): Sichtbarkeit, Erscheinungsbild und
  // Farbschema werden in der Einrichtung nicht mehr abgefragt - sie
  // stehen in den Einstellungen und sind dort gedeckelt
  // (settings_screen_zustaende_test).

  group('Die Zwei-Faktor-Einrichtung', () {
    testWidgets('ist von hier erreichbar', (tester) async {
      await zeigeEinrichtung(tester);
      await bisSchritt(tester, 2);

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
