import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show WidgetsBinding, WidgetsBindingObserver, AppLifecycleState;

import 'package:thestia/models/chat/message.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/services/dating_hour/find_your_match_service.dart'
    show findYourMatchServiceProvider;
import 'package:thestia/services/dating_hour/random_chat_service.dart';
import 'package:thestia/services/chat/message_envelope.dart';
import 'package:thestia/services/chat/p2p_chat_service.dart';
import 'package:thestia/services/chat/relay_poll_backoff.dart';
import 'package:thestia/services/chat/relay_service.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Benachrichtigungs-Hook (vom App-Wurzel-Widget mit WidgetRef verdrahtet,
/// da Ref != WidgetRef). `title` darf null sein (Hook ergänzt den
/// l10n-Fallback-Namen über seinen Kontext).
typedef RelayInboxNotifier = Future<void> Function({
  required int id,
  String? title,
  required String body,
  required String senderId,
});

/// True, wenn die App gerade im Vordergrund ist (Delegation, damit der
/// Inbox-Ticker keine Lifecycle-Imports braucht).
bool appInForeground() {
  final state = WidgetsBinding.instance.lifecycleState;
  return state == null || state == AppLifecycleState.resumed;
}

/// Globaler Relay-Eingang (NUTZERWUNSCH "Ich muss im Chat sein, um
/// Nachrichten zu erhalten"): Solange die App im VORDERGRUND ist, aber
/// KEIN Chat-Screen offen ist, pollt der Eingang das E2E-Relay und
/// verteilt entschlüsselte Nachrichten in die richtige Session
/// (Funken-Match oder aktive Zufallschat-Session). Der Chat-Screen
/// übernimmt, sobald er offen ist (dann ist dieser Poller pausiert).
///
/// Zustellungslogik:
///  - Routierbar (Match-/Session-Zuordnung gelöst) -> chatProvider +
///    Lokal-Benachrichtigung (macht _maybeNotifyMessage) -> ack (löschen).
///  - NICHT routierbar -> NICHT acken: die Zeile bleibt im Relay und
///    wird vom zuständigen Chat-Screen abgeholt (kein Datenverlust).
class GlobalRelayInbox with WidgetsBindingObserver {
  GlobalRelayInbox(this._ref);

  /// WidgetRef (vom App-Wurzel-Widget) - hat dieselbe read-API und bleibt
  /// für die gesamte App-Laufzeit gültig. `dynamic` wegen Ref/WidgetRef-
  /// Trennung in Riverpod.
  // ignore: avoid_dynamic_calls
  final dynamic _ref;
  Timer? _timer;
  bool _busy = false;
  bool _running = false;
  bool _foreground = true;

  /// Gecachte aktive Zufallschat-Session (Session-Lookup nicht pro Tick).
  ({String sessionId, String partnerId})? _activeRandomChat;
  DateTime? _activeRandomChatAt;

  /// Gecachte Server-Funken: Partner-ID -> lokale Match-ID.
  ///
  /// BEFUND (09.11.2026): Nur für die Zuordnung fremder Relay-Zeilen
  /// (siehe [_route]). Der Cache verhindert, dass der RPC bei jedem
  /// Poll-Takt erneut läuft.
  Map<String, String>? _serverMatchLookup;
  DateTime? _serverMatchLookupAt;

  /// Wie lange der Server-Funken-Cache gilt (30 s - wie die Session).
  static const Duration _serverMatchLookupTtl = Duration(seconds: 30);

  /// Poll-Takt: Leerfall UND Fehlerfall strecken das Intervall bis 45 s,
  /// erfolgreiche Zustellung geht sofort auf 6 s zurück. Die Logik
  /// liegt in [RelayPollBackoff] (dort testbar, ohne Widget-Binding).
  final RelayPollBackoff _backoff = RelayPollBackoff();

  static const Duration _sessionCacheTtl = Duration(seconds: 30);

  /// Benachrichtigungs-Hook (wird vom App-Wurzel-Widget gesetzt, da der
  /// Inbox-Pfad kein WidgetRef hat).
  static RelayInboxNotifier? notifier;

