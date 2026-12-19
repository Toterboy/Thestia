import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:hive/hive.dart';

import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/chat/nachrichtenteilung.dart';
import 'package:thestia/services/chat/signal_envelope.dart';
import 'package:thestia/services/chat/webrtc_service.dart';
import 'package:thestia/services/storage/secure_hive.dart';

/// Ein gepufferter Binäreingang (Daten + Inhaltstyp + Metadaten),
/// mit dem Peer, von dem er kam (Punkt 9: die Verbindung kann
/// wechseln, bevor jemand abholt - alte Eingänge dürfen dann nicht im
/// falschen Chat landen).
typedef GepufferterBinaerEingang = ({
  String peerId,
  Uint8List data,
  String contentType,
  Map<String, dynamic>? metadata,
});

/// Orchestriert eine echte Ende-zu-Ende-P2P-Chatverbindung:
///   1. E2E-Session zum Partner aufbauen (PreKey-Bundle via Supabase Edge)
///   2. Signaling via Supabase Realtime (WebRTCService.connect)
///   3. Offer senden (initiierende Seite)
///
/// Empfangene, bereits entschlüsselte Nachrichten stehen unter
/// [incomingMessages] (der [WebRTCService] entschlüsselt mit dem Signal
/// Protocol).
class P2PChatService {
  P2PChatService(this._webrtc, this._prekey) {
    _incomingSub = _webrtc.incomingMessages.listen(_verteilText);
    _incomingBinarySub = _webrtc.incomingBinary.listen(_verteilBinaer);
    _callControlSub = _webrtc.callControl.listen(
      (payload) => _callControlController.add(payload),
    );
    _callAudioSub = _webrtc.callAudio.listen((record) {
      _callAudioController.add(record);
    });
    // Outbox: Solange der DataChannel noch nicht offen ist (Partner evtl.
    // noch nicht im Chat), landen Sendungen in der Warteschlange und
    // werden AUTOMATISCH verschickt, sobald der Kanal offen ist. Vorher
    // warf sendText "Bad state: DataChannel nicht verbunden"
    // (v0.9.0-Feedback: QR-Chat, Zufallschat, Ideen-Rad). Die Outbox gilt
    // nur pro Chat-Session (connect/disconnect leeren sie).
    _connSub = _webrtc.connectionState.listen((state) {
      if (state == RTCDataChannelState.RTCDataChannelOpen) {
        unawaited(_flushOutbox());
        unawaited(_flushControlQueue());
      }
    });
  }

  final WebRTCService _webrtc;
  final PreKeyService _prekey;

  final _messageController = StreamController<String>.broadcast();
  final _binaryController =
      StreamController<
        ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
      >.broadcast();
  final _callControlController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _callAudioController =
      StreamController<
        ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
      >.broadcast();
  late final StreamSubscription<String> _incomingSub;
  late final StreamSubscription<
    ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
  >
  _incomingBinarySub;
  late final StreamSubscription<Map<String, dynamic>> _callControlSub;
  late final StreamSubscription<
    ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
  >
  _callAudioSub;
  Stream<String> get incomingMessages => _messageController.stream;
  Stream<({Uint8List data, String contentType, Map<String, dynamic>? metadata})>
  get incomingBinary => _binaryController.stream;

  /// Eingehende Anruf-Signalisierung (invite/accept/decline/end).
  Stream<Map<String, dynamic>> get callControl => _callControlController.stream;

  /// Eingehende Sprachpakete eines Anrufs (entschlüsselt).
  Stream<({Uint8List data, String contentType, Map<String, dynamic>? metadata})>
  get callAudio => _callAudioController.stream;

  // ---------------------------------------------------------------------
  // Eingangs-Puffer (PUNKT 9 der Betreiber-Liste, 03.12.2026: "P2P
  // auch bei nur Vordergrund-App").
  //
  // Die Verbindung bleibt jetzt auch OFFEN, wenn kein Chat-Screen
  // zuhört (App im Vordergrund, Chat geschlossen). Die Broadcast-Streams
  // würden solche Eingänge still VERWERFEN - der Partner schickt direkt
  // und fällt nicht auf das Relay zurück, die Nachricht wäre weg.
  // Deshalb: ohne Zuhörer wird gepuffert (begrenzt), der globale
  // Eingang (GlobalRelayInbox) bzw. der Chat-Screen holt es über
  // [takeGepufferteEingaenge] ab.
  //
  // Jeder Eintrag trägt den Peer, von dem er kam: die Verbindung kann
  // wechseln, bevor jemand abholt - alte Eingänge dürfen dann nicht im
  // falschen Chat landen.
  // ---------------------------------------------------------------------

