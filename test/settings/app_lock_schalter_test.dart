// Der App-Lock-Schalter (BEFUND 20.12.2026).
//
// DIE LÜCKE: "App beim Öffnen entsperren" (Nutzerwunsch 15.12.2026)
// war nur über den Entsperren-Screen indirekt getestet - der Schalter
// in den Einstellungen selbst, seine Speicherung und die Zusage
// "nicht mitten in der Sitzung aussperren" waren nie geprüft. Dazu
// kam das Lade-Rennen beim Start: wer den Schalter umschaltet, bevor
// das Laden fertig ist, darf vom später eintreffenden Lade-Ergebnis
// nicht überschrieben werden.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Schalter steht in den Einstellungen,
//   * umschalten speichert die Wahl,
//   * die laufende Sitzung wird NICHT gesperrt,
//   * eine bewusste Wahl überlebt ein spätes Lade-Ergebnis.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/auth/app_lock_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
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

/// Ein Speicher, dessen ERSTE Lese-Antwort der Test aufhaelt
/// (Lade-Rennen), spätere lesen normal aus dem RAM.
class _LangsamerSpeicher implements LocalStorage {
  final Map<String, String> _daten = <String, String>{};
  final Completer<bool?> antwort = Completer<bool?>();
  bool _ersteAbfrage = true;

  @override
  Future<void> saveString(String key, String value) async =>
      _daten[key] = value;

  @override
  Future<String?> getString(String key) async => _daten[key];

  @override
  Future<void> saveBool(String key, bool value) async =>
      _daten[key] = value.toString();

  @override
  Future<bool?> getBool(String key) {
    if (_ersteAbfrage) {
      _ersteAbfrage = false;
      return antwort.future;
    }
    return Future.value(_daten[key] == null ? null : _daten[key] == 'true');
  }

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
    final tempDir = await Directory.systemTemp.createTemp('thesia_applock');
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

  group('Der Schalter in den Einstellungen', () {
    testWidgets('umschalten speichert und sperrt die Sitzung nicht aus', (
      tester,
    ) async {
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

      // DER SCHALTER: Die Kachel steht in den Einstellungen.
      final schalter = find.widgetWithText(
        SwitchListTile,
        L10n.tWithoutContext('settings.appLock'),
      );
      expect(
        schalter,
        findsOneWidget,
        reason: 'Der App-Lock muss in den Einstellungen schaltbar sein.',
      );

      await tester.tap(schalter);
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(
        await speicher.getBool(appLockEinstellungKey),
        isTrue,
        reason:
            'Die Wahl muss gespeichert werden (gilt ab dem naechsten Start).',
      );
      expect(
        container.read(appEntsperrtProvider),
        isTrue,
        reason:
            'Nicht mitten in der Sitzung aussperren: der Schutz gilt erst '
            'ab dem naechsten App-Start.',
      );
      expect(container.read(appLockEinstellungProvider), isTrue);
    });
  });

  group('Das Lade-Rennen beim Start', () {
    test('eine bewusste Wahl ueberlebt das spaete Lade-Ergebnis', () async {
      final speicher = _LangsamerSpeicher();
      final notifier = AppLockEinstellung(speicher);
      addTearDown(notifier.dispose);

      // Der Nutzer schaltet um, BEVOR das Laden fertig ist.
      await notifier.setze(true);
      // Jetzt kommt das Lade-Ergebnis (alter Stand: aus).
      speicher.antwort.complete(false);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(
        notifier.state,
        isTrue,
        reason:
            'Wer den Schalter bewusst umgeschaltet hat, darf vom spaeter '
            'eintreffenden Lade-Ergebnis nicht ueberschrieben werden.',
      );
      expect(
        await speicher.getBool(appLockEinstellungKey),
        isTrue,
        reason: 'Auch gespeichert bleibt die neue Wahl.',
      );
    });

    test('ohne Umschalten gilt der gespeicherte Stand', () async {
      final speicher = _Speicher();
      await speicher.saveBool(appLockEinstellungKey, true);
      final notifier = AppLockEinstellung(speicher);
      addTearDown(notifier.dispose);

      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(notifier.state, isTrue);
    });
  });
}
