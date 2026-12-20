// Der Alters-Filter in den Einstellungen (BEFUND 20.12.2026).
//
// DER FEHLER: Fehlte das Geburtsdatum (Profil noch nicht geladen),
// griff die Alters-Korrektur mit dem Ersatz-Alter 16 an und SCHRIEB
// das Ergebnis persistent - der gespeicherte Filter eines Erwachsenen
// (z. B. 25-40) wurde dabei dauerhaft auf den Minderjährigen-Bereich
// geklemmt und war unwiederbringlich weg. Die Korrektur darf nur bei
// BEKANNTEM Alter zuschlagen.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Alter bleibt der gespeicherte Filter unangetastet,
//   * mit bekanntem Alter wird die Spanne weiterhin geklemmt
//     (die Sicherheitsregel bleibt wirksam).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/screens/settings/settings_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/utils/location/age_safety_rules.dart';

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
      'thesia_altersfilter',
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

  /// Baut die Einstellungen mit dem angegebenen Profil und gibt den
  /// Container zurück.
  Future<ProviderContainer> zeigeScreen(
    WidgetTester tester, {
    required UserProfile profil,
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
          notifier.setProfile(profil);
          return notifier;
        }),
      ],
    );
    addTearDown(container.dispose);

    // Der gespeicherte Filter eines Erwachsenen.
    await container.read(settingsProvider.notifier).setAgeRange(25, 40);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    return container;
  }

  group('Der Alters-Filter', () {
    testWidgets('ohne Geburtsdatum bleibt der gespeicherte Filter erhalten', (
      tester,
    ) async {
      final container = await zeigeScreen(
        tester,
        profil: const UserProfile(id: 'ich', name: 'Lena', bio: ''),
      );

      final settings = container.read(settingsProvider);
      expect(
        settings.ageRangeMin,
        25,
        reason:
            'BEFUND 20.12.2026: ohne Alter klammerte die Korrektur mit '
            'dem Ersatz-Alter 16 und schrieb das dauerhaft fest - der '
            'Filter des Nutzers war danach weg.',
      );
      expect(settings.ageRangeMax, 40);
    });

    testWidgets('mit bekanntem Alter wird die Spanne weiterhin geklemmt', (
      tester,
    ) async {
      final container = await zeigeScreen(
        tester,
        profil: UserProfile(
          id: 'ich',
          name: 'Lena',
          bio: '',
          birthDate: DateTime(2010, 6, 15), // 16 Jahre
        ),
      );

      final settings = container.read(settingsProvider);
      final (erlaubtMin, erlaubtMax) = AgeSafetyRules.clampFilterAge(
        viewerAge: 16,
        filterMin: 25,
        filterMax: 40,
      );
      expect(
        settings.ageRangeMin,
        erlaubtMin,
        reason:
            'Die Alterssicherheit bleibt wirksam: bei BEKANNTEM Alter '
            'wird die Spanne auf den erlaubten Bereich geklemmt.',
      );
      expect(settings.ageRangeMax, erlaubtMax);
    });
  });
}