  /// Ein gepufferter Texteingang, mit dem Peer, von dem er kam.
  final List<({String peerId, String text})> _gepufferterText = [];

  /// Ein gepufferter Binäreingang, mit dem Peer, von dem er kam.
  final List<GepufferterBinaerEingang> _gepufferterBinaer = [];

  /// Begrenzungen (dieselbe Haltung wie die Outbox: lieber die älteste
  /// verlieren als unbegrenzt Speicher fressen). Der TEXT-Puffer deckelt
  /// wie die Outbox bei 200 - Nachrichten sollen nicht limitiert werden,
  /// solange es sich vermeiden lässt (Betreiber 03.12.2026).
  static const int _maxTextPuffer = 200;
  static const int _maxBinaerPuffer = 12;

  /// Wieder-Zusammensetzung geteilter Nachrichten (Punkt "nicht
  /// limitiert werden"): Teile-Rahmen laufen hier zusammen, BEVOR sie
  /// jemand sieht - Live-Zuhörer wie Puffer-Abholer bekommen immer die
  /// ganze Nachricht.
  final TeilungsEmpfaenger _teilungsEmpfaenger = TeilungsEmpfaenger();

  void _verteilText(String text) {
    if (_messageController.hasListener) {
      _messageController.add(text);
      return;
    }
    if (_gepufferterText.length >= _maxTextPuffer) {
      _gepufferterText.removeAt(0);
    }
    // AUDIT 4 (H3): Der echte Absender der offenen Verbindung, nicht
    // der zuletzt festgehaltene Outbox-Peer - sonst landeten Eingänge
    // im falschen Chat (Auto-Accept ohne connect()).
    _gepufferterText.add((peerId: _verbundenerPeer ?? '', text: text));
    debugPrint(
      '[P2P] Kein Zuhörer - Text in den Eingangs-Puffer '
      '(${_gepufferterText.length}).',
    );
  }

  void _verteilBinaer(
    ({Uint8List data, String contentType, Map<String, dynamic>? metadata}) roh,
  ) {
    // TEILUNG (03.12.2026, "nicht so schnell limitiert"): Große
    // Nachrichten kommen als Rahmen an. Hier laufen sie zusammen, BEVOR
    // irgendein Zuhörer sie sieht - sonst würde der Live-Listener den
    // ersten Teil als ganzes Bild missverstehen. Solange etwas fehlt,
    // gibt es hier nichts weiter (die Gruppe liegt im Empfänger).
    final ZusammengesetzterRahmen? ziel;
    final gruppe = roh.metadata?[chunkGroupKey];
    if (gruppe is String) {
      ziel = _teilungsEmpfaenger.nimm(gruppe, roh);
    } else {
      ziel = (
        data: roh.data,
        contentType: roh.contentType,
        metadata: roh.metadata,
      );
    }
    if (ziel == null) return; // Teil-Rahmen: noch nicht vollständig.

    if (_binaryController.hasListener) {
      _binaryController.add((
        data: ziel.data,
        contentType: ziel.contentType,
        metadata: ziel.metadata,
      ));
      return;
    }
    if (_gepufferterBinaer.length >= _maxBinaerPuffer) {
      _gepufferterBinaer.removeAt(0);
    }
    // AUDIT 4 (H3): echter Absender der offenen Verbindung (siehe Text).
    _gepufferterBinaer.add((
      peerId: _verbundenerPeer ?? '',
      data: ziel.data,
      contentType: ziel.contentType,
      metadata: ziel.metadata,
    ));
    debugPrint(
      '[P2P] Kein Zuhörer - Binär in den Eingangs-Puffer '
      '(${_gepufferterBinaer.length}).',
    );
  }

