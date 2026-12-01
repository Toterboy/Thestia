// Selfie, Frames und Alters-Schätzung der Video-Verifizierung.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/verification/parts/verificationvideoscreenstate.dart 75
// offene Zeilen - darunter die Robustheits-Pfade des Abschluss-Flusses:
// ein fehlgeschlagenes Selfie, eine fehlende Frame-Entnahme, eine
// Schätzung, die abbricht. Genau diese Pfade entscheiden darüber, ob
// der Nutzer nach 15 Sekunden Aufnahme IRGENDETWAS sieht oder vor
// einem eingefrorenen Bildschirm steht.
//
// DER WEG: Die Ersatzteile aus
// test/support/verifikation_video_helfer.dart stellen die Fehler
// gezielt ein: die Kamera lässt die Selfie-Aufnahme fehlschlagen
// (einmal oder dauerhaft), die Thumbnail-Entnahme wirft, die
// Alters-Schätzung bricht ab.
//
// WAS HIER GEPRÜFT WIRD:
//   * das Selfie wird geholt und seine Datei danach gelöscht
//     (Biometrie-Reste dürfen nicht im Cache liegen),
//   * scheitert die Selfie-Aufnahme, baut die App die Kamera neu auf
//     und versucht EINMAL erneut - das ist der Fix für Geräte, die
//     nach stopVideoRecording in einem ungültigen Zustand hängen,
//   * scheitert sie zweimal, geht die Einreichung OHNE Selfie weiter
//     (der Nutzer hat seine Aufgabe erfüllt),
//   * fehlen die Video-Frames oder bricht die Schätzung ab, bleibt
//     die manuelle Prüfung der Fallback - die Einreichung läuft
//     trotzdem,
//   * das Modell der Alters-KI wird am Ende freigegeben.
import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/services/transit/age_estimation_service.dart';

import 'package:thestia/services/verification/verification_service.dart';

import '../support/plugin_mocks.dart';
import '../support/router_harness.dart';
import '../support/verifikation_video_helfer.dart';

