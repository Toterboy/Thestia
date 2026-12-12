// Die gemeinsamen Helfer für die "chat_teile_"-Testdateien.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte in den Teilen des
// Chat-Bildschirms (messagebubblestate, voicemessagestate, chatsprache,
// chatbilder, chatnachrichten, chatdetailaufbau, chateisbrecher,
// chatrelay) noch viele unbedeckte Zeilen - genau die Wege, die man nur
// geht, wenn etwas schiefläuft (Fehler beim Senden, kaputte Datei,
// Empfang über das Relay) oder wenn man seltene Dinge antippt
// (Einmal-Bild, Freunde-Badge, Quiz).
//
// DER WEG: Diese Datei bündelt die Attrappen, die alle diese Tests
// brauchen:
//   * ein P2P-Dienst, dessen Kanal der Test selbst öffnet und schließt,
//   * ein Relay-Dienst, der gespeicherte und abgeholte Zeilen nach
//     Drehbuch liefert,
//   * ein Audio-Player, dessen Ereignisse (Dauer, Position, "zu Ende")
//     der Test selbst schiebt - just_audio braucht sonst ein Gerät,
//   * ein Aufnahme-Plugin, das Fehler und Verzögerungen vortäuschen kann,
//   * ein Aufbau mit GoRouter, weil der Bildschirm navigiert
//     (Profil, Quiz, Fragensammlung, Funken-Liste).
//
// WARUM EIGENE ATTRAPPEN UND NICHT DIE DER ANDEREN TESTDATEIEN: Die
// Tests müssen unabhängig voneinander laufen - hier ist jede Zeile, die
// der Test benutzt, im eigenen Besitz.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
// webrtc_interface kommt als Transitivum über flutter_webrtc - der Test
// braucht nur die Zustände des Datenkanals. `MessageType` liefert
// flutter_webrtc auch - das eigene des Chat-Modells gewinnt.
import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;
// Das Plattform-Interface wird von just_audio exportiert, aber nicht
// weitergereicht - der Test setzt die Attrappe darüber.
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/match.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/profile/mood_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/screens/chat/chat_detail_screen.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/p2p_chat_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/chat/relay_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';
import 'package:thestia/services/server/mood_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/utils/common/constants.dart';

import '../support/plugin_mocks.dart';
import '../support/router_harness.dart';

/// Ein winziges PNG (1x1 Pixel) - ein echtes Bild, das der Decoder liest.
final List<int> chatTeilePng = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
  0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
  0x89, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9c, 0x63, 0xf8, 0xcf, 0xc0, 0xf0,
  0x1f, 0x00, 0x05, 0x00, 0x01, 0xff, 0x89, 0x99,
  0x3d, 0x1d, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
  0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
];

/// Die Daten-URL des winzigen PNGs (so liegen Chat-Bilder im Verlauf).
String chatTeileDatenUrl() =>
    'data:image/jpeg;base64,${base64Encode(chatTeilePng)}';

/// Der P2P-Dienst als Hand-Attrappe.
///
/// DER GRUND: Der echte Dienst braucht WebRTC und Signal - im Test gibt
/// es kein Gerät. Hier entscheidet der Test, ob der direkte Kanal offen
/// ist (gesendet wird), zu ist (eingereiht wird) oder ob der
/// Handshake-Versuch scheitert.
class ChatTeileP2p extends P2PChatService {
  ChatTeileP2p(super.webrtc, super.prekey);

  /// Ist der direkte Kanal offen? (entscheidet [trySendText])
  bool kanalOffen = false;

  /// Soll [ensureConnected] scheitern?
  bool handshakeWirft = false;

  /// Soll [ensureConnected] die Verbindung herstellen?
  bool handshakeOeffnet = false;

  /// Der ICE-Zustand, den die Diagnose-Zeile anzeigen soll.
  RTCIceConnectionState? letzterIce;

  /// Über den direkten Kanal GESCHICKTE Texte (Hüllen).
  final List<String> gesendet = <String>[];