  /// Holt die gepufferten Eingänge und LEERT den Puffer.
  ///
  /// REIHENFOLGE (wichtig): Der Aufrufer abonniert ZUERST die Streams
  /// und ruft dann take auf - danach läuft jeder Eingang wieder live
  /// durch den Stream. Nichts kommt doppelt, nichts geht verloren.
  ///
  /// [mitAudio]: Sprachnachrichten brauchen eine Datei auf Platte (der
  /// Chat-Screen schreibt sie und registriert sie für die Aufräumung).
  /// Der globale Eingang holt deshalb nur Text und Bilder - Audio
  /// bleibt liegen, bis der Chat geöffnet wird.
  ({
    List<({String peerId, String text})> texte,
    List<GepufferterBinaerEingang> binaer,
  })
  takeGepufferteEingaenge({bool mitAudio = false}) {
    final texte = List<({String peerId, String text})>.of(_gepufferterText);
    _gepufferterText.clear();

    final binaer = <GepufferterBinaerEingang>[];
    final bleiben = <GepufferterBinaerEingang>[];
    for (final e in _gepufferterBinaer) {
      final istAudio = e.contentType.startsWith('audio/');
      if (istAudio && !mitAudio) {
        bleiben.add(e);
      } else {
        binaer.add(e);
      }
    }
    _gepufferterBinaer
      ..clear()
      ..addAll(bleiben);
    return (texte: texte, binaer: binaer);
  }

  /// Wie viele Texteingänge gerade warten (für Tests).
  @visibleForTesting
  int get gepufferterTextZaehler => _gepufferterText.length;

  /// Legt zuvor geholte, aber noch nicht zuordenbare Eingänge ZURÜCK in
  /// den Puffer - derselbe Grundsatz wie beim Relay: nicht zustellbar
  /// heißt nicht wegwerfen (der zuständige Screen holt sie später ab).
  void legeTexteZurueck(List<({String peerId, String text})> rueck) {
    if (rueck.isEmpty) return;
    final platz = _maxTextPuffer - _gepufferterText.length;
    if (platz <= 0) return;
    _gepufferterText.insertAll(0, rueck.take(platz));
  }

  /// Dasselbe für Binäreingänge (siehe [legeTexteZurueck]).
  void legeBinaerZurueck(List<GepufferterBinaerEingang> rueck) {
    if (rueck.isEmpty) return;
    final platz = _maxBinaerPuffer - _gepufferterBinaer.length;
    if (platz <= 0) return;
    _gepufferterBinaer.insertAll(0, rueck.take(platz));
  }

  /// Der Peer, mit dem zuletzt verbunden wurde (ohne Disconnect).
  ///
  /// PUNKT 9: Damit weiß der globale Eingang, wen er nach einem
  /// App-Start im Vordergrund wieder verbinden kann.
  String? get letzterPeerId => _outboxPeerId;

  bool get isConnected => _webrtc.isConnected;

  /// True, wenn der DataChannel offen und sendebereit ist.
  bool get isDataChannelOpen => _webrtc.isDataChannelOpen;

  /// Stream des DataChannel-Status (zum Warten auf "offen").
  Stream<RTCDataChannelState> get connectionState => _webrtc.connectionState;

  /// Stream des ICE-Verbindungsstatus (Diagnose im Chat).
  Stream<RTCIceConnectionState> get iceConnectionState =>
      _webrtc.iceConnectionState;

  /// Die Probleme beim Verbindungsaufbau (für die Diagnosezeile).
  ///
  /// WARUM (06.11.2026): Im Store-Build war nicht sichtbar, woran der
  /// P2P-Aufbau scheiterte - die internen Meldungen gingen nur in den
  /// Debug-Log.
  Stream<String> get problems => _webrtc.problems;

  /// Der LETZTE ICE-Verbindungsstatus - auch für einen Aufrufer, der
  /// erst nach dem Zustandswechsel zuhört.
  ///
  /// WARUM (06.11.2026): Der Status lief über einen Broadcast-Stream,
  /// der nichts wiederholt. Die Diagnosezeile im Chat stand darum
  /// dauerhaft auf "-", obwohl der Zustand "checking" war - wer den
  /// Aufbau beurteilen wollte, hatte keine Anhaltspunkte.
  RTCIceConnectionState? get lastIceConnectionState =>
      _webrtc.lastIceConnectionState;

