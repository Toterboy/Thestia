// Die offenen Wege der Bildauswahl im Profil-Editor.
//
// ANLASS: Die Coverage-Messung zeigte für
// lib/screens/profile/parts/profileditbilder.dart offene Zeilen - der
// dritte Weg im NSFW-Dialog ("Einspruch"), der Fehler beim Nachlegen
// eines Zusatzbildes und das Entfernen des Hauptbildes.
//
// DER WEG: Bildauswahl und Zuschneider sind Attrappen mit einer
// echten Bilddatei (der Bildweg liest und re-encodiert wirklich).
// Die lokale NSFW-Prüfung hat einen Test-Haken (classifyOverride) -
// damit lässt sich ein Befund gezielt stellen. Der Server ist der
// Fake-Server: er zeichnet auf, wohin das Einspruchs-Bild geht.
//
// WAS HIER GEPRÜFT WIRD:
//   * "Einspruch einreichen" schickt das abgelehnte Bild in den
//     geschützten Prüfungsort (NIEMALS als Profilbild) und meldet
//     den Einspruch an,
//   * ein Fehler beim Nachlegen eines Zusatzbildes wird gemeldet,
//   * das Hauptbild lässt sich entfernen (die Kachel wird wieder
//     frei).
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
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/profile/image_safety_service.dart';

import '../support/fake_supabase_server.dart';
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

/// Der Bildauswahl-Ersatz, der FEHLER wirft.
class _KaputteBildWahl extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => throw Exception('Galerie nicht erreichbar');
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
  late ImagePickerPlatform originalPicker;
  late ImageCropperPlatform originalCropper;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    server = FakeSupabaseServer(userId: 'ich');
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
      authOptions: const supabase.FlutterAuthClientOptions(
        detectSessionInUri: false,
      ),
    );
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    originalPicker = ImagePickerPlatform.instance;
    originalCropper = ImageCropperPlatform.instance;
    server.antwortetMitFehler = false;
    server.rpcAntworten.clear();
    server.zeilen.clear();
    server.schreibvorgaenge.clear();
    server.pfade.clear();
    PermissionHandlerPlatform.instance = ProfileEditScreenBerechtigungen();
  });

  tearDown(() {
    ImagePickerPlatform.instance = originalPicker;
    ImageCropperPlatform.instance = originalCropper;
    // DER TEST-HAKEN: der Befund der Bildprüfung muss weg.
    ImageSafetyService.classifyOverride = null;
  });

  /// Legt ein echtes Bild an (der Bildweg liest und re-encodiert es).
  String legeDatei() {
    final ordner = Directory.systemTemp.createTempSync('profil_rest_bild');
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

  /// Tippt auf einen Knopf und lässt die Bild-Arbeit fertig werden.
  Future<void> knopfTippen(WidgetTester tester, Finder knopf) async {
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
  }

  group('Der Einspruch im NSFW-Dialog', () {
    testWidgets('das abgelehnte Bild geht in den Prüfungsort', (tester) async {
      final pfad = legeDatei();
      ImagePickerPlatform.instance = _FakeBildWahl(pfad);
      ImageCropperPlatform.instance = _FakeZuschnitt(pfad);
      // DER BEFUND: das Bild fällt durch die lokale Prüfung.
      ImageSafetyService.classifyOverride = (Uint8List bytes) =>
          const ImageSafetyResult(nsfl: 0.1, nsfw: 0.8, sfw: 0.1);

      await profileEditScreenPump(tester, profilMitBildern);
      await knopfTippen(tester, find.byIcon(Icons.camera_alt).first);
      // NUTZERWUNSCH (14.12.2026): nach dem Zuschnitt die Vorschau
      // bestätigen - dann erscheint der NSFW-Dialog.
      await vorschauBestaetigen(tester);

      expect(
        find.text(L10n.tWithoutContext('profile.edit.photoNsfwTitle')),
        findsOneWidget,
        reason: 'Bei einem Befund sagt der Dialog, was los ist.',
      );

      // EINSPRUCH: der dritte Weg im Dialog.
      await tester.tap(
        find.text(L10n.tWithoutContext('profile.edit.photoNsfwAppeal')),
      );
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 60));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(
        server.funktionsAufrufe.where(
          (a) =>
              a['funktion'] == 'storage-upload' &&
              (a['path'] as String? ?? '').contains('/appeals/'),
        ),
        isNotEmpty,
        reason:
            'Das abgelehnte Bild wird in den GESCHÜTZTEN Prüfungsort '
            'hochgeladen - über die prüfende Funktion (M-14), nie als '
            'Profilbild.',
      );
      expect(
        server.rpcAufrufe.where((a) => a['funktion'] == 'submit_photo_appeal'),
        isNotEmpty,
        reason:
            'Der Einspruch wird zur Prüfung angemeldet - sonst '
            'sieht ihn niemand.',
      );
      expect(
        find.text(L10n.tWithoutContext('profile.edit.appealSubmitted')),
        findsOneWidget,
        reason: 'Der Nutzer sieht: der Einspruch ist raus.',
      );
    });
  });

  group('Die Bilder im Formular', () {
    testWidgets('ein Fehler beim Zusatzbild wird gemeldet', (tester) async {
      ImagePickerPlatform.instance = _KaputteBildWahl();

      // OHNE Bilder: die Zusatz-Slots (1 und 2) sind leer und bieten
      // das Hinzufügen an.
      await profileEditScreenPump(tester, profileEditScreenProfil);
      // Der Tipp auf den leeren Zusatz-Slot (Slot 1).
      await knopfTippen(tester, find.byIcon(Icons.add).first);

      // Die Meldung nennt den Fehler - der Platzhalter {error} der
      // Vorlage wird dabei ersetzt.
      final vorlage = L10n.tWithoutContext('profile.edit.photoUploadError');
      expect(
        find.textContaining(vorlage.split('{error}').first),
        findsOneWidget,
        reason:
            'Scheitert die Bildauswahl, muss es der Nutzer '
            'erfahren - sonst wartet er auf ein Bild, das nie kommt.',
      );
    });

    testWidgets('das Hauptbild lässt sich entfernen', (tester) async {
      await profileEditScreenPump(tester, profilMitBildern);

      expect(
        find.byIcon(Icons.close),
        findsNWidgets(3),
        reason:
            'Alle drei belegten Bilder haben einen '
            'Entfernen-Knopf.',
      );

      await knopfTippen(tester, find.byIcon(Icons.close).first);

      expect(
        find.byIcon(Icons.close),
        findsNWidgets(2),
        reason:
            'Nach dem Entfernen ist die Kachel frei - der '
            'Entfernen-Knopf verschwindet mit ihr.',
      );
      expect(
        server.schreibvorgaenge,
        isEmpty,
        reason:
            'Am Server passiert beim Entfernen noch nichts - '
            'erst beim Speichern.',
      );
    });
  });
}