void main() {
  late CameraPlatform original;
  late VideoDienst dienst;
  late Altersdienst altersdienst;
  late SelfieKamera kamera;
  late StandortErsatz standort;
  late TestSpeicher speicher;
  late TestKeystore keystore;
  late ThumbnailErsatz thumbnails;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
  });

  setUp(() {
    original = CameraPlatform.instance;
    dienst = VideoDienst();
    altersdienst = Altersdienst();
    kamera = SelfieKamera()..legeAufnahmeAn();
    standort = StandortErsatz();
    speicher = TestSpeicher();
    keystore = TestKeystore();
    thumbnails = ThumbnailErsatz()..installieren();
    CameraPlatform.instance = kamera;
    addTearDown(kamera.aufraeumen);
    addTearDown(() => CameraPlatform.instance = original);
  });

  /// Das Profil mit einem Alter (aus birthDate berechnet).
  UserProfile profilMitAlter() => UserProfile(
    id: 'ich',
    name: 'Lena',
    bio: '',
    birthDate: DateTime(DateTime.now().year - 28, 6, 15),
  );

  /// Zeigt den Bildschirm und wartet auf die Kamera.
  Future<void> zeige(WidgetTester tester) async {
    await zeigeVerifikation(
      tester,
      overrides: verifikationOverrides(
        dienst: dienst,
        alter: altersdienst,
        standort: standort,
        speicher: speicher,
        keystore: keystore,
        profil: profilMitAlter(),
      ),
    );
    await kameraFreigeben(tester);
  }

  /// Zeigt den Bildschirm und führt die Aufnahme bis zum Stopp aus.
  Future<void> nehmeAuf(WidgetTester tester) async {
    await zeige(tester);
    await tippeAufnahme(tester);
    await tippeStopp(tester);
    await warteAufAuswertung(tester);
  }

  group('Das Selfie', () {
    testWidgets('kommt beim ersten Versuch - und seine Datei wird geloescht', (
      tester,
    ) async {
      await nehmeAuf(tester);

      expect(tester.takeException(), isNull);
      expect(
        kamera.selfies,
        1,
        reason: 'Beim ersten Erfolg wird nicht erneut aufgenommen.',
      );
      expect(
        File(kamera.letzterSelfiePfad!).existsSync(),
        isFalse,
        reason:
            'Das Selfie ist Biometrie - nach dem Lesen muss die Datei '
            'weg sein (kein Rest im Cache-Ordner).',
      );
      expect(find.text('ABSCHLUSS'), findsOneWidget);
    });

    testWidgets('kommt erst beim zweiten Versuch - die Kamera wird neu '
        'aufgebaut', (tester) async {
      // DER ROBUSTHEITS-FIX: Manche Geräte hängen nach
      // stopVideoRecording in einem ungültigen Kamera-Zustand
      // (takePicture wirft). Dann baut die App die Kamera neu auf und
      // versucht EINMAL erneut - statt ohne Selfie einzureichen.
      kamera.selfieFehler = 1;
      await zeige(tester);
      final nachDemOeffnen = kamera.anfragen;

      await tippeAufnahme(tester);
      await tippeStopp(tester);
      await warteAufAuswertung(tester);

      expect(tester.takeException(), isNull);
      expect(
        kamera.selfies,
        2,
        reason: 'Genau EIN zweiter Versuch - kein Dauerfeuer.',
      );
      expect(
        kamera.anfragen,
        greaterThan(nachDemOeffnen),
        reason:
            'Zwischen den Versuchen wird die Kamera neu aufgebaut - '
            'ohne Neuaufbau haette der zweite Versuch keine Chance.',
      );
      expect(
        File(kamera.letzterSelfiePfad!).existsSync(),
        isFalse,
        reason: 'Auch das zweite Selfie wird nach dem Lesen geloescht.',
      );
      expect(
        find.text('ABSCHLUSS'),
        findsOneWidget,
        reason: 'Der Fluss laeuft weiter - der Nutzer bleibt nicht stehen.',
      );
    });

    testWidgets('scheitert zweimal - es wird ohne Selfie eingereicht', (
      tester,
    ) async {
      // BEIDE VERSUCHE FEHL: Der Screen darf trotzdem einreichen -
      // der Nutzer hat Video und Challenge erfüllt, das Selfie ist nur
      // ein Sample mehr für den Median.
      kamera.selfieFehler = 99;

      await nehmeAuf(tester);

      expect(tester.takeException(), isNull);
      expect(
        kamera.selfies,
        2,
        reason: 'Es wird genau einmal erneut versucht.',
      );
      expect(
        dienst.submitAufrufe,
        1,
        reason:
            'Ohne Selfie geht es mit den Video-Frames weiter - die '
            'Einreichung darf nicht ausfallen.',
      );
      expect(
        altersdienst.schaetzAnfragen,
        5,
        reason:
            'Nur die fuenf Video-Frames werden geschaetzt - das '
            'Selfie fehlt.',
      );
    });
  });

  group('Die Frames und die Schätzung', () {
    testWidgets('die Frame-Entnahme schlaegt fehl - das Selfie reicht als '
        'Sample', (tester) async {
      // DIE THUMBNAILS FEHLGESCHLAGEN: Das Plugin kann das Bild nicht
      // liefern (z. B. Codec fehlt). Der Einzelbild-Fehler darf den
      // Fluss nicht abbrechen - jedes fehlende Sample fehlt einfach.
      thumbnails.wirft = true;

      await nehmeAuf(tester);

      expect(tester.takeException(), isNull);
      expect(
        thumbnails.anfragen,
        5,
        reason:
            'Alle fuenf Zeitpunkte werden versucht - ein Fehler beim '
            'einen Frame bricht nicht die Reihe ab.',
      );
      expect(
        altersdienst.schaetzAnfragen,
        1,
        reason: 'Ohne Video-Frames bleibt nur das Selfie als Sample.',
      );
      expect(
        find.text('ABSCHLUSS'),
        findsOneWidget,
        reason: 'Der Fluss laeuft bis zum Ende - auch ohne Frames.',
      );
    });

    testWidgets('die Schatzung bricht ab - es geht manuell weiter', (
      tester,
    ) async {
      // DIE SCHÄTZUNG WIRFT: ONNX kann auf einem Gerät abstürzen
      // (fehlende Instruktion, kaputtes Modell). Das ist KEIN Grund,
      // die Einreichung zu verhindern - die manuelle Prüfung ist der
      // Fallback.
      altersdienst.schaetzungWirft = true;

      await nehmeAuf(tester);

      expect(tester.takeException(), isNull);
      expect(
        altersdienst.schaetzAnfragen,
        greaterThan(0),
        reason:
            'Die Schatzung wird versucht - erst ihr Fehlschlag '
            'schickt in die manuelle Pruefung.',
      );
      expect(
        find.text('GRUND: verify.pendingReason.noAi'),
        findsOneWidget,
        reason:
            'Ohne belastbare Schatzung sieht der Nutzer den Grund '
            '"keine KI".',
      );
      expect(dienst.submitAufrufe, 1);
    });

    testWidgets('das Modell laedt nicht (wirft) - die Einreichung laeuft '
        'weiter', (tester) async {
      // DAS MODELL WIRFT BEIM LADEN: Der Notfall-Pfad der Schätzung.
      // Die Auswertung fängt ihn ab und reicht trotzdem ein - sonst
      // stünde der Nutzer nach 15 Sekunden Aufnahme ohne jede
      // Rückmeldung da.
      altersdienst.ladenWirft = true;

      await nehmeAuf(tester);

      expect(tester.takeException(), isNull);
      expect(altersdienst.ladeAufrufe, greaterThan(0));
      expect(
        dienst.submitAufrufe,
        1,
        reason:
            'Der Lade-Fehler wird abgefangen - die Einreichung '
            'erfolgt trotzdem.',
      );
      expect(
        find.text('ABSCHLUSS'),
        findsOneWidget,
        reason: 'Der Nutzer kommt zum Abschluss, nicht in einen Fehler.',
      );
    });

    testWidgets('der Modell-Speicher wird freigegeben', (tester) async {
      // DIE FREIGABE: Das Modell belegt ca. 82 MB. Nach jeder
      // Verifizierung muss es weg - sonst bliebe der Speicher dauerhaft
      // belegt (Akku und RAM).
      final profil = profilMitAlter();
      altersdienst.schaetzung = AgeEstimation(
        estimatedAge: profil.age!.toDouble(),
        confidence: 1,
        faceCount: 1,
      );

      await zeige(tester);
      await tippeAufnahme(tester);
      await tippeStopp(tester);
      await warteAufAuswertung(tester);

      expect(tester.takeException(), isNull);
      expect(
        altersdienst.freigaben,
        greaterThan(0),
        reason: 'Nach der Schatzung muss der Modell-Speicher frei sein.',
      );
      expect(await speicher.getBool(verificationSubmittedKey), isTrue);
    });
  });
}
