// Die Bild-Uploads beim Speichern und die Fehler-Wege des Editors.
//
// ANLASS: Die Coverage-Messung zeigte für
// lib/screens/profile/parts/profileditspeichern.dart und
// profileditbilder.dart weitere offene Zeilen: der Upload der
// vorgehaltenen Bilder beim Speichern, das Aufräumen ersetzter
// Bilder, die Feldfehler im Formular und die Fehler-Wege der
// Standort-Ermittlung.
//
// DER WEG: Die Bildauswahl ist eine Attrappe mit einer echten
// Bilddatei (der Weg liest und re-encodiert wirklich), die
// Bildprüfung hat einen Test-Haken. Der Server ist der Fake-Server:
// er zeichnet auf, welche Dateien hochgeladen und gelöscht werden.
// Der Ort-Dienst ist eine Attrappe, die antworten, schweigen oder
// werfen kann.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein neues Hauptbild und ein neues Zusatzbild werden beim
//     Speichern hochgeladen und landen in den Profilfotos,
//   * ein ersetztes Bild räumt die alte Datei auf (kein Wrack im
//     Speicher),
//   * ein Fehler beim Bild-Upload wird gemeldet (und das Speichern
//     geht weiter),
//   * ein ungültiges Geburtsdatum zeigt seinen Feldfehler,
//   * ein Fehler bei der Standort-Ermittlung wird gemeldet,
//   * Serverfehler beim Standort stoppen den Weg nicht.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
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
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/screens/profile/profile_edit_screen.dart';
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

/// Der Ort-Dienst, der WIRFT (die Ermittlung schlägt fehl).
class _WerfenderOrtService extends FakeOrtService {
  @override
  Future<Position?> getCurrentLocation() async {
    throw Exception('GPS nicht erreichbar');
  }
}

