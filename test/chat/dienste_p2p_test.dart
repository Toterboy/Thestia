// Der P2P-Chat-Dienst - Verbindungsaufbau, Outbox und Steuer-Signale.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/chat/p2p_chat_service.dart 151 offene Zeilen - im
// Wesentlichen der ganze Dienst. Getestet war nur die Outbox im
// Leerfall; der Verbindungsaufbau, der Flush beim Öffnen des Kanals,
// die Steuer-Warteschlange (Anruf-Signalisierung), das Abbauen und der
// Provider waren offen.
//
// DER GRUND: Dieser Dienst ist die Mitte des Chats. Besonders der
// Flush beim Öffnen des Kanals ist der Weg, auf dem aufgesammelte
// Nachrichten ankommen - und die Grenzen (begrenzte Warteschlangen,
// verworfene Giftpillen nach fünf Versuchen, Outbox-Wegwerf beim
// Peer-Wechsel) sind Datenschutz und Akku zugleich.
//
// DER WEG: Eine Attrappe für den WebRTC-Dienst (test/support/
// fake_webrtc.dart reicht hier nicht - der Test steuert die Ströme
// selbst) und eine Attrappe für den PreKey-Dienst (der echte braucht
// den Server). Die Verbindung wird über die Ersatz-Ströme "geöffnet".
//
// WAS HIER GEPRÜFT WIRD:
//   * die Ströme des WebRTC-Dienstes werden durchgereicht,
//   * ensureConnected drosselt: Re-Handshake, Neuaufbau alle drei
//     Versuche, harte Grenze bei 40,
//   * der Kanal-Öffnungs-Event leert Text-, Binär- und Steuer-
//     Warteschlange,
//   * ein dauerhaft defekter Eintrag wird nach fünf Versuchen
//     verworfen, ein Kanal-Ausbruch behält ihn,
//   * connect baut auf (Glare-Vermeidung: nur die kleinere ID bietet an)
//     und wechselt beim Peer sauber,
//   * disconnect und dispose räumen ab, der Provider schließt sich an.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// webrtc_interface kommt als Transitivum über flutter_webrtc - nur für
// die Zustands-Enums der Attrappe.
// ignore: depend_on_referenced_packages
import 'package:webrtc_interface/webrtc_interface.dart'
    show RTCDataChannelState, RTCIceConnectionState;

import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/p2p_chat_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';

/// Die Attrappe für den WebRTC-Dienst.
///
/// Der Test steuert Kanal-Zustand und Fehler selbst - genau so sind die
/// Flush-Wege prüfbar, die sonst nur im echten Gespräch auftreten.
class _WebRTCAttrappe extends WebRTCService {
  _WebRTCAttrappe() : super(EncryptionService());

  /// Kanal offen? (entscheidet über StateError beim Senden)
  bool kanalOffen = false;

  /// Verbindung aufgebaut?
  bool verbunden = false;

  /// Signaling-Kanal vorhanden?
  bool signalingDa = true;

  /// Wenn gesetzt, wirft das Senden DIESEN Fehler (statt zu senden).
  Object? fehler;

  // Die aufgezeichneten Aufrufe.
  final List<String> texte = <String>[];
  final List<Uint8List> binaer = <Uint8List>[];
  final List<Map<String, dynamic>> kontrollen = <Map<String, dynamic>>[];
  final List<Uint8List> sprachPakete = <Uint8List>[];
  final List<String> verbindungen = <String>[];
  final List<String> angebote = <String>[];
  int handshakes = 0;
  int pings = 0;
  int schliessungen = 0;

  // Die Ersatz-Ströme - der Test schiebt die Ereignisse hinein.
  final _nachrichtenStrom = StreamController<String>.broadcast();
  final _binaerStrom =
      StreamController<
        ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
      >.broadcast();
  final _kontrollStrom = StreamController<Map<String, dynamic>>.broadcast();
  final _sprachStrom =
      StreamController<
        ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
      >.broadcast();
  final _zustandStrom = StreamController<RTCDataChannelState>.broadcast();
  final _eisStrom = StreamController<RTCIceConnectionState>.broadcast();
  final _problemStrom = StreamController<String>.broadcast();
  final _pingStrom = StreamController<void>.broadcast();

