// Die Aktionen des Zufallschats (Senden, Liken, Verlassen).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/swipe/parts/zufallchataktionen.dart 22 offene Zeilen:
// der Sendeweg IM RELAY-MODUS, sein Fehlerfall, die Rückmeldung beim
// Liken trotz Serverfehler, der Ausweg über die Warteschlange und der
// Knopf im "Partner ist gegangen"-Dialog.
//
// DER GRUND: Der Zufallschat hat drei Zustellwege (direkter Kanal,
// E2E-Relay, lokale Warteschlange). Geht einer kaputt, muss die
// NÄCHSTE Stufe übernehmen - und der Nutzer muss mitbekommen, was
// passiert ist ("wird zugestellt", "senden fehlgeschlagen",
// "wartet"). Ein Knopf, der im Dialog "zurück" nichts tut, lässt den
// Nutzer in einem toten Chat sitzen.
//
// WAS HIER GEPRÜFT WIRD:
//   * im Relay-Modus geht die Nachricht E2E-verschlüsselt an den
//     Server (plus Wake-up-Ping und Push-Metadaten),
//   * schlägt das Relay fehl, meldet die App den Fehlschlag,
//   * über den direkten Kanal wird gesendet (und der Push gemeldet),
//   * ohne jeden Kanal landet die Nachricht in der Warteschlange
//     (und die App sagt es),
//   * ein fehlgeschlagener Server-Like stört die Rückmeldung nicht,
//   * der "Partner ist gegangen"-Dialog führt mit seinem Knopf zurück.
//
// OHNE ECHTE GERÄTE: Zufallschat-Dienst, P2P-Dienst und Relay-Dienst
// sind Hand-Attrappen (test/screens/zufallchat_hilfen.dart) - nur die
// FEHLER- und SENDEN-Wege werden diesmal gesteuert. Der Server ist der
// Fake aus test/support/fake_supabase_server.dart.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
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

import '../screens/zufallchat_hilfen.dart';
import '../support/plugin_mocks.dart';

/// Der Relay-Dienst mit steuerbarem Fehler.
class _KaputterRelay extends FakeRelayService {
  _KaputterRelay(super.ref);

  /// Soll das Ablegen beim Server scheitern?
  bool wirft = false;

  @override
  Future<void> storeText({
    required String peerId,
    required String text,
    String kind = 'text',
  }) async {
    if (wirft) throw StateError('Das Relay ist nicht erreichbar.');
    return super.storeText(peerId: peerId, text: text, kind: kind);
  }
}

/// Der P2P-Dienst mit steuerbarem Direktversand.
class _MeinP2P extends FakeP2PChatService {
  _MeinP2P(super.webrtc, super.prekey);

  /// Geht der direkte Kanal (DataChannel)?
  bool direktMoeglich = false;

  /// Die gesendeten Texte (direkt ODER in die Warteschlange).
  final List<String> gesendet = <String>[];

  /// Wie oft wurde der Wake-up-Ping geschickt?
  int relayPings = 0;

  @override
  Future<bool> trySendText(String text) async {
    gesendet.add(text);
    return direktMoeglich;
  }

  @override
  Future<void> sendText(String text) async {
    gesendet.add(text);
  }

  @override
  Future<void> sendRelayPing() async {
    relayPings++;
  }
}

/// Der Aufbau eines Testlaufs.
class _Aufbau {
  _Aufbau({
    required this.dienst,
    required this.p2p,
    required this.relay,
    required this.container,
  });