  /// Wake-up-Pings für den Relay-Fallback.
  Stream<void> get relayPing => _webrtc.relayPing;

  /// Pingt das Partner-Gerät, dass eine neue Relay-Nachricht wartet.
  Future<void> sendRelayPing() => _webrtc.sendRelayPing();

  /// True, wenn ein Signaling-Kanal referenziert ist.
  bool get hasSignalingChannel => _webrtc.hasSignalingChannel;

  /// Zähler für ensureConnected-Versuche je Peer (für Eskalation).
  final Map<String, int> _ensureAttempts = {};

  /// Letzter ensureConnected-Versuch je Peer (für Zeitfenster-Reset).
  final Map<String, DateTime> _ensureAttemptAt = {};

  /// Absolute Obergrenze für ensureConnected-Versuche je Peer: Danach
  /// No-op bis zum nächsten disconnect() (Akku-/Netz-Schutz; der Aufrufer
  /// drosselt ohnehin, aber der Service selbst darf nie endlos feuern).
  /// Das Budget wird zurückgesetzt, wenn der letzte Versuch länger als
  /// 10 Minuten her ist (Fix: sonst kein Retry mehr im selben Chat, auch
  /// wenn sich die Netzlage längst gebessert hat).
  static const int _maxEnsureAttempts = 40;

  /// Stellt die Verbindung sicher: No-op, wenn verbunden; sonst Re-Offer
  /// über den bestehenden Kanal. Jeder 3. Versuch baut VOLL neu auf
  /// (frischer Signaling-Kanal) - falls der referenzierte Kanal tot ist
  /// (Subscribe-Fehlschlag), käme ein Re-Offer nie an.
  /// Gedrosselt vom Aufrufer verwenden (teurer Handshake).
  Future<void> ensureConnected({
    required String myUserId,
    required String peerId,
  }) async {
    if (_webrtc.isConnected) {
      _ensureAttempts.remove(peerId);
      _ensureAttemptAt.remove(peerId);
      return;
    }
    final now = DateTime.now();
    final last = _ensureAttemptAt[peerId];
    var n = (_ensureAttempts[peerId] ?? 0) + 1;
    if (last != null && now.difference(last) > const Duration(minutes: 10)) {
      n = 1; // Altes Budget verfallen: neu zählen.
    }
    _ensureAttempts[peerId] = n;
    _ensureAttemptAt[peerId] = now;
    if (n > _maxEnsureAttempts) return;
    if (_webrtc.hasSignalingChannel && n % 3 != 0) {
      await _webrtc.retryHandshake();
    } else {
      await connect(myUserId: myUserId, peerId: peerId);
    }
  }

  // ---------------------------------------------------------------------
  // Outbox (Senden vor verbundenem DataChannel)
  // ---------------------------------------------------------------------
  static const int _maxOutbox = 200;
  final List<
    ({
      String? text,
      Uint8List? data,
      String contentType,
      Map<String, dynamic>? metadata,
    })
  >
  _outbox = [];
  String? _outboxPeerId;

  /// Persistente Outbox (B2-Rest, 09.12.2026): die Warteschlange lebte
  /// nur im Speicher - "zwischengespeichert" überlebte keinen
  /// App-Neustart, die Nachrichten waren still weg. Sie liegt jetzt in
  /// einer verschlüsselten Box (SecureHive) und wird beim Start
  /// wiederhergestellt. Der Peer steht beim Eintrag - beim
  /// Peer-Wechsel verwirft [connect] ohnehin alles, damit nichts in den
  /// falschen Chat läuft.
  Box<String>? _outboxBox;
  late final StreamSubscription<RTCDataChannelState> _connSub;

  /// Anzahl wartender (noch nicht zugestellter) Nachrichten.
  int get pendingCount => _outbox.length;

  /// Der Partner der gerade offenen P2P-Verbindung (Audit 4, H4):
  /// Aufräumaktionen sollen nur trennen, wenn WIRKLICH dieser Partner
  /// verbunden ist - sonst fiele ein laufender Chat mit jemand anderem
  /// zum Opfer.
  String? get aktuellerPeer => _webrtc.currentPeerId;

