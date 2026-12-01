// Der Datenkanal des WebRTC-Dienstes: Empfang und Fallback-Pfade.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/chat/parts/webrtc_datenkanal.dart 30 offene Zeilen -
// der komplette EMPFANGSWEG (Hülle lesen, entschlüsseln, in die Ströme
// sortieren) und der Fallback der PeerConnection-Factory. Die Datei ist
// ein `part of` von webrtc_service.dart - die Tests laufen deshalb über
// die Hauptklasse [WebRTCService] (Vorbilder:
// test/chat/webrtc_datenkanal_test.dart,
// test/chat/signal_first_message_test.dart).
//
// DER WEG: Die Gegenseite ist ein zweiter Signal-Speicher im
// Arbeitsspeicher. ER baut die Sitzung und verschlüsselt wie ein
// zweites Gerät - nur so entstehen HÜLLEN, die der Dienst wirklich
// entschlüsseln kann (eine Selbstverschlüsselung wäre der Ratchet, der
// nur eine Kette hat).
//
// WAS HIER GEPRÜFT WIRD:
//   * die erste Nachricht des Partners (PreKey) kommt entschlüsselt an,
//   * die Antwort des Partners (normale Nachricht) kommt an,
//   * Binärdaten landen im Binär-Stream, Sprachpakete im Anruf-Stream,
//   * eine Kontroll-Nachricht des Anrufs landet im Kontroll-Stream und
//     NICHT im Chat, ein Kontroll-Präfix ohne Objekt bleibt Chat-Text,
//   * ohne die Test-Fabrik baut flutter_webrtc die Verbindung nicht
//     selbst (die native Schicht gibt es im Test nicht),
//   * eine echte Plattform-Meldung (das echte Kanal-Objekt, kein
//     Ersatz) kommt an - die Regressionsprobe des Fixes der
//     Größenprüfung vom 01.12.2026,
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:hive/hive.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

import 'package:thestia/models/signal/signal_key_models.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';

import '../support/fake_webrtc.dart';
import '../support/plugin_mocks.dart';

/// Binärnachricht aus dem Stream (derselbe Typ wie im Dienst).
typedef _BinareNachricht = ({
  Uint8List data,
  String contentType,
  Map<String, dynamic>? metadata,
});

/// Die Gegenseite im Test: ein zweiter Signal-Speicher im RAM.
///
/// Sie spielt das GEGENÜBERGERÄT: eigene Identität, eigene PreKeys -
/// und damit echte Sitzungen in BEIDE Richtungen.
class _Gegenseite {
  _Gegenseite() {
    _schluessel = Curve.generateKeyPair();
    _identitaet = IdentityKeyPair(
      IdentityKey(_schluessel.publicKey),
      _schluessel.privateKey,
    );
    store = InMemorySignalProtocolStore(_identitaet, 31337);
    _preKey = Curve.generateKeyPair();
    _signedPreKey = Curve.generateKeyPair();
  }

  late final ECKeyPair _schluessel;
  late final IdentityKeyPair _identitaet;
  late final ECKeyPair _preKey;
  late final ECKeyPair _signedPreKey;
  late final InMemorySignalProtocolStore store;

  /// Die Adresse dieses Geräts aus Sicht des eigenen Geräts.
  SignalProtocolAddress get adresse => const SignalProtocolAddress('ich', 1);

  /// Legt die PreKeys in den Speicher (einmal pro Gegenseite).
  Future<void> vorbereiten() async {
    await store.preKeyStore.storePreKey(1, PreKeyRecord(1, _preKey));
    final signatur = Curve.calculateSignature(
      _schluessel.privateKey,
      _signedPreKey.publicKey.serialize(),
    );
    await store.signedPreKeyStore.storeSignedPreKey(
      1,
      SignedPreKeyRecord(1, Int64(0), _signedPreKey, signatur),
    );
  }

