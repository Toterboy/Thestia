// Durchsetzung der Pendler-Dämpfung (Punkt 2 der Härtung
// "Transit-Schutz").
//
// DER BEFUND: Dieselbe Person wurde an jedem Pendeltag erneut
// automatisch gefunden (Kandidatenliste) und erneut gepaart
// (Signal-Pipeline). Die Tages-Merker-Liste hält beides bis
// Mitternacht an - bewusstes erneutes Liken bleibt möglich.
//
// WAS HIER GEPRÜFT WIRD:
//   * gedämpfte Personen erscheinen nicht mehr in der Kandidatenliste
//     ("kein erneutes Finden"),
//   * ein automatischer Signal-Treffer mit einer heute gedämpften
//     Person wird nicht als neuer Funke gemeldet ("kein erneutes
//     Matching"),
//   * die Merker entstehen bei Funken-Treffer, Zuwinken und
//     angenommenem Gruß,
//   * blockierte Personen erscheinen ebenfalls nicht (Punkt 4).
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/providers/transit/transit_provider.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/transit/transit_ble_service.dart';
import 'package:thestia/services/transit/transit_pendler_daempfung.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'transit_scan_hilfen.dart';

/// Der Speicher für den Tages-Merker (wie im Betrieb: einfache
/// Schlüssel-Wert-Ablage, hier als Attrappe).
class _Speicher implements LocalStorage {
  final Map<String, String> inhalt = <String, String>{};

  @override
  Future<String?> getString(String key) async => inhalt[key];

  @override
  Future<bool?> getBool(String key) async => null;

  @override
  Future<int?> getInt(String key) async => null;

  @override
  Future<void> saveString(String key, String value) async {
    inhalt[key] = value;
  }

  @override
  Future<void> saveBool(String key, bool value) async {}

  @override
  Future<void> saveInt(String key, int value) async {}

  @override
  Future<void> remove(String key) async {
    inhalt.remove(key);
  }
}

/// Die Plattform: Web-Modus, damit die Berechtigungsprüfung
/// sofort durchgeht (die Wege stehen in den Berechtigungstests).
class _FakePlattform extends TransitPlattform {
  @override
  bool get istWeb => true;

  @override
  bool get istAndroid => false;

  @override
  bool get istIOS => false;

  @override
  Future<int> androidSdkInt() async => 33;
}

