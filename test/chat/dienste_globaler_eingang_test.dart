// Der globale Relay-Eingang - Lebenszyklus, Polling und Zustellung.
//
// ANLASS (01.12.2026): Die Coverage-Messung hatte
// lib/services/chat/global_relay_inbox.dart gar nicht auf dem Schirm
// (kein einziger Treffer). Die Zustellungs-Logik selbst prüfen andere
// Tests über den Test-Haken (debugPollOnce) - offen waren der
// LEBENSZYKLUS (start/stop, Vorder-/Hintergrund), der echte
// Poll-Durchlauf (_tick), die Zufallschat-Zuordnung und die Caches
// (Server-Funken und Zufallschat-Session).
//
// DER GRUND: Dieser Eingang ist der Grund, warum Nachrichten OHNE
// offenen Chat ankommen (NUTZERWUNSCH). Er darf nur im Vordergrund
// pollen (Akku), muss bei Fehlern das Intervall strecken (Dauerlast
// bei totem Netz war der Betreiber-Befund) und darf eine Nachricht nie
// still quittieren, die niemand zugestellt bekommen hat.
//
// DER WEG: Der Server ist der [FakeSupabaseServer] (test/support/
// fake_supabase_server.dart); für die Zuordnung dienen Ersatz-Dienste
// für Funken und Zufallschat (Muster aus test/chat/
// global_relay_inbox_benachrichtigung_test.dart).
//
// WAS HIER GEPRÜFT WIRD:
//   * start holt sofort ab, stoppt hält den Timer an,
//   * im Leerfall und bei Fehlern wird das Intervall gestreckt,
//   * im Hintergrund wird nicht gepollt, im Vordergrund sofort wieder,
//   * eine Zustellung setzt den Backoff zurück,
//   * ein Server-Funken wird lokal wiederhergestellt (und gecacht),
//   * eine Zufallschat-Session nimmt die Nachricht an (und gecacht),
//   * unbekannte Absender bleiben liegen (KEIN Ack),
//   * der Benachrichtigungs-Hook ist optional.
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Präfix, weil supabase_flutter ein eigenes LocalStorage mitbringt.
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/chat/find_match_models.dart';
import 'package:thestia/models/chat/random_chat_session.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/chat/global_relay_inbox.dart' as relay;
import 'package:thestia/services/chat/relay_service.dart';
import 'package:thestia/services/dating_hour/find_your_match_service.dart';
import 'package:thestia/services/dating_hour/random_chat_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Speicher im RAM.
class _Speicher implements LocalStorage {
  final Map<String, String> _daten = <String, String>{};

  @override
  Future<void> saveString(String key, String value) async =>
      _daten[key] = value;

  @override
  Future<String?> getString(String key) async => _daten[key];

  @override
  Future<void> saveBool(String key, bool value) async =>
      _daten[key] = value.toString();

  @override
  Future<bool?> getBool(String key) async =>
      _daten[key] == null ? null : _daten[key] == 'true';

  @override
  Future<void> remove(String key) async => _daten.remove(key);

  @override
  Future<void> saveInt(String key, int value) async =>
      _daten[key] = value.toString();

  @override
  Future<int?> getInt(String key) async =>
      _daten[key] == null ? null : int.tryParse(_daten[key]!);
}

/// Der Keystore ohne Plugin.
class _Keystore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

/// Der Funken-Dienst als Ersatz (die Matches des Servers).
class _FakeMatchService extends FindYourMatchService {
  _FakeMatchService(super.client);

  List<MatchWithState> matches = <MatchWithState>[];
  bool wirft = false;
  int abrufe = 0;

  @override
  Future<List<MatchWithState>> listMatchesWithState() async {
    abrufe++;
    if (wirft) throw Exception('Server kaputt');
    return matches;
  }
}

/// Der Zufallschat-Dienst als Ersatz (die aktive Session).
class _FakeRandomChat extends RandomChatService {
  _FakeRandomChat(super.client);