  /// Das eigene Bundle (so wie es der Server ausliefern würde).
  PreKeyBundle eigenesBundle() => PreKeyBundle(
    31337,
    1,
    1,
    _preKey.publicKey,
    1,
    _signedPreKey.publicKey,
    Curve.calculateSignature(
      _schluessel.privateKey,
      _signedPreKey.publicKey.serialize(),
    ),
    _identitaet.getPublicKey(),
  );

  /// Verschlüsselt eine Nachricht ans eigene Gerät.
  Future<CiphertextMessage> verschluessle(Uint8List inhalt) async {
    final cipher = SessionCipher.fromStore(store, adresse);
    return cipher.encrypt(inhalt);
  }

  /// Entschlüsselt eine Nachricht des eigenen Geräts (baut die
  /// Sitzung als Antwort auf).
  Future<void> empfange(CiphertextMessage nachricht) async {
    final cipher = SessionCipher.fromStore(store, adresse);
    if (nachricht is PreKeySignalMessage) {
      await cipher.decrypt(nachricht);
    } else {
      await cipher.decryptFromSignal(nachricht as SignalMessage);
    }
  }
}

/// Eine DataChannel-Nachricht, die BEIDE Getter sauber liefert.
///
/// DER GRUND: [RTCDataChannelMessage] (webrtc_interface) hält Text und
/// Bytes in einem Feld und WIRFT einen TypeError, wenn der Inhalt nicht
/// zum Getter passt - `binary` bei einer Textnachricht also. Genau das
/// liest die Größenprüfung des Dienstes. Die Doppelgängerin liefert
/// beide Werte, damit der Empfangsweg überhaupt geprüft werden kann.
class _PlattformNachricht extends RTCDataChannelMessage {
  _PlattformNachricht(this._text) : super('');

  final String _text;

  @override
  String get text => _text;

  @override
  Uint8List get binary => Uint8List(0);
}

