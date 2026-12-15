// Die Methoden '_ChatP2p'.
//
// DER WEG: Die Klasse war zu lang (> 1000 Zeilen). Die Methoden
// liegen in einer EXTENSION auf dieselbe Klasse - so haben sie
// weiterhin Zugriff auf die privaten Felder, und der Aufrufer
// bleibt unverändert (`_methode(...)` ist derselbe Name).
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.

part of '../chat_detail_screen.dart';

extension _ChatP2p on _ChatDetailScreenState {
  /// Bootstrapping in richtiger Reihenfolge:
  ///   1. Lokales Match sicherstellen (Server-Matches aus dem Funken-Tab
  ///      existieren sonst NUR serverseitig -> "Dieser Chat existiert
  ///      nicht mehr", v0.9.0-Fix).
  ///   2. P2P-Verbindung aufbauen (braucht das lokale Match).
  ///   3. Partner-Profil nachladen (QR-Kontakte: Name "Unbekannt").
  ///   4. Offline gescannter Kontakt: Like nachholen (der QR-Scan erzeugt
  ///      nur bei Online den Like - beim späteren Öffnen nachholen).
  Future<void> _bootstrap() async {
    // Opt-in-Verlauf ZUERST laden (Fix "Verlauf wird nicht direkt
    // geladen"): lokal & sofort. Vorher lief die Hydration ganz am ENDE -
    // hinter dem (ggf. Sekunden dauernden oder scheiternden) P2P-Connect
    // und dem Relay-Fetch, der Chat blieb entsprechend lange leer.
    // FEHLERFEST (08.12.2026): Jeder Schritt ist gekapselt. Ein
    // Ausnahmewurf war vorher genauso schlimm wie der eingefrorene
    // Relay-Abruf - er riss die ganze Kette mit sich und verhinderte
    // alles Danach (Herzensstärken, Eisbrecher, Lösch-Hinweise).
    await bestEffort('hydrateHistory', () async {
      await ref.read(chatProvider.notifier).hydrateHistory(widget.matchId);
    });
    await bestEffort('ensureLocalMatch', _ensureLocalMatch);
    // BEFUND (09.11.2026): Der Ungelesen-Zähler wird jetzt geführt
    // (vorher NIE erhöht). Beim Öffnen des Chats wird er zurückgesetzt
    // - die Nachrichten im Chat sind ja gelesen.
    ref.read(chatProvider.notifier).markRead(widget.matchId);
    // BEFUND (15.11.2026, gefunden von einem Test): Der P2P-Aufbau darf
    // die RUHE-Schritte nicht blockieren. Ein hängender Connect (z. B.
    // ein HTTP-Aufruf ohne Antwort im Mobilfunk) ließ den ganzen
    // Bootstrap stehen - damit kamen die RELAY-Nachrichten nicht an,
    // das Partnerprofil wurde nicht nachgeladen und der
    // Eisbrecher-Vorschlag startete nie.
    //
    // DER WEG: Der P2P-Aufbau bekommt eine Grenze. Nach 20 Sekunden
    // geht es ohne Direktverbindung weiter - der Chat läuft dann über
    // das Relay, und der Handshake wird später nachgezogen
    // (_retryHandshakeThrottled).
    await bestEffort('initP2P', () async {
      await _initP2P().timeout(
        const Duration(seconds: 20),
        onTimeout: () => debugPrint(
          '[ChatDetail] P2P-Aufbau hat nicht geantwortet - weiter ueber Relay.',
        ),
      );
    });
    await bestEffort('loadPartnerProfile', _loadPartnerProfileIfNeeded);
    await bestEffort('ensureLikeForSavedContact', _ensureLikeForSavedContact);
    // Herzensstärken: Server-Match-Daten (Freundschafts-Badge,
    // Erinnerungs-Momente) im Hintergrund laden.
    // BEFUND (07.12.2026): Sie standen bisher HINTER dem Relay-Abruf.
    // Hing der (z. B. träge Inbox), lief hier gar nichts mehr - kein
    // Badge, keine Gemeinsamkeiten-Leiste, kein Eisbrecher-Vorschlag.
    unawaited(_loadHeartState());
    // Relay-Nachrichten sofort abholen (Partner hat ggf. bei fehlendem
    // P2P-Kanal zwischengespeichert).
    // BEFUND (07.12.2026): Der Abruf HÄNGT die ganze Kette auf, wenn
    // die Inbox nicht antwortet - dasselbe Zeitlimit wie beim P2P-
    // Aufbau, damit der Chat nicht stehen bleibt.
    await bestEffort('fetchRelay', () async {
      await _fetchRelay().timeout(
        const Duration(seconds: 20),
        onTimeout: () => debugPrint(
          '[ChatDetail] Relay-Abruf hat nicht geantwortet - spaeterer Retry.',
        ),
      );
    });
    // Die "für alle gelöscht"-Hinweise holen (BEFUND 11.11.2026).
    await bestEffort(
      'applyMessageDeletions',
      () => _applyMessageDeletions(widget.matchId),
    );
    // 5-Minuten-Stille-Vorschlag starten (nur frischer Chat ohne eigene
    // Nachricht, siehe _maybeSuggestIcebreaker).
    unawaited(_maybeSuggestIcebreaker());
    // Der Hinweis auf die Sicherheitsnummer (Audit 16.11.2026) - erst
    // jetzt: der Partner ist bekannt.
    unawaited(_maybeOfferSafetyNumber());
  }

