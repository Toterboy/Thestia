// Die Serverzeit - Synchronisation und ihre Fehlerwege.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/server/server_time_service.dart 80 offene Zeilen. Getestet
// war nur das Setzen des Offsets über den Test-Haken - der eigentliche
// SYNC (Edge Function "server-time", Retry mit Backoff, Timer,
// Lebenszyklus) lief komplett ins Leere.
//
// DER GRUND: Die Serverzeit ist die Grundlage JEDER sicherheitsrelevanten
// Zeitprüfung (Dating-Hour-Fenster, Altersgrenzen). Fällt der Sync aus
// oder wird eine verrückte Gerätezeit still übernommen, umgeht eine
// verstellte Uhr jedes dieser Fenster. Genau die Wege "kein Server",
// "kaputte Antwort", "unplausibler Offset" und "Netz tot" müssen
// deshalb sitzen.
//
// DER WEG: Der Server ist der [FakeSupabaseServer] (test/support/
// fake_supabase_server.dart) - die Edge Function "server-time" wird
// über seine Funktions-Antworten gesteuert. Der Dienst ist ein
// Singleton; jeder Test setzt ihn über den Test-Haken zurück.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Supabase wird nicht synchronisiert (und nichts geworfen),
//   * eine gültige Serverzeit verschieft die Zeit um den Offset,
//   * kaputte Antworten (kein Objekt, fehlende Zeit, unlesbares Datum)
//     und ein unplausibler Offset (> 24 h) werden NICHT übernommen,
//   * ein Serverfehler wird verschluckt, nicht weitergereicht,
//   * der erste Sync versucht es bis zu dreimal (Backoff),
//   * der Re-Sync-Timer liefert nach, im Hintergrund pausiert er,
//   * corrected/isToday rechnen mit der Serverzeit.
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Präfix, weil supabase_flutter ein eigenes LocalStorage mitbringt.
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/server/server_time_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final dienst = ServerTimeService.instance;
  late FakeSupabaseServer server;

  /// Der Server wurde in diesem Prozess noch nicht gestartet.
  var serverGestartet = false;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
  });

  setUp(() {
    dienst.resetForTesting();
  });

  tearDown(() {
    dienst.resetForTesting();
  });

  /// Startet den Fake-Server (einmal pro Prozess - der Supabase-Client
  /// lässt sich nur einmal initialisieren).
  Future<void> serverStarten() async {
    if (serverGestartet) return;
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

  /// Eine plausible Serverzeit (jetzt + [versatz]).
  String serverZeit(Duration versatz) =>
      DateTime.now().toUtc().add(versatz).toIso8601String();

  /// Wie oft hat der Server die Zeitfunktion ausgeliefert?
  int zeitAnfragen() => server.funktionsAufrufe
      .where((a) => a['funktion'] == 'server-time')
      .length;

  group('Ohne Supabase', () {
    test(
      'der Sync tut nichts und meldet keinen verifizierten Offset',
      () async {
        await dienst.syncNow();

        expect(
          dienst.isVerified,
          isFalse,
          reason:
              'Ohne Server gibt es keine verifizierte Zeit - das muss der '
              'Aufrufer sehen können (isVerified), sonst vertraut er einer '
              'manipulierten Gerätezeit.',
        );
        expect(
          await dienst.syncNowWithResult(),
          isFalse,
          reason: 'Ohne Server hat sich nichts verifiziert.',
        );
      },
    );

    test('die Zeitangaben laufen weiter (lokale Zeit als Fallback)', () {
      final jetzt = DateTime.now();
      final geprueft = dienst.getVerifiedNow();

      expect(
        geprueft.difference(jetzt).inSeconds.abs(),
        lessThan(5),
        reason:
            'Ohne Offset muss die lokale Zeit zurückkommen - die App soll '
            'nicht stehen bleiben, nur weil der Sync fehlt.',
      );
      expect(dienst.isToday(jetzt), isTrue);
    });
  });

  group('Der Sync mit Server', () {
    setUp(() async {
      await serverStarten();
      server.funktionsAufrufe.clear();
      server.funktionsAntworten.clear();
      server.antwortetMitFehler = false;
    });

    test('eine gültige Serverzeit ergibt den Offset', () async {
      server.funktionsAntworten['server-time'] = <String, dynamic>{
        'serverTime': serverZeit(const Duration(minutes: 2)),
      };

      final offsets = <int>[];
      final zuhoerer = dienst.offsetStream.listen(offsets.add);
      addTearDown(zuhoerer.cancel);

      await dienst.syncNow();
      // Der Strom liefert asynchron aus - ein kurzes Warten, bevor
      // geprüft wird.
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(dienst.isVerified, isTrue);
      expect(
        dienst.now.difference(DateTime.now()).inSeconds.abs(),
        greaterThan(60),
        reason: 'Der Offset von zwei Minuten muss in der Zeit sichtbar sein.',
      );
      expect(
        offsets,
        isNotEmpty,
        reason: 'Eine Offset-Änderung muss am Strom ankommen (UI reagiert).',
      );
    });

    test('eine Antwort ohne Objekt wird ignoriert', () async {
      server.funktionsAntworten['server-time'] = 'nur Text';

      await dienst.syncNow();

      expect(
        dienst.isVerified,
        isFalse,
        reason: 'Aus einer kaputten Antwort darf kein Offset entstehen.',
      );
    });

    test('eine Antwort ohne serverTime wird ignoriert', () async {
      server.funktionsAntworten['server-time'] = <String, dynamic>{};

      await dienst.syncNow();

      expect(dienst.isVerified, isFalse);
    });

    test('ein unlesbares Datum wird ignoriert', () async {
      server.funktionsAntworten['server-time'] = <String, dynamic>{
        'serverTime': 'kein Datum',
      };

      await dienst.syncNow();

      expect(dienst.isVerified, isFalse);
    });

    test('ein unplausibler Offset wird nicht übernommen', () async {
      server.funktionsAntworten['server-time'] = <String, dynamic>{
        'serverTime': serverZeit(const Duration(days: 3)),
      };

      await dienst.syncNow();

      expect(
        dienst.isVerified,
        isFalse,
        reason:
            'Ein Offset über 24 Stunden ist ein Gerätefehler, keine '
            'Realität - er darf die Zeitprüfung nicht drehen.',
      );
    });

    test('ein Serverfehler wird verschluckt', () async {
      server.antwortetMitFehler = true;

      // Der Aufrufer soll NICHTs davon merken - der Sync ist
      // Hintergrundarbeit, kein Weg mit Fehleranzeige.
      await dienst.syncNow();

      expect(
        server.pfade,
        contains('/functions/v1/server-time'),
        reason: 'Der Versuch muss den Server erreicht haben.',
      );
      expect(
        dienst.isVerified,
        isFalse,
        reason: 'Aus einem Fehler darf kein "verifiziert" werden.',
      );
    });

    test('syncNowWithResult meldet den neuen Offset', () async {
      server.funktionsAntworten['server-time'] = <String, dynamic>{
        'serverTime': serverZeit(const Duration(seconds: 30)),
      };

      final geaendert = await dienst.syncNowWithResult();

      expect(
        geaendert,
        isTrue,
        reason: 'Der Sync war erfolgreich - das Ergebnis muss das sagen.',
      );
    });

    test('corrected und isToday rechnen mit dem Offset', () {
      dienst.setOffsetForTesting(const Duration(hours: 1).inMilliseconds);

      final lokal = DateTime(2026, 12, 1, 23, 30);
      final korrigiert = dienst.corrected(lokal);

      expect(korrigiert.hour, 0, reason: 'Plus eine Stunde.');
      expect(korrigiert.day, 2);
      expect(dienst.isToday(DateTime.now()), isTrue);
    });
  });

  group('Der Retry beim Start', () {
    setUp(() async {
      await serverStarten();
      server.pfade.clear();
      server.funktionsAufrufe.clear();
      server.funktionsAntworten.clear();
      server.antwortetMitFehler = false;
    });

    test('der erste Sync reicht, wenn der Server antwortet', () async {
      server.funktionsAntworten['server-time'] = <String, dynamic>{
        'serverTime': serverZeit(const Duration(seconds: 10)),
      };

      await dienst.initialize(syncInterval: const Duration(hours: 1));

      expect(dienst.isVerified, isTrue);
      expect(
        zeitAnfragen(),
        1,
        reason: 'Beim ersten Treffer darf nicht weiter versucht werden.',
      );
    });

    test('ein zweiter Start läuft nicht dagegen', () async {
      server.funktionsAntworten['server-time'] = <String, dynamic>{
        'serverTime': serverZeit(const Duration(seconds: 10)),
      };

      // Parallel: der zweite Aufruf muss sofort zurückgehen, solange
      // der erste noch läuft (Schutz gegen doppelte Initialisierung).
      await Future.wait<void>([
        dienst.initialize(syncInterval: const Duration(hours: 1)),
        dienst.initialize(syncInterval: const Duration(hours: 1)),
      ]);

      expect(dienst.isVerified, isTrue);
    });

    test('ein toter Start wird mit Backoff wiederholt', () async {
      // DER WEG: Der erste Versuch scheitert (Server schweigt), der
      // zweite kommt nach dem Backoff (3 s) und trifft. Der Test wartet
      // die drei Sekunden bewusst aus - genau dieser Warteweg ist der,
      // der früher fehlte und die App minutenlang auf der Gerätezeit
      // ließ.
      server.antwortetMitFehler = true;
      final start = dienst.initialize(syncInterval: const Duration(hours: 1));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      server.antwortetMitFehler = false;
      server.funktionsAntworten['server-time'] = <String, dynamic>{
        'serverTime': serverZeit(const Duration(seconds: 5)),
      };

      await start;

      expect(
        dienst.isVerified,
        isTrue,
        reason: 'Nach dem zweiten Versuch muss der Offset da sein.',
      );
      expect(
        server.pfade.where((p) => p == '/functions/v1/server-time').length,
        greaterThanOrEqualTo(2),
        reason: 'Der Retry muss den Server ein zweites Mal fragen.',
      );
    });
  });

  group('Der Timer und der Lebenszyklus', () {
    setUp(() async {
      await serverStarten();
      server.funktionsAufrufe.clear();
      server.funktionsAntworten.clear();
      server.antwortetMitFehler = false;
      server.funktionsAntworten['server-time'] = <String, dynamic>{
        'serverTime': serverZeit(const Duration(seconds: 5)),
      };
    });

    test('der Re-Sync-Timer liefert nach', () async {
      await dienst.initialize(syncInterval: const Duration(milliseconds: 60));
      final nachStart = zeitAnfragen();

      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(
        zeitAnfragen(),
        greaterThan(nachStart),
        reason:
            'Der Timer muss den Sync tatsächlich wiederholen - sonst '
            'veraltet der Offset für die ganze Sitzung.',
      );
    });

    test(
      'im Hintergrund pausiert der Timer, im Vordergrund läuft er weiter',
      () async {
        await dienst.initialize(syncInterval: const Duration(milliseconds: 60));
        await Future<void>.delayed(const Duration(milliseconds: 150));

        dienst.didChangeAppLifecycleState(AppLifecycleState.paused);
        dienst.didChangeAppLifecycleState(AppLifecycleState.detached);
        final nachPause = zeitAnfragen();
        await Future<void>.delayed(const Duration(milliseconds: 250));

        expect(
          zeitAnfragen(),
          nachPause,
          reason:
              'Im Hintergrund darf kein Netzverkehr laufen - das kostet '
              'nur Akku.',
        );

        dienst.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await Future<void>.delayed(const Duration(milliseconds: 150));

        expect(
          zeitAnfragen(),
          greaterThan(nachPause),
          reason:
              'Bei der Rückkehr muss sofort und danach wieder regelmäßig '
              'synchronisiert werden.',
        );
      },
    );
  });

  group('Die Test-Haken und das Abbauen', () {
    test('setOffsetForTesting setzt einen verifizierten Offset', () async {
      final offsets = <int>[];
      final zuhoerer = dienst.offsetStream.listen(offsets.add);
      addTearDown(zuhoerer.cancel);

      dienst.setOffsetForTesting(1234);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(dienst.isVerified, isTrue);
      expect(offsets, contains(1234));
    });

    test('dispose räumt auf - der nächste Start kommt damit klar', () async {
      await dienst.initialize(syncInterval: const Duration(hours: 1));

      dienst.dispose();

      // Nach dem Abbau ist der Strom geschlossen - der Test-Haken muss
      // ihn neu aufbauen, sonst würde ein späterer Test am toten Strom
      // hängen bleiben.
      dienst.setOffsetForTesting(7);
      expect(dienst.isVerified, isTrue);

      dienst.resetForTesting();
      expect(dienst.isVerified, isFalse);
    });
  });
}
