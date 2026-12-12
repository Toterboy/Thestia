// Der Teil des WebRTC-Dienstes.
//
// DER WEG (01.12.2026): webrtc_service.dart war über der Grenze
// von 1000 Zeilen (test/code_datei_groessen_test.dart). Die Teile
// sind Mixins über [WebRtcBasis] - die Methoden bleiben Methoden
// (Test-Attrappen können sie weiterhin überschreiben), und die
// privaten Namen bleiben im selben Bibliotheksraum.
//
// Der Test `code_datei_groessen_test` verhindert, dass die Hauptdatei
// wieder zu lang wird.
part of '../webrtc_service.dart';

/// Die Signalisierung über den Realtime-Kanal: Kanal, Offer, Answer,
/// ICE-Kandidaten und der Handshake-Retry.
mixin WebRtcSignaling on WebRtcBasis {
  /// Aktiviert die Signaling-Schicht via Supabase Realtime für [myUserId]
  /// und [peerId]. Wird von [P2PChatService.connect] aufgerufen.
  ///
  /// Sicherheits-Regeln (Audit H8):
  /// - [_currentPeerId] wird HIER fest verdrahtet und ändert sich danach
  ///   nicht mehr durch eingehende Nachrichten (kein TOCTOU/Hijacking).
  /// - Ausgehende Nachrichten tragen als `from` die EIGENE User-ID, nicht
  ///   die des Peers.
  ///
  /// Audit M-10/W-3: Der Kanal ist jetzt ein REALTIME PRIVATE CHANNEL
  /// (`private: true`). Realtime autorisiert Join UND Broadcast per RLS
  /// (Migration 062): nur die beiden im Topic genannten Nutzer dürfen den
  /// Kanal nutzen - Dritt-Injektion mit gefälschtem Absender ist
  /// serverseitig unmöglich.
  Future<void> connect({
    required String myUserId,
    required String peerId,
  }) async {
    // Den aktiven Versuch sauber abräumen (Retry-sicher): die alte
    // PeerConnection (stale ICE) und die alten Warteschlangen fliegen.
    // Die Signal-Kanäle BLEIBEN offen (Präsenz 07.12.2026) - der Kanal
    // dieses Peers wird nur übernommen.
    await bestEffort('close', () async {
      await _peerConnection?.close();
    });
    _peerConnection = null;
    _dataChannel = null;
    _isConnected = false;
    _remoteDescriptionSet = false;
    _lastOfferSdp = null;
    _pendingSignals.clear();
    _candidateBacklog.clear();

    _myUserId = myUserId;
    _currentPeerId = peerId;
    // Safety-Numbers benötigen die eigene User-ID (Signal-Fingerprint).
    _encryptionService.localUserId ??= myUserId;

    await _realtimeAuthErneuern();
    await _kanalSichern(myUserId, peerId);
  }

  /// Erneuert die Realtime-Anmeldung mit dem AKTUELLEN User-JWT.
  ///
  /// supabase_flutter setzt sie zwar bei Auth-Events - bleibt dabei
  /// aber ein Zeitfenster/Fehlerpfad (z. B. abgelaufenes Token beim
  /// App-Start: FormatException wird verschluckt), in dem der Socket
  /// den ANON-Key behält. Der Join wird dann mit der anon-Rolle gegen
  /// die 'to authenticated'-Policy geprüft und verweigert.
  @override
  Future<void> _realtimeAuthErneuern() async {
    final accessToken =
        Supabase.instance.client.auth.currentSession?.accessToken;
    if (accessToken == null) return;
    try {
      await Supabase.instance.client.realtime.setAuth(accessToken);
    } catch (e) {
      if (kDebugMode) {
        _melde(
          'Die Anmeldung für das Signaling ist fehlgeschlagen '
          '(der Kanal bleibt zu).',
          e,
        );
      }
    }
  }

  /// Der deterministische Kanal-Name eines Paars (lexikografisch).
  ///
  /// WICHTIG (Verbindungs-Fix): Der Client-Name darf KEIN 'realtime:'-
  /// Präfix enthalten - Supabase präfixiert intern selbst mit
  /// 'realtime:' (realtime_client: RealtimeChannel('realtime:$topic')).
  /// Mit dem alten Wert 'realtime:signaling:...' lautete der Server-
  /// Topic 'realtime:realtime:signaling:...', die RLS-Policy (Migration
  /// 062, Regex '^realtime:signaling:...$') matchte nie und der Join
  /// des Private Channels wurde verweigert.
  String _topicFuer(String myUserId, String peerId) {
    final ids = [myUserId, peerId]..sort();
    return 'signaling:${ids[0]}:${ids[1]}';
  }

  /// Sichert, dass der Signal-Kanal eines Paars offen ist.
  ///
  /// Bestehende Kanäle (Präsenz) werden übernommen, fehlende
  /// abonniert. So bleibt der Kanal auch dann empfangsbereit, wenn die
  /// Person nur in der App ist und nicht im selben Chat.
  @override
  Future<void> _kanalSichern(
    String myUserId,
    String peerId, {
    bool praesenz = false,
  }) async {
    final topic = _topicFuer(myUserId, peerId);
    if (_signalingKanaele.containsKey(topic)) return;

    final kanal = Supabase.instance.client.channel(
      topic,
      opts: const RealtimeChannelConfig(
        private: true,
        // self: true (06.11.2026): Der Absender bekommt seine eigene
        // Broadcast-Nachricht zurück. Die Vorgabe ist 'self: false' -
        // damit konnte die Gegenseite NIE das Offer empfangen, wenn
        // beide Konten auf DEMSELBEN Gerät laufen (der häufigste
        // Testfall: ein Telefon, zwei Konten). Das Offer blieb im
        // eigenen Socket stecken, der Handshake kam nie zu Ende.
        //
        // Schaden: keine. Die eigene Nachricht wird zwar zugestellt,
        // aber das Peer-Pinning verwirft sie (from == eigene ID !=
        // Partner-ID).
        self: true,
      ),
    );

    final subscribed = Completer<void>();
    kanal.onBroadcast(
      event: 'signal',
      callback: (payload) {
        try {
          // Die Nutzlast kommt flach an - aber das Feld 'type' hat
          // der Realtime-Client auf 'broadcast' gesetzt. Deshalb
          // benutzt die App 'kind' für ihre Nachrichtenart (siehe
          // _handleSignal).
          final msg = Map<String, dynamic>.from(payload as Map);
          unawaited(_routeSignaling(msg, erwarteterPeer: peerId));
        } catch (e) {
          if (kDebugMode) {
            debugPrint('[WebRTC] Fehler beim Signaling-Routing: $e');
          }
        }
      },
    );

    kanal.subscribe((status, error) {
      if (subscribed.isCompleted) return;
      if (kDebugMode) {
        debugPrint(
          '[WebRTC] Signaling-Subscribe-Status: ${status.name}'
          '${error != null ? ' ($error)' : ''}',
        );
      }
      if (status == RealtimeSubscribeStatus.subscribed) {
        subscribed.complete();
      } else if (status == RealtimeSubscribeStatus.channelError ||
          status == RealtimeSubscribeStatus.timedOut ||
          status == RealtimeSubscribeStatus.closed) {
        // AUDIT 4 (L-9): Toten Kanal SOFORT entsorgen. Sonst blieb er in
        // _signalingKanaele stehen, _kanalSichern lieferte ihn für immer
        // weiter (Early-Return) und der Kommentar "ein toter Kanal wird
        // beim nächsten connect ersetzt" war falsch: Sends scheiterten
        // still, nichts kam mehr an. Ohne den Eintrag baut der nächste
        // _kanalSichern-Aufruf sauber neu auf.
        //
        // WICHTIG: hier wird NICHT unsubscribe() aufgerufen - der
        // realtime_client läuft bei unsubscribe auf einem schon
        // fehlerhaften Kanal in eine Rekursion (Push.startTimeout,
        // Stack Overflow, live im Test gesehen). Der tote Kanal wird
        // ohnehin vom Client entsorgt.
        _signalingKanaele.remove(topic);
        subscribed.completeError(
          StateError('Signaling-Kanal nicht verfügbar (${status.name}).'),
        );
      }
    });

    if (praesenz) {
      // PRÄSENZ: nicht auf den Join warten. Der Kanal wird aktiv,
      // sobald der Join durch ist - und es bleibt KEIN Zeitgeber
      // stehen (wichtig für Tests und für das schnelle Nachziehen
      // vieler Kanäle).
      unawaited(subscribed.future.catchError((Object _) {}));
      _signalingKanaele[topic] = kanal;
      return;
    }
    try {
      // 15 s statt 10 s: Der erste Join (Socket-Aufbau + Authorization)
      // kann auf Mobilfunk länger dauern, ohne dass er gescheitert ist.
      await subscribed.future.timeout(const Duration(seconds: 15));
      _signalingKanaele[topic] = kanal;
    } catch (_) {
      await kanal.unsubscribe();
      rethrow;
    }
  }

  /// Sendet eine Signaling-Nachricht an den Peer über den autorisierten
  /// Broadcast des Private Channels (Audit M-10/W-3). Die REST-Broadcast-
  /// API wurde entfernt: Sie hätte Dritten mit gültigem JWT weiterhin
  /// erlaubt, beliebige Topics zu beschreiben.
  @override
  Future<void> _sendSignaling(Map<String, dynamic> message) async {
    final myId = _myUserId;
    final peerId = _currentPeerId;
    if (myId == null || peerId == null) return;
    final channel = _signalingKanaele[_topicFuer(myId, peerId)];
    if (channel == null) return;
    try {
      await channel.sendBroadcastMessage(event: 'signal', payload: message);
    } catch (e) {
      _melde('Das Senden der Signaling-Nachricht ist fehlgeschlagen.', e);
    }
  }

  /// Leitet eingehende Signaling-Nachrichten SERIELL an die passenden
  /// WebRTC-Handler (Offer/Answer/ICE in fester Reihenfolge).
  ///
  /// Härtung gegen Signaling-Missbrauch:
  /// - Nur Nachrichten des erwarteten Peers werden akzeptiert ([_currentPeerId]).
  /// - Offers/Answers werden verworfen, sobald die Verbindung steht bzw. eine
  ///   Remote-Description vorhanden ist - so kann eine bereits etablierte
  ///   Session nicht durch injizierte Offers gekapert werden (keine
  ///   Renegotiation in dieser Architektur).
  /// - SDP wird größenbegrenzt (DoS-Schutz).
  /// - ICE-Kandidaten vor der Remote-Description werden gepuffert, nicht
  ///   verworfen ([_candidateBacklog]).
  Future<void> _routeSignaling(
    Map<String, dynamic> msg, {
    String? erwarteterPeer,
  }) async {
    try {
      final from = msg['from'] as String?;
      if (from == null) return;
      // PEER-PINNING (08.12.2026 gehärtet): Der Absender muss der
      // Partner DIESES Kanals sein - die Kanal-Adresse ist die
      // Identität, nicht das Feld 'from'. Für die Annahme ohne
      // aktiven Chat (Präsenz) zählt deshalb der Kanal-Partner, den
      // der Kanal mitbringt, und NIE ein behaupteter Name.
      final partner = erwarteterPeer ?? _currentPeerId;
      if (partner == null || from != partner) {
        if (kDebugMode) {
          _melde('Eine fremde Signaling-Nachricht wurde verworfen.');
        }
        return;
      }
      if (_currentPeerId == null) {
        // ANNAHME OHNE AKTIVEN CHAT (07.12.2026, Betreiberwunsch "sie
        // muss nicht im Chat sein"): Ist gerade KEINE Verbindung
        // offen, wird das ANGEBOT des Partners angenommen. Der
        // Absender ist durch den Kanal bestätigt (siehe oben).
        if (msg['kind'] != 'offer') {
          if (kDebugMode) {
            _melde('Eine fremde Signaling-Nachricht wurde verworfen.');
          }
          return;
        }
        // AUDIT 4 (H4): Keine Annahme ohne Beziehung. Solange der Kanal
        // eines blockierten/beendeten Partners noch offen war (Presence
        // hält die Kanäle), kam dessen Angebot durch - und der
        // Ex-Partner konnte weiter schreiben, Bilder senden, anrufen.
        // Geprüft wird die lokale Beziehungs-Liste (auch QR-Kontakte).
        final erlaubt = peerErlaubt;
        if (erlaubt != null && !erlaubt(from)) {
          _melde('Angebot eines Peers ohne Beziehung verworfen.');
          return;
        }
        _currentPeerId = from;
      }
      if (from != _currentPeerId) {
        // Mit einem AKTIVEN Partner bleiben fremde Nachrichten
        // verworfen (Peer-Pinning).
        if (kDebugMode) {
          _melde('Eine fremde Signaling-Nachricht wurde verworfen.');
        }
        return;
      }
      _pendingSignals.add(msg);
      if (_pendingSignals.length > 200) _pendingSignals.removeAt(0);
      if (_drainingSignals) return; // Ein Drain läuft bereits.
      _drainingSignals = true;
      try {
        while (_pendingSignals.isNotEmpty) {
          final next = _pendingSignals.removeAt(0);
          await _handleSignal(next);
        }
      } finally {
        _drainingSignals = false;
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[WebRTC] Fehler bei Signaling-Routing: $e');
    }
  }

  /// Verarbeitet EINE Signaling-Nachricht (nur im seriellen Drain rufen).
  Future<void> _handleSignal(Map<String, dynamic> msg) async {
    // WICHTIG (06.11.2026): Das Feld heißt 'kind', NICHT 'type'.
    //
    // Das realtime_client setzt in send() (realtime_channel.dart:792)
    //   payload['type'] = 'broadcast';
    // und überschreibt damit das eigene Feld der App. Der Empfänger
    // sah darum IMMER type == 'broadcast' statt 'offer'/'answer'/'ice'
    // - und der Schalter hier fiel bei jedem Fall in 'default'.
    // Jede Signaling-Nachricht wurde stillschweigend verworfen und der
    // DataChannel öffnete nie.
    //
    // 'kind' fasst der Client nicht an.
    final type = msg['kind'] as String?;
    switch (type) {
      case 'offer':
        final sdp = msg['sdp'] as String?;
        if (sdp == null || _isConnected) break;
        if (WebRTCService.utf8Length(sdp) > WebRTCService._maxSdpBytes) {
          _melde('Das Angebot war zu groß und wurde verworfen.');
          break;
        }
        // Identische Offer-Wiederholung: kein Neustart.
        if (sdp == _lastOfferSdp && _peerConnection != null) break;
        // AUDIT 4 (L-10): Angebots-Drossel je Peer. Jedes abweichende
        // Offer riss die PeerConnection auf und baute sie neu (inkl.
        // ice-config-Abruf) - ein Match konnte damit CPU, Akku und
        // Datenvolumen des Gegenübers treiben. Mindestens 10 s zwischen
        // Handshake-Starts je Peer; echte Wiederholungen des Senders
        // kommen beim nächsten Versandfenster durch.
        final letzteOfferZeit = _letzteOfferStart[_currentPeerId!];
        if (letzteOfferZeit != null &&
            DateTime.now().difference(letzteOfferZeit) <
                const Duration(seconds: 10)) {
          if (kDebugMode) {
            _melde('Angebot zu kurz nach dem letzten - gedrosselt.');
          }
          break;
        }
        _letzteOfferStart[_currentPeerId!] = DateTime.now();
        _lastOfferSdp = sdp;
        await handleOffer(_currentPeerId!, sdp, generation: msg['gen'] as int?);
        break;
      case 'answer':
        final sdp = msg['sdp'] as String?;
        if (sdp == null || _isConnected || _remoteDescriptionSet) break;
        // Eine Answer zu einem ALTEN Offer gehört zu einer
        // hinweggelegten PeerConnection. Sie darf die aktuelle nicht
        // setzen - sonst würde die echte Answer verworfen.
        if (WebRTCService.isStaleAnswer(msg, _offerGeneration)) {
          if (kDebugMode) {
            debugPrint(
              '[WebRTC] Answer zu einem alten Offer verworfen '
              "(gen ${msg['gen']}, aktuell $_offerGeneration).",
            );
          }
          break;
        }
        if (_peerConnection == null ||
            WebRTCService.utf8Length(sdp) > WebRTCService._maxSdpBytes) {
          if (kDebugMode) {
            _melde(
              'Die Antwort des Partners wurde verworfen (keine Verbindung '
              'oder zu groß).',
            );
          }
          break;
        }
        await handleAnswer(_currentPeerId!, sdp);
        break;
      case 'ice':
        // Kein PC-Null-Check hier: Kandidaten vor der PeerConnection
        // werden in handleIceCandidate gepuffert (Reihenfolge-Sicherheit).
        if (_isConnected) break;
        final candidate = msg['candidate'] as String?;
        final sdpMid = msg['sdpMid'] as String?;
        final sdpMLineIndexRaw = msg['sdpMLineIndex'];
        if (candidate == null || sdpMid == null || sdpMLineIndexRaw == null) {
          break;
        }
        // num-Cast: Auf Web liefert jsonDecode ggf. double statt int.
        final sdpMLineIndex = (sdpMLineIndexRaw as num).toInt();
        await handleIceCandidate(
          _currentPeerId!,
          RTCIceCandidate(candidate, sdpMid, sdpMLineIndex),
        );
        break;
      case 'relay-ping':
        // Kein WebRTC-Material: Relay-Wake-up für den Fallback-Modus.
        _relayPingController.add(null);
        break;
      default:
        break; // Unbekannte Typen ignorieren.
    }
  }

  /// Test-Hook: Peer-Pinning-Logik ([_routeSignaling]) ohne echte
  /// Verbindung prüfen.
  @visibleForTesting
  Future<void> routeSignalingForTesting(
    Map<String, dynamic> msg, {
    String? erwarteterPeer,
  }) => _routeSignaling(msg, erwarteterPeer: erwarteterPeer);

  /// Test-Hook: erwarteten Peer setzen, ohne einen Anruf aufzubauen.
  @visibleForTesting
  set currentPeerIdForTesting(String id) => _currentPeerId = id;

  /// Generations-Nummer des aktuellen Offers.
  ///
  /// WARUM (06.11.2026): Nach einem Retry schließt [retryHandshake]
  /// die alte PeerConnection und erzeugt ein neues Offer. Eine noch
  /// fliegende ALTE Answer traf danach auf die NEUE PeerConnection,
  /// setzte dort die Remote-Description - und die ECHTE neue Answer
  /// wurde verworfen, weil die Remote-Description schon gesetzt war.
  /// Die Verbindung war danach unreparierbar ("es ging einmal, jetzt
  /// nicht mehr").
  ///
  /// Die Nummer reist mit dem Offer und wird von der Gegenseite in
  /// der Answer wiederholt. Eine Answer mit falscher Nummer gehört zu
  /// einem alten Offer und wird verworfen.
  ///
  /// TOLERANZ: Eine Answer OHNE Nummer kommt von einer älteren
  /// App-Version und wird angenommen (sonst wären Alt- und Neu-
  /// Version nicht miteinander sprechbar).
  int _offerGeneration = 0;

  /// Sendet das Offer erneut über den BESTEHENDEN Signaling-Kanal
  /// (Retry, ohne neuen Kanal und ohne neue E2E-Session). Nur der
  /// Initiator (kleinere User-ID, vgl. P2PChatService.connect) sendet;
  /// die Gegenseite antwortet per handleOffer. Harmlos, wenn bereits
  /// verbunden (dann No-op).
  Future<void> retryHandshake() async {
    if (_isConnected) return;
    final peerId = _currentPeerId;
    final myId = _myUserId;
    if (peerId == null || myId == null) return;
    if (!_signalingKanaele.containsKey(_topicFuer(myId, peerId))) return;
    if (myId.compareTo(peerId) >= 0) return; // Kein Initiator: warten.
    await bestEffort('close', () async {
      await _peerConnection?.close();
    });
    _peerConnection = null;
    _dataChannel = null;
    _remoteDescriptionSet = false;
    // Neues Offer = neue Session: alte Antworten/ICE sind stale.
    _pendingSignals.clear();
    _candidateBacklog.clear();
    await createOffer(peerId);
  }

  /// Initialisiert eine neue Peer-Verbindung als Initiator.
  Future<void> createOffer(String peerId) async {
    _currentPeerId ??= peerId;
    await _createPeerConnection();
    await _createDataChannel();

    final offer = await _peerConnection!.createOffer();
    await _peerConnection!.setLocalDescription(offer);

    // Jedes Offer bekommt eine neue Generation: damit kann die
    // Gegenseite eine Answer zuordnen, und eine alte Answer kann die
    // neue PeerConnection nicht mehr verseuchen.
    _offerGeneration++;

    _sendSignaling({
      'kind': 'offer',
      'from': _myUserId ?? _currentPeerId,
      'sdp': offer.sdp,
      'gen': _offerGeneration,
    });
  }

  /// Erstellt eine Peer-Verbindung als Empfänger.
  ///
  /// Der Peer ist seit [connect] fixiert (_currentPeerId) und wird hier
  /// NICHT mehr aus der Nachricht übernommen (Audit H8: ein Angreifer
  /// konnte sich per gefälschtem `from` als Peer etablieren).
  Future<void> handleOffer(
    String peerId,
    String offerSdp, {
    int? generation,
  }) async {
    _currentPeerId ??= peerId;
    // Stale Verbindungsversuche verwerfen, damit ein Re-Offer des
    // Initiators (Retry) übernommen wird statt zu verhallen.
    if (!_isConnected) {
      await bestEffort('close', () async {
        await _peerConnection?.close();
      });
      _peerConnection = null;
      _dataChannel = null;
      _remoteDescriptionSet = false;
    }
    await _createPeerConnection();

    _peerConnection!.onDataChannel = (channel) {
      _setupDataChannel(channel);
    };

    await _peerConnection!.setRemoteDescription(
      RTCSessionDescription(offerSdp, 'offer'),
    );
    _remoteDescriptionSet = true;
    // Pufferierte ICE-Kandidaten (vor der Remote-Description eingetroffen)
    // jetzt nachreichen - sie sind nicht verloren.
    await _flushCandidateBacklog();
    final answer = await _peerConnection!.createAnswer();
    await _peerConnection!.setLocalDescription(answer);

    _sendSignaling({
      'kind': 'answer',
      'from': _myUserId ?? _currentPeerId,
      'sdp': answer.sdp,
      // Die Generation des Offers durchreichen: so erkennt der
      // Initiator, dass die Answer zu seinem aktuellen Offer gehört.
      'gen': ?generation,
    });
  }

  /// Verarbeitet eine Answer vom Initiator (nur mit existierender
  /// PeerConnection - sonst wird die Answer verworfen statt zu crashen).
  Future<void> handleAnswer(String peerId, String answerSdp) async {
    final pc = _peerConnection;
    if (pc == null) {
      if (kDebugMode) {
        _melde(
          'Die Antwort des Partners kam ohne Verbindung an und wurde '
          'verworfen.',
        );
      }
      return;
    }
    await pc.setRemoteDescription(RTCSessionDescription(answerSdp, 'answer'));
    _remoteDescriptionSet = true;
    await _flushCandidateBacklog();
  }

  /// Verarbeitet einen ICE-Kandidaten. Kandidaten, die VOR der
  /// Remote-Description (oder gar vor der PeerConnection) eintreffen,
  /// werden gepuffert statt verworfen (Fix: Kandidatenverlust beim
  /// Offer-Handling). Die Flush-Punkte (handleOffer/handleAnswer)
  /// reichen sie nach setRemoteDescription nach.
  Future<void> handleIceCandidate(
    String peerId,
    RTCIceCandidate candidate,
  ) async {
    if (!_remoteDescriptionSet) {
      _candidateBacklog.add(candidate);
      if (_candidateBacklog.length > 100) _candidateBacklog.removeAt(0);
      return;
    }
    final pc = _peerConnection;
    if (pc == null) return;
    await pc.addCandidate(candidate);
  }

  /// Reicht gepufferte ICE-Kandidaten nach (nach setRemoteDescription).
  Future<void> _flushCandidateBacklog() async {
    final pc = _peerConnection;
    if (pc == null || _candidateBacklog.isEmpty) return;
    for (final candidate in _candidateBacklog) {
      try {
        await pc.addCandidate(candidate);
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[WebRTC] Backlog-Kandidat fehlgeschlagen: $e');
        }
      }
    }
    _candidateBacklog.clear();
  }

  /// Sendet ein Relay-Wake-up-Signal an den Peer (nur wenn ein Signaling-
  /// Kanal referenziert ist). Bewusst ohne Payload - der Empfänger holt
  /// selbst via relay_fetch ab; der Server sieht nur das Ping-Signal.
  Future<void> sendRelayPing() async {
    final myId = _myUserId;
    final peerId = _currentPeerId;
    if (myId == null || peerId == null) return;
    final channel = _signalingKanaele[_topicFuer(myId, peerId)];
    if (channel == null) return;
    try {
      await channel.sendBroadcastMessage(
        event: 'signal',
        payload: {'kind': 'relay-ping', 'from': _myUserId ?? _currentPeerId},
      );
    } catch (e) {
      _melde('Die Relay-Weckmeldung ist fehlgeschlagen.', e);
    }
  }
}