  /// Der Peer für Flush und Eingangs-Zuordnung (Audit 4, H3).
  ///
  /// MASSGEBLICH ist der ECHTE Partner der offenen Verbindung. Nur wenn
  /// die Ebene darunter keinen meldet (Reserve für Test-Attrappen und
  /// alte Zustände), gilt der Besitzer der Outbox. Im Ernstfall des
  /// Lecks (Auto-Accept meldet Partner X, Outbox gehört C) ist der
  /// echte Partner gesetzt - der Peer-Abgleich greift also.
  String? get _verbundenerPeer => _webrtc.currentPeerId ?? _outboxPeerId;

  /// Setzt die Beziehungs-Prüfung für automatisch angenommene
  /// Verbindungen (Audit 4, H4) - siehe [WebRtcBasis.peerErlaubt].
  set peerErlaubt(bool Function(String peerId) pruefung) {
    _webrtc.peerErlaubt = pruefung;
  }

  /// Verwirft die komplette Outbox inkl. Retry-Zähler (Logout/
  /// Kontowechsel, Audit): Ungesendete Chiffre des Vorgängers dürfen
  /// unter dem neuen Konto weder in einen falschen Chat laufen noch
  /// mit falscher Identität zugestellt werden.
  Future<void> clearOutbox() async {
    _outbox.clear();
    _outboxPeerId = null;
    _controlQueue.clear();
    _flushFailures.clear();
    _ensureAttempts.clear();
    _ensureAttemptAt.clear();
    // AWAITEN statt wegwerfen (BEFUND 19.12.2026): der verworfene
    // Fehler-Future ließ Ausnahmen des Box-Öffnens unbehandelt entkommen.
    await _persistOutbox();
  }

  /// Öffnet die verschlüsselte Box und stellt die Warteschlange wieder
  /// her (beim App-Start, siehe [p2pChatServiceProvider]).
  Future<void> restoreOutbox() async {
    try {
      _outboxBox = await SecureHive.instance.openBox<String>('p2p_outbox');
      final box = _outboxBox;
      if (box == null || box.isEmpty) return;
      String? peer;
      final items =
          <
            ({
              String? text,
              Uint8List? data,
              String contentType,
              Map<String, dynamic>? metadata,
            })
          >[];
      for (final eintrag in box.values) {
        final map = jsonDecode(eintrag) as Map<String, dynamic>;
        peer ??= map['peerId'] as String?;
        items.add((
          text: map['text'] as String?,
          data: map['data'] != null
              ? base64Decode(map['data'] as String)
              : null,
          contentType:
              (map['contentType'] as String?) ?? 'application/octet-stream',
          metadata: map['metadata'] != null
              ? Map<String, dynamic>.from(map['metadata'] as Map)
              : null,
        ));
      }
      if (items.isEmpty) return;
      _outboxPeerId = peer;
      _outbox.addAll(
        items.length > _maxOutbox
            ? items.sublist(items.length - _maxOutbox)
            : items,
      );
      debugPrint('[P2P] Outbox wiederhergestellt (${_outbox.length} wartend).');
    } catch (e) {
      debugPrint('[P2P] Outbox-Wiederherstellung fehlgeschlagen: $e');
    }
  }

  /// Schreibt die Warteschlange in die Box (verschlüsselt, JSON je
  /// Eintrag). Bei leerer Warteschlange bleibt nur die leere Box.
  /// Die Box öffnet sich bei Bedarf von selbst - der erste Eintrag
  /// braucht keinen vorherigen [restoreOutbox]-Aufruf.
  Future<void> _persistOutbox() async {
    try {
      final box = _outboxBox ??= await SecureHive.instance.openBox<String>(
        'p2p_outbox',
      );
      await box.clear();
      for (var i = 0; i < _outbox.length; i++) {
        final item = _outbox[i];
        await box.put(
          i,
          jsonEncode({
            'peerId': _outboxPeerId,
            if (item.text != null) 'text': item.text,
            if (item.data != null) 'data': base64Encode(item.data!),
            'contentType': item.contentType,
            if (item.metadata != null) 'metadata': item.metadata,
          }),
        );
      }
    } catch (e) {
      debugPrint('[P2P] Outbox-Persistenz fehlgeschlagen: $e');
    }
  }

