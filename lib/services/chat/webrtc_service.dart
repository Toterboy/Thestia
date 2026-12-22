import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/nachrichtenteilung.dart';
import 'package:thestia/services/chat/protokoll_version.dart';
import 'package:thestia/services/chat/signal_envelope.dart';
import 'package:thestia/utils/security/cert_pinning.dart';
import 'package:thestia/utils/common/best_effort.dart';
import 'package:thestia/utils/common/json_leser.dart';
import 'package:thestia/utils/common/app_log.dart';

// Der Dienst ist nach Themen geteilt (Grenze: 1000 Zeilen, siehe
// test/code_datei_groessen_test.dart). Jeder Teil ist ein Mixin über
// [WebRtcBasis] - warum Mixins und keine Erweiterungen: eine Erweiterung
// ist statisch gebunden, eine Test-Attrappe könnte eine ueberschriebene
// Methode dann nie erreichen. Ein Mixin lässt die Methode eine Methode.
part 'parts/webrtc_datenkanal.dart';
part 'parts/webrtc_ice_config.dart';
part 'parts/webrtc_signaling.dart';

/// Die gemeinsame Grundlage der Teile: Felder, Ströme, Meldungen.
///
/// DER WEG (01.12.2026): Die Teile des Dienstes sind Mixins über diese
/// Klasse. So greifen sie auf dieselben Felder zu, ohne dass sich die
/// Schnittstelle von [WebRTCService] ändert - die Aufrufer merken von
/// der Teilung nichts.
abstract class WebRtcBasis {
  RTCPeerConnection? _peerConnection;
  RTCDataChannel? _dataChannel;
  final EncryptionService _encryptionService;
  final http.Client _httpClient;
  final StreamController<String> _incomingMessageController =
      StreamController<String>.broadcast();
  final StreamController<
    ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
  >
  _incomingBinaryController =
      StreamController<
        ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
      >.broadcast();

  /// Kontroll-Kanal (Anruf-Signaling): entschlüsselte JSON-Payloads, die mit
  /// dem Präfix [controlPrefix] gesendet wurden. Landet NICHT im normalen
  /// Chat-Verlauf (kein Vermischen von Steuerung und Inhalt).
  final StreamController<Map<String, dynamic>> _controlController =
      StreamController<Map<String, dynamic>>.broadcast();

  /// Kontroll-Audio-Kanal: Sprachpakete eines Anrufs (contentType audio/call).
  /// Ebenfalls E2E-verschlüsselt und vom normalen Chat getrennt.
  final StreamController<
    ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
  >
  _controlAudioController =
      StreamController<
        ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
      >.broadcast();

  /// Wake-up-Signal für den Relay-Fallback: Nach relay_store pingt der
  /// Sender über den ohnehin bestehenden Signaling-Kanal, damit der
  /// Empfänger sofort abholt statt aufs Polling zu warten. Ein reiner
  /// void-Stream (kein Inhalt im Chat, keine Metadaten beim Server).
  final StreamController<void> _relayPingController =
      StreamController<void>.broadcast();

  /// Stream der Relay-Wake-up-Pings.
  Stream<void> get relayPing => _relayPingController.stream;

  final StreamController<RTCDataChannelState> _connectionStateController =
      StreamController<RTCDataChannelState>.broadcast();
  final StreamController<RTCIceConnectionState> _iceConnectionStateController =
      StreamController<RTCIceConnectionState>.broadcast();

  /// Signal-Kanäle (07.12.2026): pro Paar EIN Kanal, alle bleiben offen,
  /// solange die App im Vordergrund ist ("P2P soll immer dann laufen,
  /// wenn eine Person im Chat eines anderen ist ... sie muss nicht im
  /// Chat sein"). Der AKTIVE Partner steht in [_currentPeerId].
  final Map<String, RealtimeChannel> _signalingKanaele = {};

  /// Sichert, dass der Signal-Kanal eines Paars offen ist (Signal-Teil).
  ///
  /// Beim Präsenz-Aufbau wird nicht gewartet: der Kanal wird im
  /// Hintergrund offen, kein Zeitgeber bleibt stehen (wichtig für
  /// Tests und für das schnelle Nachziehen vieler Kanäle).
  Future<void> _kanalSichern(
    String myUserId,
    String peerId, {
    bool praesenz = false,
  });

  /// Erneuert die Realtime-Anmeldung mit dem aktuellen JWT (Signal-Teil).
  Future<void> _realtimeAuthErneuern();

