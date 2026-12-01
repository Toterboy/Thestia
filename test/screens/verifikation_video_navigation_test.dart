// Der Zurück-Knopf der Video-Verifizierung.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/verification/parts/verificationvideoscreenstate.dart die
// offenen Zeilen 591-593 - die Entscheidung des Zurück-Knopfs. Sie
// sieht unspektakulär aus, ist aber der Unterschied zwischen "die
// App lässt mich zurück" und "ich stecke im Bildschirm fest": OHNE
// Verlauf (direkt geöffnet) führt der Knopf zur Startseite, MIT
// Verlauf auf die vorherige Seite.
//
// DER WEG: Zwei Router - einer mit der Verifikation als eigenständiger
// Route (kein Verlauf), einer mit ihr als Unterseite (es gibt eine
// Seite davor).
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Verlauf landet der Nutzer auf der Startseite (nicht in
//     einer leeren Route),
//   * mit Verlauf kommt er auf die Seite zurück, von der er kam.
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/models/profile/user_profile.dart';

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
    // Die Frames: aufgenommen wird hier nicht, aber der Ersatz muss
    // trotzdem antworten - sonst wartet ein unerwarteter Aufruf endlos.
    ThumbnailErsatz().installieren();
    CameraPlatform.instance = kamera;
    addTearDown(kamera.aufraeumen);
    addTearDown(() => CameraPlatform.instance = original);
  });

  List<Override> overrides() => verifikationOverrides(
    dienst: dienst,
    alter: altersdienst,
    standort: standort,
    speicher: speicher,
    keystore: keystore,
    profil: const UserProfile(id: 'ich', name: 'Lena', bio: ''),
  );

  testWidgets('ohne Verlauf fuehrt der Zurueck-Knopf zur Startseite', (
    tester,
  ) async {
    // DIREKT GEÖFFNET: Die Verifikation kam ohne Seiten davor (z. B.
    // über einen tiefen Link). Ein Zurück-Knopf ohne Verlauf würde
    // ins Leere zeigen - die App schickt deshalb zur Startseite.
    await zeigeVerifikation(tester, overrides: overrides());
    await kameraFreigeben(tester);
    expect(find.byIcon(Icons.videocam), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      find.text('STARTSEITE'),
      findsOneWidget,
      reason:
          'Ohne Verlauf gehoert die Startseite hinter den Zurueck-Knopf - '
          'sonst steht der Nutzer vor einem leeren Bildschirm.',
    );
    expect(
      find.byIcon(Icons.videocam),
      findsNothing,
      reason:
          'Der Bildschirm der Verifikation ist weg - nicht doppelt '
          'auf dem Stapel.',
    );
  });

  testWidgets('mit Verlauf oeffnet der Zurueck-Knopf die vorherige Seite', (
    tester,
  ) async {
    // MIT VORHERIGER SEITE: Die Verifikation wurde von einer anderen
    // Seite aus geöffnet - dann gehört diese Seite (und nicht die
    // Startseite) hinter den Zurück-Knopf.
    await zeigeVerifikation(tester, overrides: overrides(), mitVerlauf: true);
    await kameraFreigeben(tester);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      find.text('VORHERSEITE'),
      findsOneWidget,
      reason:
          'Mit Verlauf kommt der Nutzer auf die Seite zurueck, von der '
          'er kam - der Verlauf wird nicht verworfen.',
    );
    expect(find.text('STARTSEITE'), findsNothing);
  });
}