  /// Leert die TEXT-Outbox über einen alternativen Transport (Relay-
  /// Fallback): Nachrichten, die vor dem Relay-Modus geschrieben wurden,
  /// dürfen nicht auf einen womöglich nie kommenden DataChannel warten.
  /// Binärdaten (Bilder/Audio) bleiben P2P-only und werden ÜBERSPRUNGEN
  /// (continue statt break - Fix: sonst blockiert ein Bild alle
  /// dahinterliegenden Relay-fähigen Texte für immer).
  Future<void> drainOutboxViaRelay(
    Future<void> Function(String text) send,
  ) async {
    var i = 0;
    while (i < _outbox.length) {
      final item = _outbox[i];
      if (item.text == null) {
        i++;
        continue;
      }
      try {
        await send(item.text!);
        _outbox.removeAt(i);
        unawaited(_persistOutbox());
      } catch (_) {
        break; // Relay gerade nicht erreichbar: später erneut.
      }
    }
  }

  /// Entfernt einen TEXT-Eintrag aus der Outbox (Dual-Delivery-Schutz):
  /// `trySendText` reiht bei geschlossenem Kanal EIN und meldet false;
  /// ruft der Aufrufer danach erfolgreich den Relay-Fallback, muss der
  /// eingereihte Eintrag raus - sonst käme die Nachricht bei späterer
  /// Kanalöffnung DOPPELT (einmal Relay, einmal Outbox-Flush).
  /// Gibt true zurück, wenn ein Eintrag entfernt wurde.
  bool dequeueText(String text) {
    final idx = _outbox.indexWhere((e) => e.text == text);
    if (idx < 0) return false;
    _outbox.removeAt(idx);
    unawaited(_persistOutbox());
    return true;
  }

  void _enqueue({
    String? text,
    Uint8List? data,
    String contentType = 'application/octet-stream',
    Map<String, dynamic>? metadata,
  }) {
    if (_outbox.length >= _maxOutbox) {
      _outbox.removeAt(0); // Älteste Nachricht weicht (Begrenzung).
    }
    _outbox.add((
      text: text,
      data: data,
      contentType: contentType,
      metadata: metadata,
    ));
    unawaited(_persistOutbox());
    debugPrint(
      '[P2P] DataChannel nicht offen - Nachricht in die Outbox '
      '(${_outbox.length} wartend).',
    );
  }

  /// Flush-Fehlversuche je Outbox-Eintrag (gegen Poison-Head-Blockade,
  /// siehe [_flushOutbox]).
  final Map<int, int> _flushFailures = {};
  static const int _maxFlushFailures = 5;

  Future<void> _flushOutbox() async {
    // AUDIT 4 (H3): Nur flushen, wenn die Verbindung zum PEER DER
    // OUTBOX besteht.
    //
    // Der Auto-Accept-Pfad (07.12.2026, "sie muss nicht im Chat sein")
    // öffnet eine Verbindung, OHNE dass connect() läuft - der
    // Peer-Wechsel-Schutz dort griff also nie. Wurde die Outbox für
    // Partner C befüllt und meldet sich Partner X, verschickte dieser
    // Flush C's Nachrichten an X (verschlüsselt mit X's Sitzung -
    // Inhalt im falschen Chat). Das Leck hat IMMER zwei bekannte
    // Werte (Besitzer C, Verbindung X) und wird deshalb am MISMATCH
    // abgefangen - offen bleibt der seltene Fall ohne jeden Peer.
    final verbunden = _webrtc.currentPeerId;
    if (_outboxPeerId != null &&
        verbunden != null &&
        _outboxPeerId != verbunden) {
      return;
    }
    while (_outbox.isNotEmpty) {
      final item = _outbox.first;
      try {
        if (item.text != null) {
          await _webrtc.sendMessage(item.text!);
        } else {
          await _webrtc.sendBinary(
            item.data!,
            contentType: item.contentType,
            metadata: item.metadata,
          );
        }
        _outbox.removeAt(0);
        _flushFailures.remove(identityHashCode(item));
        unawaited(_persistOutbox());
      } on StateError {
        break; // Kanal wieder zu -> später erneut versuchen (behalten).
      } catch (e) {
        // Generischer Fehler (z. B. Verschlüsselung): Eintrag BEHALTEN
        // und abbrechen statt still zu verwerfen - sonst gehen Nachrichten
        // bei transienten Fehlern verloren. Nach 5 Fehlversuchen wird der
        // Eintrag verworfen, damit ein dauerhaft defekter Head die Queue
        // nicht für immer blockiert (Fix beider Richtungen).
        final key = identityHashCode(item);
        final fails = (_flushFailures[key] ?? 0) + 1;
        if (fails >= _maxFlushFailures) {
          debugPrint(
            '[P2P] Outbox-Eintrag nach $fails Versuchen verworfen: $e',
          );
          _outbox.removeAt(0);
          _flushFailures.remove(key);
          unawaited(_persistOutbox());
        } else {
          _flushFailures[key] = fails;
          debugPrint(
            '[P2P] Outbox-Eintrag vorerst behalten ($fails/$_maxFlushFailures): $e',
          );
          break;
        }
      }
    }
  }

