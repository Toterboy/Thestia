// Der Eingangs-Puffer des P2P-Dienstes (Punkt 9 der Betreiber-Liste).
//
// ANLASS (03.12.2026, "P2P auch bei nur Vordergrund-App"): Die
// Verbindung bleibt jetzt im Vordergrund auch ohne offenen Chat
// bestehen. Die Broadcast-Streams des Dienstes würden Eingänge ohne
// Zuhörer STILL VERWERFEN - der Partner schickt direkt und fällt
// nicht auf das Relay zurück, die Nachricht wäre weg. Der Puffer
// fängt das ab; Chat-Screen und GlobalRelayInbox holen ihn geleert ab.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Zuhörer wird gepuffert (mit dem Peer, von dem es kam),
//   * mit Zuhörer läuft alles live (kein Puffer, keine Verdoppelung),
//   * Audio bleibt liegen, bis der Chat es abholt (Datei-Arbeit),
//   * der Puffer ist begrenzt und das Zurücklegen stellt die
//     Reihenfolge wieder her.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/p2p_chat_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';

/// WebRTC-Attrappe: nur die EINGANGS-Streams werden hierher geleitet.
///
/// DER GRUND: Die echten Controller liegen im Basis-Dienst und sind
/// nicht ansprechbar - für den Puffer brauchen wir aber genau den Weg
/// "vom Draht in den Dienst".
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
    // Kein Signaling im Test - die Verbindung wird nur "vorgetäuscht",
    // damit der Peer gesetzt wird.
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

/// PreKeys ohne Netz (der Dienst ruft sie beim Verbinden).
class _PrekeysLeicht extends PreKeyService {
  _PrekeysLeicht() : super(EncryptionService());

  @override
  Future<void> ensureOwnBundlePublished() async {}

  @override
  Future<void> ensureSession(String peerId) async {}
}

void main() {
  late _WebrtcEingang webrtc;
  late P2PChatService dienst;

  setUp(() {
    webrtc = _WebrtcEingang();
    dienst = P2PChatService(webrtc, _PrekeysLeicht());
  });

  tearDown(() async {
    await dienst.dispose();
    await webrtc.schliesse();
  });

  /// Die Verbindung "täuschen" - danach weiß der Dienst, wer der Peer
  /// ist (die Puffer-Einträge tragen ihn).
  Future<void> verbinden({String peer = 'partner-1'}) {
    return dienst.connect(myUserId: 'ich', peerId: peer);
  }

  group('Der Puffer', () {
    test('ohne Zuhörer wird gepuffert - mit dem Peer', () async {
      await verbinden();

      webrtc.empfangeText('Hallo direkt');
      await Future<void>.delayed(Duration.zero);

      expect(dienst.gepufferterTextZaehler, 1);
      final geholt = dienst.takeGepufferteEingaenge();
      expect(geholt.texte, hasLength(1));
      expect(geholt.texte.single.text, 'Hallo direkt');
      expect(
        geholt.texte.single.peerId,
        'partner-1',
        reason:
            'Der Eintrag trägt den Absender - sonst landet die Nachricht '
            'im falschen Chat, wenn die Verbindung vor dem Abholen '
            'gewechselt hat.',
      );
      expect(dienst.gepufferterTextZaehler, 0, reason: 'Nach take ist leer.');
    });

    test('mit Zuhörer läuft alles live - nichts wird gepuffert', () async {
      await verbinden();
      final geholt = <String>[];
      final sub = dienst.incomingMessages.listen(geholt.add);

      webrtc.empfangeText('Sofort da');
      await Future<void>.delayed(Duration.zero);

      expect(geholt, contains('Sofort da'));
      expect(
        dienst.gepufferterTextZaehler,
        0,
        reason: 'Mit Zuhörer darf der Puffer leer bleiben.',
      );
      await sub.cancel();
    });

    test('Audio bleibt liegen, bis der Chat es abholt', () async {
      await verbinden();
      webrtc.empfangeBinaer(Uint8List.fromList([1, 2, 3]));
      webrtc.empfangeBinaer(
        Uint8List.fromList([4, 5, 6]),
        contentType: 'audio/m4a',
      );
      await Future<void>.delayed(Duration.zero);

      final ohneAudio = dienst.takeGepufferteEingaenge();
      expect(ohneAudio.binaer, hasLength(1));
      expect(ohneAudio.binaer.single.contentType, 'image/jpeg');
      // Die Sprache ist noch da - die Datei-Arbeit gehört zum Screen.
      final alles = dienst.takeGepufferteEingaenge(mitAudio: true);
      expect(alles.binaer, hasLength(1));
      expect(alles.binaer.single.contentType, 'audio/m4a');
    });

    test('der Puffer ist begrenzt - die älteste Nachricht weicht', () async {
      await verbinden();
      // Die Grenze liegt bei 200 Einträgen - wie die Outbox.
      // Betreiber (03.12.2026): "Nachrichten sollen nicht
      // limitiert werden (zumindest nicht so schnell)".
      for (var i = 0; i < 205; i++) {
        webrtc.empfangeText('Nr $i');
      }
      await Future<void>.delayed(Duration.zero);

      expect(dienst.gepufferterTextZaehler, 200);
      final geholt = dienst.takeGepufferteEingaenge();
      expect(geholt.texte.first.text, 'Nr 5');
      expect(
        geholt.texte.map((e) => e.text),
        isNot(contains('Nr 0')),
        reason: 'Ohne Grenze wächst der Puffer unbegrenzt.',
      );
    });

    test('zurücklegen stellt die Reihenfolge wieder her', () async {
      await verbinden();
      webrtc.empfangeText('Eins');
      webrtc.empfangeText('Zwei');
      await Future<void>.delayed(Duration.zero);
      final erste = dienst.takeGepufferteEingaenge();

      dienst.legeTexteZurueck(erste.texte);
      webrtc.empfangeText('Drei');
      await Future<void>.delayed(Duration.zero);

      final wieder = dienst.takeGepufferteEingaenge();
      expect(
        wieder.texte.map((e) => e.text),
        ['Eins', 'Zwei', 'Drei'],
        reason:
            'Nicht zustellbare Eingänge dürfen nicht umsortiert oder '
            'verloren werden (derselbe Grundsatz wie beim Relay).',
      );
    });
  });
}