  void start() {
    if (_running) return;
    _running = true;
    WidgetsBinding.instance.addObserver(this);
    _foreground = appInForeground();
    _schedule();
    unawaited(_tick());
  }

  void stop() {
    _running = false;
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _timer = null;
  }

  /// Timer neu aufsetzen (Einmal-Timer statt periodic: erlaubt ein
  /// variables Intervall und echtes Pausieren im Hintergrund).
  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (!_running || !_foreground) return;
    _timer = Timer(_backoff.next, () async {
      // SECURITY-AUDIT 08.12.2026 (B3): Auch bei einem Fehler wird
      // neu eingeplant - ein Wurf aus _tick (z. B. Netzwechsel)
      // toetete sonst den appweiten Empfang dauerhaft.
      try {
        await _tick();
      } catch (e) {
        appLog('[RelayInbox] Tick fehlgeschlagen: $e');
      } finally {
        _schedule();
      }
    });
  }

  /// Hintergrund: Timer anhalten. Im Vordergrund mit frischem Intervall
  /// weiter (der Nutzer soll beim Zurückkommen sofort Nachrichten sehen).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (fg == _foreground) return;
    _foreground = fg;
    if (fg) {
      _backoff.reset();
      _schedule();
      unawaited(_tick());
      // PUNKT 9 der Betreiber-Liste (03.12.2026): "P2P auch bei nur
      // Vordergrund-App". Die Verbindung zum letzten Partner wird beim
      // Zurückkommen wiederhergestellt (wenn kein Chat offen ist) - erst
      // dann kommen die Warteschlangen BEIDER Seiten direkt an, statt
      // auf die nächste Chat-Öffnung zu warten.
      unawaited(_stelleP2pWiederHer());
    } else {
      _timer?.cancel();
      _timer = null;
      // PUNKT 9: Im Hintergrund (ohne offenen Chat) trennen - WebRTC
      // kostet dort nur Akku. Die Zustellung übernimmt das Relay, wenn
      // die App zurück ist. Bei offenem Chat entscheidet der Screen
      // selbst (derselbe Zustand wie vor dieser Änderung).
      if (_ref.read(activeChatIdProvider) == null) {
        unawaited(_trenneP2p());
      }
    }
  }

  /// Trennt den P2P-Kanal im Hintergrund (Best effort).
  Future<void> _trenneP2p() async {
    try {
      final dienst = _ref.read(p2pChatServiceProvider) as P2PChatService;
      await dienst.disconnect();
    } catch (e) {
      appLog('[RelayInbox] P2P-Trennung fehlgeschlagen: $e');
    }
  }

  /// Stellt die P2P-Verbindung zum letzten Partner wieder her (nur
  /// Vordergrund, nur ohne offenen Chat - dort verbindet der Screen).
  ///
  /// PUNKT 9: Die Warteschlange des Partners (Bilder, Sprache) und die
  /// eigene lassen sich sonst erst beim nächsten Chat-Öffnen leeren.
  /// Best effort: kein Netz, kein Bundle, kein Peer - dann eben über
  /// Relay, das bleibt der zuverlässige Weg.
  Future<void> _stelleP2pWiederHer() async {
    try {
      if (!appInForeground()) return;
      if (_ref.read(activeChatIdProvider) != null) return;
      if (!SupabaseService.isInitialized) return;
      final dienst = _ref.read(p2pChatServiceProvider) as P2PChatService;
      if (dienst.isConnected) return; // Der Kanal lebt noch.
      final peer = dienst.letzterPeerId;
      final ich = SupabaseService.currentUser?.id;
      if (peer == null || peer.isEmpty || ich == null || ich.isEmpty) {
        return;
      }
      // SECURITY-AUDIT 08.12.2026 (F4): Erst die Block-Liste prüfen -
      // vorher koppelte sich die App beim Zurückkommen bedingungslos
      // wieder an den gerade blockierten Partner an, und seine
      // Nachrichten landeten weiter im Chat.
      // AUDIT 4 (M7): BEIDSEITIG prüfen. Vorher nur "von mir blockiert" -
      // wer MICH blockiert hatte, wurde weiter angesteuert (Dauer-
      // Signalisierung an das Ex-Gegenüber).
      // AUDIT 4 (H3): Und nur mit lokaler Beziehung - ein beendeter
      // Funke wurde sonst nach jedem Resume wieder aufgemacht.
      final treffer = await SupabaseService.client
          .from('blocked_users')
          .select('id')
          .or(
            'and(blocker.eq.$ich,blocked.eq.$peer),'
            'and(blocker.eq.$peer,blocked.eq.$ich)',
          )
          .limit(1)
          .timeout(const Duration(seconds: 8));
      if (treffer.isNotEmpty) return;
      final hatBeziehung = _ref
          .read(chatProvider)
          .any((m) => m.partner.id == peer);
      if (!hatBeziehung) return;
      await dienst.connect(myUserId: ich, peerId: peer);
      appLog('[RelayInbox] P2P zum letzten Partner wieder verbunden.');
    } catch (e) {
      appLog('[RelayInbox] P2P-Wiederverbindung fehlgeschlagen: $e');
    }
  }

  /// Backoff eine Stufe zurücksetzen (Zustellung war erfolgreich).
  void _resetBackoff() {
    if (_backoff.step != 0) {
      _backoff.onDelivered();
      _schedule();
    }
  }

  Future<void> _tick() async {
    if (_busy) return;
    // Nur Vordergrund.
    if (!appInForeground()) return;
    // Chat-Screens pollen selbst (kein Doppel-Acking).
    if (_ref.read(activeChatIdProvider) != null) return;
    if (!SupabaseService.isInitialized) return;
    if (_busy) return;
    _busy = true;
    try {
      // PUNKT 9 (03.12.2026): ZUERST die gepufferten Direkt-Eingänge
      // abholen - die Verbindung blieb im Vordergrund offen, aber kein
      // Chat-Screen hörte zu. Der Partner schickt direkt (ohne
      // Relay-Fallback), diese Eingänge gibt es nur hier.
      await _p2pAbholen();
      // ack: false - der Inbox-Poller ackt SELEKTIV nur routierte Zeilen
      // (sonst würde er Dating-Hour-Zeilen löschen, die ihr Screen noch
      // braucht).
      final pending = await _ref
          .read(relayServiceProvider)
          .fetchPending(ack: false);
      await _handlePending(pending);
    } catch (e) {
      // WICHTIG: auch der Fehlerfall streckt das Intervall. Vorher stand
      // hier nur ein debugPrint, der Backoff-Step blieb 0 - bei totem
      // Netz pollte der Eingang dauerhaft alle 6 s, ohne Leere und ohne
      // Zustellung als Gegenwert. Genau das erzeugte die Dauerlast.
      _backoff.onFailure();
      appLog('[RelayInbox] Poll fehlgeschlagen: $e');
    } finally {
      _busy = false;
    }
  }

  /// Zustellungs-Logik. Wirft absichtlich NICHT - [_tick] und
  /// [debugPollOnce] fangen beide und strecken den Backoff.
  Future<void> _handlePending(List<RelayMessage> pending) async {
    if (pending.isEmpty) {
      // Leer -> eine Stufe langsamer. Ruhezustand kostet fast nichts.
      _backoff.onEmpty();
      return;
    }
    _resetBackoff();
    final acked = <int>[];
    for (final r in pending) {
      final routed = await _route(r);
      if (routed == null) continue; // Unroutierbar: Zeile bleibt liegen.
      // DIE HÜLLE AUSPACKEN (02.12.2026, Betreiber-Fund: im Chat
      // stand "_T2_|m_..._1|t|Bangi Bangi"): Dieser Eingang lieferte
      // den Draht-Text roh - parseEnvelope fehlte hier, obwohl der
      // Chat- und der P2P-Pfad ihn längst ziehen. Der eigentliche
      // Nachrichtentext steht NACH den Trennern; ohne Hülle (alte
      // App) bleibt der Draht unverändert (Fallback im Parser).
      final draht = parseEnvelope(r.text);
      // SECURITY-AUDIT 08.12.2026 (F9): Die Nachrichten-ID kommt vom
      // SENDER - genau wie im Chat-Pfad (chatrelay.dart:63) und im
      // P2P-Pfad. Vorher erzeugte dieser Eingang 'relay_<rowid>':
      // "Für alle gelöscht" suchte dann die Sender-ID und fand nichts
      // (Löschung wirkungslos), und dieselbe Nachricht über Relay UND
      // P2P bekam zwei IDs (Doppel-Bubble - der Dedup greift nur bei
      // gleichen IDs).
      final msgId = draht.fromNewFormat ? draht.id : 'relay_${r.id}';
      final msg = Message(
        id: msgId,
        senderId: r.senderId,
        receiverId: SupabaseService.currentUser?.id ?? '',
        text: draht.text,
        timestamp: r.createdAt,
        type: draht.fromNewFormat
            ? (draht.kind == WireKind.icebreaker
                  ? MessageType.icebreaker
                  : MessageType.text)
            : (r.kind == 'icebreaker'
                  ? MessageType.icebreaker
                  : MessageType.text),
        // DAS ANTWORT-ZIEL (BEFUND 20.12.2026): derselbe Verlust wie im
        // Chat-Relay-Pfad (chatrelay.dart) - die Antwort-Hülle (__T3__)
        // wurde hier verworfen, obwohl parseEnvelope sie liefert.
        replyToId: draht.replyId,
        replyAudioBis: draht.replyBis,
      );
      // Ohne WidgetRef: addMessage ohne ref (kein _maybeNotifyMessage);
      // die Benachrichtigung läuft über den Hook unten.
      _ref.read(chatProvider.notifier).addMessage(routed, msg);
      unawaited(_notifyIncoming(routed, msg));
      acked.add(r.id);
    }
    await _ref.read(relayServiceProvider).ackRows(acked);
  }

  /// Holt die gepufferten Direkt-Eingänge des P2P-Dienstes ab.
  ///
  /// PUNKT 9 (03.12.2026): Die Verbindung bleibt im Vordergrund auch
  /// ohne offenen Chat bestehen. Was der Partner direkt schickt (kein
  /// Relay-Fallback!), landet im Eingangs-Puffer des Dienstes - hier
  /// wird es geroutet, in die Session gelegt und gemeldet, genau wie
  /// die Relay-Zeilen. Sprachnachrichten bleiben im Puffer (die
  /// Datei-Arbeit und die Aufräumung gehören zum Chat-Screen), alles
  /// nicht Zuordenbare ebenso (derselbe Grundsatz wie beim Relay).
  Future<void> _p2pAbholen() async {
    if (!appInForeground()) return;
    if (_ref.read(activeChatIdProvider) != null) return;
    if (!SupabaseService.isInitialized) return;

    final dienst = _ref.read(p2pChatServiceProvider) as P2PChatService;
    final gepuffert = dienst.takeGepufferteEingaenge();
    if (gepuffert.texte.isEmpty && gepuffert.binaer.isEmpty) return;

    final textRest = <({String peerId, String text})>[];
    for (final t in gepuffert.texte) {
      final routed = await _routeVon(t.peerId);
      if (routed == null) {
        textRest.add(t); // Nicht zustellbar: zurück in den Puffer.
        continue;
      }
      // DIE HÜLLE AUSPACKEN - derselbe Parser wie am Relay-Eingang
      // (Befund 02.12.2026: roher Drahttext stand im Chat).
      final draht = parseEnvelope(t.text);
      final msg = Message(
        id: draht.fromNewFormat ? draht.id : Message.newId('p2p'),
        senderId: t.peerId,
        receiverId: SupabaseService.currentUser?.id ?? '',
        text: draht.text,
        timestamp: DateTime.now(),
        type: draht.kind == WireKind.icebreaker
            ? MessageType.icebreaker
            : MessageType.text,
      );
      _ref.read(chatProvider.notifier).addMessage(routed, msg);
      unawaited(_notifyIncoming(routed, msg));
    }

    final binaerRest = <GepufferterBinaerEingang>[];
    for (final b in gepuffert.binaer) {
      final routed = b.contentType.startsWith('image/')
          ? await _routeVon(b.peerId)
          : null;
      if (routed == null) {
        // Sprache & unbekannte Typen gehören zum Chat-Screen (Datei +
        // Aufräumung) oder sind nicht zugeordnet: zurück in den Puffer.
        binaerRest.add(b);
        continue;
      }
      final msg = Message(
        id: Message.newId('p2p_bin'),
        senderId: b.peerId,
        receiverId: SupabaseService.currentUser?.id ?? '',
        text: '',
        timestamp: DateTime.now(),
        mediaUrl: 'data:image/jpeg;base64,${base64Encode(b.data)}',
        type: MessageType.image,
      );
      _ref.read(chatProvider.notifier).addMessage(routed, msg);
      unawaited(_notifyIncoming(routed, msg));
    }

    if (textRest.isNotEmpty) dienst.legeTexteZurueck(textRest);
    if (binaerRest.isNotEmpty) dienst.legeBinaerZurueck(binaerRest);
  }

  /// Ein Abhol-Durchlauf für Tests (dieselbe Arbeit wie im [_tick],
  /// ohne die Poll-Gates darüber).
  @visibleForTesting
  Future<void> debugP2pAbholen() => _p2pAbholen();

  /// Ein Poll-Durchlauf mit beliebigem Fetch-Ergebnis, ohne Supabase und
  /// ohne Widget-Binding. Nur für Tests - ruft bewusst denselben
  /// Fehlerpfad wie [_tick], damit die Regression dort unten (Fehler
  /// streckt das Intervall nicht) tatsächlich auffällt.
  @visibleForTesting
  Future<int> debugPollOnce({
    required List<RelayMessage> pending,
    bool throwBeforeHandling = false,
  }) async {
    try {
      if (throwBeforeHandling) throw StateError('kein Netz');
      await _handlePending(pending);
    } catch (e) {
      _backoff.onFailure();
    }
    return _backoff.step;
  }

  /// Aktuelle Backoff-Stufe (0 = schnellstes Intervall). Nur für Tests.
  @visibleForTesting
  int get debugBackoffStep => _backoff.step;

  /// Ordnet eine Relay-Nachricht einer Chat-Session zu. Liefert die
  /// Session-/Match-ID oder null (= nicht zustellbar, nicht acken).
  Future<String?> _route(RelayMessage r) => _routeVon(r.senderId);

  /// dieselbe Zuordnung für P2P-Eingänge (dort kommt der Absender aus
  /// der Verbindung, nicht aus einer Relay-Zeile) - siehe [_route].
  Future<String?> _routeVon(String senderId) async {
    // 1) Funken-Match / gespeicherter QR-Kontakt (Partner bekannt)
    //    -> Match-ID (chatProvider-Key).
    final matches = _ref.read(chatProvider);
    for (final m in matches) {
      if (m.partner.id == senderId) {
        return m.id;
      }
    }

    // 1b) Server-Funke, dessen lokales Match noch fehlt.
    //
    // BEFUND (09.11.2026, Betreiber): "Nachrichten kommen nicht richtig
    // an. Eine Benachrichtigung gab es aber ich sehe die Nachricht
    // nicht."
    //
    // DER GRUND: Der lokale chatProvider kennt einen Server-Funke erst,
    // wenn sein Chat geöffnet wurde. Vorher fand die Zuordnung hier
    // nichts -> die Zeile blieb im Relay liegen und der Nutzer sah
    // NICHTS (die Benachrichtigung kam trotzdem, weil sie der Server
    // schickt).
    //
    // JETZT: Der Funke wird einmalig vom Server geholt und lokal
    // wiederhergestellt. Danach ist die Zuordnung möglich.
    final restored = await _restoreServerMatchFor(senderId);
    if (restored != null) return restored;
    // 2) Aktive Zufallschat-Session (Partner == Absender).
    final randomChat = await _resolveActiveRandomChat();
    if (randomChat != null && randomChat.partnerId == senderId) {
      return randomChat.sessionId;
    }
    // Unbekannter Absender (z. B. Dating-Hour-Chats): NICHT acken - der
    // zuständige Screen (mit bekannter Session-ID) holt sie ab.
    return null;
  }

  /// Stellt einen Server-Funke lokal wieder her, damit eine Relay-
  /// Nachricht ihm zugeordnet werden kann.
  ///
  /// BEFUND (09.11.2026): Ohne das blieb die Nachricht unsichtbar (siehe
  /// [_route]). Der Server-Funke wird hier einmalig geholt
  /// (`list_my_matches_with_state`) und mit derselben Match-ID lokal
  /// angelegt - genau so, wie der Chat-Screen es tut. Damit stimmen
  /// Match-ID und Chat-Route zusammen.
  ///
  /// Best-Effort: Scheitert der RPC, bleibt null - die Zeile bleibt
  /// liegen (kein Datenverlust) und wird beim nächsten Poll erneut
  /// versucht.
  Future<String?> _restoreServerMatchFor(String partnerId) async {
    if (!SupabaseService.isInitialized) return null;
    // Nicht bei jedem Poll neu laden: der Server-Funkensatz ändert
    // sich selten, und der RPC ist der teuerste Schritt hier.
    final now = DateTime.now();
    if (_serverMatchLookupAt != null &&
        now.difference(_serverMatchLookupAt!) < _serverMatchLookupTtl) {
      return _serverMatchLookup?[partnerId];
    }
    try {
      final service = _ref.read(findYourMatchServiceProvider);
      final matches = await service.listMatchesWithState();
      final map = <String, String>{};
      for (final m in matches) {
        map[m.partner.id] = m.matchId.toString();
      }
      _serverMatchLookup = map;
      _serverMatchLookupAt = DateTime.now();
      final matchId = map[partnerId];
      if (matchId == null) return null;
      // Lokal anlegen (gleiche ID wie die Chat-Route) - sonst findet
      // der Chat-Screen das Match nicht.
      final partner = matches
          .firstWhere((m) => m.partner.id == partnerId)
          .partner;
      _ref
          .read(chatProvider.notifier)
          .restoreServerMatch(matchId, partner, DateTime.now());
      return matchId;
    } catch (e) {
      appLog('[RelayInbox] Server-Funke nicht ladbar: $e');
      return null;
    }
  }

  /// Lokale Benachrichtigung für eine zugestellte Nachricht (der Chat
  /// mit dem Absender ist geschlossen - siehe _tick-Gate).
  Future<void> _notifyIncoming(String routedKey, Message msg) async {
    final notify = notifier;
    if (notify == null) return;
    final matches = _ref.read(chatProvider);
    String? partnerName;
    for (final m in matches) {
      if (m.id == routedKey || m.partner.id == msg.senderId) {
        partnerName = m.partner.name;
        break;
      }
    }
    await notify(
      id: routedKey.hashCode & 0xFFFFFF,
      title: partnerName,
      body: msg.text,
      senderId: msg.senderId,
    );
  }

  /// Aktive Zufallschat-Session (30 s gecacht).
  Future<({String sessionId, String partnerId})?>
  _resolveActiveRandomChat() async {
    final now = DateTime.now();
    final cached = _activeRandomChat;
    if (cached != null &&
        _activeRandomChatAt != null &&
        now.difference(_activeRandomChatAt!) < _sessionCacheTtl) {
      return cached;
    }
    final service = _ref.read(randomChatServiceProvider);
    if (service == null) return null;
    try {
      final session = await service.getMyActiveSession() as dynamic;
      if (session == null ||
          session.sessionId == null ||
          session.partnerId == null) {
        _activeRandomChat = null;
        _activeRandomChatAt = DateTime.now();
        return null;
      }
      final result = (
        sessionId: session.sessionId as String,
        partnerId: session.partnerId as String,
      );
      _activeRandomChat = result;
      _activeRandomChatAt = DateTime.now();
      return result;
    } catch (e) {
      appLog('[RelayInbox] Session-Lookup fehlgeschlagen: $e');
      return null;
    }
  }
}
