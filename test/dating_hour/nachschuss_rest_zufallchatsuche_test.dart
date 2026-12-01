// Die Suche und die Verbindung des Zufallschats - die übrigen Wege.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/swipe/parts/zufallchatsuche.dart 14 offene Zeilen - die
// Profil-Ladewege der Gegenstelle, die Fehlerpfade beider Polls, das
// Wiederholungs-Budget der Suche und der Umstieg auf das Relais waren
// ungetestet.
//
// DER WEG: Die Datei ist ein `part of` von random_chat_screen.dart -
// jeder Test läuft deshalb über den Bildschirm selbst. Der
// Zufallschat-Dienst ist ein Hand-Fake (Antworten aus dem RAM, mit
// umschaltbarem Fehler), der P2P- und der Relay-Dienst ebenfalls.
//
// WAS HIER GEPRÜFT WIRD:
//   * das Profil der Gegenstelle liefert nicht immer einen Namen - der
//     Ersatz-Name verhindert eine leere Kopfzeile,
//   * ein Fehler beim Profil-Laden reißt den Chat nicht ein,
//   * ein Fehler im Such-Poll wird protokolliert, die Suche läuft weiter,
//   * die Suche steigt nach fünf Wiederholungen aus (Endlos-Schleifen
//     würden den Server dauerhaft belasten),
//   * ein Fehler im Status-Poll lässt den Chat stehen,
//   * kommt der direkte Kanal nicht zustande, schaltet der Chat auf
//     das Relais um (statt stumm zu bleiben).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/random_chat_session.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/swipe/random_chat_screen.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/chat/p2p_chat_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/chat/relay_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';
import 'package:thestia/services/dating_hour/random_chat_service.dart';
import 'package:thestia/services/storage/local_storage.dart';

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

/// Hand-Fake des Zufallschat-Dienstes.
///
/// DER ZUSATZ GEGENÜBER DEN BESTEHENDEN FAKES: [wirfBeimBefragen] lässt
/// [getSession] scheitern - genau der Fall, den die Poll-Fehlerpfade
/// brauchen.
class _FakeRandomChatService extends RandomChatService {
  _FakeRandomChatService(super.client);

  /// Die Session, die [join] liefert (null = kein Partner).
  RandomChatSession? session;

  /// Die Session, die [getSession] liefert.
  RandomChatSession? befragteSession;

  /// Wie oft [join] aufgerufen wurde (das Wiederholungs-Budget).
  int joinAufrufe = 0;

  /// Wirft [getSession] einen Fehler (Netz weg)?
  bool wirfBeimBefragen = false;

  @override
  Future<RandomChatSession?> join() async {
    joinAufrufe++;
    return session;
  }

  @override
  Future<RandomChatSession?> getSession(String sessionId) async {
    if (wirfBeimBefragen) throw StateError('Netz ist weg');
    return befragteSession;
  }

  @override
  Future<RandomChatSession?> getMyActiveSession() async => null;

  @override
  Future<void> leave(String sessionId) async {}
}

/// Der P2P-Service ohne WebRTC (die echte Verbindung braucht das
/// Plugin - im Test gibt es kein Gerät).
class _FakeP2PChatService extends P2PChatService {
  _FakeP2PChatService(super.webrtc, super.prekey);

  @override
  Future<void> connect({
    required String myUserId,
    required String peerId,
  }) async {}

  @override
  Future<void> dispose() async {}
}

/// Der Relay-Dienst ohne Server (leere Warteschlange).
class _FakeRelayService extends RelayService {
  _FakeRelayService(super.ref);

  @override
  Future<List<RelayMessage>> fetchPending({
    String? from,
    bool ack = true,
  }) async => const <RelayMessage>[];

  @override
  Future<void> storeText({
    required String peerId,
    required String text,
    String kind = 'text',
  }) async {}
}

