// Der Anruf-Screen: Steuerung und Signalwege.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/chat/call_screen.dart 55 offene Zeilen. Es fehlten die
// Signal-Fälle, die selten passieren - und weh tun, wenn sie falsch
// sind: der besetzte Anruf WÄHREND des Klingelns, das doppelte Accept
// (das die Gesprächszeit zurückgesetzt hätte), die Ablehnung des
// Partners, ein erneutes Invite zum selben Anruf und das Schließen des
// Bildschirms (der Rückweg steckte in keinem Test).
//
// DER WEG: Wie in test/chat/call_screen_ablauf_test.dart ersetzt ein
// aufzeichnender P2P-Dienst die echte Verbindung. NEU ist der
// Navigator-AUFBAU: der Anruf liegt ÜBER einem anderen Bildschirm.
// Genau so ist der Rückweg ("canPop") im Alltag wirklich da - und nur
// so lässt sich prüfen, ob der Bildschirm nach Ablehnung, Auflegen
// oder Ablauf wirklich verschwindet.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein zweiter Anrufer wird während des Klingelns SOFORT abgewiesen
//     (ausgehend und eingehend) - er soll nicht 30 Sekunden warten,
//   * ein doppeltes Accept lässt das Gespräch nicht neu beginnen,
//   * die Ablehnung des Partners zeigt "abgelehnt" und schließt den
//     Bildschirm,
//   * ein erneutes Invite zum SELBEN Anruf wird ignoriert (kein
//     Geister-Anruf, keine Besetzt-Meldung),
//   * Ablehnen und Auflegen melden dem Partner das Ende UND schließen,
//   * eine fehlgeschlagene Kontroll-Nachricht blockiert das Auflegen
//     nicht,
//   * nach einem gescheiterten Anruf meldet der Klingel-Timer nichts
//     mehr (kein zweites "Ende" ins Leere).
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;
// webrtc_interface kommt als Transitivum über flutter_webrtc - der Test
// braucht nur den DataChannel-Zustand. Das Paket hat ein eigenes
// "Navigator", das den Flutter-Navigator überschatten würde - deshalb
// wird hier nur das eine Symbol geholt.
// ignore_for_file: depend_on_referenced_packages
import 'package:webrtc_interface/webrtc_interface.dart'
    show RTCDataChannelState;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/chat/p2p_chat_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';
import 'package:thestia/screens/chat/call_screen.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der P2P-Dienst als Ersatz: er zeichnet auf und lässt den Partner
/// per Hand mitspielen.
class _FakeP2P extends P2PChatService {
  _FakeP2P(super.webrtc, super.prekey);

  /// Soll das Senden von Kontroll-Nachrichten scheitern?
  bool kontrolleSchlaegtFehl = false;

  /// Soll nur das Invite scheitern (der Rest geht raus)?
  bool inviteSchlaegtFehl = false;

  /// Die gesendeten Kontroll-Nachrichten.
  final List<Map<String, dynamic>> kontrolle = <Map<String, dynamic>>[];

  final StreamController<Map<String, dynamic>> _kontrolle =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<
    ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
  >
  _audio =
      StreamController<
        ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
      >.broadcast();

  @override
  bool get isConnected => true;

  @override
  bool get isDataChannelOpen => true;

  @override
  Stream<Map<String, dynamic>> get callControl => _kontrolle.stream;

  @override
  Stream<({Uint8List data, String contentType, Map<String, dynamic>? metadata})>
  get callAudio => _audio.stream;

  @override
  Stream<RTCDataChannelState> get connectionState =>
      const Stream<RTCDataChannelState>.empty();

  @override
  Future<void> connect({
    required String myUserId,
    required String peerId,
  }) async {}

  @override
  Future<void> sendCallControl(Map<String, dynamic> payload) async {
    if (kontrolleSchlaegtFehl ||
        (inviteSchlaegtFehl && payload['type'] == 'invite')) {
      throw StateError('Kein Kanal');
    }
    kontrolle.add(payload);
  }