  /// In die Outbox EINGEREIHTE Texte.
  final List<String> eingereiht = <String>[];

  /// Wurde ein Eintrag aus der Outbox genommen (Dual-Delivery-Schutz)?
  final List<String> entfernt = <String>[];

  /// Gesendete Binärdaten (Bilder, Sprache).
  final List<({Uint8List data, String contentType})> binaerGesendet =
      <({Uint8List data, String contentType})>[];

  bool _verbunden = false;

  final StreamController<String> _eingang =
      StreamController<String>.broadcast();
  final StreamController<
    ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
  >
  _binaer =
      StreamController<
        ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
      >.broadcast();
  final StreamController<Map<String, dynamic>> _anruf =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<String> _probleme =
      StreamController<String>.broadcast();
  final StreamController<RTCDataChannelState> _zustand =
      StreamController<RTCDataChannelState>.broadcast();
  final StreamController<RTCIceConnectionState> _ice =
      StreamController<RTCIceConnectionState>.broadcast();
  final StreamController<void> _relayPing = StreamController<void>.broadcast();

  @override
  Stream<String> get incomingMessages => _eingang.stream;

  @override
  Stream<({Uint8List data, String contentType, Map<String, dynamic>? metadata})>
  get incomingBinary => _binaer.stream;

  @override
  Stream<Map<String, dynamic>> get callControl => _anruf.stream;

  @override
  Stream<String> get problems => _probleme.stream;

  @override
  Stream<RTCDataChannelState> get connectionState => _zustand.stream;

  @override
  Stream<RTCIceConnectionState> get iceConnectionState => _ice.stream;

  @override
  Stream<void> get relayPing => _relayPing.stream;

  @override
  bool get isConnected => _verbunden;

  @override
  RTCIceConnectionState? get lastIceConnectionState => letzterIce;

  /// Schiebt eine eingehende Textnachricht hinein (wie vom Partner).
  void empfangeText(String text) => _eingang.add(text);

  /// Schiebt eingehende Binärdaten hinein (Bild oder Sprache).
  void empfangeBinaer(
    Uint8List data, {
    required String contentType,
    Map<String, dynamic>? metadata,
  }) => _binaer.add((data: data, contentType: contentType, metadata: metadata));

  @override
  Future<void> connect({
    required String myUserId,
    required String peerId,
  }) async {
    if (handshakeWirft) throw StateError('Verbindung gescheitert');
  }

  @override
  Future<void> ensureConnected({
    required String myUserId,
    required String peerId,
  }) async {
    if (handshakeWirft) throw StateError('Handshake gescheitert');
    if (handshakeOeffnet) _verbunden = true;
  }

  @override
  Future<bool> trySendText(String text) async {
    if (kanalOffen) {
      gesendet.add(text);
      return true;
    }
    eingereiht.add(text);
    return false;
  }

  @override
  Future<void> sendText(String text) async {
    eingereiht.add(text);
  }

  @override
  bool dequeueText(String text) {
    entfernt.add(text);
    return eingereiht.remove(text);
  }

  @override
  Future<void> sendRelayPing() async {}

  @override
  Future<void> sendBinary(
    Uint8List data, {
    String contentType = 'application/octet-stream',
    Map<String, dynamic>? metadata,
  }) async {
    binaerGesendet.add((data: data, contentType: contentType));
  }

  @override
  Future<void> dispose() async {
    await _eingang.close();
    await _binaer.close();
    await _anruf.close();
    await _probleme.close();
    await _zustand.close();
    await _ice.close();
    await _relayPing.close();
  }
}

/// Der Relay-Dienst als Hand-Attrappe.
///
/// DER GRUND: Der echte Dienst verschlüsselt mit Signal und spricht den
/// Server an - beides gibt es im Test nicht. Hier liefert der Test die
/// abzuholenden Zeilen und sieht, was gespeichert wurde.
///
/// DER KLEINE TRICK: Der echte Dienst hängt an einem Riverpod-`Ref` -
/// für die Attrappe reicht ein Gefäß, das nie benutzt wird (die beiden
/// überschriebenen Methoden lesen nichts aus dem Ref).
class _UnbenutzterRef implements Ref {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class ChatTeileRelay extends RelayService {
  ChatTeileRelay() : super(_UnbenutzterRef());

