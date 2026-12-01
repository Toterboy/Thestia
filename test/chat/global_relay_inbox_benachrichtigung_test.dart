// Die Benachrichtigung und die Server-Wiederherstellung im Relay-Eingang.
//
// ANLASS (30.11.2026): Die Coverage-Messung zeigte für
// lib/services/chat/global_relay_inbox.dart 42 offene Zeilen. Die
// Zustellung und das Intervall waren getestet - aber nicht die
// Benachrichtigung, die Server-Match-Wiederherstellung und der
// Zufallschat-Fallback.
//
// WAS HIER GEPRÜFT WIRD:
//   * eine zugestellte Nachricht löst eine lokale Benachrichtigung aus,
//   * die Benachrichtigung nennt den Namen des Partners,
//   * ein Server-Funke wird wiederhergestellt (die Zeile wird zugeordnet),
//   * ein Fehler beim Server-Abruf bleibt folgenlos (die Zeile liegt),
//   * die Wiederherstellung wird gecacht (nicht bei jedem Poll neu).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/chat/find_match_models.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/chat/global_relay_inbox.dart' as relay;
import 'package:thestia/services/chat/relay_service.dart';
import 'package:thestia/services/dating_hour/find_your_match_service.dart';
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

/// Der Funken-Dienst als Ersatz.
class _FakeMatchService extends FindYourMatchService {
  _FakeMatchService(super.client);

  /// Die Matches, die der Server kennt.
  List<MatchWithState> matches = <MatchWithState>[];

  /// Wirft der Abruf?
  bool wirft = false;

  /// Wie oft wurde der Abruf gemacht?
  int abrufe = 0;

  @override
  Future<List<MatchWithState>> listMatchesWithState() async {
    abrufe++;
    if (wirft) throw Exception('Server kaputt');
    return matches;
  }
}

void main() {
  late FakeSupabaseServer server;
  late ProviderContainer container;
  late relay.GlobalRelayInbox inbox;
  late _FakeMatchService matchService;
  late List<Map<String, Object?>> benachrichtigungen;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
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
    matchService = _FakeMatchService(supabase.Supabase.instance.client);
    benachrichtigungen = <Map<String, Object?>>[];

    final service = ChatService();
    service.createMatch(
      const UserProfile(id: 'partner-1', name: 'Mira', bio: ''),
    );

    container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(_Speicher()),
        secureProfileStoreProvider.overrideWithValue(_Keystore()),
        chatProvider.overrideWith((ref) => ChatNotifier(service)),
        findYourMatchServiceProvider.overrideWithValue(matchService),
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
    relay.GlobalRelayInbox.notifier = null;
    inbox.stop();
    container.dispose();
  });

  RelayMessage nachricht({
    int id = 1,
    String senderId = 'partner-1',
    String text = 'Hallo aus dem Relay',
  }) => RelayMessage(
    id: id,
    senderId: senderId,
    text: text,
    kind: 'text',
    createdAt: DateTime(2026, 11, 30),
  );

  group('Die Benachrichtigung', () {
    test('eine zugestellte Nachricht wird gemeldet', () async {
      await inbox.debugPollOnce(pending: <RelayMessage>[nachricht()]);

      expect(benachrichtigungen, hasLength(1));
      expect(benachrichtigungen.first['body'], 'Hallo aus dem Relay');
    });

    test('die Benachrichtigung nennt den Partner', () async {
      await inbox.debugPollOnce(pending: <RelayMessage>[nachricht()]);

      expect(
        benachrichtigungen.first['title'],
        'Mira',
        reason:
            'Ohne Namen wüsste der Nutzer nicht, von wem die '
            'Nachricht ist.',
      );
    });

    test('ohne Hook wird nichts gemeldet (aber zugestellt)', () async {
      relay.GlobalRelayInbox.notifier = null;
      await inbox.debugPollOnce(pending: <RelayMessage>[nachricht()]);

      expect(benachrichtigungen, isEmpty);
      final nachrichten = container
          .read(chatProvider.notifier)
          .messagesFor(container.read(chatProvider).first.id);
      expect(nachrichten, isNotEmpty);
    });
  });

  group('Die Server-Wiederherstellung', () {
    test('ein unbekannter Funke wird vom Server geholt', () async {
      matchService.matches = <MatchWithState>[
        const MatchWithState(
          matchId: 777,
          partner: UserProfile(id: 'neu-1', name: 'Noah', bio: ''),
          unlockLevel: 2,
          failedAttempts: 0,
        ),
      ];

      await inbox.debugPollOnce(
        pending: <RelayMessage>[nachricht(senderId: 'neu-1')],
      );

      expect(
        matchService.abrufe,
        greaterThan(0),
        reason:
            'Der Server-Funke muss geholt werden - sonst bliebe die '
            'Nachricht unsichtbar.',
      );
    });

    test('die Wiederherstellung wird gecacht', () async {
      matchService.matches = <MatchWithState>[
        const MatchWithState(
          matchId: 777,
          partner: UserProfile(id: 'neu-1', name: 'Noah', bio: ''),
          unlockLevel: 2,
          failedAttempts: 0,
        ),
      ];

      await inbox.debugPollOnce(
        pending: <RelayMessage>[nachricht(senderId: 'neu-1')],
      );
      final abrufe = matchService.abrufe;
      await inbox.debugPollOnce(
        pending: <RelayMessage>[nachricht(senderId: 'neu-1', id: 2)],
      );

      expect(
        matchService.abrufe,
        abrufe,
        reason:
            'Der Server-Abbruf ist teuer - der TTL-Cache muss '
            'greifen.',
      );
    });

    test('ein Fehler beim Server-Abruf bleibt folgenlos', () async {
      matchService.wirft = true;

      // Darf nicht werfen - die Zeile bleibt liegen.
      await inbox.debugPollOnce(
        pending: <RelayMessage>[nachricht(senderId: 'neu-1')],
      );

      final nachrichten = container
          .read(chatProvider.notifier)
          .messagesFor(container.read(chatProvider).first.id);
      expect(nachrichten, isEmpty);
    });

    test('ein Server-Funke ohne Partner wird ignoriert', () async {
      // Der Server kennt den Absender nicht.
      matchService.matches = <MatchWithState>[];

      await inbox.debugPollOnce(
        pending: <RelayMessage>[nachricht(senderId: 'unbekannt-99')],
      );

      final alleNachrichten = container.read(chatProvider).expand((m) {
        return container.read(chatProvider.notifier).messagesFor(m.id);
      }).toList();
      expect(alleNachrichten, isEmpty);
    });
  });
}
