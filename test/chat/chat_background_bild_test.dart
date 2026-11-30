// Das eigene Hintergrundbild im Chat (nachgezogen am 30.11.2026).
//
// ANLASS (30.11.2026): Die Coverage-Messung zeigte für
// lib/widgets/chat/chat_background_picker.dart 50 offene Zeilen - der
// ganze Weg mit dem eigenen Bild (Auswahl, Größengrenze, kaputtes Bild,
// Speichern, Löschen) war ungetestet.
//
// DER WEG: `image_picker` hat eine austauschbare Plattform-Schnittstelle
// (der Test schiebt selbst ein Bild hinein, wie es die Galerie tun
// würde) - ohne echte Galerie und ohne Änderung am Produkt.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein Bild, das zu groß ist, landet nicht auf dem Gerät (die Grenze
//     schützt vor der Speicher-Sprengung durch eine winzige Datei mit
//     riesigem Bild),
//   * ein kaputtes Bild wird abgewiesen (mit klarer Meldung),
//   * ein gültiges Bild wird umgerechnet und gespeichert - und der
//     Pfad landet in den Einstellungen,
//   * das eigene Bild lässt sich wieder löschen.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/utils/chat/chat_backgrounds.dart';
import 'package:thestia/widgets/chat/chat_background_picker.dart';

import '../support/plugin_mocks.dart';

/// Der Speicher im RAM (wie in den anderen Picker-Tests).
class _Speicher implements LocalStorage {
  final Map<String, String> map = <String, String>{};

  @override
  Future<void> saveString(String key, String value) async => map[key] = value;

  @override
  Future<String?> getString(String key) async => map[key];

  @override
  Future<void> saveBool(String key, bool value) async => map[key] = '$value';

  @override
  Future<bool?> getBool(String key) async => map[key] == 'true';

  @override
  Future<void> saveInt(String key, int value) async => map[key] = '$value';

  @override
  Future<int?> getInt(String key) async =>
      map[key] == null ? null : int.tryParse(map[key]!);

  @override
  Future<void> remove(String key) async => map.remove(key);
}

/// Der Bildauswahl-Ersatz: liefert ein Bild, ohne die Galerie zu öffnen.
///
/// DER WEG: Die App hält den Bildauswähler statisch - er bindet sich
/// also beim ersten Aufbau an die dann gültige Plattform. Deshalb wird
/// der Ersatz EINMAL eingerichtet und das Bild je Test gesetzt.
class _FakeImagePicker extends ImagePickerPlatform {
  /// Die Bytes, die die "Galerie" liefert (null = abgebrochen).
  Uint8List? bild;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    final daten = bild;
    if (daten == null) return null;
    return XFile.fromData(daten, name: 'bild.jpg');
  }
}