  /// Die Zeilen, die der nächste Abruf liefert (ALLE - der Bildschirm
  /// filtert selbst nach Absender, genau das wird geprüft).
  final List<RelayMessage> wartend = <RelayMessage>[];

  /// Soll das Speichern scheitern (der Bildschirm fällt dann auf die
  /// lokale Warteschlange zurück)?
  bool speichernWirft = false;

  /// Was wurde gespeichert?
  final List<({String peerId, String text, String kind})> gespeichert =
      <({String peerId, String text, String kind})>[];

  @override
  Future<List<RelayMessage>> fetchPending({
    String? from,
    bool ack = true,
  }) async {
    return List<RelayMessage>.from(wartend);
  }

  @override
  Future<void> storeText({
    required String peerId,
    required String text,
    String kind = 'text',
  }) async {
    if (speichernWirft) throw StateError('Relay nicht erreichbar');
    gespeichert.add((peerId: peerId, text: text, kind: kind));
  }
}

/// Der Audio-Player als Hand-Attrappe.
///
/// DER GRUND: just_audio braucht ein Gerät. Hier gibt der Test die
/// Dauer vor und schiebt die Ereignisse (Position, "zu Ende") selbst -
/// nur so lässt sich die Wiedergabe einer Sprachnachricht bis zum Ende
/// durchspielen.
class ChatTeileAudioSpieler extends AudioPlayerPlatform {
  ChatTeileAudioSpieler() : super('chat-teile-player');

  /// Die Dauer, die das Laden meldet.
  Duration dauer = const Duration(seconds: 2);

  /// Soll das Laden scheitern (die Nachricht ist nicht abspielbar)?
  bool ladefehler = false;

  /// Die aufgezeichneten Aufrufe (zum Nachprüfen).
  final List<String> auftrufe = <String>[];

  final StreamController<PlaybackEventMessage> _ereignisse =
      StreamController<PlaybackEventMessage>.broadcast();

  PlaybackEventMessage _meldung(
    ProcessingStateMessage zustand, {
    Duration position = Duration.zero,
  }) => PlaybackEventMessage(
    processingState: zustand,
    updateTime: DateTime.now(),
    updatePosition: position,
    bufferedPosition: position,
    duration: dauer,
    icyMetadata: null,
    currentIndex: null,
    androidAudioSessionId: null,
  );

  /// Meldet eine Position (die Balken rücken vor).
  void position(Duration p) =>
      _ereignisse.add(_meldung(ProcessingStateMessage.ready, position: p));

  /// Meldet das Ende der Wiedergabe.
  void fertig() => _ereignisse.add(
    _meldung(ProcessingStateMessage.completed, position: dauer),
  );

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream =>
      _ereignisse.stream;

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    auftrufe.add('load');
    if (ladefehler) throw Exception('Die Datei ist nicht abspielbar');
    // WICHTIG: just_audio wartet nach dem Laden darauf, dass der
    // Zustand "loading" verlässt - OHNE dieses Ereignis bliebe das
    // Laden für immer hängen.
    _ereignisse.add(_meldung(ProcessingStateMessage.ready));
    return LoadResponse(duration: dauer);
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    auftrufe.add('play');
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    auftrufe.add('pause');
    return PauseResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async => SetSkipSilenceResponse();

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse();

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async => SetShuffleModeResponse();

  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    // WICHTIG: Der Strom wird GESCHLOSSEN. Bleibt er offen, wirft das
    // Schließen der just_audio-Subjects ("cannot close the subject
    // while items are being added") - und dieser Fehler würde jeden
    // Test scheitern lassen, der eine Wiedergabe beendet.
    await _ereignisse.close();
    return DisposeResponse();
  }
}

