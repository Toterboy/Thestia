// Der Teil '_VoiceMessageState'.
//
// DER WEG: Die Datei war zu lang (> 1000 Zeilen). Der Teil
// ist über `part` mit der Hauptdatei verbunden - so bleiben
// die privaten Namen (und der Zugriff auf die privaten Felder)
// unverändert.
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.

part of '../chat_detail_screen.dart';

class _VoiceMessageState extends State<_VoiceMessage> {
  AudioPlayer? _player;
  bool _playing = false;
  bool _sourceLoaded = false;
  Duration _position = Duration.zero;

  /// Ist der Player beim Koordinator bekannt (Audit 15.12.2026)?
  bool _registriert = false;

  /// Hält die Wiedergabe hier an (Tap auf ein Antwort-Zitat: der
  /// zitierte Bereich 0:00 bis [bis] wird vorgespielt, danach Pause).
  Duration? _stoppBei;

  /// Die Länge der Aufnahme. Sie kommt aus den Metadaten der Nachricht
  /// - fehlen die, wird sie beim Laden aus der Datei gelesen (damit
  /// immer eine Dauer angezeigt wird).
  Duration _length = Duration.zero;
  bool _consumed = false; // Datei nach Wiedergabe gelöscht (M-17).

  /// Die Klartext-Datei der Wiedergabe (Audit 15.12.2026) - sie wird
  /// beim Abspielen ODER beim Abbauen der Blase gelöscht (M-17).
  String? _wiedergabePfad;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<PlayerState>? _stateSub;

  /// Deterministische Balken-Form aus der Message-ID: gleiche Nachricht
  /// sieht bei beiden Seiten identisch aus, keine zwei gleichen Wellen.
  List<double> get _bars {
    final seed = widget.msgId.hashCode;
    final rand = Random(seed);
    return List.generate(24, (_) => 0.25 + rand.nextDouble() * 0.75);
  }

  String _fmt(int seconds) {
    final m = seconds ~/ 60;
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _stateSub?.cancel();
    _player?.dispose();
    // AUDIT 15.12.2026: auch beim Abbauen bleibt kein Klartext liegen.
    unawaited(SichereAudiodatei.loescheKlartext(_wiedergabePfad));
    // AUDIT 15.12.2026: der Koordinator darf die Blase nicht halten.
    AudioWiedergabe.abmelden(widget.msgId);
    super.dispose();
  }