  /// Ein laufender Anruf (Ton/Video) - die 5-Sekunden-Unterbrechung
  /// beim Minimieren macht vor Anrufen Halt (Betreiberwunsch 07.12.2026:
  /// "P2P soll funktionieren, wenn telefoniert wird").
  bool anrufAktiv = false;

  String? _myUserId;
  String? _currentPeerId;

  /// Darf eine Verbindung DIESES Peers angenommen werden (Audit 4, H4)?
  ///
  /// Der Auto-Accept-Pfad nahm Angebote JEDER Kanal-Partner an - auch
  /// von blockierten oder beendeten Matches, solange der Kanal noch
  /// offen war (Presence hält ihn). Von außen gesetzt (Provider):
  /// geprüft wird die LOKALE Beziehungs-Liste (auch QR-Kontakte, die
  /// nur lokal existieren). Null = keine Prüfung (andere P2P-Instanzen).
  bool Function(String peerId)? peerErlaubt;

  /// Der aktuell VERBUNDENE Partner (Audit 4, H3).
  ///
  /// Outbox-Flush und Eingangs-Zuordnung brauchen den echten Partner
  /// der offenen Verbindung - nicht den, der zuletzt als Ziel feststand.
  /// Ohne diesen Blick verliefen Nachrichten für einen Partner in den
  /// Chat eines anderen (Auto-Accept ohne connect()).
  String? get currentPeerId => _currentPeerId;
  bool _isConnected = false;

  /// True, wenn ein Signaling-Kanal referenziert ist (keine Aussage über
  /// dessen Realtime-Status - ein toter Kanal wird beim nächsten
  /// [connect] ersetzt).
  bool get hasSignalingChannel => _signalingKanaele.isNotEmpty;

  /// Zuletzt gesehenes Offer-SDP (Duplikat-Schutz: Realtime liefert
  /// mindestens einmal aus; identische Wiederholungen starten den
  /// Handshake nicht neu).
  String? _lastOfferSdp;

  /// Start des letzten Offer-Handshakes je Peer (Audit 4, L-10).
  ///
  /// Jedes abweichende Offer riss die PeerConnection auf und baute sie
  /// neu (inkl. ice-config-Abruf) - ein Match konnte damit CPU, Akku
  /// und Datenvolumen des Gegenübers treiben. Gedrosselt wird je Peer.
  final Map<String, DateTime> _letzteOfferStart = {};

  /// True, sobald eine Remote-Description gesetzt wurde. Nach dem ersten
  /// Offer/Answer-Austausch werden weitere ignoriert (Härtung gegen
  /// Signaling-Kaperung; keine Renegotiation in dieser Architektur).
  bool _remoteDescriptionSet = false;

  /// Serialisierte Signaling-Verarbeitung: Broadcast-Events werden in
  /// einer Queue abgelegt und STRENG NACHEINANDER verarbeitet. Vorher
  /// lief handleOffer (incl. ice-config-HTTP-Call und PC-Aufbau) parallel
  /// zum Eintreffen der ICE-Kandidaten - die Kandidaten trafen auf ein
  /// noch nicht existierendes/noch nicht konfiguriertes PeerConnection
  /// und gingen VERLOREN -> ICE blieb in "checking" -> keine Verbindung.
  final List<Map<String, dynamic>> _pendingSignals = [];
  bool _drainingSignals = false;

  /// ICE-Backlog: Kandidaten, die VOR der Remote-Description eintreffen,
  /// werden gepuffert (statt sie zu verlieren) und nach
  /// setRemoteDescription nachgereicht.
  final List<RTCIceCandidate> _candidateBacklog = [];

  /// HTTP-Client MIT Zertifikat-Pinning für ice-config und das
  /// Signaling-Broadcast (Audit: beide Endpunkte laufen gegen denselben
  /// Supabase-Host wie der ApiClient - derselbe Pin-Schutz gilt).
  WebRtcBasis(this._encryptionService, {http.Client? httpClient})
    : _httpClient = httpClient ?? _buildPinnedClient();

  static http.Client _buildPinnedClient() {
    if (kIsWeb) {
      // Web kann kein dart:io-Pinning (siehe ApiClient).
      return http.Client();
    }
    return IOClient(CertPinning.pinnedHttpClient());
  }

  /// Stream eingehender entschlüsselter Textnachrichten.
  Stream<String> get incomingMessages => _incomingMessageController.stream;

  /// Stream eingehender entschlüsselter Binärdaten (Bilder, Audio).
  Stream<({Uint8List data, String contentType, Map<String, dynamic>? metadata})>
  get incomingBinary => _incomingBinaryController.stream;

