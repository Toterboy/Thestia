// Die Partner-Profile-Wege des Quiz-Dienstes.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/dating_hour/quiz_service.dart 24 offene Zeilen - und zwar
// genau die Wege, die das FREIGESCHALTENE Profil lesen:
// getPartnerProfile, fetchPartnerProfile und _fullProfileFromRow. Diese
// Zeilen entscheiden, was das Match nach bestandenem Quiz über seinen
// Partner sieht - und ob ein Serverfehler die Freischaltung kaputt
// macht.
//
// DER WEG: Der Client zeigt auf den Ersatz-Server aus
// test/support/fake_supabase_server.dart. Der Test stellt die drei
// Fülle: freigeschaltet (mit Geburtsdatum), freigeschaltet (nur Alter -
// der Server liefert bewusst kein exaktes Datum mehr) und nicht
// freigeschaltet (eingeschränkte Sicht).
//
// WAS HIER GEPRÜFT WIRD:
//   * getPartnerProfile liefert die Server-Zeile und fährt bei einem
//     Serverfehler auf null (kein Absturz, kein erfundenes Profil),
//   * fetchPartnerProfile liefert bei Freischaltung (unlockLevel 2) das
//     VOLLE Profil inklusive Geburtsdatum,
//   * ohne Geburtsdatum wird das Alter zurückgerechnet (Audit M-3),
//   * ohne Freischaltung kommt die eingeschränkte Sicht
//     (UserProfile.fromPublicView) - die sensiblen Felder fehlen dort.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/dating_hour/quiz_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

void main() {
  late FakeSupabaseServer server;
  late QuizService service;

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
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    server.rpcAntworten.clear();
    server.rpcFehler.clear();
    server.pfade.clear();
    server.antwortetMitFehler = false;
    service = QuizService(supabase.Supabase.instance.client);
  });

  /// Die Server-Zeile eines freigeschalteten Profils.
  ///
  /// [mitGeburtsdatum] steuert den Audit-Fall M-3: ab Freischaltstufe 2
  /// liefert der Server kein exaktes birth_date mehr, sondern nur das
  /// Alter.
  Map<String, dynamic> profilZeile({bool mitGeburtsdatum = true}) {
    return <String, dynamic>{
      'user_id': 'partner-1',
      'name': 'Mira',
      'bio': 'Kaffee und Klettern',
      'interests': <String>['Reisen', 'Kochen'],
      'gender': 'w',
      if (mitGeburtsdatum) 'birth_date': '1998-05-04' else 'age': 28,
      'personality_type': 'INFP',
      'intro_text': 'Hallo, ich bin Mira',
      'intro_audio_path': 'partner-1/intro.m4a',
      'is_verified': true,
    };
  }

  group('Das Partner-Profil im Quiz', () {
    test('die Server-Zeile wird gelesen', () async {
      server.rpcAntworten['get_match_partner_profile'] = <String, dynamic>{
        'unlocked': true,
        'unlockLevel': 2,
        'profile': profilZeile(),
      };

      final roh = await service.getPartnerProfile(7);

      expect(roh, isNotNull);
      expect(roh!['unlocked'], isTrue);
      expect((roh['profile'] as Map)['name'], 'Mira');
    });

    test('bei einem Serverfehler gibt es kein Profil', () async {
      server.rpcFehler.add('get_match_partner_profile');

      // DER GRUND: Das Partner-Profil ist die Belohnung des Quiz. Ein
      // Serverfehler darf weder abstürzen lassen noch ein Profil
      // erfinden - der Bildschirm entscheidet dann selbst, was er zeigt.
      expect(await service.getPartnerProfile(7), isNull);
      expect(await service.fetchPartnerProfile(7), isNull);
    });

    test('freigeschaltet liefert das volle Profil mit Geburtsdatum', () async {
      server.rpcAntworten['get_match_partner_profile'] = <String, dynamic>{
        'unlocked': true,
        'unlockLevel': 2,
        'profile': profilZeile(),
      };

      final ergebnis = await service.fetchPartnerProfile(7);

      expect(ergebnis, isNotNull);
      expect(ergebnis!.unlocked, isTrue, reason: 'Stufe 2 ist freigeschaltet.');
      expect(ergebnis.unlockLevel, 2);
      expect(ergebnis.profile.name, 'Mira');
      expect(ergebnis.profile.bio, 'Kaffee und Klettern');
      expect(ergebnis.profile.interests, ['Reisen', 'Kochen']);
      expect(ergebnis.profile.gender, 'w');
      expect(ergebnis.profile.personalityType, 'INFP');
      expect(ergebnis.profile.introText, 'Hallo, ich bin Mira');
      expect(ergebnis.profile.introAudioPath, 'partner-1/intro.m4a');
      expect(ergebnis.profile.isVerified, isTrue);
      expect(
        ergebnis.profile.birthDate,
        DateTime(1998, 5, 4),
        reason: 'Das Geburtsdatum kommt als Text vom Server.',
      );
    });

    test('ohne Geburtsdatum wird das Alter zurueckgerechnet', () async {
      server.rpcAntworten['get_match_partner_profile'] = <String, dynamic>{
        'unlocked': true,
        'unlockLevel': 2,
        'profile': profilZeile(mitGeburtsdatum: false),
      };

      final ergebnis = await service.fetchPartnerProfile(7);

      // AUDIT M-3: Der Server liefert ab Stufe 2 kein exaktes Datum mehr.
      expect(
        ergebnis!.profile.birthDate,
        DateTime(DateTime.now().year - 28, 1, 1),
        reason: 'Aus dem Alter wird das Geburtsjahr angenähert.',
      );
    });

    test('ohne Freischaltung bleibt die Sicht eingeschraenkt', () async {
      server.rpcAntworten['get_match_partner_profile'] = <String, dynamic>{
        'unlocked': false,
        'unlockLevel': 1,
        'profile': <String, dynamic>{
          'user_id': 'partner-1',
          'name': 'Mira',
          'age': 28,
        },
      };

      final ergebnis = await service.fetchPartnerProfile(7);

      expect(ergebnis, isNotNull);
      expect(
        ergebnis!.unlocked,
        isFalse,
        reason: 'Ohne bestandenes Quiz gibt es keine volle Sicht.',
      );
      expect(ergebnis.unlockLevel, 1);
      // Die eingeschränkte Sicht kommt aus fromPublicView - der Name
      // steht, die sensiblen Felder nicht.
      expect(ergebnis.profile.name, 'Mira');
      expect(ergebnis.profile.introAudioPath, isNull);
    });
  });
}