  final FakeRandomChatService dienst;
  final _MeinP2P p2p;
  final _KaputterRelay relay;
  final ProviderContainer container;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Der Sitzungs-Token des Supabase-Client landet im Klartext-
    // Speicher - ohne Ersatz sucht das Plugin auf dem Testrechner das
    // echte und findet nichts.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
    await initZufallChatServer();
  });

  setUp(() {
    zufallChatServer.rpcAufrufe.clear();
    zufallChatServer.funktionsAufrufe.clear();
    zufallChatServer.rpcFehler.clear();
    zufallChatServer.rpcAntworten['get_public_profile'] = <String, dynamic>{
      'id': 'partner-1',
      'name': 'Mira',
    };
  });

  /// Baut den Zufallschat im Chat-Zustand (der Partner ist da).
  Future<_Aufbau> baueChat(
    WidgetTester tester, {
    bool relayWirft = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/zufallschat',
      routes: <RouteBase>[
        GoRoute(
          path: '/zufallschat',
          builder: (_, _) => const RandomChatScreen(),
        ),
        GoRoute(
          path: AppRoutes.swipeModeSelection,
          builder: (_, _) => const Scaffold(body: Text('Modus-Auswahl')),
        ),
      ],
    );
    addTearDown(router.dispose);

    final dienst = FakeRandomChatService(supabase.Supabase.instance.client)
      ..sitzung = partnerSession;
    final notifier = ChatNotifier(ChatService());
    final container = ProviderContainer(
      overrides: [
        localStorageProvider.overrideWithValue(ZufallChatSpeicher()),
        randomChatServiceProvider.overrideWithValue(dienst),
        chatProvider.overrideWith((ref) => notifier),
        p2pChatServiceProvider.overrideWith((ref) {
          final d = _MeinP2P(
            ref.watch(webRTCServiceProvider),
            ref.watch(preKeyServiceProvider),
          );
          ref.onDispose(d.dispose);
          return d;
        }),
        relayServiceProvider.overrideWith((ref) {
          final r = _KaputterRelay(ref);
          r.wirft = relayWirft;
          return r;
        }),
      ],
    );
    addTearDown(container.dispose);
    final p2p = container.read(p2pChatServiceProvider) as _MeinP2P;
    final relay = container.read(relayServiceProvider) as _KaputterRelay;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    // Die ECHTE Ereignisschleife: der Partner kommt über den Server.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump(const Duration(milliseconds: 80));
      if (find.byIcon(Icons.favorite).evaluate().isNotEmpty) break;
    }
    expect(
      find.byIcon(Icons.favorite),
      findsOneWidget,
      reason: 'Der Test braucht den Chat-Zustand mit dem Partner.',
    );
    return _Aufbau(
      dienst: dienst,
      p2p: p2p,
      relay: relay,
      container: container,
    );
  }

  /// Lässt die anstehenden asynchronen Arbeiten fertig werden.
  Future<void> warten(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Schreibt eine Nachricht (über die EIGENE Tastatur der App) und
  /// drückt auf Senden.
  ///
  /// DER WEG: Das Textfeld ist bewusst `readOnly` - die App hat eine
  /// eigene Tastatur, die Systemtastatur sieht nichts. Getippt wird
  /// also über deren Tasten (genau so wie die App es selbst meint).
  Future<void> sendeText(WidgetTester tester, String text) async {
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    for (final zeichen in text.split('')) {
      await tester.tap(find.text(zeichen));
      await tester.pump();
    }
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    await warten(tester);
  }

  /// Schaltet in den Relay-Modus (kein direkter Kanal, ICE gescheitert).
  Future<void> relayModus(WidgetTester tester, _Aufbau aufbau) async {
    aufbau.p2p.iceZustand.add(
      RTCIceConnectionState.RTCIceConnectionStateFailed,
    );
    await tester.pump();
    await warten(tester);
    expect(
      find.text(L10n.tWithoutContext('random.relayStatus')),
      findsOneWidget,
      reason:
          'Nach dem ICE-Scheitern läuft der Chat über den Relay - '
          'das muss sichtbar sein.',
    );
    // Die Diagnose-Leiste ("Direktverbindung blockiert") liegt über der
    // eigenen Tastatur - sie erst verschwinden lassen (6 s Laufzeit,
    // danach die Ausblend-Animation), sonst kommt der Tastatur-Knopf
    // nicht an den Tipp.
    await tester.pump(const Duration(seconds: 7));
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.textContaining('Direktverbindung'),
      findsNothing,
      reason: 'Die Leiste muss weg sein, bevor getippt wird.',
    );
  }

  group('Das Senden', () {
    testWidgets('im Relay-Modus geht die Nachricht an den Server', (
      tester,
    ) async {
      final aufbau = await baueChat(tester);
      await relayModus(tester, aufbau);

      await sendeText(tester, 'hi');

      expect(tester.takeException(), isNull);
      expect(
        aufbau.relay.abgelegt,
        contains('hi'),
        reason:
            'Ohne direkten Kanal muss die Nachricht E2E-verschlüsselt '
            'beim Server landen - sonst sieht der Partner nichts.',
      );
      expect(
        aufbau.p2p.relayPings,
        greaterThan(0),
        reason: 'Der Wake-up-Ping holt den Partner sofort ab.',
      );
      expect(
        zufallChatServer.funktionsAufrufe.any(
          (c) => c['funktion'] == 'notify-user',
        ),
        isTrue,
        reason: 'Der Push meldet nur, dass etwas wartet (Metadaten).',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ein gescheitertes Relay meldet den Fehlschlag', (
      tester,
    ) async {
      final aufbau = await baueChat(tester);
      await relayModus(tester, aufbau);
      aufbau.relay.wirft = true;

      await sendeText(tester, 'ho');

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('random.sendFailed')),
        findsOneWidget,
        reason:
            'Der Nutzer muss wissen, dass die Nachricht NICHT raus '
            'ist - sonst wartet er auf eine Antwort, die nie kommt.',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ueber den direkten Kanal wird gesendet', (tester) async {
      final aufbau = await baueChat(tester);
      aufbau.p2p.direktMoeglich = true;

      await sendeText(tester, 'ha');

      expect(tester.takeException(), isNull);
      expect(
        aufbau.p2p.gesendet,
        contains('ha'),
        reason: 'Der offene DataChannel wird genutzt.',
      );
      expect(
        zufallChatServer.funktionsAufrufe.any(
          (c) => c['funktion'] == 'notify-user',
        ),
        isTrue,
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ohne jeden Kanal wartet die Nachricht in der '
        'Warteschlange', (tester) async {
      final aufbau = await baueChat(tester);
      // Kein direkter Kanal, das Relay gescheitert.
      aufbau.p2p.direktMoeglich = false;
      aufbau.relay.wirft = true;

      await sendeText(tester, 'hu');

      expect(tester.takeException(), isNull);
      expect(
        aufbau.p2p.gesendet,
        contains('hu'),
        reason:
            'Die letzte Reserve ist die Warteschlange - die Nachricht '
            'geht raus, sobald der Kanal steht.',
      );
      expect(
        find.text(L10n.tWithoutContext('chat.queuedHint')),
        findsOneWidget,
        reason: 'Der Nutzer muss wissen, dass die Nachricht wartet.',
      );

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Das Liken', () {
    testWidgets('ein Serverfehler stoppt die Rueckmeldung nicht', (
      tester,
    ) async {
      await baueChat(tester);
      zufallChatServer.rpcFehler.add('like_user');

      await tester.tap(find.byIcon(Icons.favorite));
      await tester.pump();
      await warten(tester);

      expect(tester.takeException(), isNull);
      expect(
        zufallChatServer.rpcAufrufe.any((c) => c['funktion'] == 'like_user'),
        isTrue,
        reason: 'Versucht wurde es wirklich.',
      );
      expect(
        find.text(L10n.tWithoutContext('random.likeSentWaiting')),
        findsOneWidget,
        reason:
            'Die Rückmeldung kommt trotzdem - der Server-Like ist '
            'nur ein Teil der Geschichte.',
      );

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Der Partner ist gegangen', () {
    testWidgets('der Knopf fuehrt zurueck zur Modus-Auswahl', (tester) async {
      final aufbau = await baueChat(tester);

      // Der Partner verlässt die Session.
      aufbau.dienst.befragt = const RandomChatSession(
        sessionId: 'session-1',
        partnerId: 'partner-1',
        status: RandomChatStatus.ended,
      );
      // Der Status-Poll tickt alle fünf Sekunden.
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      await warten(tester);

      expect(
        find.text(L10n.tWithoutContext('random.partnerLeft')),
        findsOneWidget,
      );

      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('random.backToDiscover'),
        ),
      );
      await tester.pump();
      await warten(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.text('Modus-Auswahl'),
        findsOneWidget,
        reason:
            'Der Knopf muss wirklich zurückführen - sonst bleibt der '
            'Nutzer im toten Chat sitzen.',
      );

      await tester.pumpWidget(const SizedBox());
    });
  });
}
