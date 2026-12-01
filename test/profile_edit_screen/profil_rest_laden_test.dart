// Die Übernahme eines freigegebenen Einspruchs-Bildes.
//
// ANLASS: Die Coverage-Messung zeigte für
// lib/screens/profile/parts/profileditladen.dart offene Zeilen -
// genau der Weg, auf dem ein zu Unrecht abgelehntes Bild doch noch
// das Profilbild wird. Er funktioniert nur komplett: herunterladen,
// verschlüsseln, hochladen, ins Profil übernehmen. Fällt eine
// Zwischenstelle aus, darf der Bildschirm trotzdem weiter nutzbar
// bleiben.
//
// DER WEG: Der Fake-Server liefert die Einspruchs-Entscheidung
// (freigegeben) und nimmt die Uploads entgegen - der Test prüft am
// Ende, WAS beim Server gelandet ist (Bild heruntergeladen,
// verschlüsselt hochgeladen, Fotos geschrieben).
//
// WAS HIER GEPRÜFT WIRD:
//   * nach der Freigabe übernimmt der Nutzer das Bild - es wird aus
//     dem Prüfungsort geholt, verschlüsselt hochgeladen und landet
//     in den Profilfotos,
//   * schlägt das Hochladen fehl, gibt es keinen Absturz und keine
//     "übernommen"-Meldung (die Meldung wäre eine Lüge).
import 'package:flutter_test/flutter_test.dart';
// Das Plattform-Interface wird von permission_handler exportiert, aber
// nicht weitergereicht - der Test setzt die Attrappe darüber.
// ignore: depend_on_referenced_packages
import 'package:permission_handler_platform_interface/permission_handler_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'hilfen.dart';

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

  /// Die freigegebene Einspruchs-Entscheidung.
  void einspruchFreigegeben() {
    server.rpcAntworten['get_my_photo_appeal'] = <String, dynamic>{
      'id': 'appeal-1',
      'status': 'approved',
      'storagePath': 'einspruch/foto.jpg',
    };
  }

  /// Tippt "Jetzt verwenden" im Freigabe-Dialog.
  Future<void> verwendeBild(WidgetTester tester) async {
    final knopf = find.text(L10n.tWithoutContext('profile.appeal.useBtn'));
    expect(knopf, findsOneWidget, reason: 'Der Knopf muss da sein.');
    await tester.tap(knopf);
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  group('Die Übernahme des Einspruchs-Bildes', () {
    testWidgets('das freigegebene Bild wird das Profilbild', (tester) async {
      einspruchFreigegeben();

      await profileEditScreenPump(tester, profileEditScreenProfil);
      expect(
        find.text(L10n.tWithoutContext('profile.appeal.approvedTitle')),
        findsOneWidget,
        reason:
            'Die Freigabe fragt, ob das Bild übernommen werden '
            'soll.',
      );

      await verwendeBild(tester);

      expect(
        server.pfade.where((p) => p.contains('einspruch/foto.jpg')),
        isNotEmpty,
        reason:
            'Das Bild kommt aus dem Prüfungsort - von dort und '
            'nirgendwo anders.',
      );
      expect(
        server.pfade.where((p) => p.contains('ich/avatar.jpg')),
        isNotEmpty,
        reason:
            'Das Bild wird als neues Profilbild hochgeladen '
            '(verschlüsselt, unter dem festen Pfad).',
      );
      expect(
        server.schreibvorgaenge.where(
          (s) => s['tabelle'] == 'profiles' && s.containsKey('photos'),
        ),
        isNotEmpty,
        reason:
            'Die Fotos werden mit dem neuen Bild geschrieben - '
            'sonst sieht es niemand.',
      );
      expect(
        find.text(L10n.tWithoutContext('profile.appeal.applied')),
        findsOneWidget,
        reason: 'Der Nutzer sieht: übernommen.',
      );
    });

    testWidgets('ein Fehler beim Übernehmen stürzt nicht ab', (tester) async {
      einspruchFreigegeben();
      // Der Upload des Profilbilds schlägt fehl - der Download des
      // Prüfungsbilds bleibt davon unberührt.
      server.fehlerAntworten['ich/avatar.jpg'] = (
        status: 500,
        body: '{"message":"Speicher voll"}',
      );

      await profileEditScreenPump(tester, profileEditScreenProfil);
      await verwendeBild(tester);

      expect(tester.takeException(), isNull, reason: 'Kein Absturz.');
      expect(
        find.text(L10n.tWithoutContext('profile.appeal.applied')),
        findsNothing,
        reason:
            'Ohne Erfolg darf die "übernommen"-Meldung nicht '
            'erscheinen - sie wäre eine Lüge.',
      );
    });
  });
}
