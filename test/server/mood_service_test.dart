// Der Mood-Dienst (set_user_mood / get_user_mood).
//
// ANLASS (20.12.2026, Funktions-Inventar): Der Dienst war bisher nur
// indirekt über den Picker-Bildschirm getestet - die RPCs selbst, die
// Fehler-Übersetzung (AppException statt Rohfehler) und der Fall
// "ohne Anmeldung" waren nie geprüft.
//
// WAS HIER GEPRÜFT WIRD:
//   * setMood meldet den Wert an den Server (genau die richtige RPC),
//   * ein Serverfehler wird als AppException gemeldet,
//   * ohne Anmeldung ist kein Tages-Mood da,
//   * getMoodForUser liest den Wert aus (auch unbekannte Werte),
//   * ein Lese-Fehler wird als AppException gemeldet.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/profile/user_mood.dart';
import 'package:thestia/services/auth/auth_exception.dart';
import 'package:thestia/services/server/mood_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

void main() {
  late FakeSupabaseServer server;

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
    server.rpcAufrufe.clear();
    server.rpcFehler.clear();
  });

  group('Das Speichern des Moods', () {
    test('der Wert geht an den Server', () async {
      final dienst = MoodService(supabase.Supabase.instance.client);
      await dienst.setMood(Mood.happy);

      final aufrufe = server.rpcAufrufe
          .where((a) => a['funktion'] == 'set_user_mood')
          .toList();
      expect(aufrufe, hasLength(1), reason: 'Genau eine RPC zum Speichern.');
      expect(
        aufrufe.single['p_mood'],
        'happy',
        reason: 'Der Datenbank-Wert muss als p_mood mitgehen.',
      );
    });

    test('ein Serverfehler wird als AppException gemeldet', () async {
      server.rpcFehler.add('set_user_mood');
      final dienst = MoodService(supabase.Supabase.instance.client);

      await expectLater(
        dienst.setMood(Mood.relaxed),
        throwsA(isA<AppException>()),
        reason:
            'Das UI fängt AppException ab - ein Rohfehler wuerde als '
            'unlesbare Meldung durchrutschen.',
      );
    });
  });

  group('Das Lesen des Moods', () {
    test('ohne Anmeldung gibt es keinen Tages-Mood', () async {
      // Ein Client OHNE Sitzung.
      final ohneKonto = supabase.SupabaseClient(
        'https://example.supabase.co',
        'test-key',
      );
      final dienst = MoodService(ohneKonto);
      expect(await dienst.getTodayMood(), isNull);
    });

    test('der Wert kommt vom Server', () async {
      server.rpcAntworten['get_user_mood'] = 'thoughtful';
      final dienst = MoodService(supabase.Supabase.instance.client);

      expect(await dienst.getTodayMood(), Mood.thoughtful);
    });

    test('kein Eintrag ist null', () async {
      server.rpcAntworten['get_user_mood'] = null;
      final dienst = MoodService(supabase.Supabase.instance.client);

      expect(await dienst.getTodayMood(), isNull);
    });

    test('ein unbekannter Wert laesst die App nicht abstuerzen', () async {
      server.rpcAntworten['get_user_mood'] = 'ganz_neu';
      final dienst = MoodService(supabase.Supabase.instance.client);

      expect(
        await dienst.getTodayMood(),
        isNull,
        reason: 'Fremde Werte aus der Datenbank werden zu "kein Mood".',
      );
    });

    test('ein Lese-Fehler wird als AppException gemeldet', () async {
      server.rpcFehler.add('get_user_mood');
      final dienst = MoodService(supabase.Supabase.instance.client);

      await expectLater(dienst.getTodayMood(), throwsA(isA<AppException>()));
    });
  });
}