/// Der Werk-Schrank für die Audio-Player: liefert je Player einen
/// eigenen [ChatTeileAudioSpieler] und merkt sich alle.
///
/// [dauer] und [ladefehler] gelten für jeden neu erzeugten Spieler -
/// sie müssen VOR dem ersten Tap gesetzt sein (der Player entsteht
/// beim ersten Tippen auf "Abspielen").
class ChatTeileAudioWerk extends JustAudioPlatform {
  ChatTeileAudioWerk({
    this.dauer = const Duration(seconds: 2),
    this.ladefehler = false,
  });

  /// Die Dauer, die das Laden jedes Spielers meldet.
  Duration dauer;

  /// Soll das Laden jedes Spielers scheitern?
  bool ladefehler;

  /// Alle Spieler in der Reihenfolge ihrer Erzeugung.
  final List<ChatTeileAudioSpieler> spieler = <ChatTeileAudioSpieler>[];

  /// Der zuletzt erzeugte Spieler.
  ChatTeileAudioSpieler get letzter => spieler.last;

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) async => DisposeAllPlayersResponse();

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async => DisposePlayerResponse();

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final s = ChatTeileAudioSpieler()
      ..dauer = dauer
      ..ladefehler = ladefehler;
    spieler.add(s);
    return s;
  }
}

/// Der Kanal von audio_session (just_audio fragt ihn beim Abspielen).
///
/// DER GRUND: just_audio aktiviert vor dem Abspielen die Audio-Session
/// des Geräts. Ohne diesen Ersatz bleibt der Aufruf im Test an einem
/// unbeantworteten Kanal HÄNGEN - das Abspielen käme nie an, und die
/// Sprachnachricht-Blase stünde ewig auf "Anhören".
const MethodChannel audioSessionKanal = MethodChannel(
  'com.ryanheise.audio_session',
);

/// Beantwortet die Audio-Session-Aufrufe ("keine Sonderbehandlung").
void mockAudioSession() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(audioSessionKanal, (anfrage) async {
        switch (anfrage.method) {
          case 'getConfiguration':
            // null heißt: keine Konfiguration vorgeben - just_audio nutzt
            // dann den Ersatz-Wert und geht weiter.
            return null;
          case 'setConfiguration':
            return null;
        }
        return null;
      });
}

/// Die Ereignisse des Aufnahme-Plugins (Start, Pause, Stopp).
void _mockeAufnahmeEreignisse(Object? argumente) {
  if (argumente is! Map) return;
  final id = argumente['recorderId'];
  if (id is! String || id.isEmpty) return;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler('com.llfbandit.record/events/$id', (
        nachricht,
      ) async {
        final aufruf = const StandardMethodCodec().decodeMethodCall(nachricht);
        if (aufruf.method == 'listen' || aufruf.method == 'cancel') {
          return const StandardMethodCodec().encodeSuccessEnvelope(null);
        }
        return null;
      });
}

