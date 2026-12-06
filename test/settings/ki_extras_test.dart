// Die KI-Zusatzfunktionen in den Einstellungen (0.11.0).
//
// ANLASS: Der Betreiber wünschte einen Regler, mit dem man KI-
// Funktionen abschalten kann - aber nur die Zusatzfunktionen (Reflexions-
// Chat, Import eigener Modelle). Die Video-Verifikation ist wichtig und
// bleibt an.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Zusatzfunktionen sind im Standard AN,
//   * der Schalter landet in den Einstellungen (und zurück),
//   * das gespeicherte JSON roundtet,
//   * der Wert übersteht eine Neuinstallation (ui_prefs).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/models/settings/app_settings.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/services/storage/local_storage.dart';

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

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
  });

  /// Ein frischer Behälter mit dem RAM-Speicher.
  ProviderContainer behaelter() {
    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(_Speicher()),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('Die KI-Zusatzfunktionen', () {
    test('die Extras sind im Standard an', () {
      expect(const AppSettings().kiExtrasEnabled, isTrue);
      expect(
        AppSettings.fromJson(<String, dynamic>{}).kiExtrasEnabled,
        isTrue,
        reason:
            'Ohne gespeicherten Wert bleiben die Extras an - '
            'der Regler darf die Funktionen nicht still verschwinden lassen.',
      );
    });

    test('das gespeicherte JSON roundtet', () {
      final stand = AppSettings.fromJson(<String, dynamic>{
        'kiExtrasEnabled': false,
      });
      expect(stand.kiExtrasEnabled, isFalse);
      expect(AppSettings.fromJson(stand.toJson()).kiExtrasEnabled, isFalse);
    });

    test('der Schalter landet in den Einstellungen', () async {
      final container = behaelter();
      final notifier = container.read(settingsProvider.notifier);

      await notifier.setKiExtrasEnabled(false);
      expect(container.read(settingsProvider).kiExtrasEnabled, isFalse);

      await notifier.setKiExtrasEnabled(true);
      expect(container.read(settingsProvider).kiExtrasEnabled, isTrue);
    });

    test(
      'der Server gibt sie zurück (Neuinstallation, zweites Gerät)',
      () async {
        final container = behaelter();
        final notifier = container.read(settingsProvider.notifier);

        await notifier.applyServerUiPrefs(<String, dynamic>{
          'kiExtrasEnabled': false,
        });

        expect(
          container.read(settingsProvider).kiExtrasEnabled,
          isFalse,
          reason:
              'Der Regler steht in ui_prefs und übersteht damit eine '
              'Neuinstallation.',
        );
      },
    );
  });
}