  /// Hebt die Markierungen "dieser Chat ist gerade sichtbar" auf.
  ///
  /// Getrennt von [dispose], weil dort `ref` nicht mehr benutzt werden
  /// darf. Vor super.dispose() aufgerufen ist es erlaubt.
  void _clearActiveChatFlags() {
    // Über die Notifier (im initState geholt): im dispose() ist `ref`
    // nicht mehr benutzbar - der Aufruf würfe sonst.
    //
    // DER WEG (18.11.2026, gefunden von einem Test): Das Rücksetzen muss
    // einen Frame warten. Wird der Bildschirm während eines
    // Routenwechsels abgeräumt (der Nutzer geht in den Chat eines
    // anderen), passiert das dispose() MITTEN IM AUFBAU - und Riverpod
    // verbietet das Ändern eines Providers während des Aufbaus ("Tried
    // to modify a provider while the widget tree was building"). Die
    // Markierung blieb dann stehen: die Meldungen des Partners kamen
    // nicht an.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      bestEffortSync('aktiven Chat freigeben', () {
        if (_aktiveChatId.state == widget.matchId) {
          _aktiveChatId.state = null;
        }
        if (_aktiveChatPeerId.state == _activePeerId) {
          _aktiveChatPeerId.state = null;
        }
      });
    });
  }

  /// Offline gescannter Kontakt (gespeichertes Profil): Beim späteren
  /// Öffnen des Chats holen wir das versäumte Like nach - der Funke
  /// entsteht, sobald die Person annimmt. Best-Effort, mehrfach-fähig
  /// (like_user ist idempotent).
  Future<void> _ensureLikeForSavedContact() async {
    final match = ref.read(chatProvider.notifier).getMatchById(widget.matchId);
    if (match == null || !match.isQrContact) return;
    if (!SupabaseService.isInitialized) return;
    try {
      // BEFUND (08.11.2026, Betreiber): "Keine doppelten Benachrichtigungen
      // für das Selbe." Der Push kommt vom DB-Trigger
      // (notify_push_trigger) - der Like-Insert löst ihn aus. Ein eigener
      // Aufruf von notify-user erzeugte die ZWEITE Meldung.
      await ref.read(findYourMatchServiceProvider).likeUser(match.partner.id);
    } catch (e) {
      debugPrint('[ChatDetail] Nachträgliches Like fehlgeschlagen: $e');
    }
  }

  /// Auflösung von Matches, die es lokal noch nicht gibt: Bei einer
  /// numerischen Match-ID (Server-Match) wird list_my_matches_with_state
  /// geladen und das Match lokal mit derselben ID wiederhergestellt.
  Future<void> _ensureLocalMatch() async {
    final notifier = ref.read(chatProvider.notifier);
    if (notifier.getMatchById(widget.matchId) != null) return;
    final id = int.tryParse(widget.matchId);
    if (id == null || !SupabaseService.isInitialized) return;
    try {
      final service = ref.read(findYourMatchServiceProvider);
      final matches = await service.listMatchesWithState();
      final server = matches.where((x) => x.matchId == id).firstOrNull;
      if (server == null || !mounted) return;
      notifier.restoreServerMatch(
        widget.matchId,
        server.partner,
        server.createdAt ?? DateTime.now(),
      );
      if (mounted) _setzeState(() {});
    } catch (e) {
      debugPrint('[ChatDetail] Server-Match laden fehlgeschlagen: $e');
    }
  }

  /// Eine eingehende Textnachricht (entpackt) in den Verlauf holen.
  ///
  /// PUNKT 9 (03.12.2026): Eigene Methode, weil dieselbe Arbeit auch für
  /// die gepufferten Eingänge läuft - die Verbindung bleibt jetzt im
  /// Vordergrund auch ohne offenen Chat bestehen, und was dort ankommt,
  /// darf nicht verloren gehen.
  void _nehmeTextNachricht(String text) {
    if (!mounted) return;
    final match = ref.read(chatProvider.notifier).getMatchById(widget.matchId);
    if (match == null) return;
    // DIE HULLE auspacken (BEFUND 11.11.2026): Die ID kommt vom
    // SENDER. Damit ist dieselbe Nachricht über P2P und Relay erkennbar
    // (kein Doppel-Eintrag) und "für alle löschen" erreicht auch die
    // andere Seite.
    final draht = parseEnvelope(text);
    final msgId = draht.fromNewFormat ? draht.id : Message.newId('p2p');
    if (_seenMessageIds.contains(msgId)) return;
    _seenMessageIds.add(msgId);
    final msg = Message(
      id: msgId,
      senderId: match.partner.id,
      receiverId: _myUserId ?? AppConstants.currentUserId,
      text: draht.text,
      timestamp: DateTime.now(),
      type: draht.kind == WireKind.icebreaker
          ? MessageType.icebreaker
          : MessageType.text,
      // DAS ANTWORT-ZIEL (Audit 15.12.2026): nur bei Antworten
      // gesetzt, dann aber mit dem bespielten Bereich der
      // Sprachnachricht ("von Anfang bis hierher").
      replyToId: draht.replyId,
      replyAudioBis: draht.replyBis,
    );
    ref.read(chatProvider.notifier).addMessage(match.id, msg, ref: ref);
  }

  /// Eine eingehende Binärnachricht (Bild oder Sprache) in den Verlauf.
  ///
  /// Dieselbe Zweitverwendung wie [_nehmeTextNachricht] (Punkt 9): die
  /// Live-Listener und die Puffer-Abholung arbeiten damit.
  void _nehmeBinaerNachricht(
    ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
    record,
  ) {
    if (!mounted) return;
    final match = ref.read(chatProvider.notifier).getMatchById(widget.matchId);
    if (match == null) return;
    final data = record.data;
    final contentType = record.contentType;
    final metadata = record.metadata;
    // DIE NACHRICHTEN-ID (Audit 15.12.2026): der VERSENDENDE vergibt
    // sie und schickt sie mit (Feld `msgId`) - so kennen beide Seiten
    // dieselbe ID, und eine ANTWORT auf diese Sprachnachricht ist
    // möglich. Ohne Feld (alter Client) wie bisher lokal.
    final msgIdRoh = metadata?['msgId'];
    final msgId = msgIdRoh is String && msgIdRoh.isNotEmpty
        ? msgIdRoh
        : Message.newId('p2p_bin');
    if (_seenMessageIds.contains(msgId)) return;
    _seenMessageIds.add(msgId);
    final empfaenger = _myUserId ?? AppConstants.currentUserId;

    // DAS ANTWORT-ZIEL (Audit 15.12.2026): toleranter gelesen als alles
    // andere - Müll hier macht die Nachricht nicht unlesbar.
    final replyRoh = metadata?['replyId'];
    final replyBisRoh = metadata?['replyBis'];
    final replyId = replyRoh is String && replyRoh.isNotEmpty ? replyRoh : null;
    final replyBis = replyBisRoh is int
        ? replyBisRoh
        : int.tryParse('$replyBisRoh');

    final isVoice = contentType.startsWith('audio/');
    if (isVoice) {
      final duration = (metadata?['durationSeconds'] as int?) ?? 0;
      _writeVoiceFile(msgId, data).then((path) {
        if (!mounted || path == null) return;
        final msg = Message(
          id: msgId,
          senderId: match.partner.id,
          receiverId: empfaenger,
          text: '',
          timestamp: DateTime.now(),
          mediaUrl: path,
          durationSeconds: duration,
          type: MessageType.voice,
          replyToId: replyId,
          replyAudioBis: replyBis,
        );
        ref.read(chatProvider.notifier).addMessage(match.id, msg, ref: ref);
      });
    } else {
      // Bild: erst prüfen und säubern, dann anzeigen.
      //
      // BEFUND (Security-Audit Teil 3, M-1): Der Empfang vertraute dem
      // Gegenüber blind - jedes Nicht-Audio wurde ungeprüft als
      // image/jpeg gespeichert und die Vollbild-Ansicht dekodierte ohne
      // Auflösungsgrenze. Ein gematchter Partner konnte die App damit
      // mit einer Riesen-Datei abschießen (Decompression-Bombe).
      //
      // Jetzt wie beim Senden: Magic Bytes + Pixelbudget, fail-closed
      // (stripImageMetadata liefert null → nichts übernehmen), und die
      // fremden EXIF-Daten gehen dabei ebenfalls raus.
      _nehmeBildNachricht(match.partner.id, empfaenger, msgId, data);
    }
  }

  /// Eine eingehende Bildnachricht prüfen, säubern und übernehmen.
  ///
  /// Zwei Schritte in dieser Reihenfolge:
  ///   1. Hash des DRAHT-Bildes registrieren (BEFUND M-2): die Meldung
  ///      eines Bildes (Edge Function `report-image`) verlangt den
  ///      Hash-Nachweis. Bisher registrierte nur der Sender - ein
  ///      gepatchter Client ließ die Registrierung weg und machte sein
  ///      missbräuchliches Bild damit UNMELDEBAR. Der Empfang
  ///      registriert jetzt ebenfalls (nur der Hash, nie das Bild).
  ///   2. Das Bild säubern (Magic Bytes, Pixelbudget, EXIF raus) - nur
  ///      was dabei überlebt, wird angezeigt.
  Future<void> _nehmeBildNachricht(
    String partnerId,
    String empfaenger,
    String msgId,
    Uint8List data,
  ) async {
    await bestEffort('convert.toString', () async {
      final imageHash = sha256.convert(data).toString();
      unawaited(
        SupabaseService.client.rpc(
          'register_received_chat_image_hash',
          params: {'p_sender_id': partnerId, 'p_photo_hash': imageHash},
        ),
      );
    });

    final sauber = await stripImageMetadata(
      Uint8List.fromList(data),
      jpegQuality: 70,
    );
    if (!mounted || sauber == null) return;
    // Der Typ folgt den Bytes, nicht der Behauptung des Senders.
    final istJpeg = sauber.length > 3 && sauber[0] == 0xFF && sauber[1] == 0xD8;
    final mediaUrl =
        'data:${istJpeg ? 'image/jpeg' : 'image/png'};base64,'
        '${base64Encode(sauber)}';
    final msg = Message(
      id: msgId,
      senderId: partnerId,
      receiverId: empfaenger,
      text: '',
      timestamp: DateTime.now(),
      mediaUrl: mediaUrl,
      type: MessageType.image,
    );
    ref.read(chatProvider.notifier).addMessage(widget.matchId, msg, ref: ref);
  }

  /// Holt die gepufferten Eingänge des P2P-Dienstes ab (Punkt 9).
  ///
  /// REIHENFOLGE: erst abonnieren (in [_initP2P]), dann leeren - danach
  /// läuft jeder Eingang live, nichts doppelt, nichts verloren.
  ///
  /// Alles, was einem ANDEREN Partner gehört, wandert zurück in den
  /// Puffer - dieser Screen zeigt ausschließlich [widget.matchId].
  void _nehmeGepufferteEingaenge() {
    final p2p = _p2p;
    if (p2p == null) return;
    final match = ref.read(chatProvider.notifier).getMatchById(widget.matchId);
    if (match == null) return;

    final gepuffert = p2p.takeGepufferteEingaenge(mitAudio: true);
    final fremdText = <({String peerId, String text})>[];
    final fremdBinaer = <GepufferterBinaerEingang>[];
    for (final t in gepuffert.texte) {
      if (t.peerId != match.partner.id) {
        fremdText.add(t);
        continue;
      }
      _nehmeTextNachricht(t.text);
    }
    for (final b in gepuffert.binaer) {
      if (b.peerId != match.partner.id) {
        fremdBinaer.add(b);
        continue;
      }
      _nehmeBinaerNachricht((
        data: b.data,
        contentType: b.contentType,
        metadata: b.metadata,
      ));
    }
    if (fremdText.isNotEmpty) p2p.legeTexteZurueck(fremdText);
    if (fremdBinaer.isNotEmpty) p2p.legeBinaerZurueck(fremdBinaer);
  }

  /// Baut die echte P2P-Verbindung zum Partner auf und leitet eingehende
  /// (bereits entschlüsselte) Nachrichten in den lokalen Chat-Verlauf.
  Future<void> _initP2P() async {
    final match = ref.read(chatProvider.notifier).getMatchById(widget.matchId);
    if (match == null) return;
    _p2p = ref.read(p2pChatServiceProvider);
    // NUTZERWUNSCH: Notification-Unterdrückung braucht die Partner-ID
    // (Server-Push-Metadaten enthalten den Absender, nicht die Match-ID).
    _activePeerId = match.partner.id;
    _aktiveChatPeerId.state = _activePeerId;
    // Eigene ID strikt aus der Supabase-Session (Fix): Stale Secure-Store-
    // Werte (alter Account, Demo-'me') erzeugen ein Signaling-Topic, das
    // die echte auth.uid() nicht enthält -> Realtime-RLS verweigert den
    // Join und das Peer-Pinning verwirft jede Nachricht.
    _myUserId = SupabaseService.isInitialized
        ? SupabaseService.currentUser?.id
        : null;
    if (_myUserId == null || _myUserId!.isEmpty) {
      debugPrint('[ChatDetail] Keine Supabase-Session - P2P übersprungen.');
      return;
    }

    // Verbindungsstatus LIVE spiegeln (v0.9.1-Fix): Bisher wurde
    // _p2pConnected nur EINMAL direkt nach connect() gelesen - zu dem
    // Zeitpunkt ist ICE praktisch nie fertig, sodass Badge und
    // Relay-Karte dauerhaft "keine direkte Verbindung" zeigten, obwohl
    // der Kanal Sekunden später aufging.
    _connSub?.cancel();
    _connSub = _p2p!.connectionState.listen((_) {
      if (!mounted) return;
      final open = _p2p?.isConnected ?? false;
      if (open != _p2pConnected) {
        _setzeState(() => _p2pConnected = open);
      }
    });

    // Relay-Wake-up: Der Partner hat eine Relay-Nachricht hinterlegt -
    // sofort abholen statt auf den 5-s-Poll-Takt zu warten.
    _relayPingSub?.cancel();
    _relayPingSub = _p2p!.relayPing.listen((_) {
      if (mounted) unawaited(_fetchRelay());
    });

    // Probleme beim Verbindungsaufbau (06.11.2026): Die internen
    // Meldungen des WebRTC-Service gingen nur in den Debug-Log - im
    // Store-Build war damit nicht zu sehen, WORAN der Aufbau
    // scheiterte. Der letzte Eintrag steht jetzt in der Diagnosezeile.
    _problemSub?.cancel();
    _problemSub = _p2p!.problems.listen((problem) {
      if (!mounted) return;
      _setzeState(() => _lastP2pProblem = problem);
    });

    // Textnachrichten abonnieren. Nachrichten mit Eisbrecher-Präfix werden
    // als gemeinsame mittige Bubble dargestellt (v0.9.1, beide Seiten).
    //
    // PUNKT 9 (03.12.2026): Die Arbeit steckt in [_nehmeTextNachricht] -
    // dieselbe Methode holt auch die gepufferten Eingänge ab, die
    // angefallen, während KEIN Chat-Screen offen war (Vordergrund mit
    // geschlossenem Chat).
    _msgSub = _p2p!.incomingMessages.listen(_nehmeTextNachricht);

    // Binärdaten (Bilder, Audio) abonnieren - dieselbe Überlegung wie
    // oben: die Methode [_nehmeBinaerNachricht] gehört beidem.
    _binarySub = _p2p!.incomingBinary.listen(_nehmeBinaerNachricht);

    // PUNKT 9: Was in der offenen Verbindung ankam, während dieser
    // Screen NICHT da war, holen wir JETZT ab - erst abonnieren (oben),
    // dann leeren: danach läuft alles live, nichts doppelt, nichts
    // verloren. Eingänge eines anderen Partners bleiben im Puffer (sie
    // gehören zu dessen Chat).
    _nehmeGepufferteEingaenge();

    try {
      await _p2p!.connect(myUserId: _myUserId!, peerId: match.partner.id);
      if (mounted) _setzeState(() => _p2pConnected = _p2p!.isConnected);
    } catch (e) {
      // Audit H-7/E-4: Der Peer hat einen ANDEREN Identity-Key als beim
      // ersten Kontakt -> Session wird blockiert statt still aufgebaut.
      if (e.toString().contains('peer_identity_changed')) {
        await _showIdentityChangedDialog(match.partner.id);
        return;
      }
      // v0.9.0-Feedback ("es gab einen P2P Fehler"): Wenn die andere Seite
      // (noch) nicht im Chat ist, scheitert das Signal-Setup - das ist
      // NORMAL und kein Fehler. Der orange E2E-Badge zeigt den Zustand;
      // die Verbindung kommt zustande, sobald beide gleichzeitig online
      // sind. Nur ein ruhiger Hinweis, keine Fehlermeldung.
      // Der Kurz-Fehler landet zusätzlich in der aufgeklappten
      // Relay-Karte (Diagnose statt Logcat-Suche).
      debugPrint('[ChatDetail] P2P-Verbindung noch nicht offen: $e');
      if (mounted) {
        _setzeState(() {
          _p2pConnected = false;
          _lastP2pError = _ChatDetailScreenState._shortError(e);
        });
      }
    }

    // Eingehende Anrufe (invite) abonnieren. Der Anruf-Screen wird nur
    // geöffnet, wenn gerade kein anderer Anruf aktiv ist.
    _callControlSub = _p2p!.callControl.listen((payload) {
      if (!mounted) return;
      final type = payload['type'] as String?;
      if (type != 'invite') return;
      // Leere/fremde callIds verwerfen (keine Ghost-Calls).
      final callId = payload['callId'] as String?;
      if (callId == null || callId.isEmpty) return;
      if (ref.read(activeCallIdProvider) != null) {
        // Bereits im Anruf: ablehnen statt zweiten Screen zu öffnen.
        _p2p?.sendCallControl({'type': 'decline', 'callId': callId});
        return;
      }
      // Synchron reservieren, damit keine zweite Einladung dazwischenfunkt.
      ref.read(activeCallIdProvider.notifier).state = callId;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CallScreen(
            partnerName: match.partner.name,
            peerId: match.partner.id,
            isIncoming: true,
            incomingCallId: callId,
          ),
        ),
      );
    });
  }

  /// Das Partner-Profil wird IMMER vom Server nachgeladen (v0.9.1-Fix:
  /// vorher nur bei "Unbekannt" - dadurch fehlten bei bestehenden Kontakten
  /// Vorstellungstext und Audio-Pfad und die Vorstellung war weder sichtbar
  /// noch anhörbar). Lokale Daten bleiben Fallback bei Fehlschlag.
  Future<void> _loadPartnerProfileIfNeeded() async {
    final match = ref.read(chatProvider.notifier).getMatchById(widget.matchId);
    if (match == null) return;
    if (!SupabaseService.isInitialized) return;
    try {
      final db = ref.read(supabaseDatabaseServiceProvider);
      final row = await db.fetchPublicProfile(match.partner.id);
      if (row == null || !mounted) return;
      final real = UserProfile.fromPublicView(
        Map<String, dynamic>.from(row as Map),
      );
      ref.read(chatProvider.notifier).updatePartner(widget.matchId, real);
      if (mounted) _setzeState(() {});
    } catch (e) {
      debugPrint('[ChatDetail] Partner-Profil-Refresh fehlgeschlagen: $e');
    }
  }

  /// Audit H-7/E-4: Dialog bei Peer-Identity-Wechsel. Der Nutzer muss dem
  /// neuen Schlüssel explizit zustimmen (Safety-Number-Vergleich), bevor
  /// die Session neu aufgebaut wird - kein stiller MITM-Accept mehr.
  Future<void> _showIdentityChangedDialog(String partnerId) async {
    if (!mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(L10n.t(context, 'chat.safetyChangedTitle')),
        content: Text(L10n.t(context, 'chat.safetyChangedBody')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(L10n.t(context, 'chat.safetyChangedCancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(L10n.t(context, 'chat.safetyChangedAccept')),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    try {
      // Alten Trust + Session-Cache verwerfen, dann erneut verbinden.
      await ref.read(encryptionServiceProvider).resetPeerTrust(partnerId);
      ref.read(preKeyServiceProvider).forget(partnerId);
      await _p2p?.connect(myUserId: _myUserId!, peerId: partnerId);
      if (mounted) _setzeState(() => _p2pConnected = true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(L10n.t(context, 'chat.reconnectStillFailing')),
          ),
        );
      }
    }
  }
}