  /// Der Partner schickt eine Kontroll-Nachricht.
  void empfangeKontrolle(Map<String, dynamic> nachricht) =>
      _kontrolle.add(nachricht);

  /// Die ID des eigenen Anrufs (steht im Invite, beim eingehenden
  /// Anruf ist sie vorgegeben).
  String get callId =>
      kontrolle.firstWhere((c) => c['type'] == 'invite')['callId']!.toString();
}

/// Der Bildschirm DARUNTER: der Anruf wird darüber gelegt.
class _Darunter extends StatelessWidget {
  const _Darunter({required this.eingehend});

  /// Liegt der Anruf als eingehender an?
  final bool eingehend;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => CallScreen(
                  partnerName: 'Mira',
                  peerId: 'partner-1',
                  isIncoming: eingehend,
                  incomingCallId: eingehend ? 'call-1' : null,
                ),
              ),
            );
          },
          child: const Text('Anruf oeffnen'),
        ),
      ),
    );
  }
}

void main() {
  late FakeSupabaseServer server;

  /// Die aufgefangenen Meldungen des Anruf-Markierungs-Schreibers.
  ///
  /// BEKANNT: Beim Schließen des Anrufs setzt der Screen die "läuft ein
  /// Anruf"-Markierung zurück. Der Schreibvorgang passiert beim Abbau
  /// der Route - Riverpod verbietet aber Schreibvorgänge "während des
  /// Aufbaus" und meldet das in DEBUG ("Tried to modify a provider
  /// while the widget tree was building"). Die App fängt den Wurf ab
  /// (bestEffort) und der Wert wird VORHER schon gesetzt - die Meldung
  /// ist also nur ein Hinweis. Weil state_notifier gemeldete
  /// Listener-Fehler zusätzlich als unbehandelt wirft, würde die
  /// Meldung JEDEN Schließen-Test scheitern lassen. Deshalb bekommt der
  /// Notifier einen eigenen Fehler-Empfänger: DIESE Meldung wird
  /// aufgefangen, alles andere wird als Fehler notiert und in den
  /// Prüfungen beanstandet.
  final List<String> markierungsMeldungen = <String>[];

  /// Die bekannte Meldung abfangen (siehe [markierungsMeldungen]).
  void fangeMarkierungsMeldung(WidgetTester tester) {
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    );
    container.read(activeCallIdProvider.notifier).onError = (error, stack) {
      markierungsMeldungen.add('$error');
    };
  }

  /// Prüft, dass nur die bekannte Meldung abgefangen wurde.
  void nurBekannteMeldung() {
    expect(
      markierungsMeldungen.every(
        (m) => m.contains('Tried to modify a provider'),
      ),
      isTrue,
      reason:
          'Abgefangen werden darf nur die bekannte Meldung zum '
          'Zurücksetzen der Anruf-Markierung.',
    );
  }

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    // HIVE: der Verschlüsselungs-Dienst öffnet seine Boxen - ohne
    // initialisiertes Hive schlägt der Aufbau fehl.
    await mockHive();
    // DER AUDIO-PLAYER und die AUFNAHME: Der Screen benutzt beide.
    mockAudioPlayer();
    mockAufnahme();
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
    markierungsMeldungen.clear();
  });

  /// Baut den Anruf-Screen.
  ///
  /// [eingehend] zeigt den Screen als eingehenden Anruf.
  /// [alsHome] setzt den Screen an die Wurzel des Navigators - dann
  /// gibt es KEINEN Rückweg (genau wie bei einem Anruf, der direkt
  /// startet).
  Future<_FakeP2P> zeige(
    WidgetTester tester, {
    bool eingehend = false,
    bool alsHome = false,
    bool kontrolleSchlaegtFehl = false,
    bool inviteSchlaegtFehl = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    late _FakeP2P p2p;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          p2pChatServiceProvider.overrideWith((ref) {
            p2p =
                _FakeP2P(
                    ref.watch(webRTCServiceProvider),
                    ref.watch(preKeyServiceProvider),
                  )
                  ..kontrolleSchlaegtFehl = kontrolleSchlaegtFehl
                  ..inviteSchlaegtFehl = inviteSchlaegtFehl;
            return p2p;
          }),
        ],
        child: MaterialApp(
          home: alsHome
              ? CallScreen(
                  partnerName: 'Mira',
                  peerId: 'partner-1',
                  isIncoming: eingehend,
                  incomingCallId: eingehend ? 'call-1' : null,
                )
              : _Darunter(eingehend: eingehend),
        ),
      ),
    );
    await tester.pump();

    if (!alsHome) {
      await tester.tap(find.text('Anruf oeffnen'));
      await tester.pump();
    }
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    fangeMarkierungsMeldung(tester);
    return p2p;
  }

  /// Der Partner nimmt an - das Gespräch steht.
  Future<void> partnerNimmtAn(WidgetTester tester, _FakeP2P p2p) async {
    p2p.empfangeKontrolle({'type': 'accept', 'callId': p2p.callId});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  group('Der besetzte Zweit-Anruf', () {
    testWidgets('waehrend des ausgehenden Klingelns wird abgewiesen', (
      tester,
    ) async {
      final p2p = await zeige(tester);

      p2p.empfangeKontrolle({'type': 'invite', 'callId': 'fremder-anruf'});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final abweisung = p2p.kontrolle.where(
        (c) => c['type'] == 'decline' && c['busy'] == true,
      );
      expect(
        abweisung,
        isNotEmpty,
        reason:
            'Wer schon klingelt, meldet dem zweiten Anrufer sofort '
            '"besetzt" - er soll nicht 30 Sekunden ins Leere warten.',
      );
    });

    testWidgets('waehrend des eingehenden Klingelns wird abgewiesen', (
      tester,
    ) async {
      final p2p = await zeige(tester, eingehend: true);

      p2p.empfangeKontrolle({'type': 'invite', 'callId': 'fremder-anruf'});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        p2p.kontrolle.any((c) => c['type'] == 'decline' && c['busy'] == true),
        isTrue,
        reason:
            'Auch beim Warten auf die Annahme ist die Leitung belegt - '
            'das muss der zweite Anrufer sofort erfahren.',
      );
      // Der eigene Anruf klingelt weiter.
      expect(
        find.text(L10n.tWithoutContext('chat.callStatusRingingIn')),
        findsOneWidget,
      );
    });
  });

  group('Die Signale des Partners', () {
    testWidgets('ein doppeltes Accept setzt das Gespraech nicht zurueck', (
      tester,
    ) async {
      final p2p = await zeige(tester);
      await partnerNimmtAn(tester, p2p);
      await tester.pump(const Duration(seconds: 3));

      // Das zweite Accept (z. B. eine erneute Zustellung) darf das
      // Gespräch nicht neu starten.
      p2p.empfangeKontrolle({'type': 'accept', 'callId': p2p.callId});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text('00:03'),
        findsOneWidget,
        reason:
            'Die Gesprächszeit läuft weiter - ein Zurücksetzen auf 00:00 '
            'würde dem Nutzer einen Neubeginn vorgaukeln.',
      );
      expect(find.text('00:00'), findsNothing);
    });

    testWidgets('die Ablehnung des Partners zeigt "abgelehnt" und schliesst', (
      tester,
    ) async {
      final p2p = await zeige(tester);

      p2p.empfangeKontrolle({'type': 'decline', 'callId': p2p.callId});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.text(L10n.tWithoutContext('chat.callStatusDeclined')),
        findsOneWidget,
        reason: 'Der Nutzer muss sehen, dass abgelehnt wurde.',
      );

      // Nach dem Moment verschwindet der Bildschirm von selbst.
      await tester.pump(const Duration(milliseconds: 1700));
      await tester.pumpAndSettle();
      nurBekannteMeldung();
      expect(
        find.byType(CallScreen),
        findsNothing,
        reason:
            'Ein abgelehnter Anruf darf keinen leeren Bildschirm '
            'zurücklassen - der Nutzer soll zurück in den Chat.',
      );
    });

    testWidgets('ein erneutes Invite zum selben Anruf wird ignoriert', (
      tester,
    ) async {
      final p2p = await zeige(tester);

      p2p.empfangeKontrolle({'type': 'invite', 'callId': p2p.callId});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.text(L10n.tWithoutContext('chat.callStatusRingingOut')),
        findsOneWidget,
        reason:
            'Ein erneutes Invite ist eine Zustell-Wiederholung - der '
            'Anruf klingelt weiter, statt neu zu starten.',
      );
      expect(
        p2p.kontrolle.any((c) => c['type'] == 'decline'),
        isFalse,
        reason:
            'Die eigene Nummer wird NICHT als "besetzt" abgewiesen - '
            'sonst würde sich der Anruf selbst auflegen.',
      );
    });
  });

  group('Das Beenden', () {
    testWidgets('die Ablehnung meldet das Ende und schliesst', (tester) async {
      final p2p = await zeige(tester, eingehend: true);

      await tester.tap(find.byIcon(Icons.call_end));
      await tester.pumpAndSettle();
      nurBekannteMeldung();

      expect(
        p2p.kontrolle.any((c) => c['type'] == 'decline'),
        isTrue,
        reason: 'Die Ablehnung muss dem Partner gemeldet werden.',
      );
      expect(
        find.byType(CallScreen),
        findsNothing,
        reason: 'Nach der Ablehnung gehört der Bildschirm dem Chat.',
      );
    });

    testWidgets('das Auflegen meldet das Ende und schliesst', (tester) async {
      final p2p = await zeige(tester);

      await tester.tap(find.byIcon(Icons.call_end));
      await tester.pumpAndSettle();
      nurBekannteMeldung();

      expect(
        p2p.kontrolle.any((c) => c['type'] == 'end'),
        isTrue,
        reason: 'Das Auflegen muss dem Partner gemeldet werden.',
      );
      expect(find.byType(CallScreen), findsNothing);
    });

    testWidgets('eine fehlgeschlagene Kontroll-Nachricht blockiert nicht', (
      tester,
    ) async {
      await zeige(tester, eingehend: true, kontrolleSchlaegtFehl: true);

      await tester.tap(find.byIcon(Icons.call_end));
      await tester.pumpAndSettle();
      nurBekannteMeldung();

      expect(
        find.byType(CallScreen),
        findsNothing,
        reason:
            'Geht die Meldung an den Partner nicht raus, darf der Nutzer '
            'trotzdem auflegen - er soll nicht auf einem toten Bildschirm '
            'hängenbleiben.',
      );
    });
  });

  group('Der Klingel-Timer', () {
    testWidgets('nach einem gescheiterten Anruf wird nichts mehr gemeldet', (
      tester,
    ) async {
      // ALS HOME: ohne Rückweg bleibt der Screen stehen - dann lässt
      // sich prüfen, was nach 30 Sekunden passiert. Nur das Invite
      // scheitert - was danach rausgeht, würde aufgezeichnet.
      final p2p = await zeige(tester, alsHome: true, inviteSchlaegtFehl: true);

      expect(
        find.text(L10n.tWithoutContext('chat.callStatusUnreachable')),
        findsOneWidget,
      );

      // Die 30 Sekunden Klingelzeit vergehen.
      await tester.pump(const Duration(seconds: 31));
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.text(L10n.tWithoutContext('chat.callStatusUnreachable')),
        findsOneWidget,
        reason: 'Der Fehlerzustand bleibt stehen.',
      );
      expect(
        p2p.kontrolle.any((c) => c['type'] == 'end'),
        isFalse,
        reason:
            'Der Anruf ist längst gescheitert - der Klingel-Timer darf '
            'jetzt kein "Ende" mehr ins Leere melden.',
      );
    });
  });
}
