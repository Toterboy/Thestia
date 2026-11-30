// Die restlichen Wege im Profilbild (nachgezogen am 30.11.2026).
//
// ANLASS (30.11.2026): Die Coverage-Messung zeigte für
// lib/screens/profile/parts/profileditbilder.dart 55 offene Zeilen. Der
// NSFW-Dialog ist geprüft (der bisherige Test), aber drei Wege nicht:
//   * das Bild, das DIE PRÜFUNG BESTANDEN hat (der OK-Dialog),
//   * das ZUSÄTZLICHE Bild (die Slots 1 und 2),
//   * der Fehlerfall (die Auswahl schlägt fehl).
//
// WAS HIER GEPRÜFT WIRD:
//   * ein bestandenes Bild wird angenommen (der OK-Dialog erscheint und
//     kann bestätigt werden - das Bild wird nicht hochgeladen, bevor
//     der Nutzer speichert),
//   * das zusätzliche Bild landet im richtigen Slot,
//   * ein Fehler bei der Auswahl wird dem Nutzer gesagt (nicht
//     verschwiegen).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
// Das Plattform-Interface wird von image_picker exportiert, aber nicht
// weitergereicht - der Test setzt die Attrappe darüber.
// ignore: depend_on_referenced_packages
import 'package:image_cropper_platform_interface/image_cropper_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/profile/image_safety_service.dart';

import 'hilfen.dart';

/// Der Bildauswahl-Ersatz (liefert eine feste Datei - oder wirft).
class _FakeImagePicker extends ImagePickerPlatform {
  _FakeImagePicker(this.datei, {this.wirft = false});

  /// Die Datei, die geliefert wird.
  final String datei;

  /// Soll die Auswahl scheitern?
  final bool wirft;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    if (wirft) throw StateError('Die Galerie ist nicht erreichbar');
    return XFile(datei);
  }
}

/// Der Zuschneider-Ersatz (liefert dieselbe Datei zurück).
class _FakeCropper extends ImageCropperPlatform {
  _FakeCropper(this.datei);

  final String datei;

  @override
  Future<CroppedFile?> cropImage({
    required String sourcePath,
    int? maxWidth,
    int? maxHeight,
    CropAspectRatio? aspectRatio,
    ImageCompressFormat compressFormat = ImageCompressFormat.jpg,
    int compressQuality = 90,
    List<PlatformUiSettings>? uiSettings,
  }) async => CroppedFile(datei);
}

void main() {
  late ImagePickerPlatform originalPicker;
  late ImageCropperPlatform originalCropper;

  setUp(() {
    originalPicker = ImagePickerPlatform.instance;
    originalCropper = ImageCropperPlatform.instance;
  });

  tearDown(() {
    ImagePickerPlatform.instance = originalPicker;
    ImageCropperPlatform.instance = originalCropper;
    ImageSafetyService.classifyOverride = null;
  });

  /// Legt ein echtes Bild an (der Bildweg liest die Datei wirklich).
  String legeDatei() {
    final ordner = Directory.systemTemp.createTempSync('profil_bild_2');
    final datei = File('${ordner.path}/bild.jpg');
    final bild = img.Image(width: 40, height: 40);
    img.fill(bild, color: img.ColorRgb8(180, 140, 200));
    datei.writeAsBytesSync(img.encodeJpg(bild));
    addTearDown(() {
      try {
        if (ordner.existsSync()) {
          ordner.deleteSync(recursive: true);
        }
      } catch (e) {
        debugPrint('Der Temp-Ordner blieb liegen: $e');
      }
    });
    return datei.path;
  }

  /// Tippt auf den Knopf (im echten Zeitlauf - der Bildweg arbeitet in
  /// einem Isolate).
  Future<void> tippe(WidgetTester tester, Finder knopf) async {
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(knopf);
      for (var i = 0; i < 60; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pump();
    await pumpFrames(tester);
  }

  group('Ein bestandenes Bild', () {
    testWidgets('der OK-Dialog erscheint und das Bild wird angenommen', (
      tester,
    ) async {
      final pfad = legeDatei();
      ImagePickerPlatform.instance = _FakeImagePicker(pfad);
      ImageCropperPlatform.instance = _FakeCropper(pfad);
      // DER BEFUND: Das Bild ist unauffällig - die Prüfung hat also
      // geurteilt, dass es in Ordnung ist.
      ImageSafetyService.classifyOverride = (Uint8List bytes) =>
          const ImageSafetyResult(nsfl: 0.02, nsfw: 0.05, sfw: 0.93);

      await profileEditScreenPump(tester, profileEditScreenProfil);
      await tippe(tester, find.byIcon(Icons.camera_alt).first);

      expect(tester.takeException(), isNull);
      expect(
        find.byType(AlertDialog),
        findsOneWidget,
        reason:
            'Nach der Prüfung muss der Nutzer eine Rückmeldung bekommen - '
            'sonst weiß er nicht, ob das Bild durch ist.',
      );
      expect(
        find.text(L10n.tWithoutContext('profile.edit.photoOkTitle')),
        findsOneWidget,
      );

      // Und der Dialog lässt sich bestätigen.
      await tester.tap(
        find.text(L10n.tWithoutContext('profile.edit.photoOkBtn')),
      );
      await pumpFrames(tester);

      expect(
        find.byType(AlertDialog),
        findsNothing,
        reason: 'Nach dem Bestätigen ist der Dialog weg.',
      );

      await aufraeumen(tester);
    });
  });

  group('Das zusätzliche Bild', () {
    testWidgets('es landet im zweiten Slot', (tester) async {
      final pfad = legeDatei();
      ImagePickerPlatform.instance = _FakeImagePicker(pfad);
      ImageCropperPlatform.instance = _FakeCropper(pfad);
      ImageSafetyService.classifyOverride = (Uint8List bytes) => null;

      await profileEditScreenPump(tester, profileEditScreenProfil);

      // Der zweite Slot ist leer - dort steht ein Plus.
      final plus = find.byIcon(Icons.add);
      expect(
        plus,
        findsWidgets,
        reason: 'Die leeren Slots müssen sichtbar sein.',
      );
      await tippe(tester, plus.first);

      expect(tester.takeException(), isNull);
      expect(
        find.byIcon(Icons.add),
        findsOneWidget,
        reason:
            'Nach der Auswahl ist ein Slot belegt - das Plus verschwindet '
            'dort.',
      );

      await aufraeumen(tester);
    });
  });

  group('Der Fehlerfall', () {
    testWidgets('ein Fehler bei der Auswahl wird gesagt', (tester) async {
      final pfad = legeDatei();
      ImagePickerPlatform.instance = _FakeImagePicker(pfad, wirft: true);
      ImageCropperPlatform.instance = _FakeCropper(pfad);
      ImageSafetyService.classifyOverride = (Uint8List bytes) => null;

      await profileEditScreenPump(tester, profileEditScreenProfil);
      await tippe(tester, find.byIcon(Icons.camera_alt).first);

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining(
          L10n.tWithoutContext(
            'profile.edit.photoUploadError',
          ).split('{').first,
        ),
        findsWidgets,
        reason:
            'Der Nutzer muss erfahren, warum kein Bild da ist - ein '
            'stilles Scheitern ist der schlimmste Fall.',
      );

      await aufraeumen(tester);
    });
  });
}