void main() {
  late EncryptionService encryption;
  late WebRTCService dienst;
  late FakePeerConnection peer;
  late FakeDataChannel kanal;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    mockKeystore();
    final temp = await Directory.systemTemp.createTemp('webrtc_rest');
    Hive.init(temp.path);
    Hive.registerAdapter(SignalIdentityKeyPairAdapterAdapter());
    Hive.registerAdapter(SignalPreKeyRecordAdapterAdapter());
    Hive.registerAdapter(SignalSignedPreKeyRecordAdapterAdapter());
    Hive.registerAdapter(SignalSessionRecordAdapterAdapter());
    Hive.registerAdapter(SignalSenderKeyRecordAdapterAdapter());
    Hive.registerAdapter(EncryptedMessageAdapterAdapter());
    Hive.registerAdapter(SignalIdentityKeyStoreAdapterAdapter());
  });

  tearDownAll(() async {
    await Hive.close();
  });

  setUp(() async {
    encryption = EncryptionService();
    await encryption.initialize();
    encryption.localUserId = 'ich';
    peer = FakePeerConnection();
    kanal = peer.datenkanal as FakeDataChannel;
    WebRTCService.peerConnectionFactory = (config) async => peer;
    dienst = WebRTCService(encryption);
    // DIE ICE-LISTE: Aus dem Speicher, damit kein Netz angefragt wird.
    dienst.setIceServerCache(const <Map<String, dynamic>>[
      {'urls': 'stun:example.test'},
    ], const Duration(hours: 1));
  });

  tearDown(() {
    WebRTCService.peerConnectionFactory = null;
  });

  /// Die Hülle, wie sie die Gegenseite schickt.
  Map<String, dynamic> huelle(
    CiphertextMessage nachricht, {
    String typ = 'signal_message',
    String inhaltstyp = 'application/octet-stream',
    Map<String, dynamic>? metadaten,
  }) {
    return <String, dynamic>{
      'type': typ,
      'ciphertext': base64Encode(nachricht.serialize()),
      'messageType': nachricht.getType(),
      'contentType': inhaltstyp,
      'metadata': ?metadaten,
    };
  }

  /// Macht aus dem Bundle des eigenen Geräts ein libsignal-Bundle.
  PreKeyBundle bundleAus(Map<String, dynamic> b) => PreKeyBundle(
    b['registrationId']! as int,
    1,
    b['preKeyId']! as int,
    Curve.decodePoint(base64Decode(b['preKeyPublic']! as String), 0),
    b['signedPreKeyId']! as int,
    Curve.decodePoint(base64Decode(b['signedPreKeyPublic']! as String), 0),
    base64Decode(b['signedPreKeySignature']! as String),
    IdentityKey.fromBytes(base64Decode(b['identityKeyPublic']! as String), 0),
  );

  /// Die Gegenseite baut ihre Sitzung mit dem eigenen Gerät auf
  /// (sie ist dann der Absender der ersten Nachricht).
  Future<_Gegenseite> starteGegenseite() async {
    final gegenseite = _Gegenseite();
    await gegenseite.vorbereiten();
    final meinBundle = await encryption.exportPreKeyBundle();
    await SessionBuilder.fromSignalStore(
      gegenseite.store,
      gegenseite.adresse,
    ).processPreKeyBundle(bundleAus(meinBundle));
    return gegenseite;
  }

  /// Öffnet den Kanal für einen Peer (die Gegenseite liefert ihn).
  Future<void> oeffneKanal(String peerId) async {
    dienst.currentPeerIdForTesting = peerId;
    await dienst.handleOffer(peerId, 'v=0');
    peer.onDataChannel?.call(kanal);
    kanal.oeffne();
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  /// Schiebt eine Hülle in den Kanal (wie es die Gegenseite täte).
  void schiebe(Map<String, dynamic> huelle) {
    kanal.onMessage?.call(_PlattformNachricht(jsonEncode(huelle)));
  }

  /// Wartet, bis [bedingung] wahr ist (Entschlüsselung ist asynchron).
  Future<void> warteBis(bool Function() bedingung) async {
    for (var i = 0; i < 300 && !bedingung(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  group('Der Partner beginnt (PreKey-Nachricht)', () {
    test('die erste Textnachricht kommt entschlüsselt an', () async {
      final eingang = <String>[];
      final abo = dienst.incomingMessages.listen(eingang.add);
      addTearDown(abo.cancel);

      final gegenseite = await starteGegenseite();
      await oeffneKanal('nachschuss-a');
      final nachricht = await gegenseite.verschluessle(
        Uint8List.fromList(utf8.encode('Hallo aus dem Kanal')),
      );
      schiebe(huelle(nachricht));
      await warteBis(() => eingang.isNotEmpty);

      expect(
        eingang,
        ['Hallo aus dem Kanal'],
        reason:
            'Die Gegenseite verschlüsselt wie ein zweites Gerät - der '
            'Empfänger muss den Klartext sehen, sonst gibt es keinen Chat.',
      );
    });

    test('Binärdaten landen im Binär-Stream', () async {
      final binair = <_BinareNachricht>[];
      final abo = dienst.incomingBinary.listen(binair.add);
      addTearDown(abo.cancel);

      final gegenseite = await starteGegenseite();
      await oeffneKanal('nachschuss-b');
      final bild = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
      final nachricht = await gegenseite.verschluessle(bild);
      schiebe(
        huelle(
          nachricht,
          typ: 'signal_binary',
          inhaltstyp: 'image/jpeg',
          metadaten: <String, dynamic>{'slot': 1},
        ),
      );
      await warteBis(() => binair.isNotEmpty);

      expect(binair, hasLength(1));
      expect(binair.first.data, bild);
      expect(
        binair.first.contentType,
        'image/jpeg',
        reason:
            'Die Art der Datei muss mitkommen - der Empfänger zeigt Bilder '
            'und Sprache unterschiedlich an.',
      );
      expect(binair.first.metadata?['slot'], 1);
    });

    test('eine Kontroll-Nachricht landet im Kontroll-Stream', () async {
      final kontrolle = <Map<String, dynamic>>[];
      final eingang = <String>[];
      final a1 = dienst.callControl.listen(kontrolle.add);
      final a2 = dienst.incomingMessages.listen(eingang.add);
      addTearDown(a1.cancel);
      addTearDown(a2.cancel);

      final gegenseite = await starteGegenseite();
      await oeffneKanal('nachschuss-c');
      final nachricht = await gegenseite.verschluessle(
        Uint8List.fromList(
          utf8.encode('${WebRTCService.controlPrefix}{"type":"accept"}'),
        ),
      );
      schiebe(huelle(nachricht));
      await warteBis(() => kontrolle.isNotEmpty || eingang.isNotEmpty);

      expect(
        kontrolle,
        [
          <String, dynamic>{'type': 'accept'},
        ],
        reason:
            'Steuerung und Inhalt dürfen sich nicht vermischen - sonst '
            'erscheint eine Anruf-Steuerung als Chat-Nachricht.',
      );
      expect(eingang, isEmpty);
    });

    test('ein Kontroll-Präfix ohne Objekt bleibt Chat-Text', () async {
      final eingang = <String>[];
      final abo = dienst.incomingMessages.listen(eingang.add);
      addTearDown(abo.cancel);

      final gegenseite = await starteGegenseite();
      await oeffneKanal('nachschuss-d');
      final nachricht = await gegenseite.verschluessle(
        Uint8List.fromList(utf8.encode('${WebRTCService.controlPrefix}hi')),
      );
      schiebe(huelle(nachricht));
      await warteBis(() => eingang.isNotEmpty);

      expect(
        eingang,
        ['${WebRTCService.controlPrefix}hi'],
        reason:
            'Was kein Objekt ist, ist kein Steuerbefehl - die Nachricht '
            'muss als Chat-Text ankommen, nicht verschwinden.',
      );
    });

    test('ein Kontroll-Präfix mit kaputtem JSON bleibt Chat-Text', () async {
      final eingang = <String>[];
      final abo = dienst.incomingMessages.listen(eingang.add);
      addTearDown(abo.cancel);

      final gegenseite = await starteGegenseite();
      await oeffneKanal('nachschuss-e');
      final nachricht = await gegenseite.verschluessle(
        Uint8List.fromList(utf8.encode('${WebRTCService.controlPrefix}{oops')),
      );
      schiebe(huelle(nachricht));
      await warteBis(() => eingang.isNotEmpty);

      expect(
        eingang,
        ['${WebRTCService.controlPrefix}{oops'],
        reason:
            'Ein kaputtes JSON darf die Nachricht nicht verschlucken - der '
            'Nutzer sieht seinen Text stattdessen.',
      );
    });

    test('ein Sprachpaket landet im Anruf-Stream', () async {
      final sprache = <_BinareNachricht>[];
      final abo = dienst.callAudio.listen(sprache.add);
      addTearDown(abo.cancel);

      final gegenseite = await starteGegenseite();
      await oeffneKanal('nachschuss-f');
      final paket = Uint8List.fromList(<int>[9, 8, 7]);
      final nachricht = await gegenseite.verschluessle(paket);
      schiebe(
        huelle(
          nachricht,
          typ: 'signal_binary',
          inhaltstyp: WebRTCService.callAudioContentType,
        ),
      );
      await warteBis(() => sprache.isNotEmpty);

      expect(sprache, hasLength(1));
      expect(
        sprache.first.data,
        paket,
        reason:
            'Sprache eines Anrufs gehört in den Anruf-Stream - sonst '
            'würde sie im Chatverlauf als Datei auftauchen.',
      );
    });
  });

  group('Der Partner antwortet (normale Nachricht)', () {
    test('Text und Binärdaten der Antwort kommen an', () async {
      final eingang = <String>[];
      final binair = <_BinareNachricht>[];
      final a1 = dienst.incomingMessages.listen(eingang.add);
      final a2 = dienst.incomingBinary.listen(binair.add);
      addTearDown(a1.cancel);
      addTearDown(a2.cancel);

      // DER WEG: Das eigene Gerät baut die Sitzung auf und schreibt
      // zuerst - DANACH antwortet die Gegenseite mit einer NORMALEN
      // Nachricht (ihre unbestätigte PreKey-Marke ist weg).
      final gegenseite = _Gegenseite();
      await gegenseite.vorbereiten();
      final bundle = gegenseite.eigenesBundle();
      await encryption.buildSession(
        'nachschuss-g',
        base64Encode(bundle.getIdentityKey().serialize()),
        base64Encode(bundle.getPreKey()!.serialize()),
        1,
        base64Encode(bundle.getSignedPreKey()!.serialize()),
        1,
        base64Encode(bundle.getSignedPreKeySignature()!),
        31337,
      );
      final meineNachricht = await encryption.encryptMessage(
        'nachschuss-g',
        'Ich schreibe zuerst',
      );
      await gegenseite.empfange(meineNachricht);

      await oeffneKanal('nachschuss-g');
      final antwortText = await gegenseite.verschluessle(
        Uint8List.fromList(utf8.encode('Und ich antworte')),
      );
      expect(
        antwortText.getType(),
        isNot(CiphertextMessage.prekeyType),
        reason:
            'Nach dem Empfang trägt die Antwort keinen PreKey mehr - das '
            'ist genau der zweite Entschlüsselungsweg.',
      );
      schiebe(huelle(antwortText));

      final antwortBytes = await gegenseite.verschluessle(
        Uint8List.fromList(<int>[4, 3, 2, 1]),
      );
      schiebe(
        huelle(antwortBytes, typ: 'signal_binary', inhaltstyp: 'audio/mp4'),
      );
      await warteBis(() => eingang.isNotEmpty && binair.isNotEmpty);

      expect(eingang, ['Und ich antworte']);
      expect(binair, hasLength(1));
      expect(binair.first.contentType, 'audio/mp4');
    });
  });

  group('Die Fallback-Pfade', () {
    test('ohne Test-Fabrik wird die Verbindung nicht selbst gebaut', () async {
      // DER WEG: In der App baut flutter_webrtc die Verbindung über die
      // native Schicht - die gibt es im Test nicht. Wichtig ist, dass
      // der Dienst dabei NICHT so tut, als stünde eine Verbindung.
      WebRTCService.peerConnectionFactory = null;
      dienst.setIceServerCache(const <Map<String, dynamic>>[
        {'urls': 'stun:example.test'},
      ], const Duration(hours: 1));

      Object? fehler;
      try {
        await dienst.handleOffer('nachschuss-h', 'v=0');
      } catch (e) {
        fehler = e;
      }

      expect(
        fehler,
        isNotNull,
        reason:
            'Ohne native Schicht gibt es keine PeerConnection - der '
            'Aufbau muss kontrolliert scheitern, nicht so tun, als '
            'stünde der Kanal.',
      );
      expect(dienst.isDataChannelOpen, isFalse);
    });

    test('eine echte Plattform-Meldung kommt an (Regression)', () async {
      // DER BEFUND (01.12.2026): RTCDataChannelMessage (webrtc_interface)
      // hält Text und Bytes in EINEM Feld und wirft beim fremden Getter
      // - `binary` bei einer Textnachricht. Die Größenprüfung las beide
      // Zweige des ||: für JEDE normale Nachricht schlug der rechte
      // Zweig an, der TypeError landete im Catch ("nicht
      // entschlüsselt") und die Nachricht wurde verworfen - direkte
      // Nachrichten kamen SO NIE AN. Die Alt-Tests prüften nur, dass
      // der Kanal überlebt, nicht, dass etwas ankommt.
      //
      // Dieser Test schiebt dieselbe Eingabe als ECHTES
      // Plattform-Objekt (FakeDataChannel.empfange baut ein reales
      // RTCDataChannelMessage) hinein und verlangt den Klartext im
      // Empfangs-Stream.
      final eingang = <String>[];
      final probleme = <String>[];
      final a1 = dienst.incomingMessages.listen(eingang.add);
      final a2 = dienst.problems.listen(probleme.add);
      addTearDown(a1.cancel);
      addTearDown(a2.cancel);

      final gegenseite = await starteGegenseite();
      await oeffneKanal('nachschuss-i');
      final nachricht = await gegenseite.verschluessle(
        Uint8List.fromList(utf8.encode('Echte Plattform-Meldung')),
      );
      kanal.empfange(jsonEncode(huelle(nachricht)));
      await warteBis(() => eingang.isNotEmpty || probleme.isNotEmpty);

      expect(
        eingang,
        ['Echte Plattform-Meldung'],
        reason:
            'Die echte Nachricht des Plattform-Objekts muss ankommen - '
            'vor dem Fix wurde sie vor dem Empfangsweg am eigenen Cast '
            'verschluckt.',
      );
      expect(probleme, isEmpty);
      expect(kanal.state, RTCDataChannelState.RTCDataChannelOpen);
    });

    test('eine echte Binarnachricht wird verworfen und gemeldet', () async {
      // Rohbytes gehören nicht zum Format (der eigene Versand packt
      // alles in die Text-Hülle). Wichtig ist der ZWEIG: vor dem Fix
      // warf schon die Größenprüfung hier - mit Meldung statt mit
      // Cast-Fehler, und der Kanal bleibt benutzbar.
      final probleme = <String>[];
      final eingang = <String>[];
      final a1 = dienst.problems.listen(probleme.add);
      final a2 = dienst.incomingMessages.listen(eingang.add);
      addTearDown(a1.cancel);
      addTearDown(a2.cancel);

      await oeffneKanal('nachschuss-k');
      kanal.onMessage?.call(
        RTCDataChannelMessage.fromBinary(Uint8List.fromList(<int>[1, 2, 3])),
      );
      await warteBis(() => probleme.isNotEmpty);

      expect(eingang, isEmpty);
      expect(
        probleme.any((m) => m.contains('nicht lesbar')),
        isTrue,
        reason: 'Rohbytes werden verworfen - und der Dienst sagt es.',
      );
      expect(kanal.state, RTCDataChannelState.RTCDataChannelOpen);
    });

    test('eine unlesbare Hülle wird verworfen und gemeldet', () async {
      // DER WEG: Die Hülle kommt von der GEGENSEITE. Was nicht sauber
      // lesbar ist, wird verworfen - mit einer Meldung, nicht mit
      // einem Absturz und nicht still.
      final probleme = <String>[];
      final eingang = <String>[];
      final a1 = dienst.problems.listen(probleme.add);
      final a2 = dienst.incomingMessages.listen(eingang.add);
      addTearDown(a1.cancel);
      addTearDown(a2.cancel);

      await oeffneKanal('nachschuss-j');
      kanal.onMessage?.call(_PlattformNachricht('{{{kein json'));
      await warteBis(() => probleme.isNotEmpty);

      expect(eingang, isEmpty);
      expect(
        probleme.any((m) => m.contains('nicht lesbar')),
        isTrue,
        reason:
            'Eine unlesbare Hülle wird verworfen UND gemeldet - sonst '
            'sieht niemand, warum eine Nachricht fehlt.',
      );
      expect(kanal.state, RTCDataChannelState.RTCDataChannelOpen);
    });
  });
}
