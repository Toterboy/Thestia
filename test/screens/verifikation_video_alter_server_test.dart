// Das Profil-Alter als Fallback vom Server (Video-Verifizierung).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/verification/parts/verificationvideoscreenstate.dart die
// offenen Zeilen 439-448 - der Fallback für das fehlende Profil-Alter.
// Ohne stated fiel die Auto-Triage STANDSMESSIG in die manuelle
// Prüfung, obwohl die KI-Abweichung längst in Ordnung war.
//
// DER WEG: Der [FakeSupabaseServer] beantwortet die RPC
// get_public_profile - so lässt sich der Fall stellen "das Profil hat
// (noch) kein Alter, der Server kennt es".
//
// WAS HIER GEPRÜFT WIRD:
//   * fehlt das Alter im Profil, holt es der Screen vom Server (und
//     nutzt es für die Auto-Triage - die Freigabe klappt dann SOFORT
//     statt in die manuelle Prüfung zu fallen),
//   * kennt der Server das Alter nicht, bleibt die manuelle Prüfung -
//     mit dem Grund "kein Alter" für den Nutzer,
//   * an den Server geht die eigene Nutzer-ID (nicht die eines
//     anderen).
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/services/transit/age_estimation_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import '../support/router_harness.dart';
import '../support/verifikation_video_helfer.dart';

void main() {
  late FakeSupabaseServer server;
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

    // DER SERVER: Der Client bekommt den Ersatz - jede Anfrage der
    // App läuft hinein, statt ins Netz.
    server = FakeSupabaseServer(userId: 'ich');
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
    // DIE SITZUNG: Ohne sie meldet der Screen "niemand eingeloggt" und
    // der Fallback würde gar nicht erst versucht.
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    original = CameraPlatform.instance;
    dienst = VideoDienst();
    altersdienst = Altersdienst();
    kamera = SelfieKamera()..legeAufnahmeAn();
    standort = StandortErsatz();
    speicher = TestSpeicher();
    keystore = TestKeystore();
    // Die Frames: ohne den Ersatz wartet der Aufruf endlos - hier wird
    // nichts gezählt, aber er muss antworten.
    ThumbnailErsatz().installieren();
    server.rpcAufrufe.clear();
    server.rpcAntworten.clear();
    CameraPlatform.instance = kamera;
    addTearDown(kamera.aufraeumen);
    addTearDown(() => CameraPlatform.instance = original);
  });

  /// Das Profil OHNE Alter (kein birthDate gesetzt).
  ///
  /// DER GRUND: Genau dann greift der Fallback - ist das Alter im
  /// Profil, wird der Server nie gefragt.
  UserProfile profilOhneAlter() =>
      const UserProfile(id: 'ich', name: 'Lena', bio: '');

  /// Zeigt den Bildschirm und führt die Aufnahme bis zum Stopp aus.
  Future<void> nehmeAuf(WidgetTester tester) async {
    await zeigeVerifikation(
      tester,
      overrides: verifikationOverrides(
        dienst: dienst,
        alter: altersdienst,
        standort: standort,
        speicher: speicher,
        keystore: keystore,
        profil: profilOhneAlter(),
      ),
    );
    await kameraFreigeben(tester);
    await tippeAufnahme(tester);
    await tippeStopp(tester);
    await warteAufAuswertung(tester);
  }

  testWidgets('fehlt das Alter im Profil, kommt es vom Server - und gibt '
      'sofort frei', (tester) async {
    // DIE SCHÄTZUNG TRIFFT: 28 Jahre - und der Server kennt für das
    // eigene Konto ebenfalls 28. Die Abweichung ist 0, die
    // Auto-Triage darf frei geben. OHNE den Fallback wäre das Alter
    // null und der Fall stünde in der manuellen Prüfung.
    server.rpcAntworten['get_public_profile'] = <String, dynamic>{'age': 28};
    altersdienst.schaetzung = const AgeEstimation(
      estimatedAge: 28,
      confidence: 1,
      faceCount: 1,
    );

    await nehmeAuf(tester);

    expect(tester.takeException(), isNull);
    expect(
      server.rpcAufrufe.any(
        (aufruf) =>
            aufruf['funktion'] == 'get_public_profile' &&
            aufruf['p_user_id'] == 'ich',
      ),
      isTrue,
      reason:
          'Gefragt wird das Profil der EIGENEN Nutzer-ID - nie das '
          'einer anderen Person.',
    );
    expect(
      find.text('ERGEBNIS: auto'),
      findsOneWidget,
      reason:
          'Mit dem Alter vom Server ist die Abweichung 0 - die Freigabe '
          'muss sofort kommen, nicht erst nach manueller Pruefung.',
    );
    expect(dienst.autoAufrufe, 1);
    expect(dienst.autoAlter, 28);
    expect(
      dienst.autoAbweichung,
      0,
      reason: 'Server-Alter und KI-Schaetzung stimmen ueberein.',
    );
  });

  testWidgets('kennt der Server das Alter nicht, bleibt die manuelle '
      'Pruefung', (tester) async {
    // KEIN ALTER IRGENDWO: Weder Profil noch Server liefern eines -
    // dann ist die manuelle Prüfung die sichere Richtung. Der Nutzer
    // sieht aber den Grund ("kein Alter"), nicht nur "wird geprüft".
    altersdienst.schaetzung = const AgeEstimation(
      estimatedAge: 28,
      confidence: 1,
      faceCount: 1,
    );

    await nehmeAuf(tester);

    expect(tester.takeException(), isNull);
    expect(
      server.rpcAufrufe.any(
        (aufruf) => aufruf['funktion'] == 'get_public_profile',
      ),
      isTrue,
      reason:
          'Der Server wird gefragt - erst seine Leere schickt in '
          'die manuelle Pruefung.',
    );
    expect(dienst.autoAufrufe, 0, reason: 'Ohne Alter keine Auto-Triage.');
    expect(
      find.text('GRUND: verify.pendingReason.noStated'),
      findsOneWidget,
      reason:
          'Der Grund "kein Alter" wird angezeigt - der Nutzer weiss '
          'sonst nicht, warum geprueft wird.',
    );
    expect(dienst.submitAufrufe, 1);
    expect(
      dienst.submitAlter,
      28,
      reason:
          'Die KI-Schaetzung geht als Orientierung mit - sie hilft '
          'der manuellen Pruefung.',
    );
  });
}