  Future<void> dispose() async {
    await _incomingSub.cancel();
    await _incomingBinarySub.cancel();
    await _callControlSub.cancel();
    await _callAudioSub.cancel();
    await _connSub.cancel();
    await _messageController.close();
    await _binaryController.close();
    await _callControlController.close();
    await _callAudioController.close();
    _gepufferterText.clear();
    _gepufferterBinaer.clear();
    await disconnect();
  }

  /// Baut die Verbindung zum Partner auf.
  ///
  /// [myUserId] ist die eigene User-ID, [peerId] die des Partners.
  /// Glare-Vermeidung: Die Seite mit der lexikografisch kleineren userId
  /// initiiert das Offer.
  Future<void> connect({
    required String myUserId,
    required String peerId,
  }) async {
    // Outbox nur bei Peer-Wechsel leeren (Datenschutz: kein Transport in
    // den falschen Chat). Beim selben Peer bleibt die Outbox erhalten,
    // damit Nachrichten zugestellt werden, sobald beide gleichzeitig
    // online sind (v0.9.1-Fix: "Nachrichten kommen nicht an" - vorher
    // wurde die Outbox bei jedem connect/disconnect verworfen und beim
    // Verlassen des Chats ging alles verloren).
    if (_outboxPeerId != null && _outboxPeerId != peerId) {
      _outbox.clear();
      _controlQueue.clear();
      _flushFailures.clear();
    }
    _outboxPeerId = peerId;
    // Nach dem Peer-Wechsel gilt die Box als veraltet (die alten
    // Einträge gehören in einen anderen Chat) - neu schreiben.
    unawaited(_persistOutbox());

    // Bundle-Self-Heal (Fix "Partner bekommt 404"): Das eigene Bundle wird
    // nicht nur beim Login geprüft, sondern bei JEDEM connect(). Hintergrund:
    // Der Server-Publish schlug projektweit fehl (42501, Migration 100) -
    // Geräte mit altem Stand haben evtl. noch kein Bundle. Ein GET ist
    // billig; nur bei 404/5xx folgt der POST.
    unawaited(_prekey.ensureOwnBundlePublished());

    // E2E-Session via PreKey-Bundle (Supabase Edge Function)
    await _prekey.ensureSession(peerId);

    // Signaling via Supabase Realtime
    await _webrtc.connect(myUserId: myUserId, peerId: peerId);

    final isInitiator = myUserId.compareTo(peerId) < 0;
    if (isInitiator) {
      await _webrtc.createOffer(peerId);
    }
    // Falls der Kanal schon offen ist (Empfängerseite), Queues sofort
    // leeren.
    unawaited(_flushOutbox());
    unawaited(_flushControlQueue());
  }

  /// Sendet Text E2E - oder puffert ihn, bis der DataChannel offen ist.
  Future<void> sendText(String text) async {
    await trySendText(text);
  }

  /// Wie [sendText], meldet aber zurück, ob DIREKT gesendet (true) oder
  /// nur eingereiht wurde (false, Kanal geschlossen). Ermöglicht dem
  /// Aufrufer den Relay-Fallback statt stillem Warten (v0.9.1).
  Future<bool> trySendText(String text) async {
    try {
      await _webrtc.sendMessage(text);
      return true;
    } on StateError {
      _enqueue(text: text);
      return false;
    }
  }