/// Der Ersatz für das Aufnahme-Plugin mit Sonderverhalten.
///
/// DER GRUND: Die Fehlerfälle (Stoppen scheitert, Starten scheitert,
/// Starten dauert) lassen sich mit dem Standard-Ersatz nicht stellen -
/// hier bestimmt der Test, welche Methode wie antwortet. Die aufge-
/// zeichneten Methoden machen sichtbar, was passiert ist.
void mockAufnahmeSonder({
  bool erlaubt = true,
  bool stopWirft = false,
  bool startWirft = false,
  bool pauseWirft = false,
  bool startMitVerzoegerung = false,
  bool stopMitVerzoegerung = false,
  String? dateiBeimStoppen,
  List<String>? protokoll,
}) {
  aufnahmeLaeuft = false;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(aufnahmeKanal, (anfrage) async {
        protokoll?.add(anfrage.method);
        switch (anfrage.method) {
          case 'hasPermission':
            return erlaubt;
          case 'create':
            _mockeAufnahmeEreignisse(anfrage.arguments);
            return null;
          case 'isRecording':
            return aufnahmeLaeuft;
          case 'isPaused':
            return false;
          case 'isEncoderSupported':
            return true;
          case 'getAmplitude':
            return <String, dynamic>{'current': -20.0, 'max': -10.0};
          case 'start':
            if (startWirft) {
              throw PlatformException(code: 'start', message: 'Start kaputt');
            }
            if (startMitVerzoegerung) {
              // Ein echtes Zögern: der Nutzer geht in dieser Zeit zurück.
              await Future<void>.delayed(const Duration(milliseconds: 200));
            }
            aufnahmeLaeuft = true;
            return null;
          case 'resume':
            aufnahmeLaeuft = true;
            return null;
          case 'pause':
            if (pauseWirft) {
              throw PlatformException(code: 'pause', message: 'Pause kaputt');
            }
            return null;
          case 'cancel':
          case 'dispose':
            aufnahmeLaeuft = false;
            return null;
          case 'stop':
            aufnahmeLaeuft = false;
            if (stopWirft) {
              throw PlatformException(code: 'stop', message: 'Stop kaputt');
            }
            if (stopMitVerzoegerung) {
              // Ein echtes Zögern: der Nutzer geht in dieser Zeit zurück.
              await Future<void>.delayed(const Duration(milliseconds: 200));
            }
            return dateiBeimStoppen ??
                '${Directory.systemTemp.path}/thesia_test_aufnahme.m4a';
        }
        return null;
      });
}

/// Ein Chat mit Partner und Nachrichten - fertig für den Bildschirm.
({ChatService service, ChatNotifier notifier, Match match}) chatTeileChat({
  bool serverFunke = false,
  String serverId = '7',
  String partnerName = 'Mira',
  List<String> partnerInteressen = const <String>[],
  String? vorstellung,
  String? tonDerVorstellung,
  int anzahl = 0,
}) {
  final service = ChatService();
  final partner = UserProfile(
    id: 'partner-1',
    name: partnerName,
    bio: '',
    birthDate: DateTime.now().subtract(const Duration(days: 24 * 365)),
    interests: partnerInteressen,
    introText: vorstellung ?? '',
    introAudioPath: tonDerVorstellung,
  );
  final match = serverFunke
      ? service.restoreServerMatch(serverId, partner, DateTime.now())!
      : service.createMatch(partner);
  for (var i = 0; i < anzahl; i++) {
    service.addMessage(
      match.id,
      Message(
        id: 'm_$i',
        senderId: i.isEven ? 'partner-1' : 'ich',
        receiverId: i.isEven ? 'ich' : 'partner-1',
        text: 'Nachricht $i',
        timestamp: DateTime.now(),
      ),
    );
  }
  return (service: service, notifier: ChatNotifier(service), match: match);
}

/// Fügt eine Nachricht direkt in den Verlauf ein.
void chatTeileNachricht(
  ChatNotifier notifier,
  Match match, {
  required String id,
  required String text,
  MessageType type = MessageType.text,
  String senderId = 'partner-1',
  String? mediaUrl,
  bool viewOnce = false,
  int durationSeconds = 0,
  DateTime? zeit,
}) {
  notifier.addMessage(
    match.id,
    Message(
      id: id,
      senderId: senderId,
      receiverId: senderId == 'ich' ? 'partner-1' : 'ich',
      text: text,
      timestamp: zeit ?? DateTime.now(),
      type: type,
      mediaUrl: mediaUrl,
      viewOnce: viewOnce,
      durationSeconds: durationSeconds,
    ),
  );
}

/// Der Server-Funke, den die Ersatz-Server-RPC liefert.
Map<String, dynamic> chatTeileServerFunke({
  int matchId = 7,
  String kind = 'spark',
}) {
  return <String, dynamic>{
    'matchId': matchId,
    'status': 'active',
    'kind': kind,
    'createdAt': DateTime.now().toIso8601String(),
    'profile': <String, dynamic>{
      'id': 'partner-1',
      'name': 'Mira',
      'bio': 'Liest gern',
    },
  };
}

