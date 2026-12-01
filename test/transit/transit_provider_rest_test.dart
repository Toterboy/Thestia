// Die Rest-Wege des Transit-Providers (Transit Spark).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/providers/transit/transit_provider.dart 30 offene Zeilen: der
// Hintergrund (Funk-Radio schweigt), die Begegnungs-Aufzeichnung
// (inkl. Signalschwelle), die Server-Fehlerwege (Heartbeat, Abwesenheit,
// Kandidaten, Signalversand) und der Selbstlauf der Session
// (Token-Rotation + Ende nach 45 Minuten).
//
// DER GRUND: Das 45-Minuten-Fenster und die Token-Rotation laufen OHNE
// Zutun des Nutzers - Timer, die niemand anstupst. Bleibt die Rotation
// stehen, sendet das Gerät stundenlang dasselbe Pseudonym (genau die
// Kontinuität, die ein Beobachter sucht); endet die Session nicht,
// läuft der Funk über die Zusage hinaus. Und die Begegnungs-Aufzeichnung
// entscheidet, ob "X Geräte in Reichweite" stimmt - bei zu schwachen
// Signalen im Messe-Modus darf nichts gezählt werden.
//
// WAS HIER GEPRÜFT WIRD:
//   * im Hintergrund schweigt das Funk-Radio,
//   * Begegnungen werden gezählt, zu schwache Signale nicht (die
//     Signalschwelle des Modus), doppelte Sichtungen zählen einfach,
//   * ein fehlender Heartbeat stört das laufende Radar nicht,
//   * die Session endet nach 45 Minuten von selbst, die Tokens
//     rotieren vorher und werden dabei neu an den Server gemeldet,
//   * ein Fehler beim Verlassen (Presence-Leave) bleibt folgenlos,
//   * ein Kandidaten-Fehler liefert eine leere Liste statt eines
//     Absturzes,
//   * ein Serverfehler beim Signalversand wird als kurzer Text im
//     Zustand gemeldet (die Snackbar hat etwas zu zeigen).
//
// MIT ATTRAPPEN: Das Funk-Radio ist eine Plattform-Attrappe mit
// steuerbaren Scan-Ereignissen (test/transit/transit_scan_hilfen.dart),
// der Server ist der Fake aus test/support/fake_supabase_server.dart.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
// fake_async ist als Transitivum von flutter_test dabei - der Test
// braucht es, um die 45-Minuten-Session im Test zu überspringen.
// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/transit/transit_models.dart';
import 'package:thestia/providers/transit/transit_provider.dart';
import 'package:thestia/services/transit/transit_ble_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'transit_scan_hilfen.dart';

/// Die Plattform des Dienstes: Android 13 (die Berechtigungswege
/// stehen in test/transit/transit_ble_berechtigungen_test.dart).
///
/// [web]=true lässt die Berechtigungsprüfung sofort durchgehen - im
/// Takten-Test (fakeAsync) ist der Adapter-Zustand-Strom des Plugins
/// die einzige Stelle, die im Test nie weiterläuft.
class _FakePlattform extends TransitPlattform {
  _FakePlattform({this.web = false});

  final bool web;

  @override
  bool get istWeb => web;

  @override
  bool get istAndroid => !web;

  @override
  bool get istIOS => false;

  @override
  Future<int> androidSdkInt() async => 33;
}

