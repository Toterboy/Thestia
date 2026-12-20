// Token-Abbruch beim Blockieren (Punkt 4 der Härtung "Transit-Schutz").
//
// DER BEFUND: Blockieren wirkte bisher nur serverseitig - das eigene
// BLE-Signal sendete unverändert weiter dasselbe ephemere Token. Der
// Blockierte konnte den Blockierenden an genau diesem Signal weiter
// erkennen ("gefunden" wird man also doch noch).
//
// WAS HIER GEPRÜFT WIRD:
//   * beim Blockieren wird der eigene Ephemeral-Token SOFORT
//     gewechselt (die Werbung läuft mit einem anderen Token neu),
//   * die serverseitige Präsenz zieht auf das neue Token um,
//   * der Blockierte wird nicht mehr neu gefunden (Kandidatenliste),
//   * die Like-Logik hält die Block-Liste ebenfalls dagegen,
//   * ohne laufendes Radar bleibt alles best-effort (kein Absturz).
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/providers/transit/transit_provider.dart';
import 'package:thestia/services/dating_hour/find_your_match_service.dart';
import 'package:thestia/services/security/block_service.dart';
import 'package:thestia/services/transit/transit_ble_service.dart';
import 'package:thestia/services/transit/transit_pendler_daempfung.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'transit_scan_hilfen.dart';

/// Die Personen der Tests: wohlgeformte UUIDs, so wie der Server sie
/// liefert (die Block-Wege prüfen das Format).
const String personX = '11111111-2222-3333-4444-555555555555';
const String personY = '99999999-8888-7777-6666-555555555555';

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
    // Der Keystore: Begegnungs-Cache und Tages-Merker liegen im
    // verschlüsselten Speicher - ohne Ersatz-Plugin hängen deren
    // Schreibvorgänge für immer.
    mockKeystore();
    TransitPlattform.instance = _FakePlattform();
    mockTransitKanal();
    funk = FakeBlePlattform();
    FlutterBluePlusPlatform.instance = funk;
    server.rpcAntworten.clear();
    server.rpcAufrufe.clear();
    server.rpcFehler.clear();
    server.zeilen.clear();
  });

  tearDown(() async {
    await TransitBleService.instance.stop();
    await funk.scanEreignisse.close();
    unmockTransitKanal();
  });

  group('Der Token-Abbruch', () {
    test('Blockieren wechselt den eigenen Ephemeral-Token sofort', () async {
      final ble = TransitBleService.instance;
      final ok = await ble.start(token: 'e' * 20, onEncounter: (_, _) {});
      expect(ok, isTrue);
      expect(werbeTokens, ['e' * 20]);

      final blockSchutz = BlockService(
        client: supabase.Supabase.instance.client,
        ble: ble,
      );
      await blockSchutz.blockUser(personX);

      // Serverseitig zuerst: die Sperre sitzt.
      expect(
        server.rpcAufrufe.any(
          (a) => a['funktion'] == 'block_user' && a['p_blocked'] == personX,
        ),
        isTrue,
      );
      // TOKEN-WECHSEL BELEGT: Die Werbung läuft mit einem NEUEN Token
      // weiter - das alte ist tot, der Blockierte hält nur noch einen
      // unbrauchbaren Eintrag in seiner Begegnungsliste.
      expect(werbeStarts, 2, reason: 'Die Werbung startet mit neuem Token.');
      expect(werbeTokens.last, isNot('e' * 20));
      expect(
        werbeTokens.last.length,
        20,
        reason: 'Das neue Token ist ein wohlgeformtes Thestia-Token.',
      );
      // Die Präsenz zieht mit um (das alte Token löst nichts mehr auf).
      final heartbeats = server.rpcAufrufe
          .where((a) => a['funktion'] == 'transit_presence_heartbeat')
          .toList();
      expect(heartbeats, isNotEmpty);
      expect(heartbeats.last['p_token'], werbeTokens.last);

      await ble.stop();
    });

    test('ohne laufendes Radar bleibt das Blockieren best-effort', () async {
      final blockSchutz = BlockService(
        client: supabase.Supabase.instance.client,
        ble: TransitBleService.instance,
      );
      await blockSchutz.blockUser(personX);

      expect(
        server.rpcAufrufe.any((a) => a['funktion'] == 'block_user'),
        isTrue,
        reason: 'Die Server-Sperre gilt auch ohne Funk.',
      );
      expect(
        werbeStarts,
        0,
        reason: 'Ohne Werbung gibt es nichts zu wechseln.',
      );
    });
  });

  group('Kein neues Finden', () {
    test(
      'der Blockierte erscheint nicht mehr in der Kandidatenliste',
      () async {
        final blockSchutz = BlockService(
          client: supabase.Supabase.instance.client,
          ble: TransitBleService.instance,
        );
        await blockSchutz.blockUser(personX);
        server.rpcAntworten['list_transit_candidates'] = <dynamic>[
          <String, dynamic>{'id': personX, 'tags': [], 'selfTags': []},
          <String, dynamic>{'id': personY, 'tags': [], 'selfTags': []},
        ];
        final notifier = TransitNotifier(
          daempfung: TransitPendlerDaempfung(),
          schutz: blockSchutz,
        );

        final liste = await notifier.listCandidates(
          tags: <String>['hair_color'],
        );

        expect(liste.map((k) => k.id), [
          personY,
        ], reason: 'Der Blockierte wird nicht wiedergefunden.');
        notifier.dispose();
      },
    );

    test('die Like-Logik hält die Block-Liste dagegen', () async {
      server.zeilen['blocked_users'] = <String, dynamic>{'blocked': personX};
      final dienst = FindYourMatchService(supabase.Supabase.instance.client);
      final vorher = server.rpcAufrufe
          .where((a) => a['funktion'] == 'like_user')
          .length;

      final res = await dienst.likeUser(personX);

      expect(
        res?['blocked'],
        isTrue,
        reason: 'An eine blockierte Person geht gar kein Like raus.',
      );
      expect(res?['is_match'], isFalse);
      final nachher = server.rpcAufrufe
          .where((a) => a['funktion'] == 'like_user')
          .length;
      expect(nachher, vorher, reason: 'Der Server wird gar nicht gefragt.');
    });

    test('die Block-Liste-Prüfung ist fail-open', () async {
      server.zeilen['blocked_users'] = <String, dynamic>{'blocked': personX};
      final blockSchutz = BlockService(
        client: supabase.Supabase.instance.client,
        ble: TransitBleService.instance,
      );
      expect(await blockSchutz.istBlockiert(personX), isTrue);
      expect(await blockSchutz.istBlockiert(personY), isFalse);
      expect(await blockSchutz.istBlockiert(''), isFalse);
    });
  });
}