  /// Stream entschlüsselter Kontroll-Nachrichten (Anruf-Signaling).
  Stream<Map<String, dynamic>> get callControl => _controlController.stream;

  /// Stream entschlüsselter Anruf-Sprachpakete.
  Stream<({Uint8List data, String contentType, Map<String, dynamic>? metadata})>
  get callAudio => _controlAudioController.stream;

  /// Stream des DataChannel-Verbindungsstatus.
  Stream<RTCDataChannelState> get connectionState =>
      _connectionStateController.stream;

  /// Stream des ICE-Verbindungsstatus.
  Stream<RTCIceConnectionState> get iceConnectionState =>
      _iceConnectionStateController.stream;

  /// Die Probleme, die beim Verbindungsaufbau auftreten.
  ///
  /// WARUM (06.11.2026): Die internen Meldungen gingen nur in den
  /// Debug-Log. Im Store-Build (dem, in dem der Betreiber testet) war
  /// damit nicht zu sehen, WORAN der P2P-Aufbau scheiterte. Der Chat
  /// zeigt jetzt den letzten Eintrag in seiner Diagnosezeile - im
  /// Debug- UND im Release-Build.
  ///
  /// Die Texte enthalten keine personenbezogenen Daten (keine
  /// User-IDs, keine SDPs). Ausnahmen stehen deshalb nicht im Text,
  /// sondern nur ihr Typ - der Text landet in der Oberfläche.
  final StreamController<String> _problemController =
      StreamController<String>.broadcast();

  Stream<String> get problems => _problemController.stream;

  /// Meldet ein Problem: in den Debug-Log UND für die Diagnosezeile.
  ///
  /// [text] ist für Menschen lesbar und darf KEINE
  /// personenbezogenen Daten enthalten. [fehler] wird nur als Typ
  /// genannt (der Text kännte eine User-ID enthalten).
  void _melde(String text, [Object? fehler]) {
    final typ = fehler == null ? '' : ' (${fehler.runtimeType})';
    appLog('[WebRTC] $text$typ');
    if (!_problemController.isClosed) {
      _problemController.add(text);
    }
  }

  /// Der LETZTE ICE-Zustand - auch für einen Aufrufer, der erst nach
  /// dem Zustandswechsel zuhört.
  ///
  /// WARUM (06.11.2026): Der ICE-Zustand lief über einen Broadcast-
  /// Stream. Ein Broadcast-Stream wiederholt nichts: wer sich später
  /// anmeldet, bekommt den letzten Zustand nicht mehr zu sehen. Die
  /// Diagnosezeile im Chat zeigte deshalb dauerhaft "-", obwohl der
  /// Zustand "checking" war - der Betreiber hatte keine Anhalts-
  /// punkte.
  RTCIceConnectionState? get lastIceConnectionState => _lastIceState;

  RTCIceConnectionState? _lastIceState;

  bool get isConnected => _isConnected;

  /// True, wenn der DataChannel offen und sendebereit ist (v0.9.1:
  /// Anruf-Invite wartet hierauf statt sofort zu scheitern).
  bool get isDataChannelOpen =>
      _dataChannel?.state == RTCDataChannelState.RTCDataChannelOpen;

  // =========================================================================
  // Die Naht zwischen den Teilen
  //
  // Diese Methoden leben in den Mixins, werden aber aus ANDEREN Teilen
  // gerufen. Ein Mixin sieht nur, was seine Grundlage kennt - deshalb
  // stehen sie hier als Zusage. Die Umsetzung liegt in parts/.
  // =========================================================================

  /// Lädt die ICE-Konfiguration (Teil: webrtc_ice_config.dart).
  Future<List<Map<String, dynamic>>> resolveIceServers();

  /// Sendet eine Signaling-Nachricht (Teil: webrtc_signaling.dart).
  Future<void> _sendSignaling(Map<String, dynamic> message);

  /// Baut die PeerConnection (Teil: webrtc_datenkanal.dart).
  Future<void> _createPeerConnection();

  /// Baut den Datenkanal (Teil: webrtc_datenkanal.dart).
  Future<void> _createDataChannel();

  /// Hängt die Handler eines Datenkanals an (Teil: webrtc_datenkanal.dart).
  void _setupDataChannel(RTCDataChannel channel);
}

