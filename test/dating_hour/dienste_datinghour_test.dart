// Die Dating-Hour-Wege zum Server (Beitritt, Präferenzen, Sessions).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/dating_hour/dating_hour_service.dart 92 offene Zeilen.
// Getestet waren die Zeitregeln und der Beitritt - alles andere (die
// Teilnahme-Abfrage, Präferenzen, Austritt, Gespräch beenden, der
// automatische Funke, Sessions, Entscheidungen) lief ins Leere.
//
// DER GRUND: Diese Wege sind der ganze Zustand der Dating Hour auf dem
// Gerät. Besonders kritisch: die Teilnehmerzahl soll bei einem Fehler
// 0 liefern (die Anzeige darf nicht hängen), und ein Gesprächsende ist
// ein aktives "ich will das nicht" - es darf keinen automatischen
// Funke erzeugen. Das prüft der Server, aber der Client muss es sauber
// übermitteln.
//
// DER WEG: Der Server ist der [FakeSupabaseServer] (test/support/
// fake_supabase_server.dart); die Zeit kommt über den Test-Haken des
// [ServerTimeService].
//
// WAS HIER GEPRÜFT WIRD:
//   * das aktuelle Event kommt vom Server (oder null),
//   * die Teilnahme-Abfrage liest die eigene Zeile,
//   * der Beitritt ruft die beiden RPCs, ein unbeitretbares Event wird
//     abgewiesen,
//   * die Präferenzen werden gespeichert,
//   * die Teilnehmerzahl ist bei einem Fehler 0,
//   * Austritt, Gesprächsende und Funke-Rückfrage melden ihr Ergebnis,
//   * Sessions werden robust gelesen (kaputte Zeilen = null),
//   * die Entscheidung wird mit dem richtigen Wert übermittelt.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Präfix, weil supabase_flutter ein eigenes LocalStorage mitbringt.
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/dating_hour/dating_hour_models.dart';
import 'package:thestia/services/dating_hour/dating_hour_service.dart';
import 'package:thestia/services/server/server_time_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final service = DatingHourService();
  late FakeSupabaseServer server;

  /// Der Server wurde in diesem Prozess noch nicht gestartet.
  var serverGestartet = false;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
  });

  setUp(() async {
    if (!serverGestartet) {
      serverGestartet = true;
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
    }
    server.rpcAntworten.clear();
    server.rpcAufrufe.clear();
    server.rpcFehler.clear();
    server.zeilen.clear();
    ServerTimeService.instance.resetForTesting();
  });

  /// Ein Event, in das man noch beitreten kann (endet in einer Stunde).
  Map<String, dynamic> aktivesEvent() {
    final jetzt = DateTime.now();
    return <String, dynamic>{
      'id': 'e1',
      'event_date': jetzt.toIso8601String(),
      'day_of_week': 6,
      'start_hour': 20,
      'start_minute': 0,
      'end_hour': 22,
      'end_minute': 0,
      'starts_at': jetzt.add(const Duration(minutes: 30)).toIso8601String(),
      'ends_at': jetzt.add(const Duration(hours: 1)).toIso8601String(),
      'status': 'active',
    };
  }

  DatingHourPreferences prefFuerTest() => const DatingHourPreferences(
    ageMin: 18,
    ageMax: 35,
    genderPreference: 'all',
    preferredTrait: 'Humor',
    maxDistanceKm: 50,
  );

  /// Die Namen der aufgerufenen RPCs.
  List<String> aufgerufeneRpcs() =>
      server.rpcAufrufe.map((z) => '${z['funktion']}').toList(growable: false);

  group('Die Zeit', () {
    test('kommt aus der Serverzeit, nicht aus der Geräteuhr', () {
      ServerTimeService.instance.setOffsetForTesting(
        const Duration(hours: 1).inMilliseconds,
      );

      final serverZeit = service.getServerTime();

      expect(
        serverZeit.difference(DateTime.now()).inMinutes.abs(),
        greaterThan(30),
        reason:
            'Die Dating Hour rechnet mit der Serverzeit - eine verstellte '
            'Geräteuhr darf das Fenster nicht drehen.',
      );
    });
  });

  group('Das Event', () {
    test('kommt vom Server', () async {
      server.rpcAntworten['get_current_or_next_dating_hour'] = <dynamic>[
        aktivesEvent(),
      ];

      final event = await service.getCurrentOrNextEvent();

      expect(event, isNotNull);
      expect(event!.id, 'e1');
      expect(event.canJoin, isTrue);
    });

    test('ohne Event kommt null', () async {
      server.rpcAntworten['get_current_or_next_dating_hour'] = <dynamic>[];

      expect(await service.getCurrentOrNextEvent(), isNull);
    });

    test('eine kaputte Antwort wird wie "kein Event" behandelt', () async {
      server.rpcAntworten['get_current_or_next_dating_hour'] = 'was anderes';

      expect(await service.getCurrentOrNextEvent(), isNull);
    });

    test('ein Serverfehler wird zur DatingHourException', () async {
      server.rpcFehler.add('get_current_or_next_dating_hour');

      await expectLater(
        service.getCurrentOrNextEvent(),
        throwsA(
          predicate<DatingHourException>(
            (e) => e.message.contains('getCurrentOrNextEvent'),
            'eine DatingHourException mit dem Namen des Wegs',
          ),
        ),
      );
    });
  });

  group('Die Teilnahme', () {
    test('eine offene Zeile heißt teilgenommen', () async {
      server.zeilen['dating_hour_participant'] = <String, dynamic>{
        'left_at': null,
      };

      expect(await service.isUserParticipating('e1'), isTrue);
    });

    test('eine verlassene Zeile heißt nicht mehr dabei', () async {
      server.zeilen['dating_hour_participant'] = <String, dynamic>{
        'left_at': '2026-11-30T21:00:00Z',
      };

      expect(
        await service.isUserParticipating('e1'),
        isFalse,
        reason:
            'Wer ausgetreten ist, darf nicht als Teilnehmer angezeigt '
            'werden - sonst hängt der Beitrittsknopf fest.',
      );
    });

    test('der Beitritt ruft Beitritt UND Paarungsrunde', () async {
      server.rpcAntworten['get_current_or_next_dating_hour'] = <dynamic>[
        aktivesEvent(),
      ];

      await service.joinEvent('ich', prefFuerTest());

      expect(
        aufgerufeneRpcs(),
        containsAll(<String>['join_dating_hour', 'match_dating_hour_round']),
        reason:
            'Die Paarung muss direkt nach dem Beitritt laufen - sonst '
            'warten beide Seiten bis zum nächsten Cron.',
      );
      final beitritt = server.rpcAufrufe.firstWhere(
        (z) => '${z['funktion']}' == 'join_dating_hour',
      );
      expect(beitritt['p_event_id'], 'e1');
      expect(beitritt['p_preferences'], isNotNull);
    });

    test('ohne Event wird nicht beigetreten', () async {
      server.rpcAntworten['get_current_or_next_dating_hour'] = <dynamic>[];

      await expectLater(
        service.joinEvent('ich', prefFuerTest()),
        throwsA(isA<DatingHourException>()),
      );
    });

    test('ein beendetes Event nimmt niemanden mehr auf', () async {
      server.rpcAntworten['get_current_or_next_dating_hour'] = <dynamic>[
        {...aktivesEvent(), 'status': 'ended'},
      ];

      await expectLater(
        service.joinEvent('ich', prefFuerTest()),
        throwsA(
          predicate<DatingHourException>(
            (e) => e.message.contains('beitretbar'),
            'eine DatingHourException mit dem Hinweis auf das Event',
          ),
        ),
      );
      expect(
        aufgerufeneRpcs(),
        isNot(contains('join_dating_hour')),
        reason: 'An ein totes Event darf man sich nicht mehr anmelden.',
      );
    });

    test('die Präferenzen werden gespeichert - ohne Beitritt', () async {
      await service.savePreferences('e1', prefFuerTest());

      expect(aufgerufeneRpcs(), <String>['save_dating_hour_preferences']);
      expect(server.rpcAufrufe.single['p_event_id'], 'e1');
    });

    test('die Teilnehmerzahl kommt vom Server', () async {
      server.rpcAntworten['get_dating_hour_participant_count'] = 12;

      expect(await service.getParticipantCount('e1'), 12);
    });

    test('bei einem Fehler ist die Teilnehmerzahl 0', () async {
      server.rpcFehler.add('get_dating_hour_participant_count');

      expect(
        await service.getParticipantCount('e1'),
        0,
        reason: 'Die Anzeige darf bei einem Fehler nicht hängen bleiben.',
      );
    });

    test('eine kaputte Zahl wird zu 0', () async {
      server.rpcAntworten['get_dating_hour_participant_count'] = <dynamic>[];

      expect(await service.getParticipantCount('e1'), 0);
    });
  });

  group('Die Präferenzen-Lade', () {
    test('gespeicherte Präferenzen kommen zurück', () async {
      server.rpcAntworten['get_last_dating_hour_preferences'] =
          <String, dynamic>{'ageMin': 20, 'ageMax': 40};

      final pref = await service.getMyLastPreferences();

      expect(pref, isNotNull);
      expect(pref!['ageMin'], 20);
    });

    test('ohne Gespeichertes kommt null', () async {
      server.rpcAntworten['get_last_dating_hour_preferences'] = null;

      expect(await service.getMyLastPreferences(), isNull);
    });
  });

  group('Das Verlassen und Beenden', () {
    test('das Verlassen meldet das Event an', () async {
      server.rpcAntworten['get_current_or_next_dating_hour'] = <dynamic>[
        aktivesEvent(),
      ];

      await service.leaveEvent('ich');

      expect(aufgerufeneRpcs(), contains('leave_dating_hour'));
    });

    test('ohne Event gibt es nichts zu verlassen', () async {
      server.rpcAntworten['get_current_or_next_dating_hour'] = <dynamic>[];

      await expectLater(
        service.leaveEvent('ich'),
        throwsA(isA<DatingHourException>()),
      );
    });

    test('das Gesprächsende meldet das Ergebnis', () async {
      server.rpcAntworten['end_dating_hour_conversation'] = <String, dynamic>{
        'ok': true,
      };
      expect(await service.endConversation('s1'), isTrue);

      server.rpcAntworten['end_dating_hour_conversation'] = <String, dynamic>{
        'ok': false,
      };
      expect(
        await service.endConversation('s1'),
        isFalse,
        reason: 'Der Server hat das Ende nicht bestätigt - das muss ankommen.',
      );
    });

    test('die Funke-Rückfrage trägt die Entscheidung', () async {
      server.rpcAntworten['resolve_dating_hour_auto_match'] = <String, dynamic>{
        'ok': true,
      };

      expect(await service.resolveAutoMatch('partner-1', keep: true), isTrue);

      final aufruf = server.rpcAufrufe.single;
      expect(aufruf['p_partner_id'], 'partner-1');
      expect(
        aufruf['p_keep'],
        isTrue,
        reason: 'Behalten heißt behalten - sonst verschwindet die Person.',
      );
    });

    test('ein abgelehnter Funke meldet false', () async {
      server.rpcAntworten['resolve_dating_hour_auto_match'] = <String, dynamic>{
        'ok': false,
      };

      expect(await service.resolveAutoMatch('partner-1', keep: false), isFalse);
    });
  });

  group('Die Sessions', () {
    Map<String, dynamic> sessionZeile({String id = 's1'}) {
      final jetzt = DateTime.now();
      return <String, dynamic>{
        'id': id,
        'event_id': 'e1',
        'user_a': 'ich',
        'user_b': 'partner-1',
        'started_at': jetzt
            .subtract(const Duration(minutes: 1))
            .toIso8601String(),
        'expires_at': jetzt.add(const Duration(minutes: 4)).toIso8601String(),
        'is_match': false,
      };
    }

    test('die aktive Session kommt vom Server', () async {
      server.rpcAntworten['get_my_active_dating_hour_session'] = <dynamic>[
        sessionZeile(),
      ];

      final session = await service.getMyActiveSession('e1');

      expect(session, isNotNull);
      expect(session!.id, 's1');
      expect(session.userB, 'partner-1');
    });

    test('ohne Session kommt null', () async {
      server.rpcAntworten['get_my_active_dating_hour_session'] = <dynamic>[];

      expect(await service.getMyActiveSession('e1'), isNull);
    });

    test('eine Session ohne Zeiten wird verworfen', () async {
      server.rpcAntworten['get_my_active_dating_hour_session'] = <dynamic>[
        <String, dynamic>{'id': 's1'},
      ];

      expect(
        await service.getMyActiveSession('e1'),
        isNull,
        reason:
            'Eine Session mit erfundenem Datum würde einen falschen '
            'Zustand anzeigen - lieber gar keiner.',
      );
    });

    test('eine Session anhand der ID kommt aus der Tabelle', () async {
      server.zeilen['dating_hour_session'] = sessionZeile(id: 's2');

      final session = await service.getSession('s2');

      expect(session, isNotNull);
      expect(session!.id, 's2');
    });

    test('eine kaputte Tabellenzeile wird verworfen', () async {
      server.zeilen['dating_hour_session'] = <String, dynamic>{'id': 's3'};

      expect(await service.getSession('s3'), isNull);
    });

    test('die Entscheidung geht als accept/reject raus', () async {
      server.zeilen['dating_hour_session'] = sessionZeile();
      server.rpcAntworten['record_dating_hour_decision'] = <String, dynamic>{
        'ok': true,
      };

      final session = await service.recordDecision('s1', 'ich', true);

      expect(server.rpcAufrufe.single['p_decision'], 'accept');
      expect(
        session,
        isNotNull,
        reason: 'Nach der Entscheidung kommt der frische Stand zurück.',
      );

      await service.recordDecision('s1', 'ich', false);
      expect(
        server.rpcAufrufe.last['p_decision'],
        'reject',
        reason: 'Ablehnen ist eine eigene Entscheidung, kein Standard.',
      );
    });

    test('die Helfer rechnen mit der Session', () {
      final session = DatingHourSession.fromJson(<String, dynamic>{
        'id': 's1',
        'started_at': '2026-11-30T20:00:00Z',
        'expires_at': '2026-11-30T20:05:00Z',
      });

      expect(service.isSessionExpired(session), isTrue);
      expect(
        service.remainingSeconds(session),
        lessThanOrEqualTo(0),
        reason: 'Eine abgelaufene Session hat keine Restzeit.',
      );
    });
  });

  group('Der Provider', () {
    test('liefert den Dienst', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(
        container.read(datingHourServiceProvider),
        isA<DatingHourService>(),
      );
    });
  });
}