/// Das Ergebnis eines Test-Aufbaus.
class ChatTeileAufbau {
  ChatTeileAufbau({
    required this.notifier,
    required this.match,
    required this.p2p,
    required this.relay,
    required this.audio,
    required this.router,
  });

  final ChatNotifier notifier;
  final Match match;
  final ChatTeileP2p p2p;
  final ChatTeileRelay relay;
  final ChatTeileAudioWerk audio;
  final GoRouter router;
}

/// Der Stimmungs-Dienst braucht einen Client - ohne ihn scheitert der
/// Aufbau des Bildschirms.
late supabase.SupabaseClient chatTeileMoodClient;

/// Baut den Chat-Bildschirm MIT Router und Attrappen auf.
///
/// [mitStartSeite] legt eine Seite unter den Chat - der "Zurück"-Knopf
/// des Bildschirms kann dann auf die Seite davor springen.
Future<ChatTeileAufbau> chatTeilePump(
  WidgetTester tester, {
  required ChatNotifier notifier,
  required Match match,
  Map<String, dynamic> settings = const <String, dynamic>{},
  bool mitStartSeite = false,
  UserProfile? profil,
  Duration audioDauer = const Duration(seconds: 2),
  bool audioLadefehler = false,
  double breite = 430,
}) async {
  await tester.binding.setSurfaceSize(Size(breite, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final speicher = TestSpeicher();
  // Der Hinweis auf den Chat-Hintergrund kommt beim ersten Chat - im
  // Test stört er nur, also ist er als "gesehen" markiert.
  await speicher.saveString(
    AppConstants.prefsSettingsKey,
    jsonEncode(<String, dynamic>{'chatBackgroundSeen': true, ...settings}),
  );

  final p2p = ChatTeileP2p(
    WebRTCService(EncryptionService()),
    PreKeyService(EncryptionService()),
  );
  final relay = ChatTeileRelay();
  final audio = ChatTeileAudioWerk(
    dauer: audioDauer,
    ladefehler: audioLadefehler,
  );
  JustAudioPlatform.instance = audio;

  final router = GoRouter(
    initialLocation: mitStartSeite ? '/start' : '/chat/${match.id}',
    routes: <RouteBase>[
      GoRoute(
        path: '/start',
        builder: (ctx, state) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => ctx.push('/chat/${match.id}'),
              child: const Text('Startseite'),
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/chat/:matchId',
        builder: (ctx, state) =>
            ChatDetailScreen(matchId: state.pathParameters['matchId']!),
      ),
      // DIE PLATZHALTER: Der Bildschirm navigiert zu den Fragen, zum
      // Profil, ins Quiz und zur Funken-Liste. Die Fragensammlung gibt
      // eine Frage ZURÜCK - genau das prüft ein Test.
      GoRoute(
        path: '/spice/:matchId',
        builder: (ctx, state) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => GoRouter.of(ctx).pop('Welche Farbe magst du?'),
              child: const Text('Frage waehlen'),
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/profile/:userId',
        builder: (ctx, state) => const Scaffold(body: Text('Profil')),
      ),
      GoRoute(
        path: '/quiz/:matchId',
        builder: (ctx, state) => const Scaffold(body: Text('Quiz')),
      ),
      GoRoute(
        path: '/interessen',
        builder: (ctx, state) => const Scaffold(body: Text('Interessen')),
      ),
      GoRoute(
        path: '/safety-center',
        builder: (ctx, state) =>
            const Scaffold(body: Text('Sicherheitscenter')),
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        localStorageProvider.overrideWithValue(speicher),
        secureProfileStoreProvider.overrideWithValue(TestKeystore()),
        profileProvider.overrideWith((ref) {
          final notifier = ProfileNotifier(speicher, TestKeystore());
          notifier.setProfile(
            profil ??
                UserProfile(
                  id: 'ich',
                  name: 'Lena',
                  bio: 'Hallo',
                  birthDate: DateTime(1995, 6, 1),
                ),
          );
          return notifier;
        }),
        moodServiceProvider.overrideWithValue(MoodService(chatTeileMoodClient)),
        chatProvider.overrideWith((ref) => notifier),
        p2pChatServiceProvider.overrideWith((ref) {
          ref.onDispose(p2p.dispose);
          return p2p;
        }),
        relayServiceProvider.overrideWith((ref) => relay),
      ],
      child: MaterialApp.router(
        theme: ThemeData(useMaterial3: true),
        routerConfig: router,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  // Die ECHTE Ereignisschleife: der Bootstrap liest Hive-Boxen und
  // spricht den Ersatz-Server an - beides braucht Umdrehungen außerhalb
  // der Test-Uhr.
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return ChatTeileAufbau(
    notifier: notifier,
    match: match,
    p2p: p2p,
    relay: relay,
    audio: audio,
    router: router,
  );
}

/// Gibt der echten Ereignisschleife Zeit (Datei-Arbeit, Ersatz-Server).
Future<void> chatTeileEchteZeit(WidgetTester tester, {int runden = 4}) async {
  for (var i = 0; i < runden; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// Wartet begrenzt, bis [weiter] zutrifft - nicht auf die Zeit.
///
/// DER GRUND: Feste Wartezeiten sind unter Volllast (voller CI-Lauf)
/// zu knapp - die Sendekette und die Ersatz-Arbeiten brauchen dann
/// länger als kalkuliert und der Test schaut zu früh nach (Zeit-Flake).
Future<void> chatTeileWarteBis(
  WidgetTester tester,
  bool Function() weiter, {
  String? was,
}) async {
  for (var i = 0; i < 100; i++) {
    if (weiter()) break;
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump(const Duration(milliseconds: 100));
  }
  // Der letzte Zustand muss noch gezeichnet sein - sonst findet der
  // Finder das gerade erschienene Widget nicht.
  await tester.pump();
  if (!weiter()) {
    fail(
      '${was ?? 'Das Erwartete'} ist innerhalb der Wartezeit nicht '
      'eingetreten.',
    );
  }
}

/// Wartet begrenzt, bis [finder] sichtbar ist.
Future<void> chatTeileWarteAuf(
  WidgetTester tester,
  Finder finder, {
  String? was,
}) async {
  await chatTeileWarteBis(
    tester,
    () => finder.evaluate().isNotEmpty,
    was: was ?? 'Das Gesuchte',
  );
}

/// Räumt auf: der Bildschirm weg, die Timer abgelaufen.
///
/// DER GRUND: Die Sprachwiedergabe lässt einen Positions-Timer laufen,
/// der Bildschirm den Relay-Timer - beide ticken nach dem Unmount noch
/// einmal und melden sonst "a Timer is still pending".
Future<void> chatTeileAufraeumen(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await chatTeileEchteZeit(tester, runden: 2);
  await tester.pump(const Duration(seconds: 30));
}

/// Tippt einen Text über die eigene Tastatur des Chats.
Future<void> chatTeileTippeText(WidgetTester tester, String text) async {
  await tester.tap(find.byType(TextField));
  await tester.pumpAndSettle();
  for (final zeichen in text.split('')) {
    await tester.tap(find.text(zeichen).first);
    await tester.pump();
  }
}

/// Öffnet das "mehr"-Menü des Chats.
Future<void> chatTeileMenue(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.more_vert));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

/// Tippt einen Menüpunkt an (das Menü ist lang - heranschieben!).
Future<void> chatTeileMenuePunkt(WidgetTester tester, String key) async {
  final eintrag = find.text(L10n.tWithoutContext(key)).last;
  await tester.ensureVisible(eintrag);
  await tester.pump();
  await tester.tap(eintrag);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}