void main() {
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
    server.antwortetMitFehler = false;
    server.rpcAntworten.clear();
    server.zeilen.clear();
    server.schreibvorgaenge.clear();
    server.pfade.clear();
    server.fehlerAntworten.clear();
    PermissionHandlerPlatform.instance = ProfileEditScreenBerechtigungen();
  });

  tearDown(() {
    ImageSafetyService.classifyOverride = null;
  });

  /// Legt ein echtes Bild an (der Bildweg liest und re-encodiert es).
  String legeDatei() {
    final ordner = Directory.systemTemp.createTempSync('rest_uploads');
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

  /// Tippt ein Symbol (sichtbar gemacht) und lässt die Bild-Arbeit
  /// fertig werden.
  Future<void> symbolTippen(WidgetTester tester, Finder knopf) async {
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

  /// Speichert über die "Speichern?"-Nachfrage (der sichere Weg).
  Future<void> speichern(WidgetTester tester) async {
    // Eine Änderung - sonst gibt es nichts zu speichern.
    await tester.enterText(
      find
          .byWidgetPredicate(
            (w) => w is TextField && w.decoration?.labelText != null,
          )
          .first,
      'Lena Neu',
    );
    await tester.pump();
    await Navigator.of(tester.element(find.byType(ProfileEditScreen)))
        .maybePop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(imDialog(L10n.tWithoutContext('common.save')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    });
    await tester.pump(const Duration(milliseconds: 150));
  }

  group('Die Bild-Uploads beim Speichern', () {
    testWidgets('das neue Hauptbild wird hochgeladen', (tester) async {
      final pfad = legeDatei();
      ImagePickerPlatform.instance = _FakeBildWahl(pfad);
      ImageCropperPlatform.instance = _FakeZuschnitt(pfad);
      ImageSafetyService.classifyOverride = (Uint8List bytes) => null;

      await profileEditScreenPump(tester, profileEditScreenProfil);
      await symbolTippen(tester, find.byIcon(Icons.camera_alt).first);
      // NUTZERWUNSCH (14.12.2026): nach dem Zuschnitt die Vorschau
      // bestätigen - erst dann ist das Bild angenommen.
      await vorschauBestaetigen(tester);
      await speichern(tester);

      expect(
        server.pfade.where((p) => p.contains('ich/avatar.jpg')),
        isNotEmpty,
        reason:
            'Das neue Hauptbild wird unter dem festen Pfad '
            'hochgeladen - erst beim Speichern, nicht bei der Auswahl.',
      );
      final schreiben = server.schreibvorgaenge.where(
        (s) => s['tabelle'] == 'profiles' && s.containsKey('photos'),
      );
      expect(schreiben, isNotEmpty, reason: 'Die Fotos werden geschrieben.');
    });

    testWidgets('ein neues Zusatzbild wird hochgeladen', (tester) async {
      final pfad = legeDatei();
      ImagePickerPlatform.instance = _FakeBildWahl(pfad);
      ImageCropperPlatform.instance = _FakeZuschnitt(pfad);
      ImageSafetyService.classifyOverride = (Uint8List bytes) => null;

      await profileEditScreenPump(tester, profileEditScreenProfil);
      await symbolTippen(tester, find.byIcon(Icons.add).first);
      // NUTZERWUNSCH (14.12.2026): Vorschau des Zusatzbildes bestätigen.
      await vorschauBestaetigen(tester);
      await speichern(tester);

      expect(
        server.pfade.where((p) => p.contains('ich/photos/2.jpg')),
        isNotEmpty,
        reason:
            'Das Zusatzbild landet unter seinem eigenen Pfad - '
            'nur so können drei Bilder nebeneinander existieren.',
      );
    });

    testWidgets('ein ersetztes Bild räumt die alte Datei auf', (tester) async {
      final pfad = legeDatei();
      ImagePickerPlatform.instance = _FakeBildWahl(pfad);
      ImageCropperPlatform.instance = _FakeZuschnitt(pfad);
      ImageSafetyService.classifyOverride = (Uint8List bytes) => null;

      final profil = UserProfile(
        id: 'ich',
        name: 'Lena',
        bio: 'Hallo',
        birthDate: DateTime(1998, 6, 15),
        photos: <String>[
          'ich/avatar.jpg|aaa|iii',
          'alt/ersatz.jpg',
          'ich/photos/3.jpg',
        ],
      );
      await profileEditScreenPump(tester, profil);

      // Slot 1 wird ersetzt: erst freigeben, dann neu belegen.
      await symbolTippen(tester, find.byIcon(Icons.close).at(1));
      await symbolTippen(tester, find.byIcon(Icons.add).first);
      // NUTZERWUNSCH (14.12.2026): Vorschau des Ersatzbildes bestätigen.
      await vorschauBestaetigen(tester);
      await speichern(tester);

      expect(
        server.pfade.where((p) => p.contains('alt/ersatz.jpg')),
        isNotEmpty,
        reason:
            'Die ersetzte Datei wird gelöscht - sonst bleibt sie '
            'als Wrack im Speicher liegen.',
      );
      expect(
        server.pfade.where((p) => p.contains('ich/photos/2.jpg')),
        isNotEmpty,
        reason: 'Das neue Bild wird hochgeladen.',
      );
    });

    testWidgets('ein Fehler beim Upload wird gemeldet', (tester) async {
      final pfad = legeDatei();
      ImagePickerPlatform.instance = _FakeBildWahl(pfad);
      ImageCropperPlatform.instance = _FakeZuschnitt(pfad);
      ImageSafetyService.classifyOverride = (Uint8List bytes) => null;
      // Der Upload des Bildes schlägt fehl.
      server.fehlerAntworten['ich/avatar.jpg'] = (
        status: 500,
        body: '{"message":"Speicher voll"}',
      );

      await profileEditScreenPump(tester, profileEditScreenProfil);
      await symbolTippen(tester, find.byIcon(Icons.camera_alt).first);
      // NUTZERWUNSCH (14.12.2026): Vorschau bestätigen - dann wird
      // gespeichert (und der Upload schlägt fehl).
      await vorschauBestaetigen(tester);
      await speichern(tester);

      final vorlage = L10n.tWithoutContext('profile.edit.photoUploadError');
      expect(
        find.textContaining(vorlage.split('{error}').first),
        findsOneWidget,
        reason:
            'Scheitert der Upload, muss es der Nutzer erfahren - '
            'sonst denkt er, sein Bild sei da.',
      );
    });
  });

  group('Die Fehler-Wege', () {
    testWidgets('ein ungültiges Geburtsdatum zeigt den Feldfehler', (
      tester,
    ) async {
      // OHNE Geburtsdatum - die Prüfung muss das melden.
      const profil = UserProfile(
        id: 'ich',
        name: 'Lena',
        bio: 'Hallo',
        birthDate: null,
      );
      await profileEditScreenPump(tester, profil);

      await tester.enterText(
        find
            .byWidgetPredicate(
              (w) => w is TextField && w.decoration?.labelText != null,
            )
            .first,
        'Lena Neu',
      );
      await tester.pump();
      await Navigator.of(tester.element(find.byType(ProfileEditScreen)))
          .maybePop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(imDialog(L10n.tWithoutContext('common.save')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('validation.birthEmpty')),
        findsAtLeastNWidgets(1),
        reason:
            'Das Feld zeigt seinen Fehler DIREKT am Feld - ein '
            'roter Rand allein wird leicht übersehen.',
      );
    });

    testWidgets('ein Fehler bei der Standort-Ermittlung wird gemeldet', (
      tester,
    ) async {
      await profileEditScreenPump(
        tester,
        profileEditScreenProfil,
        ortService: _WerfenderOrtService(),
      );

      final gps = find.byIcon(Icons.my_location);
      await tester.scrollUntilVisible(
        gps,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await pumpFrames(tester);
      await tester.tap(gps);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.text(L10n.tWithoutContext('location.disclosureAccept')),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }

      expect(
        find.textContaining('Fehler bei der Standortermittlung'),
        findsOneWidget,
        reason:
            'Der Nutzer muss den Fehler sehen - sonst bleibt die '
            'Ursache für das leere Bundesland im Dunkeln.',
      );
      await aufraeumen(tester);
    });

    testWidgets('Serverfehler beim Standort stoppen den Weg nicht', (
      tester,
    ) async {
      // Der Server schweigt zu BEIDEN Schreibvorgängen (Bundesland
      // und Koordinaten) - der Weg muss trotzdem zu Ende gehen.
      server.antwortetMitFehler = true;
      await profileEditScreenPump(
        tester,
        profileEditScreenProfil,
        ortService: FakeOrtService(position: profileEditScreenPosition()),
      );

      final gps = find.byIcon(Icons.my_location);
      await tester.scrollUntilVisible(
        gps,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await pumpFrames(tester);
      await tester.tap(gps);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.text(L10n.tWithoutContext('location.disclosureAccept')),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }

      expect(
        await warteAuf(
          tester,
          find.text(L10n.tWithoutContext('profile.edit.locationDetected')),
        ),
        isTrue,
        reason:
            'Die Standort-Ermittlung klappt lokal - die '
            'Serverfehler werden nur protokolliert und dürfen den '
            'Nutzer nicht festhalten.',
      );
      await aufraeumen(tester);
    });
  });
}