  /// Sendet Binärdaten E2E - oder puffert sie, bis der Kanal offen ist.
  Future<void> sendBinary(
    Uint8List data, {
    String contentType = 'application/octet-stream',
    Map<String, dynamic>? metadata,
  }) async {
    try {
      await _webrtc.sendBinary(
        data,
        contentType: contentType,
        metadata: metadata,
      );
    } on StateError {
      _enqueue(data: data, contentType: contentType, metadata: metadata);
    }
  }

  /// Sendet eine Anruf-Steuerungsnachricht (invite/accept/decline/end).
  /// E2E-verschlüsselt über den DataChannel - oder gepuffert, bis der Kanal
  /// offen ist (v0.9.1-Fix: vorher warf invite bei geschlossenem Kanal
  /// sofort StateError und der Anruf kam nie durch).
  Future<void> sendCallControl(Map<String, dynamic> payload) async {
    try {
      await _webrtc.sendControl(payload);
    } on StateError {
      _enqueueControl(payload);
    }
  }

  /// Sendet ein Sprachpaket eines Anrufs (E2E-verschlüsselt) - oder puffert.
  Future<void> sendCallAudio(
    Uint8List data, {
    Map<String, dynamic>? metadata,
  }) async {
    try {
      await _webrtc.sendCallAudio(data, metadata: metadata);
    } on StateError {
      _enqueue(data: data, contentType: 'audio/call', metadata: metadata);
    }
  }

  // ---------------------------------------------------------------------
  // Control-Queue (Anruf-Signaling bei geschlossenem Kanal puffern)
  // ---------------------------------------------------------------------
  static const int _maxControlQueue = 10;
  final List<Map<String, dynamic>> _controlQueue = [];

  void _enqueueControl(Map<String, dynamic> payload) {
    if (_controlQueue.length >= _maxControlQueue) {
      _controlQueue.removeAt(0);
    }
    _controlQueue.add(Map<String, dynamic>.from(payload));
    debugPrint(
      '[P2P] DataChannel nicht offen - Control in Queue '
      '(${_controlQueue.length} wartend).',
    );
  }

  Future<void> _flushControlQueue() async {
    // AUDIT 4 (H3): wie die Outbox - Anruf-Steuerung nur an den Peer,
    // für den sie befüllt wurde (MISMATCH-Sperre, siehe _flushOutbox).
    final verbunden = _webrtc.currentPeerId;
    if (_outboxPeerId != null &&
        verbunden != null &&
        _outboxPeerId != verbunden) {
      return;
    }
    while (_controlQueue.isNotEmpty) {
      final item = _controlQueue.first;
      try {
        await _webrtc.sendControl(item);
        _controlQueue.removeAt(0);
      } on StateError {
        break;
      } catch (e) {
        debugPrint('[P2P] Control-Eintrag fehlgeschlagen, verworfen: $e');
        _controlQueue.removeAt(0);
      }
    }
  }

  Future<void> disconnect() {
    // Outbox bewusst NICHT leeren (v0.9.1-Fix): Nicht zugestellte
    // Nachrichten bleiben für denselben Peer erhalten und werden beim
    // nächsten connect geflusht, sobald der DataChannel offen ist.
    // Nur der Peer-Wechsel in connect() verwirft (Datenschutz).
    _ensureAttempts.clear();
    _ensureAttemptAt.clear();
    return _webrtc.close();
  }
}

/// Provider für den [P2PChatService].
final p2pChatServiceProvider = Provider<P2PChatService>((ref) {
  final service = P2PChatService(
    ref.watch(webRTCServiceProvider),
    ref.watch(preKeyServiceProvider),
  );
  // AUDIT 4 (H4): Angebote nur von Personen annehmen, mit denen lokal
  // eine Beziehung besteht (Match, QR-Kontakt, Dating-Hour-Partner).
  // Sonst kam das Angebot eines Blockierten/Beendeten durch, solange
  // dessen Signaling-Kanal noch offen war.
  service.peerErlaubt = (peerId) {
    final matches = ref.read(chatProvider);
    return matches.any((m) => m.partner.id == peerId);
  };
  // Outbox beim Start wiederherstellen (B2-Rest, 09.12.2026):
  // "zwischengespeichert" überlebt jetzt auch den App-Neustart.
  unawaited(service.restoreOutbox());
  ref.onDispose(service.dispose);
  return service;
});