  @override
  Stream<String> get incomingMessages => _nachrichtenStrom.stream;

  @override
  Stream<({Uint8List data, String contentType, Map<String, dynamic>? metadata})>
  get incomingBinary => _binaerStrom.stream;

  @override
  Stream<Map<String, dynamic>> get callControl => _kontrollStrom.stream;

  @override
  Stream<({Uint8List data, String contentType, Map<String, dynamic>? metadata})>
  get callAudio => _sprachStrom.stream;

  @override
  Stream<RTCDataChannelState> get connectionState => _zustandStrom.stream;

  @override
  Stream<RTCIceConnectionState> get iceConnectionState => _eisStrom.stream;

  @override
  Stream<String> get problems => _problemStrom.stream;

  @override
  Stream<void> get relayPing => _pingStrom.stream;

  @override
  RTCIceConnectionState? get lastIceConnectionState =>
      RTCIceConnectionState.RTCIceConnectionStateChecking;

  @override
  bool get isConnected => verbunden;

  @override
  bool get isDataChannelOpen => kanalOffen;

  @override
  bool get hasSignalingChannel => signalingDa;

  void _sende() {
    if (!kanalOffen) throw StateError('DataChannel nicht verbunden');
    if (fehler != null) throw fehler!;
  }

  @override
  Future<void> sendMessage(String plaintext) async {
    _sende();
    texte.add(plaintext);
  }

  @override
  Future<void> sendBinary(
    Uint8List data, {
    String contentType = 'application/octet-stream',
    Map<String, dynamic>? metadata,
  }) async {
    _sende();
    binaer.add(data);
  }

  @override
  Future<void> sendControl(Map<String, dynamic> payload) async {
    _sende();
    kontrollen.add(payload);
  }

  @override
  Future<void> sendCallAudio(
    Uint8List data, {
    Map<String, dynamic>? metadata,
  }) async {
    _sende();
    sprachPakete.add(data);
  }

  @override
  Future<void> connect({
    required String myUserId,
    required String peerId,
  }) async {
    verbindungen.add('$myUserId->$peerId');
    // Wie in der echten Verbindung (webrtc_signaling.dart:50): der
    // AKTIVE Partner steht fest. Audit 4 (H3): Outbox-Flush und
    // Eingangs-Zuordnung lesen ihn - ohne ihn gäbe es keinen
    // Peer-Abgleich.
    currentPeerIdForTesting = peerId;
  }

  @override
  Future<void> createOffer(String peerId) async {
    angebote.add(peerId);
  }

  @override
  Future<void> retryHandshake() async {
    handshakes++;
  }

  @override
  Future<void> sendRelayPing() async {
    pings++;
  }

  @override
  Future<void> close() async {
    schliessungen++;
  }
}

/// Die Attrappe für den PreKey-Dienst (der echte braucht den Server).
class _PreKeyAttrappe extends PreKeyService {
  _PreKeyAttrappe() : super(EncryptionService());

  final List<String> sitze = <String>[];
  int bundles = 0;

  @override
  Future<void> ensureSession(String peerId) async {
    sitze.add(peerId);
  }

  @override
  Future<void> ensureOwnBundlePublished() async {
    bundles++;
  }
}