void main() {
  /// Der Ersatz-Server (die Profile kommen von dort).
  late FakeSupabaseServer server;

  /// Der Client, den der Fake braucht.
  late supabase.SupabaseClient client;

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
    client = supabase.Supabase.instance.client;
  });

  setUp(() {
    server.rpcAntworten.clear();
    server.rpcAufrufe.clear();
    server.rpcFehler.clear();
  });

  /// Pumpt eine feste Zahl von Frames.
  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Wartet, bis der Server geantwortet hat.
  Future<void> warteAufServer(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Baut den Zufallschat und liefert den Container.
  Future<({ProviderContainer container, _FakeRandomChatService dienst})>
  zeigeScreen(WidgetTester tester, _FakeRandomChatService dienst) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/zufallschat',
      routes: [
        GoRoute(
          path: '/zufallschat',
          builder: (context, state) => const RandomChatScreen(),
        ),
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Startseite'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(_Speicher()),
        randomChatServiceProvider.overrideWithValue(dienst),
        chatProvider.overrideWith((ref) => ChatNotifier(ChatService())),
        p2pChatServiceProvider.overrideWith((ref) {
          final dienst = _FakeP2PChatService(
            ref.watch(webRTCServiceProvider),
            ref.watch(preKeyServiceProvider),
          );
          ref.onDispose(dienst.dispose);
          return dienst;
        }),
        relayServiceProvider.overrideWith((ref) => _FakeRelayService(ref)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await pumpFrames(tester);
    return (container: container, dienst: dienst);
  }

  /// Bringt den Screen in den Chat-Zustand (Partner da).
  Future<void> imChat(
    WidgetTester tester,
    _FakeRandomChatService dienst,
  ) async {
    await zeigeScreen(tester, dienst);
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump(const Duration(milliseconds: 100));
      if (find.byIcon(Icons.favorite).evaluate().isNotEmpty) break;
    }
  }

  group('Das Profil der Gegenstelle', () {
    testWidgets('ohne Namen bekommt die Kopfzeile den Ersatz-Namen', (
      tester,
    ) async {
      // Der Server liefert ein Profil OHNE Namen.
      server.rpcAntworten['get_public_profile'] = <String, dynamic>{
        'bio': 'Kurz',
      };
      final dienst = _FakeRandomChatService(client)
        ..session = const RandomChatSession(
          sessionId: 's-1',
          partnerId: 'partner-1',
          status: RandomChatStatus.active,
        );
      await imChat(tester, dienst);
      await warteAufServer(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('random.fallbackPartnerName')),
        findsOneWidget,
        reason:
            'Ein Profil ohne Namen darf die Kopfzeile nicht leer lassen - '
            'der Nutzer soll sehen, MIT WEM er schreibt.',
      );
    });

    testWidgets('ein Fehler beim Laden reißt den Chat nicht ein', (
      tester,
    ) async {
      server.rpcFehler.add('get_public_profile');
      final dienst = _FakeRandomChatService(client)
        ..session = const RandomChatSession(
          sessionId: 's-1',
          partnerId: 'partner-1',
          status: RandomChatStatus.active,
        );
      await imChat(tester, dienst);
      await warteAufServer(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('random.fallbackPartnerName')),
        findsOneWidget,
        reason:
            'Das Profil ist Best effort - ein Serverfehler darf den Chat '
            'nicht unbenutzbar machen.',
      );
      // Der Chat steht (Nachrichtenfeld und Kopfzeile sind da).
      expect(find.byType(TextField), findsOneWidget);
    });
  });

  group('Die beiden Polls', () {
    testWidgets('ein Fehler im Such-Poll lässt die Suche weiterlaufen', (
      tester,
    ) async {
      final dienst = _FakeRandomChatService(client)
        ..session = const RandomChatSession(sessionId: 's-1')
        ..wirfBeimBefragen = true;
      await zeigeScreen(tester, dienst);

      // Der Such-Poll tickt alle zwei Sekunden.
      await tester.pump(const Duration(seconds: 3));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('random.searching')),
        findsOneWidget,
        reason:
            'Ein Netzfehler im Poll ist kein Grund, die Suche abzubrechen - '
            'sonst bleibt der Bildschirm nach einem Funkloch leer.',
      );
      expect(dienst.joinAufrufe, 1);
    });

    testWidgets('die Suche steigt nach fünf Wiederholungen aus', (
      tester,
    ) async {
      final dienst = _FakeRandomChatService(client)
        ..session = const RandomChatSession(sessionId: 's-1')
        // Die Session ist vorbei - der Partner war schon da und wieder weg.
        ..befragteSession = const RandomChatSession(
          sessionId: 's-1',
          status: RandomChatStatus.ended,
        );
      await zeigeScreen(tester, dienst);

      // Sechs Such-Polls (je zwei Sekunden): fünf Wiederholungen, dann
      // das Aus.
      for (var i = 0; i < 7; i++) {
        await tester.pump(const Duration(seconds: 2));
        await pumpFrames(tester);
      }

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('random.errorUnavailable')),
        findsOneWidget,
        reason:
            'Wer ständig geht und wiederkommt, wird nach fünf Versuchen '
            'nicht ewig neu verbunden - der Nutzer braucht eine Aussage.',
      );
      expect(
        dienst.joinAufrufe,
        6,
        reason:
            'Einmal suchen plus fünf Wiederholungen - mehr nicht (sonst '
            'lädt die Schleife den Server dauerhaft).',
      );
    });

    testWidgets('ein Fehler im Status-Poll lässt den Chat stehen', (
      tester,
    ) async {
      final dienst = _FakeRandomChatService(client)
        ..session = const RandomChatSession(
          sessionId: 's-1',
          partnerId: 'partner-1',
          status: RandomChatStatus.active,
        );
      await imChat(tester, dienst);
      dienst.wirfBeimBefragen = true;

      // Der Status-Poll tickt alle fünf Sekunden.
      await tester.pump(const Duration(seconds: 6));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.byIcon(Icons.favorite),
        findsOneWidget,
        reason:
            'Ein Netzfehler beim Nachfragen darf den Chat nicht '
            'zerreißen - die Nachrichten laufen weiter.',
      );
    });
  });

  group('Der Relais-Fallback', () {
    testWidgets('ohne direkten Kanal schaltet der Chat aufs Relais um', (
      tester,
    ) async {
      final dienst = _FakeRandomChatService(client)
        // Der Match stand schon beim Suchen fest (Instant-Reconnect):
        // die Frist für den direkten Kanal beträgt dann 15 Sekunden.
        ..session = const RandomChatSession(
          sessionId: 's-1',
          partnerId: 'partner-1',
          status: RandomChatStatus.active,
        )
        // Die Gegenstelle meldet sich weiter (nicht beendet), aber der
        // Kanal kommt nie hoch.
        ..befragteSession = const RandomChatSession(sessionId: 's-1');
      await imChat(tester, dienst);

      expect(
        find.text(L10n.tWithoutContext('random.relayStatus')),
        findsNothing,
        reason: 'Vor der Frist gibt es noch keinen Relais-Modus.',
      );

      // DER GRUND FÜR DIE ECHTE ZEIT: Die Frist läuft über
      // DateTime.now() (Betrugs-Schutz: die App-Zeit ist die echte),
      // die Polls ticken über die Uhr des Tests. Wer die Frist
      // erreichen will, muss also WIRKLICH warten.
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 15500));
      });
      // Der Status-Poll (fünf Sekunden) holt danach den Zustand ab.
      await tester.pump(const Duration(seconds: 6));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('random.relayStatus')),
        findsOneWidget,
        reason:
            'Ohne direkten Kanal muss der Chat weiterlaufen (über das '
            'Relais) - sonst stehen beide still und niemand weiß warum.',
      );
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
