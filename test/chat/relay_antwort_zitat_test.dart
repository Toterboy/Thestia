// Das Antwort-Zitat über den Relay-Weg (BEFUND 20.12.2026).
//
// DER FEHLER: Eine ANTWORT, die als Fallback über den Server kam,
// verlor ihr Zitat - der Relay-Pfad packte die Antwort-Hülle (__T3__)
// aus und warf dann die Felder replyId/replyBis weg. Nur der P2P-Pfad
// (chatp2p.dart) übernahm sie. Wer also gerade offline war, sah die
// Antwort später ohne Zitat - "auf WAS antwortet die Person?".
//
// WAS HIER GEPRÜFT WIRD:
//   * eine Antwort-Hülle landet mit Antwort-Ziel im Verlauf,
//   * bei Sprachzitaten reist das "bis"-Sekunde mit,
//   * eine einfache Hülle bleibt ohne Antwort-Ziel,
//   * ein leeres Antwort-Ziel wird nicht erfunden.
//
// DER WEG: Derselbe Test-Haken wie in global_relay_inbox_test.dart
// (`debugPollOnce`) - der Weg durch die Zustellungs-Logik ist der
// echte, nur das Fetch-Ergebnis kommt vom Test.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/chat/message_envelope.dart';
import 'package:thestia/services/chat/relay_service.dart';
// Der Präfix: 'appInForeground' gibt es auch im Chat-Provider.
import 'package:thestia/services/chat/global_relay_inbox.dart' as relay;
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

void main() {
  late FakeSupabaseServer server;
  late ProviderContainer container;
  late relay.GlobalRelayInbox inbox;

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

    final service = ChatService();
    service.createMatch(
      const UserProfile(id: 'partner-1', name: 'Mira', bio: ''),
    );

    container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(_Speicher()),
        secureProfileStoreProvider.overrideWithValue(_Keystore()),
        chatProvider.overrideWith((ref) => ChatNotifier(service)),
      ],
    );
    inbox = relay.GlobalRelayInbox(container);
  });

  tearDown(() {
    inbox.stop();
    container.dispose();
  });

  /// Eine Relay-Nachricht vom Partner.
  RelayMessage nachricht({int id = 1, required String text}) => RelayMessage(
    id: id,
    senderId: 'partner-1',
    text: text,
    kind: 'text',
    createdAt: DateTime(2026, 12, 20),
  );

  /// Die zugestellten Nachrichten des einen Matches.
  List<dynamic> verlauf() {
    final match = container.read(chatProvider).first;
    return container.read(chatProvider.notifier).messagesFor(match.id);
  }

  group('Das Antwort-Zitat ueber den Relay-Weg', () {
    test('die Antwort-Huelle landet mit Antwort-Ziel im Verlauf', () async {
      final draht = buildEnvelope(
        id: 'm_99_1',
        kind: WireKind.text,
        text: 'Antwort auf deinen Text',
        replyId: 'm_88_1',
      );
      await inbox.debugPollOnce(
        pending: <RelayMessage>[nachricht(id: 7, text: draht)],
      );

      final nachrichten = verlauf();
      expect(nachrichten, hasLength(1));
      final msg = nachrichten.first;
      expect(msg.text, 'Antwort auf deinen Text');
      expect(
        msg.replyToId,
        'm_88_1',
        reason:
            'BEFUND 20.12.2026: der Relay-Pfad warf das Antwort-Ziel weg - '
            'eine offline zugestellte Antwort zeigte kein Zitat mehr.',
      );
    });

    test('bei Sprachzitaten reist das "bis" mit', () async {
      final draht = buildEnvelope(
        id: 'm_99_2',
        kind: WireKind.text,
        text: 'Genau das meinte ich',
        replyId: 'm_88_2',
        replyBis: 42,
      );
      await inbox.debugPollOnce(
        pending: <RelayMessage>[nachricht(id: 8, text: draht)],
      );

      final msg = verlauf().first;
      expect(msg.replyToId, 'm_88_2');
      expect(
        msg.replyAudioBis,
        42,
        reason:
            'Das Zitat zeigt "bis 0:42" - ohne das Feld wüsste die '
            'Anzeige nicht, welcher Teil gemeint ist.',
      );
    });

    test('eine einfache Huelle bleibt ohne Antwort-Ziel', () async {
      final draht = buildEnvelope(
        id: 'm_99_3',
        kind: WireKind.text,
        text: 'Kein Zitat',
      );
      await inbox.debugPollOnce(
        pending: <RelayMessage>[nachricht(id: 9, text: draht)],
      );

      final msg = verlauf().first;
      expect(msg.replyToId, isNull);
      expect(msg.replyAudioBis, isNull);
    });

    test('ein leeres Antwort-Ziel wird nicht erfunden', () async {
      // Die Hülle __T3__ mit leerem replyId-Feld (alter Client, der
      // eine Antwort ohne Ziel geschickt hat).
      const draht = '__T3__|m_99_4|t||0|Ohne Ziel';
      await inbox.debugPollOnce(
        pending: <RelayMessage>[nachricht(id: 10, text: draht)],
      );

      final msg = verlauf().first;
      expect(msg.text, 'Ohne Ziel');
      expect(
        msg.replyToId,
        isNull,
        reason: 'Ein leeres Ziel ist kein Ziel - sonst zitiert die Blase ins Leere.',
      );
    });
  });
}
