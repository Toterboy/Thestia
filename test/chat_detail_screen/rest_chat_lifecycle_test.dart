// Der Chat im App-Wechsel (Polling pausieren, neu verbinden) und die
// Kurzform der Fehlermeldung.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/chat/chat_detail_screen.dart offene Zeilen -
// `didChangeAppLifecycleState` (das Polling im Hintergrund) und
// `_shortError` (die Kurzform der technischen Fehlermeldung).
//
// DER GRUND: Das Relay-Polling holt zwischengespeicherte Nachrichten
// ab - es läuft alle paar Sekunden. Im Hintergrund darf das nicht
// laufen (Akku!), und nach der Rückkehr muss SOFORT nachgeholt werden
// (die Nachrichten aus der Abwesenheit). Und der Handshake-Versuch
// nach der Rückkehr meldet seinen Fehler in die Diagnose-Zeile der
// Relay-Karte - als KURZFORM, ohne "Exception:"-Kopf und ohne
// Stapel, sonst steht dort technischer Müll.
//
// DER WEG: Der P2P-Dienst ist eine Attrappe, die beim Verbinden
// scheitert - so ist der Fehler bekannt und die Kurzform prüfbar.
// Der App-Wechsel wird über den Lifecycle des Test-Bindings gespielt.
//
// WAS HIER GEPRÜFT WIRD:
//   * im Hintergrund wird nichts mehr vom Server geholt,
//   * nach der Rückkehr wird sofort nachgeholt und neu verbunden,
//   * der Fehler des Handshakes steht als Kurzform in der Diagnose
//     (ohne "Exception:"-Kopf).
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;
// Die Kanal-Typen kommen als Transitivum über flutter_webrtc.
// ignore: depend_on_referenced_packages
import 'package:webrtc_interface/webrtc_interface.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/match.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/screens/chat/chat_detail_screen.dart';
import 'package:thestia/services/chat/p2p_chat_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'hilfen.dart';

/// Der P2P-Dienst als Ersatz: beim Verbinden scheitert er immer.
class _FakeP2P extends P2PChatService {
  _FakeP2P(super.webrtc, super.prekey);

  /// Wie oft wurde ein Handshake versucht?
  int handshakes = 0;

  @override
  bool get isConnected => false;

  @override
  bool get isDataChannelOpen => false;

  @override
  Stream<Map<String, dynamic>> get callControl =>
      const Stream<Map<String, dynamic>>.empty();

  @override
  Stream<({Uint8List data, String contentType, Map<String, dynamic>? metadata})>
  get callAudio =>
      const Stream<
        ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
      >.empty();

  @override
  Stream<RTCDataChannelState> get connectionState =>
      const Stream<RTCDataChannelState>.empty();

  @override
  Future<void> connect({
    required String myUserId,
    required String peerId,
  }) async {
    throw Exception('Verbindung gescheitert: Router sperrt');
  }

  @override
  Future<void> ensureConnected({
    required String myUserId,
    required String peerId,
  }) async {
    handshakes++;
    throw Exception('Handschlag gescheitert: Gegenstelle nicht erreichbar');
  }
}

void main() {
  late FakeSupabaseServer server;

  // DER STIMMUNGS-DIENST: Der Chat zeigt die Stimmungskarte - ohne den
  // Client schlägt der Aufbau fehl.
  moodClient = supabase.SupabaseClient(
    'https://example.supabase.co',
    'test-key',
  );

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
    mockAufnahme();
    mockAudioPlayer();
    mockZeitzone();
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

  tearDownAll(() async {
    await moodClient.dispose();
  });

  setUp(() {
    server.rpcAufrufe.clear();
  });

  /// Baut den Chat mit der P2P-Attrappe.
  ///
  /// Die Attrappe entsteht im Container (dort kommen auch die Dienste
  /// her, die der echte Dienst braucht).
  Future<({ChatNotifier notifier, Match match, _FakeP2P? p2p})> baueChat(
    WidgetTester tester,
  ) async {
    final chat = chatMitNachricht();
    _FakeP2P? p2p;
    await chatDetailScreenPump(
      tester,
      ChatDetailScreen(matchId: chat.match.id),
      chat.notifier,
      overrides: [
        p2pChatServiceProvider.overrideWith((ref) {
          p2p = _FakeP2P(
            ref.watch(webRTCServiceProvider),
            ref.watch(preKeyServiceProvider),
          );
          return p2p!;
        }),
      ],
    );
    return (notifier: chat.notifier, match: chat.match, p2p: p2p);
  }

  testWidgets('im Hintergrund wird nichts mehr vom Server geholt', (
    tester,
  ) async {
    await baueChat(tester);

    final vorher = server.rpcAufrufe.length;

    // IN DEN HINTERGRUND: Das Polling darf nicht weiterlaufen.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }

    expect(tester.takeException(), isNull);
    expect(
      server.rpcAufrufe.length,
      vorher,
      reason: 'Im Hintergrund holt der Chat nichts - das kostet nur Akku.',
    );
  });

  testWidgets('nach der Rückkehr wird geholt und neu verbunden', (
    tester,
  ) async {
    final chat = await baueChat(tester);
    final p2p = chat.p2p!;
    final vorher = server.rpcAufrufe.length;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(milliseconds: 500));
    // DER WEG ZURÜCK: Wie am echten Gerät - über die Zwischenzustände
    // (ein direkter Sprung von pausiert zu aktiv wäre kein gültiger
    // Zustandswechsel).
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 150));
    }

    expect(tester.takeException(), isNull);
    expect(
      server.rpcAufrufe.length,
      greaterThan(vorher),
      reason:
          'Nach der Rückkehr wird SOFORT nachgeholt - die Nachrichten '
          'aus der Abwesenheit sollen nicht auf den nächsten Takt warten.',
    );
    expect(
      p2p.handshakes,
      greaterThan(0),
      reason: 'Der Handshake wird nach der Rückkehr sofort erneut versucht.',
    );

    // DIE DIAGNOSE: Der Fehler des Handshakes steht in der Relay-Karte -
    // als Kurzform, ohne technischen Müll.
    final hinweis = find.text(L10n.tWithoutContext('chat.relayBannerShort'));
    await tester.ensureVisible(hinweis);
    await tester.pump();
    await tester.tap(hinweis);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.textContaining(
        'Handschlag gescheitert: Gegenstelle nicht erreichbar',
      ),
      findsOneWidget,
      reason: 'Die Diagnose nennt den Fehler des letzten Versuchs.',
    );
    expect(
      find.textContaining('Exception:'),
      findsNothing,
      reason:
          'Die Kurzform entfernt den "Exception:"-Kopf - sonst steht '
          'in der Diagnose technischer Müll.',
    );

    // ZUM SCHLUSS: Die Timer des Zeitdienstes und des Pollings dürfen
    // nicht über den Test hinauslaufen - der Wechsel in den Hintergrund
    // räumt auf, die Wartezeiten des Synchronisierens laufen ab (dabei
    // muss auch die echte Ereignisschleife laufen, sonst kommt die
    // Server-Antwort nie an und ihr Zeitlimit bleibt stehen).
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    for (var i = 0; i < 16; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump(const Duration(seconds: 2));
    }
  });
}