void main() {
  late FakeSupabaseServer server;
  late FakeBlePlattform funk;
  late TransitPendlerDaempfung daempfung;
  late TransitNotifier notifier;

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
    // Der Keystore: der Begegnungs-Cache des Notifiers liegt im
    // verschlüsselten Speicher - ohne Ersatz-Plugin bleibt ein
    // Schreibvorgang darin für immer hängen.
    mockKeystore();
    TransitPlattform.instance = _FakePlattform();
    mockTransitKanal();
    funk = FakeBlePlattform();
    FlutterBluePlusPlatform.instance = funk;
    mockMessUhr();
    server.rpcAntworten.clear();
    server.rpcAufrufe.clear();
    server.rpcFehler.clear();
    server.zeilen.clear();
    // Jeder Test bekommt einen FRISCHEN Tages-Merker (die statische
    // Stelle des Betriebs wird hier bewusst nicht benutzt).
    daempfung = TransitPendlerDaempfung(storage: _Speicher());
    notifier = TransitNotifier(daempfung: daempfung);
  });

  tearDown(() async {
    await TransitBleService.instance.stop();
    await funk.scanEreignisse.close();
    notifier.dispose();
    unmockTransitKanal();
    resetMessUhr();
  });

  /// Radar starten und eine Begegnung herbeimessen, damit der
  /// Signalversand überhaupt etwas zu vergleichen hat.
  Future<void> radarMitBegegnung() async {
    await notifier.activate();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await sendeBegegnung(funk, 'e' * 20, id: 'AA:..:70');
  }

  group('Die Kandidatenliste', () {
    test('gedaempfte und blockierte Personen werden nicht gefunden', () async {
      server.rpcAntworten['list_transit_candidates'] = <dynamic>[
        <String, dynamic>{'id': 'person-x', 'tags': [], 'selfTags': []},
        <String, dynamic>{'id': 'person-y', 'tags': [], 'selfTags': []},
        <String, dynamic>{'id': 'person-b', 'tags': [], 'selfTags': []},
      ];
      server.zeilen['blocked_users'] = <String, dynamic>{'blocked': 'person-b'};
      daempfung.merkeHeute('person-x');

      final liste = await notifier.listCandidates(tags: <String>['hair_color']);

      expect(
        liste.map((k) => k.id),
        ['person-y'],
        reason:
            'Heute schon begegnet (person-x) und blockiert (person-b) '
            'sind bis Mitternacht draußen - nur person-y bleibt.',
      );
    });

    test('ohne Merker bleibt die Liste vollständig', () async {
      server.rpcAntworten['list_transit_candidates'] = <dynamic>[
        <String, dynamic>{'id': 'person-x', 'tags': [], 'selfTags': []},
      ];

      final liste = await notifier.listCandidates(tags: <String>['hair_color']);

      expect(liste.map((k) => k.id), ['person-x']);
    });
  });

  group('Der Signalversand', () {
    test(
      'der erste Treffer merkt die Person, der zweite wird gedämpft',
      () async {
        server.rpcAntworten['match_proximity_spark'] = <String, dynamic>{
          'matched': true,
          'partner': 'person-x',
        };
        await radarMitBegegnung();

        final erster = await notifier.sendSpark(<String>['hair_color']);
        expect(erster, isNotNull);
        expect(erster!.matched, isTrue);
        expect(erster.gedaempft, isFalse, reason: 'Der ERSTE Funke zählt.');
        expect(daempfung.istGedaempft('person-x'), isTrue);

        // Derselbe Treffer am selben Tag: kein automatisches Re-Matching.
        final zweiter = await notifier.sendSpark(<String>['hair_color']);
        expect(zweiter, isNotNull);
        expect(
          zweiter!.gedaempft,
          isTrue,
          reason:
              'Bis Mitternacht gibt es kein automatisches Wiederfinden - '
              'der Treffer wird als "heute schon gefunden" gemeldet.',
        );
      },
    );

    test('eine andere Person bleibt ungedämpft', () async {
      server.rpcAntworten['match_proximity_spark'] = <String, dynamic>{
        'matched': true,
        'partner': 'person-x',
      };
      await radarMitBegegnung();
      await notifier.sendSpark(<String>['hair_color']);

      server.rpcAntworten['match_proximity_spark'] = <String, dynamic>{
        'matched': true,
        'partner': 'person-y',
      };
      final zweiter = await notifier.sendSpark(<String>['hair_color']);
      expect(zweiter!.gedaempft, isFalse);
    });
  });

  group('Das Zuwinken', () {
    test('ein Gruß merkt die Person für den Tag', () async {
      final ok = await notifier.sendSoftPing(
        token: '',
        messageKey: 'wave',
        recipientId: 'person-w',
      );
      expect(ok, isTrue);
      expect(daempfung.istGedaempft('person-w'), isTrue);
    });

    test('an eine blockierte Person geht kein Gruß raus', () async {
      server.zeilen['blocked_users'] = <String, dynamic>{'blocked': 'person-b'};
      final vorher = server.rpcAufrufe.length;

      final ok = await notifier.sendSoftPing(
        token: '',
        messageKey: 'wave',
        recipientId: 'person-b',
      );

      expect(ok, isFalse);
      expect(
        server.rpcAufrufe.length,
        vorher,
        reason: 'Die Block-Liste hält den Gruß VOR dem Server ab.',
      );
    });
  });
}
