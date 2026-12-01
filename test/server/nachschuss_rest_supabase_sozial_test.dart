// Die sozialen Wege des Datenbank-Dienstes (Geräte, Likes, Sperren).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/server/parts/supabase_db_sozial.dart 27 offene Zeilen.
// Der Teil ist ein `part of` von supabase_database_service.dart - die
// Tests laufen deshalb über die Hauptklasse [SupabaseDatabaseService],
// über die die App auch arbeitet (Vorbild:
// test/technical/supabase_database_service_test.dart).
//
// DER WEG: Der Ersatz-Server (test/support/fake_supabase_server.dart)
// beantwortet die Anfragen aus dem RAM und lässt sich mit eigenen
// Fehlerantworten programmieren. Genau das braucht die Übersetzung der
// Geräte-Fehler: nur ein Server, der den Text wirklich liefert, zeigt,
// was der Nutzer zu sehen bekommt.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Anmeldung gibt es weder Geräte-, Like- noch Match-Wege -
//     die App sagt, was los ist, statt ins Leere zu schreiben,
//   * Server-Fehler der Geräte-Tabelle werden in handlungsorientierte
//     Hinweise übersetzt (Migration fehlt vs. RLS vs. Grenze vs. Netz),
//   * die öffentliche Profil-Abfrage liefert bewusst keine Weitabfrage,
//   * eine ungültige Nutzer-ID wird beim Entsperren abgewiesen.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/auth/auth_exception.dart';
import 'package:thestia/services/server/supabase_database_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Die ID der anderen Person (eine UUID - der Server akzeptiert nur
/// gültige Peer-IDs).
const String _peerId = '00000000-0000-0000-0000-000000000001';

