// Der globale Relay-Eingang (die Nachrichten, die ohne offenen Chat
// ankommen).
//
// ANLASS (24.11.2026): Die Coverage-Messung zeigte für
// lib/services/chat/global_relay_inbox.dart 60 offene Zeilen.
//
// DER WEG: Der Dienst hat einen Test-Haken (`debugPollOnce`), der
// denselben Weg läuft wie ein echter Poll-Durchlauf - mit beliebigem
// Fetch-Ergebnis und ohne Supabase. Damit lässt sich die
// Zustellungs-Logik prüfen, ohne den Timer zu brauchen.
//
// WAS HIER GEPRÜFT WIRD:
//   * eine Relay-Nachricht landet in der passenden Session,
//   * ein Eisbrecher wird als solcher markiert,
//   * eine Nachricht von einem Unbekannten bleibt liegen (sie wird
//     NICHT quittiert - sonst wäre sie weg, ohne dass jemand sie gelesen
//     hat),
//   * ein Fehler beim Abholen streckt das Intervall (sonst pollt der
//     Eingang bei totem Netz dauerhaft alle 6 Sekunden),
//   * im Hintergrund pollt der Eingang nicht, im Vordergrund wieder,
//   * die gepufferten Direkt-Eingänge des P2P-Dienstes werden
//     abgeholt (Punkt 9, 03.12.2026 - Text, Bild, Sprache bleibt
//     liegen, Unbekanntes bleibt liegen).
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/p2p_chat_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';
// Der Präfix: 'appInForeground' gibt es auch im Chat-Provider.
import 'package:thestia/services/chat/global_relay_inbox.dart' as relay;
import 'package:thestia/services/chat/relay_service.dart';
import 'package:thestia/services/chat/message_envelope.dart';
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

/// WebRTC-Attrappe für die P2P-Abholung (Punkt 9): nur die
/// EINGANGS-Streams werden hierher geleitet.
class _WebrtcEingang extends WebRTCService {
  _WebrtcEingang() : super(EncryptionService());

  final _text = StreamController<String>.broadcast();
  final _bin =
      StreamController<
        ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
      >.broadcast();

  @override
  Stream<String> get incomingMessages => _text.stream;

  @override
  Stream<({Uint8List data, String contentType, Map<String, dynamic>? metadata})>
  get incomingBinary => _bin.stream;

  @override
  Future<void> connect({
    required String myUserId,
    required String peerId,
  }) async {
    // Kein Signaling im Test - der Dienst soll nur den Peer merken.
  }

  @override
  Future<void> createOffer(String peerId) async {}

  void empfangeText(String text) => _text.add(text);

  void empfangeBinaer(Uint8List daten, {String contentType = 'image/jpeg'}) =>
      _bin.add((data: daten, contentType: contentType, metadata: null));

  Future<void> schliesse() async {
    await _text.close();
    await _bin.close();
  }
}

/// PreKeys ohne Netz (Punkt 9 - derselbe Grund wie oben).
class _PrekeysLeicht extends PreKeyService {
  _PrekeysLeicht() : super(EncryptionService());

  @override
  Future<void> ensureOwnBundlePublished() async {}

  @override
  Future<void> ensureSession(String peerId) async {}
}