  RandomChatSession? sitzung;
  bool wirft = false;
  int abrufe = 0;

  @override
  Future<RandomChatSession?> getMyActiveSession() async {
    abrufe++;
    if (wirft) throw Exception('Server kaputt');
    return sitzung;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSupabaseServer server;
  late ProviderContainer container;
  late relay.GlobalRelayInbox inbox;
  late _FakeMatchService matchService;
  late _FakeRandomChat randomChat;
  late ChatService chatService;
  late List<Map<String, Object?>> benachrichtigungen;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();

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
    server.pfade.clear();
    server.rpcAufrufe.clear();
    server.rpcAntworten.clear();
    server.rpcFehler.clear();
    matchService = _FakeMatchService(supabase.Supabase.instance.client);
    randomChat = _FakeRandomChat(supabase.Supabase.instance.client);
    benachrichtigungen = <Map<String, Object?>>[];

    chatService = ChatService();
    chatService.createMatch(
      const UserProfile(id: 'partner-1', name: 'Mira', bio: ''),
    );

    container = ProviderContainer(
      overrides: [
        localStorageProvider.overrideWithValue(_Speicher()),
        secureProfileStoreProvider.overrideWithValue(_Keystore()),
        chatProvider.overrideWith((ref) => ChatNotifier(chatService)),
        findYourMatchServiceProvider.overrideWithValue(matchService),
        randomChatServiceProvider.overrideWithValue(randomChat),
      ],
    );
    inbox = relay.GlobalRelayInbox(container);
    relay.GlobalRelayInbox.notifier =
        ({
          required int id,
          String? title,
          required String body,
          required String senderId,
        }) async {
          benachrichtigungen.add({
            'id': id,
            'title': title,
            'body': body,
            'senderId': senderId,
          });
        };
  });

  tearDown(() {
    inbox.stop();
    relay.GlobalRelayInbox.notifier = null;
    container.dispose();
  });

  /// Ein kurzes Warten, bis die unbetreuten Aufrufe durchgelaufen sind.
  Future<void> warten([int ms = 120]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  /// Wie oft hat der Server das Relay abgefragt?
  int abholungen() =>
      server.pfade.where((p) => p.contains('relay_fetch')).length;

  /// Die quittierten Zeilen-IDs.
  List<int> quittiert() {
    final ids = <int>[];
    for (final a in server.rpcAufrufe) {
      if (a['funktion'] != 'relay_ack') continue;
      final roh = a['p_ids'];
      if (roh is List) {
        ids.addAll(roh.map((e) => e as int));
      }
    }
    return ids;
  }

  /// Eine Relay-Nachricht (als bräuchte sie keiner entschlüsseln).
  RelayMessage nachricht({
    int id = 1,
    String senderId = 'partner-1',
    String text = 'Hallo aus dem Relay',
    String kind = 'text',
  }) => RelayMessage(
    id: id,
    senderId: senderId,
    text: text,
    kind: kind,
    createdAt: DateTime(2026, 11, 25),
  );

  group('Der Lebenszyklus', () {
    test('start holt sofort ab, stoppt hält den Timer an', () async {
      expect(
        relay.appInForeground(),
        isTrue,
        reason: 'Im Test ist die App im Vordergrund (kein Lifecycle gesetzt).',
      );

      inbox.start();
      await warten();

      expect(
        abholungen(),
        greaterThanOrEqualTo(1),
        reason: 'Beim Start soll der Nutzer sofort Nachrichten sehen.',
      );

      inbox.stop();
      server.pfade.clear();
      await warten();

      expect(
        abholungen(),
        0,
        reason:
            'Nach dem Stoppen darf nichts mehr laufen - der Timer ist '
            'abgebrochen.',
      );
    });

    test('ein doppelter Start ändert nichts', () async {
      inbox
        ..start()
        ..start();
      await warten();

      inbox.stop();
      expect(abholungen(), lessThanOrEqualTo(2));
    });

    test('im Leerfall wird das Intervall gestreckt', () async {
      server.rpcAntworten['relay_fetch'] = <dynamic>[];

      inbox.start();
      await warten();

      expect(
        inbox.debugBackoffStep,
        1,
        reason:
            'Ruhe kostet fast nichts - der Poll wird langsamer, solange '
            'nichts ankommt.',
      );
    });

    test('ein Fehler beim Abholen streckt das Intervall', () async {
      server.rpcFehler.add('relay_fetch');

      inbox.start();
      await warten();

      expect(
        inbox.debugBackoffStep,
        1,
        reason:
            'Bei totem Netz darf der Eingang nicht alle sechs Sekunden '
            'weiterfeuern (Dauerlast - Betreiber-Befund).',
      );
    });

    test(
      'im Hintergrund wird nicht gepollt, im Vordergrund sofort wieder',
      () async {
        server.rpcAntworten['relay_fetch'] = <dynamic>[];
        inbox.start();
        await warten();

        inbox.didChangeAppLifecycleState(AppLifecycleState.paused);
        server.pfade.clear();
        await warten();

        expect(abholungen(), 0, reason: 'Im Hintergrund läuft nichts.');

        inbox.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await warten();

        expect(
          abholungen(),
          greaterThanOrEqualTo(1),
          reason:
              'Beim Zurückkommen soll der Nutzer sofort alles sehen - '
              'deswegen wird direkt abgeholt.',
        );
      },
    );

    test('ein Zustandswechsel zum selben Zustand ändert nichts', () async {
      inbox.didChangeAppLifecycleState(AppLifecycleState.resumed);
      server.pfade.clear();
      await warten();

      expect(
        abholungen(),
        0,
        reason:
            'Der Wechsel zurück in den Vordergrund war ein No-Op (wir '
            'sind schon dort) - es darf kein zweiter Timer entstehen.',
      );
    });
  });

  group('Die Zustellung', () {
    test(
      'eine Nachricht vom bekannten Match wird zugestellt und quittiert',
      () async {
        final stufe = await inbox.debugPollOnce(
          pending: [nachricht(text: 'Hallo')],
        );

        expect(
          chatService
              .getMatches()
              .expand((m) => chatService.getMessages(m.id))
              .map((msg) => msg.text),
          contains('Hallo'),
          reason: 'Die Nachricht muss im Chat ankommen.',
        );
        expect(
          benachrichtigungen.single['title'],
          'Mira',
          reason:
              'Die Benachrichtigung trägt den Namen des Partners - so '
              'weiß der Nutzer, von wem sie ist.',
        );
        expect(quittiert(), <int>[
          1,
        ], reason: 'Eine zugestellte Zeile wird gelöscht.');
        expect(
          stufe,
          0,
          reason:
              'Nach einer Zustellung geht es wieder schnell (Backoff zurück).',
        );
      },
    );

    test('ein Server-Funken wird lokal wiederhergestellt', () async {
      matchService.matches = <MatchWithState>[
        const MatchWithState(
          matchId: 42,
          partner: UserProfile(id: 'partner-2', name: 'Kim', bio: ''),
          unlockLevel: 0,
          failedAttempts: 0,
        ),
      ];

      await inbox.debugPollOnce(
        pending: [nachricht(id: 2, senderId: 'partner-2', text: 'Hallo')],
      );

      final matches = container.read(chatProvider);
      expect(
        matches.map((m) => m.id),
        contains('42'),
        reason:
            'Ohne lokale Wiederherstellung findet der Chat-Screen das '
            'Match nicht - die Nachricht bliebe unsichtbar (Befund '
            '09.11.2026).',
      );
      expect(quittiert(), <int>[2]);

      // Der Server-Funken wird gecacht (30 s) - nicht bei jedem Poll
      // neu geholt.
      await inbox.debugPollOnce(
        pending: [nachricht(id: 3, senderId: 'partner-2')],
      );
      expect(
        matchService.abrufe,
        1,
        reason: 'Der teure RPC läuft nicht bei jedem Poll-Takt.',
      );
    });

    test('eine Zufallschat-Session nimmt die Nachricht an', () async {
      randomChat.sitzung = const RandomChatSession(
        sessionId: 'sitzung-1',
        partnerId: 'partner-3',
        status: RandomChatStatus.active,
      );

      await inbox.debugPollOnce(
        pending: [nachricht(id: 4, senderId: 'partner-3', text: 'Hi')],
      );

      expect(quittiert(), <int>[4]);
      expect(
        benachrichtigungen.single['senderId'],
        'partner-3',
        reason: 'Die Zustellung läuft in die aktive Zufallschat-Session.',
      );

      // Auch hier greift der Cache (30 s).
      await inbox.debugPollOnce(
        pending: [nachricht(id: 5, senderId: 'partner-3')],
      );
      expect(randomChat.abrufe, 1);
    });

    test('eine kaputte Session-Antwort liefert keine Zuordnung', () async {
      randomChat.sitzung = const RandomChatSession(
        sessionId: null,
        partnerId: null,
        status: RandomChatStatus.waiting,
      );

      await inbox.debugPollOnce(
        pending: [nachricht(id: 6, senderId: 'partner-3')],
      );

      expect(
        quittiert(),
        isEmpty,
        reason:
            'Ohne Session ist die Nachricht nicht zustellbar - sie '
            'bleibt liegen, statt verloren zu gehen.',
      );
    });

    test('ein Fehler der Session-Suche liefert keine Zuordnung', () async {
      randomChat.wirft = true;

      await inbox.debugPollOnce(
        pending: [nachricht(id: 7, senderId: 'partner-3')],
      );

      expect(quittiert(), isEmpty);
    });

    test('ohne Zufallschat-Dienst wird keine Zuordnung versucht', () async {
      final ohneService = ProviderContainer(
        overrides: [
          localStorageProvider.overrideWithValue(_Speicher()),
          secureProfileStoreProvider.overrideWithValue(_Keystore()),
          chatProvider.overrideWith((ref) => ChatNotifier(chatService)),
          findYourMatchServiceProvider.overrideWithValue(matchService),
          randomChatServiceProvider.overrideWithValue(null),
        ],
      );
      addTearDown(ohneService.dispose);
      final zweiterEingang = relay.GlobalRelayInbox(ohneService);

      await zweiterEingang.debugPollOnce(
        pending: [nachricht(id: 8, senderId: 'partner-3')],
      );

      expect(quittiert(), isEmpty);
    });

    test('unbekannte Absender bleiben liegen', () async {
      await inbox.debugPollOnce(
        pending: [nachricht(id: 9, senderId: 'vollig-unbekannt')],
      );

      expect(
        quittiert(),
        isEmpty,
        reason:
            'Die Zeile gehört vielleicht einem Dating-Hour-Chat - ihr '
            'Screen holt sie später ab. Ein Ack würde sie löschen.',
      );
      expect(benachrichtigungen, isEmpty);
    });

    test('ohne Hook wird trotzdem zugestellt', () async {
      relay.GlobalRelayInbox.notifier = null;

      await inbox.debugPollOnce(pending: [nachricht(id: 10)]);

      expect(
        chatService
            .getMatches()
            .expand((m) => chatService.getMessages(m.id))
            .map((msg) => msg.text),
        contains('Hallo aus dem Relay'),
        reason:
            'Auch ohne Benachrichtigungs-Hook muss die Nachricht im '
            'Chat landen.',
      );
    });

    test('ein Fehler beim Verteilen streckt das Intervall', () async {
      final stufe = await inbox.debugPollOnce(
        pending: <RelayMessage>[],
        throwBeforeHandling: true,
      );

      expect(
        stufe,
        greaterThan(0),
        reason:
            'Auch der Fehlerfall muss das Intervall strecken - sonst '
            'pollt der Eingang bei totem Netz dauerhaft weiter.',
      );
    });
  });
}
