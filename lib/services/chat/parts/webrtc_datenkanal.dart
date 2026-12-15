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

/// Der Datenkanal: verschlüsselt senden, empfangen, trennen.
mixin WebRtcDatenkanal on WebRtcBasis {
  /// Sendet eine verschlüsselte Nachricht über den DataChannel.
  Future<void> sendMessage(String plaintext) async {
    if (_dataChannel == null ||
        _dataChannel!.state != RTCDataChannelState.RTCDataChannelOpen) {
      throw StateError('DataChannel nicht verbunden');
    }

    final encrypted = await _encryptionService.encryptMessage(
      _currentPeerId!,
      plaintext,
    );
    final messageJson = jsonEncode({
      'type': 'signal_message',
      'ciphertext': base64Encode(encrypted.serialize()),
      'messageType': encrypted.getType(),
      // Die Protokoll-Generation (Audit 15.12.2026): damit erkennen sich
      // alte und neue Clients - die Voraussetzung für jedes
      // Protokoll-Update (z. B. PQXDH).
      'pv': SignalProtokollVersion.aktuell,
    });

    _dataChannel!.send(RTCDataChannelMessage(messageJson));
  }

  /// Sendet eine verschlüsselte Kontroll-Nachricht (Anruf-Signaling).
  /// Wird beim Empfänger in den Kontroll-Stream statt in den Chat geroutet.
  Future<void> sendControl(Map<String, dynamic> payload) {
    return sendMessage('${WebRTCService.controlPrefix}${jsonEncode(payload)}');
  }

  /// Sendet ein verschlüsseltes Sprachpaket eines Anrufs.
  Future<void> sendCallAudio(Uint8List data, {Map<String, dynamic>? metadata}) {
    return sendBinary(
      data,
      contentType: WebRTCService.callAudioContentType,
      metadata: metadata,
    );
  }

  /// Sendet Binärdaten (Bild, Audio) verschlüsselt.
  ///
  /// TEILUNG (Betreiber 03.12.2026: "Sprachnachrichten, Nachrichten und
  /// Bilder sollen nicht limitiert werden - viel später"): Eine große
  /// Nachricht wird in Rahmen zerlegt, die einzeln unter
  /// [maxSignalEnvelopeBytes] bleiben. Damit gilt die alte Grenze nur
  /// noch pro Rahmen - die Nachricht selbst darf bis
  /// [maxChatNachrichtBytes] groß sein. Klein Nachrichten bleiben ein
  /// einziger Rahmen (unverändertes Draht-Format).
  Future<void> sendBinary(
    Uint8List data, {
    String contentType = 'application/octet-stream',
    Map<String, dynamic>? metadata,
  }) async {
    // Früh prüfen: das ist die Grenze der NACHRICHT (20 MB), nicht des
    // Rahmens - wer sie überschreitet, bekommt einen Fehler statt eines
    // still abgeschnittenen Rests.
    if (data.length > maxChatNachrichtBytes) {
      throw StateError('Nachricht zu groß (${data.length} Bytes)');
    }
    if (_dataChannel == null ||
        _dataChannel!.state != RTCDataChannelState.RTCDataChannelOpen) {
      throw StateError('DataChannel nicht verbunden');
    }

    final teile = zerlegeNachricht(
      data,
      gruppe: neueTeilungsId(),
      metadata: metadata,
    );
    for (final teil in teile) {
      // Pro Teil DER Kanal-Check: bricht der Kanal mitten drin ab,
      // wirft das mit StateError - der P2P-Dienst puffert die GANZE
      // Nachricht dann ein und sendet sie beim nächsten Öffnen erneut.
      await _sendeRahmen(teil.daten, contentType, teil.metadata);
    }
  }

  /// Sendet EINEN (passend großen) verschlüsselten Rahmen.
  Future<void> _sendeRahmen(
    Uint8List data,
    String contentType,
    Map<String, dynamic>? metadata,
  ) async {
    if (_dataChannel == null ||
        _dataChannel!.state != RTCDataChannelState.RTCDataChannelOpen) {
      throw StateError('DataChannel nicht verbunden');
    }

    final encrypted = await _encryptionService.encryptBinary(
      _currentPeerId!,
      data,
    );
    final envelope = <String, dynamic>{
      'type': 'signal_binary',
      'ciphertext': base64Encode(encrypted.serialize()),
      'messageType': encrypted.getType(),
      'contentType': contentType,
      // Die Protokoll-Generation (Audit 15.12.2026) - siehe sendMessage.
      'pv': SignalProtokollVersion.aktuell,
    };
    if (metadata != null) {
      envelope['metadata'] = metadata;
    }
    final messageJson = jsonEncode(envelope);

    _dataChannel!.send(RTCDataChannelMessage(messageJson));
  }

  /// Erstellt die PeerConnection mit dynamischer ICE-Konfiguration
  /// (ice-config Edge Function, Fallback: statische EU-STUN-Liste).
  @override
  Future<void> _createPeerConnection() async {
    final config = <String, dynamic>{
      'iceServers': await resolveIceServers(),
      'iceTransportPolicy': 'all',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
    };

    _peerConnection = WebRTCService.peerConnectionFactory != null
        ? await WebRTCService.peerConnectionFactory!(config)
        : await createPeerConnection(config);

    _peerConnection!.onIceCandidate = (candidate) {
      if (_currentPeerId != null) {
        _sendSignaling({
          'kind': 'ice',
          'from': _myUserId ?? _currentPeerId,
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        });
      }
    };

    _peerConnection!.onIceConnectionState = (state) {
      _lastIceState = state;
      _iceConnectionStateController.add(state);
      if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _isConnected = true;
      } else if (state ==
              RTCIceConnectionState.RTCIceConnectionStateDisconnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateFailed ||
          state == RTCIceConnectionState.RTCIceConnectionStateClosed) {
        _isConnected = false;
      }
    };
  }

  /// Erstellt den DataChannel (nur Initiator).
  @override
  Future<void> _createDataChannel() async {
    final channel = await _peerConnection!.createDataChannel(
      WebRTCService._dataChannelLabel,
      RTCDataChannelInit(),
    );
    _setupDataChannel(channel);
  }

  /// Konfiguriert den DataChannel-Handler.
  @override
  void _setupDataChannel(RTCDataChannel channel) {
    _dataChannel = channel;

    channel.onDataChannelState = (state) {
      _connectionStateController.add(state);
      if (kDebugMode) debugPrint('[WebRTC] DataChannel state: $state');
    };

    channel.onMessage = (message) {
      _handleIncomingMessage(message);
    };
  }

  /// Verarbeitet eingehende verschlüsselte Nachrichten.
  Future<void> _handleIncomingMessage(RTCDataChannelMessage message) async {
    try {
      // BEFUND (01.12.2026, gefunden in der Coverage-Nachschuss-Welle):
      // Diese Prüfung las VORHER beide Getter - und
      // RTCDataChannelMessage (webrtc_interface) hält Text und Bytes in
      // EINEM Feld und wirft beim fremden Getter: `binary` bei einer
      // Textnachricht, `text` bei Bytes. Für JEDE normale Nachricht
      // (Text unter 512 KB) fiel damit der rechte Zweig des || an, der
      // TypeError landete im Catch ("nicht entschlüsselt") und die
      // Nachricht wurde verworfen - der Direktkanal konnte so nie eine
      // Nachricht ankommen lassen. Die Alt-Tests prüften nur, dass der
      // Kanal überlebt, nicht, dass etwas ankommt; deshalb war der
      // Fehler unsichtbar. Jetzt liest jeder Zweig nur seinen eigenen
      // Getter.
      if (message.isBinary) {
        if (message.binary.lengthInBytes > WebRTCService._maxEnvelopeBytes) {
          _melde('Eine Nachricht war zu groß und wurde verworfen.');
          return;
        }
        // Der eigene Versand packt Bytes in die Text-Hülle (base64
        // darin) - reine Bytes auf dem Draht gehören damit nicht zum
        // Format. Verworfen mit Meldung, statt dass der Text-Getter
        // darauf einen TypeError wirft.
        _melde('Eine Nachricht war nicht lesbar und wurde verworfen.');
        return;
      }
      if (message.text.length > WebRTCService._maxEnvelopeBytes) {
        _melde('Eine Nachricht war zu groß und wurde verworfen.');
        return;
      }
      final envelope = SignalEnvelope.parse(message.text);
      if (envelope == null) {
        // BEFUND (22.11.2026, Fuzzing): Die Hülle kommt von der
        // GEGENSEITE. Vorher standen hier Casts (`as Map`, `as String`,
        // `as int`) und ein `base64Decode` - jeder davon wirft bei
        // einer falschen Eingabe. Eine bösartige Nachricht hat damit
        // den Kanal abbrechen lassen. Jetzt: weg damit, weiter gehts.
        _melde('Eine Nachricht war nicht lesbar und wurde verworfen.');
        return;
      }
      final type = envelope.typ == SignalEnvelopeType.binary
          ? 'signal_binary'
          : 'signal_message';
      // POST-QUANTEN (Audit 15.12.2026): zuerst die PQ-Hülle öffnen
      // (falls vorhanden) - danach wird wie gewohnt deserialisiert.
      final ciphertext = await _encryptionService.oeffneHuelle(
        _currentPeerId!,
        base64Decode(envelope.ciphertext),
      );
      final messageType = envelope.messageType;

      if (type == 'signal_message') {
        final CiphertextMessage signalMessage =
            messageType == CiphertextMessage.prekeyType
            ? PreKeySignalMessage(ciphertext)
            : SignalMessage.fromSerialized(ciphertext);

        final plaintext = await _encryptionService.decryptMessage(
          _currentPeerId!,
          signalMessage,
        );
        // Kontroll-Nachrichten (Anruf-Signaling) vom Chat-Verlauf trennen.
        // Fällt der JSON-Parse fehl (z. B. Nutzer-Text mit CALL:-Präfix),
        // landet die Nachricht als normaler Chat-Text statt zu
        // verschwinden (Fix: "Nachricht kommt nicht an").
        if (plaintext.startsWith(WebRTCService.controlPrefix)) {
          final payload = bestEffortOrSync<Map<String, dynamic>?>(
            'jsonDecode',
            () {
              final dekodiert = jsonDecode(
                plaintext.substring(WebRTCService.controlPrefix.length),
              );
              return dekodiert is Map<String, dynamic> ? dekodiert : null;
            },
            null,
          );
          if (payload != null) {
            _controlController.add(payload);
            return;
          }
        }
        _incomingMessageController.add(plaintext);
      } else {
        // Binärdaten müssen mit decryptBinary entschlüsselt werden,
        // da decryptMessage einen UTF-8-Text-Decoder anwendet.
        final CiphertextMessage signalMessage =
            messageType == CiphertextMessage.prekeyType
            ? PreKeySignalMessage(ciphertext)
            : SignalMessage.fromSerialized(ciphertext);

        final plaintext = await _encryptionService.decryptBinary(
          _currentPeerId!,
          signalMessage,
        );
        final contentType = envelope.contentType;
        // Die Metadaten sind im Leser schon begrenzt (Audit S3).
        final record = (
          data: plaintext,
          contentType: contentType,
          metadata: envelope.metadata,
        );
        // Anruf-Sprachpakete in den Kontroll-Stream, sonst normaler
        // Binärkanal (Bilder, Sprachnachrichten).
        if (contentType == WebRTCService.callAudioContentType) {
          _controlAudioController.add(record);
        } else {
          _incomingBinaryController.add(record);
        }
      }
    } catch (e) {
      _melde('Eine Nachricht konnte nicht entschlüsselt werden.', e);
    }
  }

  /// Setzt nur die PEER-Verbindung zurück - die Signal-Kanäle bleiben
  /// offen (Präsenz, 07.12.2026).
  Future<void> _peerZuruecksetzen() async {
    _dataChannel?.close();
    await _peerConnection?.close();
    _peerConnection = null;
    _dataChannel = null;
    _currentPeerId = null;
    _myUserId = null;
    _isConnected = false;
    _remoteDescriptionSet = false;
    _lastOfferSdp = null;
    _pendingSignals.clear();
    _candidateBacklog.clear();
  }

  /// Schließt die Verbindung UND alle Signal-Kanäle (Abmelden).
  Future<void> close() async {
    await _peerZuruecksetzen();
    await _alleSignalkanaeleZu();
  }

  /// Nimmt alle Signal-Kanäle ab.
  Future<void> _alleSignalkanaeleZu() async {
    for (final kanal in _signalingKanaele.values) {
      await bestEffort('unsubscribe', kanal.unsubscribe);
    }
    _signalingKanaele.clear();
  }

  /// Unterbricht die Präsenz: Kanäle zu, Verbindung zu.
  ///
  /// BETREIBERWUNSCH (07.12.2026): "Wenn App minimiert nach 5 Sekunden
  /// P2P unterbrechen." Und: "P2P niemals wenn jemand nicht in der App
  /// ist." - ohne abonnierte Kanäle kommt kein Angebot mehr durch.
  Future<void> praezenzStoppen() async {
    await _peerZuruecksetzen();
    await _alleSignalkanaeleZu();
  }

  /// Hält die Signal-Kanäle der gegebenen Peers offen (Präsenz).
  ///
  /// Wer in der App ist, hält die Kanäle seiner Matches offen - so
  /// kommt ein Angebot auch dann an, wenn die andere Person nur in der
  /// App ist und nicht im selben Chat.
  Future<void> praezenzStarten({
    required String myUserId,
    required List<String> peerIds,
  }) async {
    _myUserId = myUserId;
    _encryptionService.localUserId ??= myUserId;
    await _realtimeAuthErneuern();
    for (final peerId in peerIds) {
      await _kanalSichern(myUserId, peerId, praesenz: true);
    }
  }

  /// Trennt die Realtime-Kanäle und gibt Ressourcen frei.
  Future<void> dispose() async {
    await close();
    await _alleSignalkanaeleZu();
    _incomingMessageController.close();
    _incomingBinaryController.close();
    _controlController.close();
    _controlAudioController.close();
    _connectionStateController.close();
    _iceConnectionStateController.close();
    _relayPingController.close();
  }
}
