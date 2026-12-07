// Der Relay-Abruf im Chat: Nachrichten, Handshake, Diagnose.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/chat/parts/chatrelay.dart 24 offene Zeilen - die
// Verarbeitung abgeholter Relay-Nachrichten (Hülle auspacken,
// Dubletten, fremde Absender) und den Handshake-Neuversuch mit seinen
// beiden Zuständen (gescheitert, offen). Das ist der Weg, auf dem
// Nachrichten ankommen, wenn die Direktverbindung nicht klappt -
// also der Normalfall bei NAT-Problemen.
//
// DER WEG: Der Relay-Dienst ist eine Hand-Attrappe, die auf Knopfdruck
// Zeilen liefert. Der Abruf selbst läuft über den Poll-Timer des
// Bildschirms (3 Sekunden) - genau wie in der App.
//
// WAS HIER GEPRÜFT WIRD:
//   * abgeholte Nachrichten landen im Verlauf - mit der ID des
//     SENDERS (aus der Hülle), damit "für alle löschen" greift,
//   * eine Nachricht OHNE Hülle (alte App) bekommt eine lokale ID,
//   * ein Eisbrecher über Relay bleibt ein Eisbrecher,
//   * Dubletten erscheinen NUR EINMAL, fremde Absender gar nicht,
//   * ein gescheitelter Handshake-Versuch landet in der Diagnose,
//   * ein gelungener Handshake schaltet die Verbindungs-Anzeige um.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/services/chat/message_envelope.dart';
import 'package:thestia/services/chat/relay_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'chat_teile_hilfen.dart';

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
    mockAudioSession();
    mockAufnahme();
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
    chatTeileMoodClient = supabase.SupabaseClient(
      'https://example.supabase.co',
      'test-key',
    );
  });

  tearDown(() async {
    await chatTeileMoodClient.dispose();
    chatTeileMoodClient = supabase.SupabaseClient(
      'https://example.supabase.co',
      'test-key',
    );
  });

  setUp(() {
    server.rpcAntworten.clear();
    server.rpcFehler.clear();
  });

  /// Baut den Chat und wartet einen Poll-Takt (3 s) ab.
  Future<ChatTeileAufbau> baue(
    WidgetTester tester, {
    void Function(ChatTeileAufbau aufbau)? einrichten,
  }) async {
    final chat = chatTeileChat(anzahl: 1);
    final aufbau = await chatTeilePump(
      tester,
      notifier: chat.notifier,
      match: chat.match,
    );
    einrichten?.call(aufbau);
    // DER POLL-TAKT: Der Timer holt die Relay-Zeilen (3 s).
    await tester.pump(const Duration(seconds: 3));
    await chatTeileEchteZeit(tester);
    await tester.pump(const Duration(milliseconds: 300));
    return aufbau;
  }

  group('Die abgeholten Nachrichten', () {
    testWidgets('landen im Verlauf - mit der ID des Senders', (tester) async {
      // DIE HÜLLE: Die ID kommt vom SENDER - beide Seiten kennen so
      // dieselbe Nachricht.
      final huelle = buildEnvelope(
        id: 'e1',
        kind: WireKind.text,
        text: 'Hallo von dir',
      );
      final aufbau = await baue(
        tester,
        einrichten: (a) {
          a.relay.wartend.addAll(<RelayMessage>[
            // FREMDER ABSENDER: gehört zu einem anderen Chat.
            RelayMessage(
              id: 1,
              senderId: 'ganz-anders',
              text: 'Fremde Zeile',
              kind: 'text',
              createdAt: DateTime.now(),
            ),
            // NEUE HÜLLE: die Nachrichten-ID des Senders.
            RelayMessage(
              id: 2,
              senderId: 'partner-1',
              text: huelle,
              kind: 'text',
              createdAt: DateTime.now(),
            ),
            // ALTE APP: keine Hülle - und als Eisbrecher markiert.
            RelayMessage(
              id: 3,
              senderId: 'partner-1',
              text: 'Alte Eisbrecher-Frage',
              kind: 'icebreaker',
              createdAt: DateTime.now(),
            ),
            // DUBLETTE: dieselbe Hülle ein zweites Mal.
            RelayMessage(
              id: 4,
              senderId: 'partner-1',
              text: huelle,
              kind: 'text',
              createdAt: DateTime.now(),
            ),
          ]);
        },
      );

      final nachrichten = aufbau.notifier.messagesFor(aufbau.match.id);
      expect(tester.takeException(), isNull);

      // DIE HÜLLE: die ID des Senders wird übernommen.
      final huellenNachricht = nachrichten.where((m) => m.id == 'e1');
      expect(
        huellenNachricht,
        hasLength(1),
        reason:
            'Die Nachricht muss die ID des Senders tragen (aus der Hülle) '
            '- sonst geht "für alle löschen" nie durch.',
      );
      expect(huellenNachricht.single.text, 'Hallo von dir');
      expect(huellenNachricht.single.type, MessageType.text);

      // ALT: ohne Hülle gibt es eine lokale ID und der Typ bleibt.
      final alt = nachrichten.where((m) => m.text == 'Alte Eisbrecher-Frage');
      expect(alt, hasLength(1));
      expect(
        alt.single.id,
        'relay_3',
        reason:
            'Ohne Hülle bekommt die Nachricht eine lokale ID - die alte '
            'App kennt keine geteilte ID.',
      );
      expect(
        alt.single.type,
        MessageType.icebreaker,
        reason: 'Ein Eisbrecher über Relay bleibt ein Eisbrecher.',
      );

      // DUBLETTE: nur einmal.
      expect(
        nachrichten.where((m) => m.text == 'Hallo von dir'),
        hasLength(1),
        reason:
            'Derselbe Abruf darf dieselbe Nachricht nicht doppelt '
            'anzeigen.',
      );
      // FREMD: gar nicht.
      expect(
        nachrichten.any((m) => m.text == 'Fremde Zeile'),
        isFalse,
        reason:
            'Zeilen eines anderen Partners gehören in einen anderen '
            'Chat - hier werden sie nicht angefasst.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Der Handshake-Neuversuch', () {
    testWidgets('ein Fehler landet in der Diagnose', (tester) async {
      await baue(
        tester,
        einrichten: (a) {
          a.p2p.handshakeWirft = true;
        },
      );

      // DIE DIAGNOSE: die aufgeklappte Relay-Karte zeigt den Fehler.
      final hinweis = find.text(L10n.tWithoutContext('chat.relayBannerShort'));
      await tester.ensureVisible(hinweis);
      await tester.pump();
      await tester.tap(hinweis);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('Handshake gescheitert'),
        findsWidgets,
        reason:
            'Der Fehler des letzten Handshake-Versuchs muss sichtbar '
            'sein - nur so ist zu erkennen, warum keine direkte '
            'Verbindung zustande kommt.',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('eine offene Verbindung schaltet das Badge um', (tester) async {
      await baue(
        tester,
        einrichten: (a) {
          a.p2p.handshakeOeffnet = true;
        },
      );

      expect(tester.takeException(), isNull);
      expect(
        find.byTooltip(L10n.tWithoutContext('chat.verbindungP2P')),
        findsOneWidget,
        reason:
            'Wenn der Kanal offen ist, muss das E2E-Badge auf "bereit" '
            'umspringen - sonst sieht niemand, dass die Verbindung da '
            'ist.',
      );

      await chatTeileAufraeumen(tester);
    });
  });
}