/// Service für WebRTC Peer-to-Peer Verbindungen.
///
/// Signaling läuft jetzt über Supabase Realtime (Broadcast-Kanal) —
/// kein eigener Signaling-WebSocket-Server mehr nötig.
///
/// ICE: Die ice-config Edge Function liefert STUN/TURN-Server dynamisch
/// (H-03). Bei Nichterreichbarkeit greift eine statische EU-STUN-Fallback-
/// Liste (kein Google). TURN wird nicht benötigt, weil STUN für
/// IP-Ermittlung in den meisten Fällen reicht.
class WebRTCService extends WebRtcBasis
    with WebRtcIceConfig, WebRtcSignaling, WebRtcDatenkanal {
  WebRTCService(super.encryptionService, {super.httpClient});

  // =========================================================================
  // Statische Konstanten und Funktionen
  //
  // WARUM HIER: Statische Member werden nicht vererbt. Die Tests rufen
  // sie als `WebRTCService.parseIceConfig(...)` usw. auf - das geht nur,
  // wenn sie in dieser Klasse selbst stehen. Die Teile rufen sie von
  // hier (qualifiziert).
  // =========================================================================

  static const String _dataChannelLabel = 'blind-date-chat';

  /// Der Test-Haken: einen eigenen Peer-Connection-Hersteller einsetzen.
  ///
  /// DER GRUND (20.11.2026): `createPeerConnection()` aus flutter_webrtc
  /// braucht die native Schicht - im Test gibt es sie nicht. Die komplette
  /// Verbindungs- und Nachrichtenlogik des Dienstes war dadurch
  /// untestbar. Der Test schiebt hier eine Attrappe hinein; in der App
  /// bleibt dieser Wert `null` und es wird die echte Verbindung gebaut.
  @visibleForTesting
  static Future<RTCPeerConnection> Function(Map<String, dynamic> config)?
  peerConnectionFactory;

  /// ICE-Fallback (NUR EU, KEIN Google), falls die ice-config Edge
  /// Function nicht erreichbar ist.
  ///
  /// BETREIBER-ENTSCHEIDUNG: Kein TURN (keine laufenden Abos/Kosten).
  /// Konsequenz: Hinter symmetrischen NATs/strikten Firewalls (z. B.
  /// Unternehmensnetze) kommt ggf. keine direkte P2P-Verbindung zustande.
  /// Insbesondere MOBILFUNK (CGNAT) scheitert damit aktuell regelmäßig -
  /// Nutzer-Hinweis: random.errorConnectTimeout. Falls später TURN
  /// gewünscht ist: ice-config Edge Function um kurzlebige TURN-REST-
  /// Credentials erweitern (siehe Git-Historie).
  ///
  /// DER WEG (16.11.2026): Die Liste kommt aus dem **Build**
  /// (`ICE_FALLBACK_URLS`). Ist der Wert leer, werden **keine**
  /// öffentlichen STUN-Server angefragt - das ist der Zustand, wenn
  /// Thestia einen eigenen TURN-Server betreibt: dann soll die
  /// öffentliche IP-Adresse niemand fremdes sehen. Anleitung:
  /// `docs/technik/TURN-SERVER.md`.
  static final List<Map<String, dynamic>> _fallbackIceServers =
      parseIceFallbackUrls(
        const String.fromEnvironment(
          'ICE_FALLBACK_URLS',
          defaultValue:
              'stun:stun.nextcloud.com:443,stun:stun.miwifi.com:3478,'
              'stun:stun.voipgate.com:3478,stun:stun.voipstunt.com:3478',
        ),
      );

  /// Zerlegt die Build-Liste der ICE-Ersatzserver.
  ///
  /// Leer (oder nur Leerzeichen) -> **keine** Ersatzserver: der Aufbau
  /// nutzt dann ausschließlich die Konfiguration der Edge Function.
  @visibleForTesting
  static List<Map<String, dynamic>> parseIceFallbackUrls(String raw) {
    return raw
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .map((e) => <String, dynamic>{'urls': e})
        .toList();
  }

  /// Präfix für Steuerungsnachrichten im verschlüsselten Textkanal.
  static const String controlPrefix = 'CALL:';

  /// ContentType für Sprachpakete eines Anrufs.
  static const String callAudioContentType = 'audio/call';

  /// Obergrenze für SDP in Signaling-Nachrichten (DoS-Schutz, Audit S4).
  static const int _maxSdpBytes = 64 * 1024;

  /// Parst die ice-config-Antwort (reine Funktion, testbar).
  @visibleForTesting
  static List<Map<String, dynamic>> parseIceConfig(String body) {
    final json = jsonDecode(body) as Map<String, dynamic>;
    final servers = (json['iceServers'] as List?)
        ?.whereType<Map<String, dynamic>>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (servers == null || servers.isEmpty) {
      throw StateError('ice-config ohne iceServers');
    }
    return servers;
  }

  /// Liest die TTL (Sekunden) aus der ice-config-Antwort (Default 3600).
  static int _extractTtl(String body) {
    try {
      final json = jsonDecode(body) as Map<String, dynamic>;
      return intOf(json, ['ttlSeconds']) ?? 3600;
    } catch (_) {
      return 3600;
    }
  }

  /// Die tatsächliche Cache-Frist: die kürzere aus der Antwort-TTL und
  /// der Restlaufzeit der TURN-Credentials.
  ///
  /// DER GRUND (Audit 16.11.2026): TURN-Credentials sind kurzlebig
  /// (coturn-REST: "Ablaufzeit:Id" als Benutzername). Liegt die
  /// Cache-Frist darüber, hält der Client abgelaufene Credentials -
  /// der Relay-Server weist sie zurück und der Anruf scheitert
  /// (obwohl eine neue Konfiguration abrufbar wäre). Deshalb wird die
  /// Frist auf die kürzere der beiden gesetzt (mit 60 s Reserve).
  ///
  /// Öffentlich, damit der Test sie prüfen kann (reine Funktion).
  static int effectiveTtl(
    String body,
    List<Map<String, dynamic>> servers, {
    DateTime? now,
  }) {
    final ttl = _extractTtl(body);
    final zeitpunkt = now ?? DateTime.now();
    var rest = ttl;
    for (final server in servers) {
      final username = server['username'];
      if (username is! String) continue;
      // Format des coturn-REST-Verfahrens: "<Ablaufzeit>:<Kennung>"
      final teile = username.split(':');
      if (teile.length < 2) continue;
      final ablauf = int.tryParse(teile.first);
      if (ablauf == null) continue;
      final sekunden = ablauf - zeitpunkt.millisecondsSinceEpoch ~/ 1000 - 60;
      if (sekunden < rest) rest = sekunden;
    }
    return rest < 60 ? 60 : rest;
  }

  /// Leitet die Funktions-Basis-URL aus der REST-URL ab (reine Funktion,
  /// testbar): Der 401-Fix entfernt das `/rest/v1`-Suffix, damit der Call
  /// den Function-Pfad trifft statt des PostgREST-Pfads.
  @visibleForTesting
  static String deriveFunctionBaseUrl(String restUrl) =>
      restUrl.replaceFirst(RegExp(r'/rest/v1/?$'), '');

  /// UTF-8-Länge eines Strings (für Größenlimits).
  static int utf8Length(String s) => utf8.encode(s).length;

  /// Gehört diese Answer zu einem ALTEN Offer?
  ///
  /// Szenario (06.11.2026): Nach einem Retry schließt [retryHandshake]
  /// die alte PeerConnection und erzeugt ein neues Offer. Eine noch
  /// fliegende ALTE Answer traf danach auf die NEUE PeerConnection,
  /// setzte dort die Remote-Description - und die ECHTE neue Answer
  /// wurde verworfen, weil die Remote-Description schon gesetzt war.
  /// Ab dem zweiten Retry war die Verbindung unreparierbar.
  ///
  /// Die Regel: Eine Answer mit einer Generations-Nummer, die nicht zur
  /// aktuellen gehört, ist veraltet. Eine Answer OHNE Nummer kommt von
  /// einer älteren App-Version und wird angenommen (sonst wären Alt-
  /// und Neu-Version nicht miteinander sprechbar).
  @visibleForTesting
  static bool isStaleAnswer(Map<String, dynamic> msg, int currentGeneration) {
    final gen = msg['gen'] as int?;
    return gen != null && gen != currentGeneration;
  }

  /// Obergrenze für DataChannel-Envelopes (DoS-Schutz, Audit S3): Der
  /// Peer ist zwar authentifiziert, kann aber bösartig sein - beliebig
  /// große base64-Payloads/metadata-Maps dürfen den Speicher nicht
  /// sprengen können.
  ///
  /// (Die Grenze selbst steht jetzt in `signal_envelope.dart` - dort
  /// wird der Peer-Payload gelesen.)
  static const int _maxEnvelopeBytes = maxSignalEnvelopeBytes;
}

/// Provider für den WebRTC-Service.
final webRTCServiceProvider = Provider<WebRTCService>((ref) {
  final encryption = ref.watch(encryptionServiceProvider);
  return WebRTCService(encryption);
});