void main() {
  late _WebRTCAttrappe webrtc;
  late _PreKeyAttrappe prekey;
  late P2PChatService dienst;

  setUp(() {
    webrtc = _WebRTCAttrappe();
    prekey = _PreKeyAttrappe();
    dienst = P2PChatService(webrtc, prekey);
  });

  tearDown(() async {
    await dienst.dispose();
  });

  /// Ein kurzes Warten, bis die unbetreuten Aufrufe durchgelaufen sind.
  Future<void> warten() =>
      Future<void>.delayed(const Duration(milliseconds: 20));

  group('Die Durchreichung', () {
    test('die Nachrichten des Partners kommen an', () async {
      final empfangen = <String>[];
      dienst.incomingMessages.listen(empfangen.add);

      webrtc._nachrichtenStrom.add('Hallo');
      await warten();

      expect(
        empfangen,
        <String>['Hallo'],
        reason:
            'Der Dienst gibt empfangene Texte unverändert weiter - er '
            'verarbeitet sie nicht selbst.',
      );
    });

    test('auch Bilder, Anrufsignale und Sprachpakete', () async {
      final bilder =
          <
            ({
              Uint8List data,
              String contentType,
              Map<String, dynamic>? metadata,
            })
          >[];
      final kontrollen = <Map<String, dynamic>>[];
      final sprache =
          <
            ({
              Uint8List data,
              String contentType,
              Map<String, dynamic>? metadata,
            })
          >[];
      dienst.incomingBinary.listen(bilder.add);
      dienst.callControl.listen(kontrollen.add);
      dienst.callAudio.listen(sprache.add);

      webrtc._binaerStrom.add((
        data: Uint8List.fromList(<int>[1]),
        contentType: 'image/png',
        metadata: null,
      ));
      webrtc._kontrollStrom.add(<String, dynamic>{'type': 'invite'});
      webrtc._sprachStrom.add((
        data: Uint8List.fromList(<int>[2]),
        contentType: 'audio/call',
        metadata: null,
      ));
      await warten();

      expect(bilder, hasLength(1));
      expect(kontrollen.single['type'], 'invite');
      expect(sprache, hasLength(1));
    });

    test('die Zustände werden durchgereicht', () async {
      expect(dienst.isConnected, isFalse);
      expect(dienst.isDataChannelOpen, isFalse);
      expect(dienst.hasSignalingChannel, isTrue);
      expect(
        dienst.lastIceConnectionState,
        RTCIceConnectionState.RTCIceConnectionStateChecking,
      );

      webrtc
        ..kanalOffen = true
        ..verbunden = true;
      expect(dienst.isConnected, isTrue);
      expect(dienst.isDataChannelOpen, isTrue);

      final zustaende = <RTCDataChannelState>[];
      final eis = <RTCIceConnectionState>[];
      final probleme = <String>[];
      dienst.connectionState.listen(zustaende.add);
      dienst.iceConnectionState.listen(eis.add);
      dienst.problems.listen(probleme.add);
      webrtc._zustandStrom.add(RTCDataChannelState.RTCDataChannelOpen);
      webrtc._eisStrom.add(
        RTCIceConnectionState.RTCIceConnectionStateConnected,
      );
      webrtc._problemStrom.add('NAT-Problem');
      await warten();

      expect(zustaende, <RTCDataChannelState>[
        RTCDataChannelState.RTCDataChannelOpen,
      ]);
      expect(eis, hasLength(1));
      expect(probleme, <String>['NAT-Problem']);
    });

    test('der Wake-up-Ping geht durch', () async {
      var pings = 0;
      dienst.relayPing.listen((_) => pings++);

      await dienst.sendRelayPing();
      webrtc._pingStrom.add(null);
      await warten();

      expect(webrtc.pings, 1);
      expect(pings, 1);
    });
  });

  group('Das Drosseln', () {
    test('bei verbundener Leitung wird nichts neu aufgebaut', () async {
      webrtc.verbunden = true;

      await dienst.ensureConnected(myUserId: 'aaa', peerId: 'bbb');

      expect(
        webrtc.verbindungen,
        isEmpty,
        reason: 'Eine stehende Verbindung wird nicht angerührt.',
      );
      expect(webrtc.handshakes, 0);
    });

    test('sonst wird der Handshake wiederholt', () async {
      await dienst.ensureConnected(myUserId: 'aaa', peerId: 'bbb');

      expect(webrtc.handshakes, 1);
      expect(
        webrtc.verbindungen,
        isEmpty,
        reason:
            'Ein Re-Offer über den bestehenden Kanal ist billiger als ein '
            'voller Neuaufbau.',
      );
    });

    test('jeder dritte Versuch baut VOLL neu auf', () async {
      for (var i = 0; i < 3; i++) {
        await dienst.ensureConnected(myUserId: 'aaa', peerId: 'bbb');
      }

      expect(
        webrtc.verbindungen,
        hasLength(1),
        reason:
            'Falls der referenzierte Kanal tot ist, muss spätestens beim '
            'dritten Versuch ein frischer aufgebaut werden.',
      );
      expect(webrtc.handshakes, 2);
    });

    test('ohne Signaling-Kanal wird direkt neu verbunden', () async {
      webrtc.signalingDa = false;

      await dienst.ensureConnected(myUserId: 'aaa', peerId: 'bbb');

      expect(webrtc.verbindungen, <String>['aaa->bbb']);
    });

    test('das Budget ist hart begrenzt', () async {
      webrtc.signalingDa = false;
      for (var i = 0; i < 45; i++) {
        await dienst.ensureConnected(myUserId: 'aaa', peerId: 'bbb');
      }

      expect(
        webrtc.verbindungen,
        hasLength(40),
        reason:
            'Nach 40 Versuchen ist Schluss - der Dienst darf nie endlos '
            'Handshakes feuern (Akku und Netz).',
      );
    });
  });

  group('Die Outbox', () {
    test('eine Nachricht vor dem offenen Kanal geht nicht verloren', () async {
      final direkt = await dienst.trySendText('Hallo');

      expect(direkt, isFalse);
      expect(dienst.pendingCount, 1);
    });

    test('sendText meldet nichts zurück, puffert aber', () async {
      await dienst.sendText('Hallo');

      expect(dienst.pendingCount, 1);
    });

    test('die Warteschlange ist begrenzt', () async {
      for (var i = 0; i < 210; i++) {
        await dienst.trySendText('Nachricht $i');
      }

      expect(
        dienst.pendingCount,
        200,
        reason: 'Die älteste Nachricht weicht - sonst wächst der Speicher.',
      );
    });

    test('der Relay-Weg schickt Texte, Bilder bleiben liegen', () async {
      await dienst.sendBinary(Uint8List.fromList(<int>[1, 2, 3]));
      await dienst.trySendText('Hallo');

      final uebertragen = <String>[];
      await dienst.drainOutboxViaRelay((text) async {
        uebertragen.add(text);
      });

      expect(uebertragen, <String>['Hallo']);
      expect(
        dienst.pendingCount,
        1,
        reason:
            'Bilder sind P2P-only - sie dürfen die Texte dahinter aber '
            'nicht blockieren.',
      );
    });

    test('ein fehlgeschlagener Relay-Versand behält den Rest', () async {
      await dienst.trySendText('Erste');
      await dienst.trySendText('Zweite');

      await dienst.drainOutboxViaRelay((text) async {
        throw StateError('Relay nicht erreichbar');
      });

      expect(dienst.pendingCount, 2, reason: 'Nichts geht verloren.');
    });

    test('das gezielte Herausnehmen verhindert Doppelzustellung', () async {
      await dienst.trySendText('Hallo');

      expect(dienst.dequeueText('Hallo'), isTrue);
      expect(dienst.dequeueText('Hallo'), isFalse);
      expect(dienst.pendingCount, 0);
    });

    test('das Leeren verwirft alles - auch den Kontowechsel-Rest', () async {
      await dienst.trySendText('Hallo');
      await dienst.sendCallControl(<String, dynamic>{'type': 'invite'});

      await dienst.clearOutbox();

      expect(
        dienst.pendingCount,
        0,
        reason:
            'Beim Kontowechsel darf keine Chiffre des Vorgängers mehr '
            'verschickt werden.',
      );
    });
  });

  group('Der Flush beim Öffnen', () {
    test('wartende Nachrichten gehen sofort raus', () async {
      await dienst.trySendText('Hallo');
      await dienst.sendBinary(Uint8List.fromList(<int>[1]));
      await dienst.sendCallControl(<String, dynamic>{'type': 'invite'});
      expect(dienst.pendingCount, 2);

      webrtc.kanalOffen = true;
      webrtc._zustandStrom.add(RTCDataChannelState.RTCDataChannelOpen);
      await warten();

      expect(webrtc.texte, <String>['Hallo']);
      expect(webrtc.binaer, hasLength(1));
      expect(webrtc.kontrollen.single['type'], 'invite');
      expect(
        dienst.pendingCount,
        0,
        reason:
            'Nach dem Flush darf nichts mehr warten - sonst käme die '
            'Nachricht beim nächsten Öffnen ein zweites Mal.',
      );
    });

    test('ein Sprachpaket wird mit dem Flush mitgeschickt', () async {
      await dienst.sendCallAudio(Uint8List.fromList(<int>[2]));
      expect(dienst.pendingCount, 1);

      webrtc.kanalOffen = true;
      webrtc._zustandStrom.add(RTCDataChannelState.RTCDataChannelOpen);
      await warten();

      expect(
        webrtc.binaer,
        hasLength(1),
        reason:
            'Das Sprachpaket liegt als Binäreintrag in der Warteschlange '
            'und geht beim Öffnen raus.',
      );
      expect(dienst.pendingCount, 0);
    });

    test('ein Kanal-Ausbruch behält die Nachricht', () async {
      await dienst.trySendText('Hallo');

      // Der Kanal meldet "offen", reißt aber beim Senden ab.
      webrtc._zustandStrom.add(RTCDataChannelState.RTCDataChannelOpen);
      await warten();

      expect(dienst.pendingCount, 1, reason: 'Die Nachricht bleibt liegen.');
    });

    test(
      'ein dauerhaft defekter Eintrag wird nach fünf Versuchen verworfen',
      () async {
        await dienst.trySendText('Giftpille');
        webrtc.kanalOffen = true;
        webrtc.fehler = Exception('Verschlüsselung kaputt');

        for (var i = 0; i < 4; i++) {
          webrtc._zustandStrom.add(RTCDataChannelState.RTCDataChannelOpen);
          await warten();
        }
        expect(
          dienst.pendingCount,
          1,
          reason:
              'Vorher bleibt der Eintrag - der Fehler kann vorübergehend sein.',
        );

        webrtc._zustandStrom.add(RTCDataChannelState.RTCDataChannelOpen);
        await warten();

        expect(
          dienst.pendingCount,
          0,
          reason:
              'Nach fünf Versuchen weicht der defekte Eintrag - sonst '
              'blockiert er die Warteschlange für immer.',
        );
      },
    );

    test('ein defekter Steuer-Eintrag wird verworfen', () async {
      await dienst.sendCallControl(<String, dynamic>{'type': 'invite'});
      webrtc.kanalOffen = true;
      webrtc.fehler = Exception('kaputt');

      webrtc._zustandStrom.add(RTCDataChannelState.RTCDataChannelOpen);
      await warten();

      expect(
        webrtc.kontrollen,
        isEmpty,
        reason: 'Das Signal konnte nicht gesendet werden.',
      );
      // Und beim nächsten Flush ist die Warteschlange leer - der
      // defekte Eintrag blockiert nicht.
      webrtc.fehler = null;
      webrtc._zustandStrom.add(RTCDataChannelState.RTCDataChannelOpen);
      await warten();
      expect(webrtc.kontrollen, isEmpty);
    });
  });

  group('Die Verbindung', () {
    test('die kleinere ID bietet an', () async {
      await dienst.connect(myUserId: 'aaa', peerId: 'bbb');

      expect(webrtc.verbindungen, <String>[
        'aaa->bbb',
      ], reason: 'Signaling über den Server.');
      expect(
        webrtc.angebote,
        <String>['bbb'],
        reason:
            'Glare-Vermeidung: nur EINE Seite darf das Angebot schicken - '
            'die mit der lexikografisch kleineren ID.',
      );
      expect(prekey.sitze, <String>[
        'bbb',
      ], reason: 'Vor dem Signaling braucht es die E2E-Sitzung.');
      expect(prekey.bundles, greaterThanOrEqualTo(1));
    });

    test('die größere ID wartet auf das Angebot', () async {
      await dienst.connect(myUserId: 'zzz', peerId: 'bbb');

      expect(
        webrtc.angebote,
        isEmpty,
        reason: 'Zwei Angebote gleichzeitig (Glare) brechen den Aufbau ab.',
      );
    });

    test('beim Peer-Wechsel wird die Outbox geworfen', () async {
      await dienst.connect(myUserId: 'aaa', peerId: 'bbb');
      await dienst.trySendText('Für B');

      await dienst.connect(myUserId: 'aaa', peerId: 'ccc');

      expect(
        dienst.pendingCount,
        0,
        reason:
            'Eine Nachricht für B darf nicht an C gehen - Datenschutz '
            'vor Zustellung.',
      );
    });

    test('beim SELBEN Peer bleibt die Outbox erhalten', () async {
      await dienst.connect(myUserId: 'aaa', peerId: 'bbb');
      await dienst.trySendText('Für B');

      await dienst.connect(myUserId: 'aaa', peerId: 'bbb');

      expect(
        dienst.pendingCount,
        1,
        reason:
            'Die Nachricht soll zugestellt werden, sobald beide online '
            'sind - nicht beim Wiederverbinden verschwinden.',
      );
    });
  });

  group('Das Senden', () {
    setUp(() {
      webrtc.kanalOffen = true;
    });

    test('Text geht direkt raus', () async {
      final direkt = await dienst.trySendText('Hallo');

      expect(direkt, isTrue);
      expect(webrtc.texte, <String>['Hallo']);
    });

    test('Binärdaten gehen direkt raus', () async {
      await dienst.sendBinary(
        Uint8List.fromList(<int>[7]),
        contentType: 'image/png',
      );

      expect(webrtc.binaer, hasLength(1));
    });

    test('Anrufsignale gehen direkt raus', () async {
      await dienst.sendCallControl(<String, dynamic>{'type': 'end'});

      expect(webrtc.kontrollen.single['type'], 'end');
    });

    test('Sprachpakete gehen direkt raus', () async {
      await dienst.sendCallAudio(Uint8List.fromList(<int>[9]));

      expect(webrtc.sprachPakete, hasLength(1));
    });
  });

  group('Die Steuer-Warteschlange', () {
    test('ist kleiner begrenzt als die Text-Warteschlange', () async {
      for (var i = 0; i < 15; i++) {
        await dienst.sendCallControl(<String, dynamic>{
          'type': 'invite',
          'i': i,
        });
      }

      webrtc.kanalOffen = true;
      webrtc._zustandStrom.add(RTCDataChannelState.RTCDataChannelOpen);
      await warten();

      expect(
        webrtc.kontrollen,
        hasLength(10),
        reason:
            'Anruf-Signale sind kurzlebig - mehr als die letzten zehn '
            'braucht niemand.',
      );
    });
  });

  group('Das Abbauen', () {
    test('disconnect schließt die Verbindung', () async {
      await dienst.ensureConnected(myUserId: 'aaa', peerId: 'bbb');

      await dienst.disconnect();

      expect(webrtc.schliessungen, 1);
    });

    test('dispose löst alle Ströme und schließt', () async {
      await dienst.dispose();

      expect(
        webrtc.schliessungen,
        1,
        reason: 'Am Ende muss auch die Verbindung weg.',
      );
    });
  });

  group('Der Provider', () {
    test('liefert den Dienst und baut ihn am Ende ab', () async {
      final container = ProviderContainer(
        overrides: [
          webRTCServiceProvider.overrideWithValue(webrtc),
          preKeyServiceProvider.overrideWithValue(prekey),
        ],
      );
      addTearDown(container.dispose);

      final dienst = container.read(p2pChatServiceProvider);
      expect(dienst, isA<P2PChatService>());

      await dienst.trySendText('Hallo');
      expect(dienst.pendingCount, 1);

      container.dispose();
      await warten();

      expect(
        webrtc.schliessungen,
        1,
        reason: 'Beim Abbauen des Providers wird der Dienst aufgeräumt.',
      );
    });
  });
}