void main() {
  late Directory temp;
  late ImagePickerPlatform original;

  // DER ERSATZ: einmal für die ganze Datei (die App bindet den
  // Bildauswähler statisch an die Plattform).
  late _FakeImagePicker auswahl;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    auswahl = _FakeImagePicker();
    ImagePickerPlatform.instance = auswahl;
  });

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('thesia_chatbg');
    original = ImagePickerPlatform.instance;
  });

  tearDown(() async {
    ImagePickerPlatform.instance = original;
    if (temp.existsSync()) {
      await temp.delete(recursive: true);
    }
  });

  /// Ein echtes JPEG (klein, aber gültig).
  Uint8List jpeg(int breite, int hoehe) {
    return img.encodeJpg(img.Image(width: breite, height: hoehe));
  }

  /// Baut den Bildschirm (mit dem Bildauswahl-Ersatz).
  Future<ProviderContainer> baue(WidgetTester tester, {Uint8List? bild}) async {
    auswahl.bild = bild;
    final container = ProviderContainer(
      overrides: [localStorageProvider.overrideWithValue(_Speicher())],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: ChatBackgroundPicker())),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  /// Tippt die Kachel mit dem Text (scrollt zu ihr, wenn sie unterhalb
  /// des sichtbaren Bereichs liegt - das Raster baut nur die sichtbaren
  /// Zeilen).
  Future<void> tippe(WidgetTester tester, String text) async {
    final ziel = find.text(text);
    if (ziel.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        ziel,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
    }
    await tester.tap(ziel);
    await tester.pump();
    // DER ISOLATE: Das Umrechnen des Bildes läuft in einem eigenen
    // Isolate - der braucht beim ersten Mal (Spawn) gut eine Sekunde.
    for (var i = 0; i < 15; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await tester.pump(const Duration(milliseconds: 80));
    }
  }

  group('Das eigene Bild', () {
    testWidgets('ein zu großes Bild wird abgewiesen', (tester) async {
      // DER WEG: Die Grenze liegt bei 8 MB - darüber wird weder die
      // Datei noch der Bitmap-Speicher akzeptiert (eine winzige Datei
      // mit riesigem Bild würde sonst den Speicher sprengen).
      final container = await baue(tester, bild: Uint8List(9 * 1024 * 1024));

      await tippe(tester, L10n.tWithoutContext('chatbg.custom'));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('chatbg.tooLarge')),
        findsOneWidget,
        reason: 'Der Nutzer muss erfahren, warum nichts passiert ist.',
      );
      expect(
        container.read(settingsProvider).chatBackgroundPath,
        isNull,
        reason: 'Ein zu großes Bild darf nicht gespeichert werden.',
      );
    });

    testWidgets('ein kaputtes Bild wird abgewiesen', (tester) async {
      final container = await baue(
        tester,
        bild: Uint8List.fromList(<int>[1, 2, 3, 4, 5]),
      );

      await tippe(tester, L10n.tWithoutContext('chatbg.custom'));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('chatbg.badImage')),
        findsOneWidget,
      );
      expect(container.read(settingsProvider).chatBackgroundPath, isNull);
    });

    testWidgets('ein gültiges Bild wird gespeichert', (tester) async {
      final container = await baue(tester, bild: jpeg(200, 100));

      await tippe(tester, L10n.tWithoutContext('chatbg.custom'));

      expect(tester.takeException(), isNull);
      final pfad = container.read(settingsProvider).chatBackgroundPath;
      expect(
        pfad,
        isNotNull,
        reason: 'Das gewählte Bild muss gespeichert sein.',
      );
      expect(
        File(pfad!).existsSync(),
        isTrue,
        reason: 'Die Datei muss auf dem Gerät liegen.',
      );
      expect(pfad, endsWith('.jpg'));
    });

    testWidgets('das eigene Bild lässt sich löschen', (tester) async {
      final container = await baue(tester, bild: jpeg(200, 100));
      await tippe(tester, L10n.tWithoutContext('chatbg.custom'));
      final pfad = container.read(settingsProvider).chatBackgroundPath;
      expect(pfad, isNotNull);

      // Der Lösch-Knopf liegt auf der Kachel (sie liegt in der dritten
      // Reihe - erst dorthin scrollen).
      final loeschKnopf = find.byIcon(Icons.delete_outline);
      if (loeschKnopf.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          loeschKnopf,
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
      }
      await tester.tap(loeschKnopf);
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 40));
        });
        await tester.pump(const Duration(milliseconds: 80));
      }

      expect(
        container.read(settingsProvider).chatBackgroundPath,
        isNull,
        reason: 'Nach dem Löschen darf kein Pfad mehr gespeichert sein.',
      );
      expect(
        File(pfad!).existsSync(),
        isFalse,
        reason: 'Die Datei muss auch weg sein - sonst sammelt sie sich an.',
      );
    });
  });

  group('Die Vorauswahl', () {
    testWidgets('das eigene Bild ist ausgewählt, wenn ein Pfad da ist', (
      tester,
    ) async {
      final container = await baue(tester, bild: jpeg(200, 100));
      await tippe(tester, L10n.tWithoutContext('chatbg.custom'));
      expect(container.read(settingsProvider).chatBackgroundPath, isNotNull);

      // Der Pfad steht jetzt in den Einstellungen - das Widget muss das
      // erkennen (sonst bietet es wieder "Bild wählen" an, obwohl
      // längst eins da ist).
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: ChatBackgroundPicker()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    });

    testWidgets('die Vorschläge stehen alle da', (tester) async {
      await baue(tester);

      expect(find.text(L10n.tWithoutContext('chatbg.none')), findsOneWidget);
      for (final muster in ChatBackgrounds.presets) {
        expect(
          find.text(L10n.tWithoutContext(ChatBackgrounds.labelKey(muster))),
          findsWidgets,
          reason: 'Der Hintergrund $muster fehlt in der Auswahl.',
        );
      }
      // Die letzte Kachel liegt in der dritten Reihe - dorthin scrollen.
      final eigene = find.text(L10n.tWithoutContext('chatbg.custom'));
      if (eigene.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          eigene,
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
      }
      expect(eigene, findsOneWidget);
    });
  });
}
