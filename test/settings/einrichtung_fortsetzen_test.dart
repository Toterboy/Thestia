// Die Kachel "Einrichtung fortsetzen" (BEFUND 20.12.2026).
//
// DIE LÜCKE: Wer die Einrichtung "später" verlassen hat, fand den Weg
// zurück nur über die Einstellungen - die Kachel dafür war aber nie
// getestet. Sichtbarkeits-Regel und Navigation sind genau die Stellen,
// an denen ein Ausweg zur Sackgasse wird.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Kachel erscheint NUR bei "später verlassen" und offenem
//     Einrichtungs-Stand,
//   * nach abgeschlossener Einrichtung ist sie weg,
//   * ein Tipp nimmt die Einrichtung wieder auf (Flag wird zurück-
//     gesetzt) und öffnet die Einrichtung.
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
import 'package:thestia/screens/settings/settings_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Speicher im RAM.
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
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockPackageInfo();
    final tempDir = await Directory.systemTemp.createTemp(
      'thesia_einrichtung_fortsetzen',
    );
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

  /// Baut die Einstellungen mit Router und stellt die Flags ein.
  ///
  /// [spaeterVerlassen] = die Einrichtung wurde "später" zugeklappt,
  /// [einrichtungFertig] = die einmaligen Einstellungen sind erledigt.
  Future<ProviderContainer> zeigeScreen(
    WidgetTester tester, {
    required bool spaeterVerlassen,
    required bool einrichtungFertig,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final speicher = _Speicher();
    final secure = _Keystore();
    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(speicher),
        secureProfileStoreProvider.overrideWithValue(secure),
        profileProvider.overrideWith((ref) {
          final notifier = ProfileNotifier(speicher, secure);
          notifier.setProfile(
            const UserProfile(id: 'ich', name: 'Lena', bio: ''),
          );
          return notifier;
        }),
      ],
    );
    addTearDown(container.dispose);

    if (spaeterVerlassen) {
      await container.read(settingsProvider.notifier).setupAufspaeter();
    }
    if (einrichtungFertig) {
      await container.read(settingsProvider.notifier).completeOneTimeSettings();
    }

    final router = GoRouter(
      initialLocation: AppRoutes.settings,
      routes: [
        GoRoute(
          path: AppRoutes.settings,
          builder: (context, state) => const SettingsScreen(),
        ),
        GoRoute(
          path: AppRoutes.settingsPrivacyOnce,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Einrichtung'))),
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
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    return container;
  }

  group('Die Kachel "Einrichtung fortsetzen"', () {
    testWidgets('sie erscheint bei zurueckgelegter Einrichtung', (
      tester,
    ) async {
      await zeigeScreen(
        tester,
        spaeterVerlassen: true,
        einrichtungFertig: false,
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('settings.resumeSetup')),
        findsWidgets,
        reason:
            'Wer die Einrichtung "spaeter" verlassen hat, braucht den '
            'Weg zurueck - sonst ist der Ausstieg eine Sackgasse.',
      );
    });

    testWidgets('nach abgeschlossener Einrichtung ist sie weg', (tester) async {
      await zeigeScreen(
        tester,
        spaeterVerlassen: true,
        einrichtungFertig: true,
      );

      expect(
        find.text(L10n.tWithoutContext('settings.resumeSetup')),
        findsNothing,
        reason: 'Eine erledigte Einrichtung wird nicht wieder angeboten.',
      );
    });

    testWidgets('ohne zurueckgelegte Einrichtung ist sie weg', (tester) async {
      await zeigeScreen(
        tester,
        spaeterVerlassen: false,
        einrichtungFertig: false,
      );

      expect(
        find.text(L10n.tWithoutContext('settings.resumeSetup')),
        findsNothing,
      );
    });

    testWidgets('ein Tipp nimmt die Einrichtung wieder auf', (tester) async {
      final container = await zeigeScreen(
        tester,
        spaeterVerlassen: true,
        einrichtungFertig: false,
      );

      await tester.tap(
        find.widgetWithText(
          ListTile,
          L10n.tWithoutContext('settings.resumeSetup'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        container.read(settingsProvider).setupSpaeter,
        isFalse,
        reason:
            'Das Flag muss zurueckgesetzt werden - sonst zwingt der '
            'Router beim naechsten Start wieder in die Einrichtung.',
      );
      expect(
        find.text('Einrichtung'),
        findsOneWidget,
        reason: 'Die Kachel oeffnet die Einrichtung.',
      );
    });
  });
}