  /// Lädt die Datei (einmalig) und verdrahtet die Ströme.
  ///
  /// AUDIT 15.12.2026: Auch beim SPRINGEN (Antwort-Zitat) wird die
  /// Quelle gebraucht - deshalb ist das hier ausgezogen und der Player
  /// meldet sich beim Koordinator an (pausieren/springen).
  Future<void> _ladeQuelle() async {
    final player = _player ??= AudioPlayer();
    if (!_registriert) {
      _registriert = true;
      AudioWiedergabe.anmelden(
        WiedergabeEintrag(
          msgId: widget.msgId,
          player: player,
          pausieren: _pausiere,
          springen: _springen,
        ),
      );
    }
    if (_sourceLoaded) return;
    // AUDIT 15.12.2026: Die Datei liegt VERSCHLÜSSELT auf der Platte
    // (SichereAudiodatei). Für den Player entsteht kurz eine
    // Klartext-Datei - die wird nach dem Abspielen gelöscht (M-17).
    final klartext = await SichereAudiodatei.entpacken(widget.path);
    if (klartext == null) {
      throw StateError('Sprachdatei nicht lesbar');
    }
    _wiedergabePfad = klartext;
    await player.setFilePath(klartext);
    _sourceLoaded = true;
    // Die Dauer aus der Datei, wenn die Nachricht keine mitbringt.
    //
    // BEFUND (07.11.2026, Betreiber): "Dauer der Sprachnachricht
    // anzeigen." Die Dauer kam nur aus den Metadaten der Nachricht.
    // Kamen die nicht an (ältere Geräte, ein Weg ohne Metadaten),
    // stand da "0:00" - obwohl die Datei eine echte Länge hat.
    // Der Player kennt sie: nach dem Laden auslesen.
    final laenge = player.duration;
    if (laenge != null && laenge > Duration.zero) {
      _length = laenge;
    }
    await _posSub?.cancel();
    _posSub = player.positionStream.listen((p) {
      // DAS ANHALTEN AM ZITAT-ENDE (BEFUND 20.12.2026): der zitierte
      // Bereich endet bei _stoppBei - dort wird angehalten.
      final stopp = _stoppBei;
      if (stopp != null && p >= stopp) {
        _stoppBei = null;
        unawaited(_pausiere());
      }
      if (mounted) setState(() => _position = p);
    });
    await _stateSub?.cancel();
    _stateSub = player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed && mounted) {
        AudioWiedergabe.hieltAn(widget.msgId);
        setState(() {
          _playing = false;
          _position = Duration.zero;
          _sourceLoaded = false;
          _consumed = true;
        });
        // Audit M-17: Nach der Wiedergabe wird die entschlüsselte Datei
        // sofort entfernt.
        unawaited(_deletePlayedFile());
      }
    });
  }

  /// Hält diese Wiedergabe an (der Koordinator ruft das auf).
  Future<void> _pausiere() async {
    if (!_playing) return;
    await _player?.pause();
    AudioWiedergabe.hieltAn(widget.msgId);
    if (mounted) setState(() => _playing = false);
  }

  /// Springt zum Anfang des bespielten Bereichs und hält bei der
  /// Sekunde an (Tap auf ein Antwort-Zitat - der zitierte Bereich wird
  /// genau einmal vorgespielt, BEFUND 20.12.2026: der Parameter wurde
  /// bisher ignoriert, es gab immer die ganze Nachricht ab 0:00).
  Future<void> _springen(int bisSekunden) async {
    if (_consumed) return;
    try {
      await _ladeQuelle();
      _stoppBei = bisSekunden > 0 ? Duration(seconds: bisSekunden) : null;
      await _player!.seek(Duration.zero);
      if (mounted) {
        setState(() => _position = Duration.zero);
      }
    } catch (e) {
      debugPrint('[VoiceMessage] Springen fehlgeschlagen: $e');
    }
  }

  Future<void> _toggle() async {
    if (_consumed) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'chat.voiceOnce')),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    try {
      await _ladeQuelle();
      final player = _player!;
      if (_playing) {
        // Echte Pause (v0.9.1): Position bleibt, Fortsetzen per erneutem
        // Tap statt Neustart.
        await _pausiere();
        return;
      }
      // WICHTIG: `play()` NICHT abwarten. just_audio liefert das Future
      // erst fertig, wenn die Aufnahme ZU ENDE ist - während der
      // ganzen Abspielzeit war der Zustand "nicht playing", der
      // Pause-Knopf kam nicht und die Oberfläche tat, als sei nichts
      // passiert.
      unawaited(player.play());
      // AUDIT 15.12.2026: der Koordinator weiß jetzt, WAS spielt -
      // die Aufnahme kann diese Wiedergabe anhalten und beantworten.
      AudioWiedergabe.spielt(widget.msgId);
      if (mounted) setState(() => _playing = true);
    } catch (e) {
      debugPrint('[VoiceMessage] Wiedergabe fehlgeschlagen: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(L10n.t(context, 'chat.voiceOnlyOnce')),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  /// Audit M-17: Löscht die Dateien nach der Wiedergabe - die
  /// verschlüsselte Ablage UND die Klartext-Wiedergabe-Datei.
  Future<void> _deletePlayedFile() async {
    await SichereAudiodatei.loeschen(widget.path);
    await SichereAudiodatei.loescheKlartext(_wiedergabePfad);
    _wiedergabePfad = null;
  }

  @override
  Widget build(BuildContext context) {
    final bars = _bars;
    final totalSeconds = _length.inSeconds > 0
        ? _length.inSeconds
        : widget.durationSeconds;
    final progress = totalSeconds > 0
        ? _position.inMilliseconds / (totalSeconds * 1000)
        : 0.0;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton.filled(
          visualDensity: VisualDensity.compact,
          tooltip: _playing
              ? L10n.t(context, 'intro.review.pause')
              : L10n.t(context, 'intro.review.listen'),
          onPressed: _toggle,
          // Weiß auf Primär-Button (v0.9.1-Fix: vorher Primär auf
          // Primär bei eigenen Nachrichten = unsichtbar).
          icon: Icon(
            _playing ? Icons.pause : Icons.play_arrow,
            size: 20,
            color: Colors.white,
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 132,
          height: 32,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (var i = 0; i < bars.length; i++)
                Container(
                  width: 3,
                  height: 6 + 22 * bars[i],
                  decoration: BoxDecoration(
                    color: _consumed
                        ? widget.textColor.withValues(alpha: 0.25)
                        : widget.textColor.withValues(
                            alpha: i / bars.length <= progress ? 1.0 : 0.4,
                          ),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Text(
          _consumed
              ? L10n.t(context, 'chat.voiceListened')
              : _fmt(totalSeconds),
          style: TextStyle(
            color: widget.textColor,
            fontSize: 12,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