void main() {
  late FakeSupabaseServer server;
  late TransitNotifier notifier;
  late FakeBlePlattform funk;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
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
    TestWidgetsFlutterBinding.ensureInitialized();
    // DER KEYSTORE: Der Begegnungs-Cache des Notifiers liegt im
    // verschlüsselten Speicher - ohne Ersatz-Plugin bleibt ein
    // Schreibvorgang darin für immer hängen (und die Session käme nie
    // zu ihrem Ende).
    mockKeystore();
    TransitPlattform.instance = _FakePlattform();
    mockTransitKanal();
    funk = FakeBlePlattform();
    FlutterBluePlusPlatform.instance = funk;
    server.rpcAntworten.clear();
    server.rpcAufrufe.clear();
    server.rpcFehler.clear();
    keystoreInhalt.remove('transit_encounters');
    notifier = TransitNotifier();
  });

  tearDown(() async {
    await TransitBleService.instance.stop();
    await funk.scanEreignisse.close();
    notifier.dispose();
    unmockTransitKanal();
  });

  group('Der Hintergrund', () {
    test('das Funk-Radio schweigt, wenn die App weg ist', () async {
      await notifier.activate();
      expect(TransitBleService.instance.isActive, isTrue);

      notifier.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(
        TransitBleService.instance.isActive,
        isFalse,
        reason:
            'Im Hintergrund darf nicht gefunkt werden - das war der '
            'Akku- und Datenschutz-Fund (03.11.2026).',
      );
    });
  });

  group('Die Begegnungen', () {
    test('sie zaehlen, zu schwache Signale nicht', () async {
      // Der Messe-Modus: nur starke Signale zählen (Sichtkontakt).
      notifier.setMode(TransitMode.convention);
      await notifier.activate();
      // Erst warten, bis das Scan-Fenster am Start hängt - sonst gehen
      // die ersten Sichtungen im Leeren los.
      await Future<void>.delayed(const Duration(milliseconds: 100));

      // Zu schwach für den Messe-Modus (-75 dBm Schwelle).
      funk.sendeSichtung(funkPayload('a' * 20), rssi: -80, id: 'AA:..:01');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        notifier.state.encounterCount,
        0,
        reason:
            'Im Messe-Modus zählen nur starke Signale - sonst flutet '
            'die dichte BLE-Umgebung den Cache.',
      );

      // Nah dran: das zählt.
      funk.sendeSichtung(funkPayload('b' * 20), rssi: -60, id: 'AA:..:02');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(notifier.state.encounterCount, 1);

      // Dasselbe Gerät wird nicht doppelt gezählt.
      funk.sendeSichtung(funkPayload('b' * 20), rssi: -60, id: 'AA:..:02');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        notifier.state.encounterCount,
        1,
        reason:
            'Jedes Gerät zählt einmal - sonst wächst die Zahl bei '
            'jeder Werbung um eins.',
      );

      // Die Aufzeichnung wird nach kurzer Zeit in den sicheren
      // Speicher geschrieben (entprellt, nicht bei jedem Treffer).
      await Future<void>.delayed(const Duration(seconds: 6));
      expect(
        keystoreInhalt.containsKey('transit_encounters'),
        isTrue,
        reason:
            'Der Begegnungs-Cache muss persistiert werden - sonst '
            'sind die Begegnungen nach einem Neustart weg.',
      );
    });
  });

  group('Die Anwesenheit', () {
    test('ein fehlender Heartbeat stoert das Radar nicht', () async {
      server.rpcFehler.add('transit_presence_heartbeat');

      final ok = await notifier.activate();
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(ok, isTrue);
      expect(
        notifier.state.active,
        isTrue,
        reason:
            'Der Heartbeat ist Nebensache - sein Fehler darf das '
            'Radar nicht abwürgen.',
      );
      expect(
        server.rpcAufrufe.any(
          (z) => z['funktion'] == 'transit_presence_heartbeat',
        ),
        isTrue,
        reason: 'Versucht wurde es trotzdem.',
      );
    });

    test('ein Fehler beim Verlassen bleibt folgenlos', () async {
      server.rpcFehler.add('transit_presence_leave');
      await notifier.activate();

      await notifier.deactivate();

      expect(
        notifier.state.active,
        isFalse,
        reason:
            'Der Radar ist aus - auch wenn der Server die Abwesenheit '
            'nicht mitbekommen hat.',
      );
    });
  });

  group('Die Kandidaten', () {
    test('ein Serverfehler liefert eine leere Liste', () async {
      server.rpcFehler.add('list_transit_candidates');

      final liste = await notifier.listCandidates(tags: <String>['hair_color']);

      expect(
        liste,
        isEmpty,
        reason:
            'Ohne Kandidaten bleibt die Liste leer - ein Absturz '
            'wäre hier falsch.',
      );
    });
  });

  group('Der Signalversand', () {
    test('ein Serverfehler wird als kurzer Text gemeldet', () async {
      await notifier.activate();
      // Erst warten, bis das Scan-Fenster am Start hängt - sonst kennt
      // der Server-Versand keine Begegnungen und meldet eine ganz
      // andere Lage ("kein Gerät").
      await Future<void>.delayed(const Duration(milliseconds: 100));
      funk.sendeSichtung(funkPayload('c' * 20), rssi: -60, id: 'AA:..:03');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      server.rpcFehler.add('match_proximity_spark');

      final ergebnis = await notifier.sendSpark(<String>['hair_color']);

      expect(ergebnis, isNull);
      expect(notifier.state.busy, isFalse);
      final fehler = notifier.state.lastError;
      expect(
        fehler,
        isNotNull,
        reason:
            'Die Snackbar braucht einen Text - ohne ihn bleibt nur '
            'ein stilles Nichts.',
      );
      expect(
        fehler,
        contains('Serverfehler'),
        reason:
            'Der Serverfehler selbst muss durchkommen - nur so ist '
            'sicher, dass der Fehlerweg gemeint ist und nicht eine '
            'andere Lage.',
      );
      expect(
        fehler!.length,
        lessThanOrEqualTo(160),
        reason:
            'Der Rohfehler wird gekürzt - sonst sprengt er die '
            'Meldung.',
      );
    });
  });

  group('Der Selbstlauf', () {
    test('die Session endet nach 45 Minuten, die Tokens rotieren', () {
      // Die Berechtigungsprüfung geht hier sofort durch (siehe
      // _FakePlattform) - geprüft werden die TIMER der Session, nicht
      // die Berechtigungswege.
      TransitPlattform.instance = _FakePlattform(web: true);
      // DER WEG: Das Scan-Fenster startet absichtlich FEHL. Sonst hängt
      // am Ende des Tests das Abbrechen eines Plugin-Abos (im Fake-
      // Takt läuft das nie fertig) und die Session käme nie zum Ende.
      // Für den Selbstlauf der Session ist nur wichtig, dass die Timer
      // ticken - und genau das ist hier geprüft.
      funk.scanWirft = true;
      fakeAsync((async) {
        // Mikroaufgaben treiben, bis das Starten durch ist.
        var gestartet = false;
        notifier.activate().then((ok) => gestartet = ok);
        for (var i = 0; i < 10; i++) {
          async.flushMicrotasks();
          async.elapse(Duration.zero);
        }
        expect(
          gestartet,
          isTrue,
          reason:
              'Das Radar muss gestartet sein - sonst sagt der Test '
              'nichts über das Ende.',
        );
        final startsVorher = werbeStarts;

        // Die 46 Minuten vergehen MINUTE FÜR MINUTE - nach jedem
        // Schritt wird getrieben, damit die asynchronen Ketten der
        // Timer-Aufrufe (Rotation, Ende) sauber zu Ende laufen.
        for (var m = 0; m < 47; m++) {
          async.elapse(const Duration(minutes: 1));
          for (var i = 0; i < 5; i++) {
            async.flushMicrotasks();
            async.elapse(Duration.zero);
          }
        }

        expect(
          notifier.state.active,
          isFalse,
          reason:
              'Die Zusage war 45 Minuten - danach endet die Session '
              'von selbst.',
        );
        expect(
          werbeStarts,
          greaterThan(startsVorher),
          reason:
              'Die Token-Rotation startet das Advertising mit dem '
              'neuen Token neu - sonst sendet das Gerät stundenlang '
              'dasselbe Pseudonym.',
        );
        expect(
          server.rpcAufrufe
              .where((z) => z['funktion'] == 'transit_presence_heartbeat')
              .length,
          greaterThan(1),
          reason:
              'Jede Rotation meldet das neue Token dem Server - sonst '
              'kann "hat der andere mich gesehen?" nicht beantwortet '
              'werden.',
        );
      });
    });
  });
}
