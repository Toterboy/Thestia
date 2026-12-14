// Der Einspruch, wenn gar KEIN Server da ist.
//
// ANLASS: Die Coverage-Messung zeigte für
// lib/screens/profile/parts/profileditbilder.dart die Zeilen offen,
// die den Einspruch OHNE Server ablehnen (230/231). Der Fall ist
// real: Wer offline ist oder ausgeloggt wurde, kann trotzdem ein
// Bild auswählen und gegen einen Befund Einspruch einlegen - und
// genau dann muss die App sauber "geht gerade nicht" sagen.
//
// DER WEG: Der Test initialisiert Supabase bewusst NICHT - der
// Bildschirm muss dann trotzdem starten und die Bildauswahl
// überstehen. Der Test-Haken der Bildprüfung stellt einen Befund,
// damit der Weg bis zum Einspruch überhaupt erreichbar wird.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Einspruch ohne Server wird nicht still geschluckt - der
//     Nutzer sieht, dass es nicht ging,
//   * der Bildschirm bleibt danach nutzbar (kein Absturz).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
// Die Plattform-Interfaces werden von den Bild-Paketen exportiert,
// aber nicht weitergereicht - der Test setzt die Attrappen darüber.
// ignore: depend_on_referenced_packages
import 'package:image_cropper_platform_interface/image_cropper_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
// Das Plattform-Interface wird von permission_handler exportiert, aber
// nicht weitergereicht - der Test setzt die Attrappe darüber.
// ignore: depend_on_referenced_packages
import 'package:permission_handler_platform_interface/permission_handler_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/profile/image_safety_service.dart';

import '../support/plugin_mocks.dart';
import 'hilfen.dart';

/// Der Bildauswahl-Ersatz (liefert eine feste Datei).
class _FakeBildWahl extends ImagePickerPlatform {
  _FakeBildWahl(this.datei);

  final String datei;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => XFile(datei);
}

/// Der Zuschneider-Ersatz (liefert dieselbe Datei zurück).
class _FakeZuschnitt extends ImageCropperPlatform {
  _FakeZuschnitt(this.datei);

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
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    // WICHTIG: Supabase wird NICHT initialisiert - der Test prüft
    // genau den Zustand ohne Server.
  });

  testWidgets('der Einspruch ohne Server wird gemeldet', (tester) async {
    final ordner = Directory.systemTemp.createTempSync('profil_ohne_server');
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
    ImagePickerPlatform.instance = _FakeBildWahl(datei.path);
    ImageCropperPlatform.instance = _FakeZuschnitt(datei.path);
    // DER BEFUND: das Bild fällt durch die lokale Prüfung.
    ImageSafetyService.classifyOverride = (Uint8List bytes) =>
        const ImageSafetyResult(nsfl: 0.1, nsfw: 0.8, sfw: 0.1);
    addTearDown(() => ImageSafetyService.classifyOverride = null);
    PermissionHandlerPlatform.instance = ProfileEditScreenBerechtigungen();

    await profileEditScreenPump(tester, profileEditScreenProfil);

    // Das Hauptbild wählen (Slot 0 ist leer - dort sitzt der Knopf).
    final knopf = find.byIcon(Icons.camera_alt).first;
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(knopf);
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    });
    await tester.pump();
    await pumpFrames(tester);

    // NUTZERWUNSCH (14.12.2026): nach dem Zuschnitt die Vorschau
    // bestätigen - dann erscheint der NSFW-Dialog.
    await vorschauBestaetigen(tester);

    expect(
      find.text(L10n.tWithoutContext('profile.edit.photoNsfwTitle')),
      findsOneWidget,
      reason: 'Der Befund wird angezeigt.',
    );

    await tester.tap(
      find.text(L10n.tWithoutContext('profile.edit.photoNsfwAppeal')),
    );
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }

    expect(tester.takeException(), isNull, reason: 'Kein Absturz.');
    expect(
      find.text(L10n.tWithoutContext('profile.edit.appealFailed')),
      findsOneWidget,
      reason:
          'Ohne Server kann der Einspruch nicht raus - das muss '
          'der Nutzer wissen, sonst wartet er vergeblich auf eine '
          'Antwort.',
    );
  });
}
