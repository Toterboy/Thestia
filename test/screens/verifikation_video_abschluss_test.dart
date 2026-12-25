// Der Abschluss der Video-Verifizierung (Einreichen und Freigabe).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/verification/parts/verificationvideoscreenstate.dart 75
// offene Zeilen - der ganze Abschluss-Fluss nach der Aufnahme
// (Frames, Selfie, Altersschätzung, Auto-Triage, Einreichen) war
// ungetestet. Die vorhandenen Tests enden dort, wo der echte
// Alters-Dienst seine ONNX-Modelle laden würde.
//
// DER WEG: Die Ersatzteile aus
// test/support/verifikation_video_helfer.dart - die Kamera liefert
// ein Selfie, der Alters-Dienst liefert Schätzungen, der
// Verifikations-Dienst zeichnet jeden Aufruf auf. So läuft der Fluss
// bis zum Ende durch, ohne Modelle und ohne Server.
//
// WAS HIER GEPRÜFT WIRD:
//   * passt die KI-Schätzung zum Profil-Alter, gibt die Auto-Triage
//     sofort frei (und der Merker "eingereicht" wird gesetzt),
//   * ohne KI, bei großer Abweichung oder fremdem Gesicht geht es in
//     die manuelle Prüfung - mit dem Grund, den der Nutzer sieht,
//   * schlägt das Einreichen fehl, steht ein VERSTÄNDLICHER Grund in
//     der Meldung (Kategorie statt Roh-Text - die Sicherheitslinie
//     lässt keine Technik auf den Bildschirm),
//   * der Modell-Speicher der Alters-KI wird nach der Schätzung
//     wieder freigegeben (sonst blieben ca. 82 MB belegt).
import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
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

  /// Das Profil mit einem Alter, das die KI liefern kann.
  ///
  /// DER GRUND: Die Auto-Triage vergleicht die Schätzung mit dem
  /// Alter aus dem Profil (birthDate -> age). Das Alter wird aus dem
  /// Profil GELESEN und nicht fest eingetragen - sonst würde der
  /// Test bei einer anderen Datumsrechnung still fehlschlagen.
  UserProfile profilMitAlter() => UserProfile(
    id: 'ich',
    name: 'Lena',
    bio: '',
    birthDate: DateTime(DateTime.now().year - 28, 6, 15),
  );

  /// Zeigt den Bildschirm und führt die Aufnahme bis zum Stopp aus.
  Future<void> nehmeAuf(WidgetTester tester, UserProfile profil) async {
    await zeigeVerifikation(
      tester,
      overrides: verifikationOverrides(
        dienst: dienst,
        alter: altersdienst,
        standort: standort,
        speicher: speicher,
        keystore: keystore,
        profil: profil,
      ),
    );
    await kameraFreigeben(tester);
    await tippeAufnahme(tester);
    await tippeStopp(tester);
    await warteAufAuswertung(tester);
  }

  group('Die automatische Freigabe', () {
    testWidgets('passt die Schaetzung zum Alter, wird sofort freigegeben', (
      tester,
    ) async {
      // DIE SCHÄTZUNG: Jeder Frame (5 aus dem Video + 1 Selfie) sieht
      // genau das Alter aus dem Profil - die Abweichung ist 0 und die
      // Auto-Triage darf frei geben.
      final profil = profilMitAlter();
      final jahre = profil.age!;
      altersdienst.schaetzung = AgeEstimation(
        estimatedAge: jahre.toDouble(),
        confidence: 1,
        faceCount: 1,
      );

      await nehmeAuf(tester, profil);

      expect(tester.takeException(), isNull);
      expect(
        find.text('ERGEBNIS: auto'),
        findsOneWidget,
        reason:
            'Bei unauffaelliger KI-Triage kommt der Nutzer direkt auf den '
            'Abschluss - er muss nicht auf die manuelle Pruefung warten.',
      );
      expect(
        dienst.autoAufrufe,
        1,
        reason: 'Die Freigabe muss erfragt werden.',
      );
      expect(
        dienst.nonceAnfragen,
        1,
        reason:
            'SECURITY-AUDIT 08.12.2026 (H-4): vor dem Auto-Aufruf wird die '
            'serverseitige Play-Integrity-Nonce angefordert - die Nonce '
            'darf nicht mehr aus dem Client stammen.',
      );
      expect(
        dienst.submitAufrufe,
        0,
        reason: 'Manuell wird nichts eingereicht.',
      );
      expect(dienst.autoAlter, jahre.toDouble());
      expect(dienst.autoGesichter, 1);
      expect(
        dienst.autoAbweichung,
        0,
        reason:
            'Die Abweichung zum Profil-Alter ist null - genau darum '
            'geht es in die Auto-Triage.',
      );
      expect(
        await speicher.getBool(verificationSubmittedKey),
        isTrue,
        reason:
            'Der Merker "eingereicht" muss gesetzt werden - sonst zeigt '
            'das Profil die Verifikation nie als laufend an.',
      );
    });

    testWidgets('alle sechs Samples werden geschaetzt und der Speicher frei', (
      tester,
    ) async {
      // DIE KETTE: Fünf Frames aus dem Video plus das Selfie - sechs
      // Schätzungen, aus denen der Median entsteht. Danach muss der
      // Modell-Speicher (ca. 82 MB) wieder frei sein.
      final profil = profilMitAlter();
      altersdienst.schaetzung = AgeEstimation(
        estimatedAge: profil.age!.toDouble(),
        confidence: 1,
        faceCount: 1,
      );

      await nehmeAuf(tester, profil);

      expect(tester.takeException(), isNull);
      expect(
        thumbnails.anfragen,
        5,
        reason:
            'Fuenf Zeitpunkte im Video werden zu Frames - ohne sie '
            'haette der Median keine Grundlage.',
      );
      expect(
        altersdienst.schaetzAnfragen,
        6,
        reason: 'Fuenf Video-Frames und das Selfie werden geschaetzt.',
      );
      expect(
        altersdienst.freigaben,
        greaterThan(0),
        reason:
            'Der Modell-Speicher muss nach der Schatzung frei werden - '
            'sonst belegt die KI dauerhaft 82 MB.',
      );
      expect(kamera.selfies, 1, reason: 'Genau ein Selfie wird geholt.');
      expect(
        File(kamera.letzterSelfiePfad!).existsSync(),
        isFalse,
        reason:
            'Das Selfie muss nach dem Lesen geloescht werden - es ist '
            'Biometrie und darf nicht im Cache liegen bleiben.',
      );
      expect(standort.standortAnfragen, greaterThan(0));
      expect(
        standort.speicherAnrufe,
        greaterThan(0),
        reason: 'Der Standort wird mit dem Video abgelegt.',
      );
      expect(dienst.speicherAufrufe, 1, reason: 'Das Video wird gesichert.');
    });
  });

  group('Die manuelle Pruefung', () {
    testWidgets('ohne KI-Modell geht es manuell - mit Grund', (tester) async {
      // DIE KI FEHLT: Das Modell lädt nicht (auf manchen Geräten fehlt
      // die native Bibliothek). Der Fall darf die Einreichung NICHT
      // verhindern - er geht in die manuelle Prüfung.
      final profil = profilMitAlter();
      altersdienst.modellGeladen = false;

      await nehmeAuf(tester, profil);

      expect(tester.takeException(), isNull);
      expect(
        find.text('GRUND: verify.pendingReason.noAi'),
        findsOneWidget,
        reason:
            'Der Nutzer soll sehen, WARUM geprueft wird - "keine KI" ist '
            'etwas anderes als "dein Alter passt nicht".',
      );
      expect(find.text('ERGEBNIS: pending'), findsOneWidget);
      expect(dienst.autoAufrufe, 0, reason: 'Ohne KI keine Auto-Triage.');
      expect(dienst.submitAufrufe, 1);
      expect(
        dienst.submitAlter,
        isNull,
        reason: 'Ohne Schatzung geht kein Alter an die manuelle Pruefung.',
      );
      expect(dienst.submitGesichter, isNull);
      expect(
        await speicher.getBool(verificationSubmittedKey),
        isTrue,
        reason: 'Die manuelle Pruefung ist eine ANGENOMMENE Einreichung.',
      );
    });

    testWidgets('grosse Abweichung bleibt manuell - mit Abweichung als Grund', (
      tester,
    ) async {
      // DIE ABWEICHUNG: Die KI schätzt fünf Jahre neben dem Profil-
      // Alter - zu weit für die Auto-Triage (Grenze: 2 Jahre). Der
      // Nutzer soll die Zahl sehen, nicht nur "wird geprüft".
      final profil = profilMitAlter();
      final jahre = profil.age!;
      altersdienst.schaetzung = AgeEstimation(
        estimatedAge: (jahre + 5).toDouble(),
        confidence: 1,
        faceCount: 1,
      );

      await nehmeAuf(tester, profil);

      expect(tester.takeException(), isNull);
      expect(
        dienst.autoAufrufe,
        0,
        reason: 'Fuenf Jahre Abweichung sind zu viel.',
      );
      expect(
        find.text('GRUND: verify.pendingReason.deviation'),
        findsOneWidget,
      );
      expect(
        find.text('ABWEICHUNG: 5.0'),
        findsOneWidget,
        reason:
            'Die Abweichung wird als Zahl angezeigt - Transparenz '
            'gegenueber dem Nutzer.',
      );
      expect(dienst.submitAufrufe, 1);
      expect(dienst.submitAlter, (jahre + 5).toDouble());
      expect(dienst.submitGesichter, 1);
    });

    testWidgets('fremdes Gesicht in einem Frame heisst manuell', (
      tester,
    ) async {
      // ZWEI GESICHTER: Jemand anderes ist im Bild - die Auto-Triage
      // darf hier nie frei geben. Die manuelle Prüfung bekommt die
      // Gesichtszahl mit (0 = nicht "genau ein Gesicht").
      final profil = profilMitAlter();
      altersdienst.schaetzung = AgeEstimation(
        estimatedAge: profil.age!.toDouble(),
        confidence: 1,
        faceCount: 2,
      );

      await nehmeAuf(tester, profil);

      expect(tester.takeException(), isNull);
      expect(
        find.text('GRUND: verify.pendingReason.faces'),
        findsOneWidget,
        reason:
            'Der Grund "fremdes Gesicht" ist fuer den Nutzer wichtig - '
            'er weiss sonst nicht, was schiefging.',
      );
      expect(
        dienst.autoAufrufe,
        0,
        reason: 'Zwei Gesichter duerfen nie auto frei.',
      );
      expect(dienst.submitAufrufe, 1);
      expect(
        dienst.submitGesichter,
        0,
        reason: 'Die Pruefung bekommt mit: es war NICHT genau ein Gesicht.',
      );
    });
  });

  group('Das fehlgeschlagene Einreichen', () {
    testWidgets('der verständliche Grund steht in der Meldung', (tester) async {
      // DER FEHLER: Die Einreichung lehnt ab (z. B. "Server lehnte ab").
      // SICHERHEITSLINIE 25.12.2026 + NUTZERWUNSCH "verständlich für
      // alle": Der Roh-Text bleibt intern - auf dem Bildschirm steht
      // die verständliche Kategorie.
      final profil = profilMitAlter();
      dienst.submitErgibt = false;
      dienst.einreichungsFehler =
          'Server lehnte die Einreichung ab: Video unlesbar';
      dienst.einreichungsGrund = VerifySubmitGrundArt.serverAbgelehnt;
      altersdienst.modellGeladen = false;

      await nehmeAuf(tester, profil);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('verify.submitFailed')),
        findsOneWidget,
        reason:
            'Die verständliche Meldung muss sichtbar sein - sonst bleibt '
            'der Nutzer ohne Feedback.',
      );
      expect(
        find.textContaining('Server lehnte die Einreichung ab'),
        findsNothing,
        reason:
            'SICHERHEITSLINIE: Der Roh-Text (mit Technik) darf NICHT auf '
            'den Bildschirm - er bleibt im internen Protokoll.',
      );
      expect(
        find.text('ABSCHLUSS'),
        findsNothing,
        reason:
            'Bei einem Fehlschlag darf NICHT auf den Abschluss '
            'navigiert werden - der Nutzer bliebe sonst ohne Feedback.',
      );
      expect(
        await speicher.getBool(verificationSubmittedKey),
        isNull,
        reason: 'Ohne Einreichung gibt es keinen Merker.',
      );
    });

    testWidgets('ohne Detail steht die allgemeine Meldung', (tester) async {
      // OHNE GRUND: Manche Fehler kommen ohne Detail (z. B. ein
      // Abbruch ohne Meldung). Dann gibt es die allgemeine Meldung -
      // aber nie eine leere Box.
      final profil = profilMitAlter();
      dienst.submitErgibt = false;
      dienst.einreichungsFehler = null;
      dienst.einreichungsGrund = null;
      altersdienst.modellGeladen = false;

      await nehmeAuf(tester, profil);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('verify.submitFailed')),
        findsOneWidget,
        reason:
            'Ohne Detail bleibt die allgemeine Meldung - sichtbar, '
            'nicht still.',
      );
      expect(find.text('ABSCHLUSS'), findsNothing);
    });

    testWidgets('fehlt das Video, sagt die Meldung was zu tun ist', (
      tester,
    ) async {
      // KEIN VIDEO (25.12.2026, NUTZERWUNSCH "verständlich für alle"):
      // Statt Technik ("Kein Video im lokalen Speicher gefunden") sagt
      // die Meldung dem Nutzer, was er tun kann: neu aufnehmen.
      final profil = profilMitAlter();
      dienst.submitErgibt = false;
      dienst.einreichungsGrund = VerifySubmitGrundArt.keinVideo;
      altersdienst.modellGeladen = false;

      await nehmeAuf(tester, profil);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('verify.submitFailedNoVideo')),
        findsOneWidget,
        reason: 'Der Nutzer soll wissen: Video neu aufnehmen hilft.',
      );
      expect(find.text('ABSCHLUSS'), findsNothing);
    });
  });
}