void main() {
  /// Der Ersatz-Server.
  late FakeSupabaseServer server;

  /// Der Dienst.
  late SupabaseDatabaseService db;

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
    db = SupabaseDatabaseService(supabase.Supabase.instance.client);
  });

  setUp(() {
    server.zeilen.clear();
    server.rpcAufrufe.clear();
    server.schreibvorgaenge.clear();
    server.pfade.clear();
    server.rpcAntworten.clear();
    server.rpcFehler.clear();
    server.fehlerAntworten.clear();
    server.antwortetMitFehler = false;
  });

  /// Stellt einen Serverfehler für die Geräte-Tabelle her.
  ///
  /// DER GRUND: Die Übersetzung arbeitet auf dem Text des Fehlers - nur
  /// ein Server, der diesen Text wirklich liefert, ist der Fall, den der
  /// Nutzer auf dem Gerät sieht.
  void geraeteFehler(String meldung) {
    server.fehlerAntworten['/rest/v1/auth_devices'] = (
      status: 400,
      body: jsonEncode(<String, dynamic>{'message': meldung}),
    );
  }

  group('Ohne Anmeldung', () {
    test('die privaten Wege melden fehlende Anmeldung', () async {
      // DER WEG: Ausloggen - danach hat der Dienst keine eigene ID mehr.
      await supabase.Supabase.instance.client.auth.signOut();

      await expectLater(
        db.upsertOwnDevice(
          deviceId: 'geraet-1',
          deviceName: 'Pixel',
          platform: 'android',
        ),
        throwsA(isA<AppException>()),
        reason: 'Ein Gerät ohne Konto anzumelden wäre eine Zeile ohne Nutzer.',
      );
      await expectLater(
        db.deleteOtherOwnDevices('geraet-1'),
        throwsA(isA<AppException>()),
      );
      await expectLater(db.createMatch(_peerId), throwsA(isA<AppException>()));
      await expectLater(db.insertLike(_peerId), throwsA(isA<AppException>()));
      await expectLater(db.deleteLike(_peerId), throwsA(isA<AppException>()));

      expect(
        await db.fetchMatches(),
        isEmpty,
        reason:
            'Ohne Konto gibt es keine Funken - eine Weitabfrage würde fremde '
            'Zeilen liefern.',
      );
      expect(await db.fetchMyLikes(), isEmpty);
      expect(await db.fetchLikesForMe(), isEmpty);

      await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
    });
  });

  group('Die Fehler der Geräte-Tabelle', () {
    test('ein fehlender Schemastand nennt die Migration', () async {
      geraeteFehler('Could not find the table in the schema cache');

      await expectLater(
        db.fetchOwnDevices(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'Meldung',
            contains('Migration 071'),
          ),
        ),
        reason:
            'Ohne die Migration ist die Liste leer - der Hinweis muss sagen, '
            'was zu tun ist.',
      );
    });

    test('eine verweigerte Zeilenebene nennt die Policies', () async {
      geraeteFehler('row-level security policy for table auth_devices');

      await expectLater(
        db.fetchOwnDevices(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'Meldung',
            contains('Policies'),
          ),
        ),
        reason:
            'RLS ist von der fehlenden Tabelle zu unterscheiden - sonst '
            'installiert der Nutzer zweimal dasselbe.',
      );
    });

    test('die Geräte-Grenze wird als Grenze erklärt', () async {
      geraeteFehler('maximal 20 geraete pro konto erreicht');

      await expectLater(
        db.fetchOwnDevices(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'Meldung',
            contains('Maximal 20 Geräte'),
          ),
        ),
        reason:
            'Die Grenze ist kein Serverfehler - der Nutzer soll Geräte '
            'abmelden statt warten.',
      );
    });

    test('ein Doppel-Eintrag wird als Konflikt erklärt', () async {
      server.fehlerAntworten['/rest/v1/auth_devices'] = (
        status: 409,
        body: jsonEncode(<String, dynamic>{
          'message': 'duplicate key value violates unique constraint',
          'code': '23505',
        }),
      );

      await expectLater(
        db.upsertOwnDevice(
          deviceId: 'geraet-2',
          deviceName: 'Pixel',
          platform: 'android',
        ),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'Meldung',
            contains('bereits registriert'),
          ),
        ),
        reason:
            'Ein zweites Anmelden desselben Geräts ist kein Absturz - der '
            'Konflikt wird erklärt.',
      );
    });

    test('eine abgelaufene Sitzung wird als solche benannt', () async {
      geraeteFehler('jwt expired');

      await expectLater(
        db.fetchOwnDevices(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'Meldung',
            contains('neu einloggen'),
          ),
        ),
      );
    });

    test('ein Netzfehler wird als Netzfehler benannt', () async {
      geraeteFehler('connection refused');

      await expectLater(
        db.fetchOwnDevices(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'Meldung',
            contains('Netz prüfen'),
          ),
        ),
        reason:
            'Ohne Netz ist die Liste nicht leer - der Nutzer soll das Netz '
            'prüfen, nicht die App neu installieren.',
      );
    });
  });

  group('Die übrigen Wege', () {
    test('die öffentliche Profil-Liste bleibt bewusst leer', () async {
      final profile = await db.fetchPublicProfiles();

      expect(profile, isEmpty);
      expect(
        server.pfade,
        isEmpty,
        reason:
            'Ohne Quell-IDs gibt es hier nichts Sinnvolles - eine '
            'Datenbank-Weitabfrage wäre der Unterschied zum geplanten Weg.',
      );
    });

    test('das Entsperren weist eine ungültige Nutzer-ID ab', () async {
      await expectLater(
        db.unblockUser('keine-gueltige-id'),
        throwsA(isA<AppException>()),
        reason:
            'Die Sperre geht an den Server - eine ungültige ID würde dort '
            'fehlschlagen, unverständlich für den Nutzer.',
      );
    });

    test('das Entsperren einer echten ID geht an die RPC', () async {
      await db.unblockUser(_peerId);

      expect(server.rpcAufrufe.last['funktion'], 'unblock_user');
      expect(server.rpcAufrufe.last['p_blocked'], _peerId);
    });
  });
}