void main() {
  late FakeSupabaseServer server;
  late ProviderContainer container;
  late relay.GlobalRelayInbox inbox;

  /// Der P2P-Dienst mit Attrappe (Punkt 9).
  late _WebrtcEingang p2pWebrtc;
  late P2PChatService p2pDienst;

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
    // EIN MATCH: Die Relay-Nachricht des Partners wird ihm zugeordnet.
    service.createMatch(
      const UserProfile(id: 'partner-1', name: 'Mira', bio: ''),
    );

    p2pWebrtc = _WebrtcEingang();
    p2pDienst = P2PChatService(p2pWebrtc, _PrekeysLeicht());

    container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(_Speicher()),
        secureProfileStoreProvider.overrideWithValue(_Keystore()),
        chatProvider.overrideWith((ref) => ChatNotifier(service)),
        p2pChatServiceProvider.overrideWithValue(p2pDienst),
      ],
    );
    inbox = relay.GlobalRelayInbox(container);
  });

  tearDown(() async {
    inbox.stop();
    container.dispose();
    await p2pDienst.dispose();
    await p2pWebrtc.schliesse();
  });

  /// Eine Relay-Nachricht vom Partner.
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

  group('Die Zustellung', () {
    test('eine Hüllen-Nachricht wird ausgepackt (Bangi-Befund)', () async {
      await inbox.debugPollOnce(
        pending: <RelayMessage>[
          nachricht(id: 7, text: '${envelopePrefix}m_99_1|t|Bangi Bangi'),
        ],
      );

      final nachrichten = container
          .read(chatProvider.notifier)
          .messagesFor(container.read(chatProvider).first.id);
      expect(
        nachrichten.map((m) => m.text),
        contains('Bangi Bangi'),
        reason:
            'Der globale Eingang muss die Hülle auspacken - sonst steht '
            'der Draht-Text (_T2_|...) als Nachricht im Chat '
            '(Betreiber-Fund 02.12.2026).',
      );
    });

    test('die ID kommt vom Sender (Audit F9: Löschen und Dedup)', () async {
      await inbox.debugPollOnce(
        pending: <RelayMessage>[
          nachricht(id: 7, text: '${envelopePrefix}m_99_1|t|Bangi Bangi'),
        ],
      );

      final nachrichten = container
          .read(chatProvider.notifier)
          .messagesFor(container.read(chatProvider).first.id);
      expect(
        nachrichten.map((m) => m.id),
        contains('m_99_1'),
        reason:
            'SECURITY-AUDIT 08.12.2026 (F9): Die Nachrichten-ID muss die '
            'SENDER-ID sein - "für alle löschen" und der Dedup zwischen '
            'Relay und P2P hängen daran. Vorher vergab dieser Eingang '
            "'relay_<zeile>' - die Löschung wirkte nie und dieselbe "
            'Nachricht erschien doppelt.',
      );
    });

    test('eine Nachricht landet in der passenden Session', () async {
      await inbox.debugPollOnce(pending: <RelayMessage>[nachricht()]);

      final nachrichten = container
          .read(chatProvider.notifier)
          .messagesFor(container.read(chatProvider).first.id);
      expect(
        nachrichten.map((m) => m.text),
        contains('Hallo aus dem Relay'),
        reason:
            'Die Relay-Nachricht muss im Chat landen - der Nutzer hat sie '
            'sonst nie gesehen.',
      );
    });

    test('ein Eisbrecher wird als solcher markiert', () async {
      await inbox.debugPollOnce(
        pending: <RelayMessage>[nachricht(kind: 'icebreaker')],
      );

      final nachrichten = container
          .read(chatProvider.notifier)
          .messagesFor(container.read(chatProvider).first.id);
      expect(
        nachrichten.first.type,
        MessageType.icebreaker,
        reason:
            'Ein Eisbrecher wird in der Mitte angezeigt - mit eigenem '
            'Aussehen. Ohne die Markierung saehe er wie eine Nachricht aus.',
      );
    });

    test('eine fremde Nachricht bleibt liegen', () async {
      await inbox.debugPollOnce(
        pending: <RelayMessage>[nachricht(senderId: 'unbekannt')],
      );

      final nachrichten = container
          .read(chatProvider.notifier)
          .messagesFor(container.read(chatProvider).first.id);
      expect(
        nachrichten,
        isEmpty,
        reason:
            'Eine Nachricht von einem Unbekannten gehoert nicht in diesen '
            'Chat - der zustaendige Screen holt sie ab.',
      );
    });
  });

  group('Das Intervall', () {
    test('ein Fehler beim Abholen streckt das Intervall', () async {
      final vorher = inbox.debugBackoffStep;

      await inbox.debugPollOnce(
        pending: <RelayMessage>[],
        throwBeforeHandling: true,
      );

      expect(
        inbox.debugBackoffStep,
        greaterThan(vorher),
        reason:
            'Bei totem Netz muss der Eingang langsamer werden - sonst pollt '
            'er dauerhaft alle 6 Sekunden und produziert Last ohne '
            'Gegenwert.',
      );
    });

    test('eine leere Runde streckt das Intervall ebenfalls', () async {
      final vorher = inbox.debugBackoffStep;

      await inbox.debugPollOnce(pending: <RelayMessage>[]);

      expect(inbox.debugBackoffStep, greaterThan(vorher));
    });
  });

  group('Der Lebenszyklus', () {
    testWidgets('im Vordergrund pollt der Eingang', (tester) async {
      expect(relay.appInForeground(), isTrue);

      inbox.start();
      // Der erste Poll läuft sofort. Die Test-Uhr muss dabei laufen -
      // ein Future.delayed wartet im Widget-Test ewig.
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        server.pfade.where((p) => p.contains('relay')).isNotEmpty,
        isTrue,
        reason:
            'Solange kein Chat offen ist, holt der Eingang die Nachrichten '
            'selbst - sonst kaeme im Chat nichts an.',
      );
      inbox.stop();
    });

    testWidgets('im Hintergrund pollt der Eingang nicht', (tester) async {
      // Der App-Wechsel: Das Fenster geht in den Hintergrund.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(milliseconds: 50));

      inbox.start();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        server.pfade.where((p) => p.contains('relay')),
        isEmpty,
        reason:
            'Im Hintergrund soll der Eingang nicht laufen - das kostet '
            'Akku und bringt nichts, wenn der Bildschirm aus ist.',
      );
      inbox.stop();
    });
  });

  // PUNKT 9 der Betreiber-Liste (03.12.2026): "P2P auch bei nur
  // Vordergrund-App". Die Verbindung bleibt ohne offenen Chat
  // bestehen - was der Partner DIREKT schickt (ohne Relay-Fallback!),
  // landet im Puffer des Dienstes und muss hier abgeholt werden.
  // Sonst wäre es weg: ohne Zuhörer verwerfen die Broadcast-Streams
  // still.
  group('Der P2P-Puffer im Vordergrund', () {
    late List<String> gemeldet;

    setUp(() {
      gemeldet = <String>[];
      relay.GlobalRelayInbox.notifier =
          ({
            required int id,
            String? title,
            required String body,
            required String senderId,
          }) async {
            gemeldet.add(body);
          };
    });

    tearDown(() {
      relay.GlobalRelayInbox.notifier = null;
    });

    /// Die Nachrichten des (einzigen) Test-Matches.
    List<Message> nachrichten() => container
        .read(chatProvider.notifier)
        .messagesFor(container.read(chatProvider).first.id);

    test(
      'ein gepufferter Direkttext landet im Chat und wird gemeldet',
      () async {
        await p2pDienst.connect(myUserId: 'ich', peerId: 'partner-1');
        p2pWebrtc.empfangeText('Direkt statt Relay');
        // DIE ZUSTELLUNG LÄUFT ASYNCHRON - erst danach abholen.
        await Future<void>.delayed(Duration.zero);
        expect(
          p2pDienst.gepufferterTextZaehler,
          1,
          reason: 'Ohne Zuhörer: Puffer.',
        );

        await inbox.debugP2pAbholen();

        expect(
          nachrichten().map((m) => m.text),
          contains('Direkt statt Relay'),
          reason:
              'Der globale Eingang muss den Puffer in die Session bringen - '
              'sonst sieht der Nutzer die Nachricht erst beim nächsten '
              'Chat-Öffnen und bis dahin keine Meldung.',
        );
        expect(p2pDienst.gepufferterTextZaehler, 0);
        expect(gemeldet, contains('Direkt statt Relay'));
      },
    );

    test('ein gepuffertes Bild wird als Bildnachricht zugestellt', () async {
      await p2pDienst.connect(myUserId: 'ich', peerId: 'partner-1');
      p2pWebrtc.empfangeBinaer(Uint8List.fromList([137, 80, 78, 71]));
      await Future<void>.delayed(Duration.zero);

      await inbox.debugP2pAbholen();

      final bilder = nachrichten()
          .where((m) => m.type == MessageType.image)
          .toList();
      expect(bilder, hasLength(1));
      expect(bilder.first.mediaUrl, startsWith('data:image/jpeg;base64,'));
    });

    test(
      'Sprache bleibt im Puffer - die Datei-Arbeit gehört zum Screen',
      () async {
        await p2pDienst.connect(myUserId: 'ich', peerId: 'partner-1');
        p2pWebrtc.empfangeBinaer(
          Uint8List.fromList([1, 2, 3]),
          contentType: 'audio/m4a',
        );
        await Future<void>.delayed(Duration.zero);

        await inbox.debugP2pAbholen();

        expect(
          nachrichten().where((m) => m.type == MessageType.voice),
          isEmpty,
          reason:
              'Ohne Chat-Screen gibt es niemanden, der die Tondatei schreibt '
              'und sie für die Aufräumung registriert - also liegen lassen.',
        );
        final wieder = p2pDienst.takeGepufferteEingaenge(mitAudio: true);
        expect(wieder.binaer, hasLength(1));
      },
    );

    test('ein unbekannter Absender bleibt liegen (kein Verlust)', () async {
      await p2pDienst.connect(myUserId: 'ich', peerId: 'fremd-x');
      p2pWebrtc.empfangeText('Aus einer anderen Session');
      await Future<void>.delayed(Duration.zero);

      await inbox.debugP2pAbholen();

      expect(
        nachrichten(),
        isEmpty,
        reason: 'Ohne Zuordnung wird nichts in diesen Chat gelegt.',
      );
      expect(
        p2pDienst.gepufferterTextZaehler,
        1,
        reason:
            'Zurück in den Puffer statt weg - derselbe Grundsatz wie beim '
            'Relay (der zuständige Screen holt es später ab).',
      );
    });
  });
}
