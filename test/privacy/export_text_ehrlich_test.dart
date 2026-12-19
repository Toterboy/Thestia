// Der ehrliche Text zu "Meine Daten exportieren" (NUTZERBEFUND
// 19.12.2026).
//
// DER BEFUND: "Der Text bei 'Meine Daten exportieren' stimmt nicht, da
// ich da nur teilen kann und nicht auf meinem Gerät ablegen kann."
// Der Untertitel versprach, die Datei lasse sich über das Teilen-Menü
// "auf deinem Gerät ablegen" - auf dem Gerät des Nutzers bietet das
// Teilen-Menü das NICHT (nur auf manchen Geräten, und nie
// verlässlich).
//
// WAS HIER GEPRÜFT WIRD:
//   * der Untertitel sagt ehrlich, was der Weg tut (das Teilen-Menü
//     öffnen) und nennt den direkten Weg beim Namen,
//   * der alte Versprech-Satz ist weg (Deutsch UND Englisch),
//   * auch der Rückfall-Text ("direktes Speichern nicht möglich")
//     verspricht nichts, was das Teilen-Menü nicht hält.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/screens/privacy/privacy_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';

import '../support/plugin_mocks.dart';

/// Der Speicher im RAM (der Bildschirm liest Einstellungen).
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

/// Der EN-Block der Textdatei (die Prüfung der englischen Fassung).
///
/// DER WEG: `L10n.tWithoutContext` antwortet immer auf Deutsch - die
/// englische Fassung wird deshalb aus der Textdatei gelesen (so wie in
/// datenwege_erklaerung_test).
String _enBlock() {
  final quelle = File('lib/l10n/strings/datenschutz.dart').readAsStringSync();
  return quelle.split("'en':").last;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockZeitzone();
  });

  group('Der Untertitel von "Meine Daten exportieren"', () {
    test('sagt auf Deutsch ehrlich, was passiert', () {
      final text = L10n.tWithoutContext('privacy.exportSub');

      // WAS DER WEG TUT: das Teilen-Menü öffnen - nicht mehr.
      expect(
        text,
        contains('Teilen-Menü'),
        reason: 'Der Weg öffnet das Teilen-Menü des Geräts.',
      );
      // UND DER DIREKTE WEG STEHT DABEI: "Daten in Dateien speichern".
      expect(
        text,
        contains('Daten in Dateien speichern'),
        reason:
            'NUTZERBEFUND 19.12.2026: "...da ich da nur teilen kann und '
            'nicht auf meinem Gerät ablegen kann." Der Untertitel nennt '
            'den direkten Weg beim Namen.',
      );
      // DER ALTE VERSPRECH-SATZ IST WEG.
      expect(
        text,
        isNot(contains('Von dort kannst du die Datei verschicken')),
        reason:
            'Das alte Versprechen "oder auf deinem Gerät ablegen" ist raus.',
      );
    });

    test('ist auf Englisch genauso ehrlich', () {
      final en = _enBlock();
      expect(en, contains('Save data to files'));
      expect(
        en,
        isNot(contains('From there you can send the file or keep it')),
        reason: 'Der alte Versprech-Satz ist auch auf Englisch weg.',
      );
    });

    test('der Rückfall-Text verspricht nichts Falsches', () {
      final text = L10n.tWithoutContext('privacy.exportSaveUnsupported');

      expect(
        text,
        isNot(contains('dort die Möglichkeit, die Datei in deinen Dateien')),
        reason:
            'Früher hieß es, im Teilen-Menü ließe sich die Datei "in '
            'deinen Dateien ablegen" - das bietet das Menü nicht.',
      );
      expect(
        text,
        contains('Teilen'),
        reason: 'Der genannte Ausweg bleibt (die Datei verschicken).',
      );
    });
  });

  group('Der Text auf dem Bildschirm', () {
    testWidgets('steht bei seinem Eintrag', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 3000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [localStorageProvider.overrideWithValue(_Speicher())],
          child: const MaterialApp(home: PrivacyScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('privacy.exportSub')),
        findsOneWidget,
        reason: 'Der korrigierte Untertitel steht bei seiner Aktion.',
      );
      expect(
        find.text(L10n.tWithoutContext('privacy.exportSaveSub')),
        findsOneWidget,
      );
    });
  });
}
