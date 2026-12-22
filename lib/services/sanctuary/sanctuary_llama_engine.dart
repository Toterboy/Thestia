// Die Engine auf llama.cpp (Plan 0.11.0).
//
// DER WEG: Die Engine spricht mit dem lokalen Fork
// (third_party/llama_flutter_android) - der baut llama.cpp beim Bauen
// der App und legt die Version an EINER Stelle fest (der Release-Tag
// in der CMakeLists des Forks). Ein Update von llama.cpp ist damit
// eine Zeile und ein Neubau.
//
// DIE GRENZEN (ehrlich benannt):
//   * Die Bibliothek gibt es nur für arm64 (die 64-Bit-Geräte). Auf
//     einem 32-Bit-Gerät meldet die Engine "nicht verfügbar".
//   * Der Chat-Format-Vorlage folgt der Engine dem Dateinamen des
//     Modells ("gemma-3-4b-it..." -> die Gemma-Vorlage). Ein umbenanntes
//     Modell bekommt die Standardvorlage.
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:llama_flutter_android/llama_flutter_android.dart';

import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_lade_merker.dart';
import 'package:thestia/services/server/crash_journal.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Die Engine auf llama.cpp.
class SanctuaryLlamaEngine implements SanctuaryEngine {
  SanctuaryLlamaEngine({
    LlamaController? controller,
    bool? verfuegbar,
    SanctuaryLadeMerker? merker,
  }) : _controller = controller ?? LlamaController(),
       _eigenerController = controller == null,
       _merker = merker ?? SanctuaryLadeMerker(),
       // ignore: prefer_initializing_formals
       _verfuegbar = verfuegbar;

  /// Der Lade-Merker (Sicherheitsnetz gegen den stillen Absturz).
  ///
  /// DER WEG (19.12.2026): Bevor das Laden startet, wird der Merker
  /// geschrieben - erst das ZURÜCKKEHREN des Ladens löscht ihn. Stirbt
  /// die App mitten im Laden (nativer Absturz, Low-Memory-Killer),
  /// bleibt er liegen und die App meldet es beim nächsten Start.
  final SanctuaryLadeMerker _merker;

  /// Die Brücke zum nativen Teil.
  ///
  /// NICHT final (Audit 4, N4): dispose() schließt die Streams des
  /// Controllers dauerhaft - nach dem Entladen braucht die Engine einen
  /// FRISCHEN Controller, sonst würde jede spätere Fortschrittsmeldung
  /// auf einen geschlossenen Strom laufen. Bei injizierten Controllern
  /// (Tests) bleibt derselbe.
  LlamaController _controller;

  /// Haben wir den Controller selbst erzeugt (dann darf ersetzt werden)?
  final bool _eigenerController;

  /// Die Antwort auf "läuft das hier?" (null = die Plattform prüfen).
  ///
  /// DER WEG: Der Test kann die Frage beantworten - auf dem Testrechner
  /// gibt es keine llama.cpp-Bibliothek, und ohne diese Möglichkeit
  /// wären die Fehlerwege (Speicher, fehlende Bibliothek) nicht prüfbar.
  final bool? _verfuegbar;

  /// Läuft die Engine gerade? (dann darf kein zweites Modell laden)
  bool _laeuft = false;

  /// Das gerade GELADENE Modell (Audit 4, K1).
  ///
  /// Ohne diesen Merker war ein Modellwechsel ein stiller No-Op: die
  /// zweite laden()-Anfrage kehrte ab, und die "Reflexion" lief weiter
  /// mit dem ALTEN Modell - ohne dass jemandes merkte.
  String? _geladenerPfad;

  /// Der laufende Ladevorgang (Audit 4, K3).
  ///
  /// Zwei gleichzeitige loadModel-Aufrufe werfen im Controller
  /// 'Already loading' - die Aufrufe werden deshalb serialisiert.
  Future<void>? _laedtgerade;

  /// Wie viele Lade-Läufe offen sind (auch die noch wartenden).
  ///
  /// DER WEG (19.12.2026): Mitten im Aufbau darf nicht freigegeben
  /// werden - das würde dem nativen Teil den Speicher unter dem Modell
  /// wegziehen (use-after-free). Der Zähler wird beim Start DES
  /// Lade-Aufrufs hochgezählt (nicht erst beim Laden selbst): ein
  /// Entladen gleich nach dem Laden-Knopf trifft den Lauf sonst nicht.
  /// Ein Freigabe-Wunsch wird dann erledigt, sobald kein Lauf mehr
  /// offen ist.
  int _ladende = 0;

  /// Das Freigeben wurde WÄHREND eines Ladevorgangs gewünscht.
  bool _freigabeGewuenscht = false;

  @override
  bool get verfuegbar {
    // DER WEG: Der Fork baut nur für arm64. Auf allen anderen
    // Plattformen gibt es die Bibliothek nicht - das muss die App
    // wissen, bevor sie es versucht.
    if (_verfuegbar != null) return _verfuegbar;
    if (kIsWeb) return false;
    return Platform.isAndroid;
  }

  @override
  bool get istGeladen => _laeuft;

  @override
  String? get geladenerPfad => _geladenerPfad;

  @override
  Future<void> laden(
    String pfad, {
    required int threads,
    required int kontext,
    int? groesseBytes,
  }) {
    // K3: Ladevorgänge serialisieren. Zwei gleichzeitige
    // loadModel-Aufrufe werfen im Controller 'Already loading' - und
    // dieser Fehler landete als "Speicher voll" beim Nutzer (falsch
    // und irreführend).
    final vorher = _laedtgerade;
    _ladende++;
    // Ein neuer Lade-Wunsch ist die SPÄTERE Entscheidung des Nutzers -
    // er hebt einen noch offenen Freigabe-Wunsch auf (sonst würde der
    // alte Wunsch das gerade geladene Modell gleich wieder freigeben).
    _freigabeGewuenscht = false;
    final lauf = Future<void>(() async {
      if (vorher != null) {
        try {
          await vorher;
        } catch (fehler) {
          // Der Fehler des vorigen Laufs interessiert nicht - dieser
          // Lauf lädt jetzt. GEMELDET wird er trotzdem: kein stilles
          // Verschlucken (Gate: check_no_empty_catches).
          appLog('[LlamaEngine] voriger Ladevorgang: $fehler');
        }
      }
      try {
        await _laden(
          pfad,
          threads: threads,
          kontext: kontext,
          groesseBytes: groesseBytes,
        );
      } finally {
        _ladende--;
        // Der Wunsch "freigeben" aus einem Entladen oder
        // Bildschirm-Verlassen WÄHREND des Ladens: erledigt wird er
        // hier, gleich nach dem Laden - nicht mitten im Aufbau, wo er
        // dem nativen Teil den Speicher wegziehen würde.
        if (_freigabeGewuenscht && _ladende == 0) {
          _freigabeGewuenscht = false;
          await _freigeben();
        }
      }
    });
    _laedtgerade = lauf;
    return lauf;
  }

  Future<void> _laden(
    String pfad, {
    required int threads,
    required int kontext,
    int? groesseBytes,
  }) async {
    if (!verfuegbar) throw SanctuaryEngineFehler.keineBibliothek;
    // K1: dasselbe Modell bleibt geladen (schneller Weg).
    if (_laeuft && _geladenerPfad == pfad) return;
    // DER LADE-MERKER (19.12.2026, NUTZERBEFUND "Wenn ich das KI Modell
    // lade schließt sich die App"): Starb die App beim letzten Lade-
    // versuch MIT diesem Modell in DIESEM Build, ist der Merker noch
    // da. Dann wird NICHT noch einmal geladen (sonst: Endlosschleife
    // starten, laden, sterben) - die Meldung nennt den Weg heraus
    // (Knopf "Trotzdem versuchen", Modell entfernen).
    // BUILD-BEZUG (20.12.2026, NUTZERBEFUND "wenn jetzt ein fix machst
    // und es dann trotzdem nicht starten können weil das Zeug verweigert
    // wurde"): Der Merker aus einem ANDEREN Build sperrt nicht - der
    // neue Build kann gefixt sein (siehe SanctuaryLadeMerker.istGesperrt).
    if (await _merker.istGesperrt(pfad)) {
      throw SanctuaryEngineFehler.ladeUnfall(_dateiname(pfad));
    }
    // K1: ein ANDERES Modell? Erst das alte freigeben - sonst wäre der
    // Wechsel ein stiller No-Op, und die Antwort käme weiter vom alten
    // Modell, obwohl der Nutzer ein anderes gewählt hat.
    // (Nicht über das Aufräumen: das würde den Wunsch hier nur merken,
    // weil dieser Lauf selbst gerade lädt - freigegeben wird direkt.)
    if (_laeuft) {
      await _freigeben();
    }
    // DER ARBEITSSPEICHER (28.11.2026): Bevor das Modell geladen wird,
    // prüft die Engine den freien RAM. Ein Modell passt nicht in einen
    // RAM, der schon voll ist - der Fehler käme sonst erst mitten im
    // Laden und ohne klare Ursache.
    final ram = await _freierRam();
    if (groesseBytes != null &&
        ram > 0 &&
        groesseBytes > (ram * 0.75).round()) {
      throw SanctuaryEngineFehler(
        'kein_arbeitsspeicher',
        'Der freie Arbeitsspeicher reicht für dieses Modell nicht '
            '(das Modell braucht rund ${_inMb(groesseBytes)} MB, frei sind '
            'rund ${_inMb(ram)} MB). Schließe andere Apps und versuche es '
            'noch einmal.',
      );
    }
    // DER MERKER GEHT VOR DEM LADEN REIN (19.12.2026): erst das
    // Zurückkehren des Aufrufs löscht ihn wieder. Stirbt die App
    // mitten im Laden, war das der letzte Schrieb - der Merker bleibt.
    await _merker.setzen(pfad);
    try {
      await _controller.loadModel(
        modelPath: pfad,
        threads: threads,
        contextSize: kontext,
      );
      _laeuft = true;
      _geladenerPfad = pfad;
    } on MissingPluginException {
      // DER FALL: Die Bibliothek fehlt (ein 32-Bit-Gerät oder ein
      // Build ohne den nativen Teil).
      throw SanctuaryEngineFehler.keineBibliothek;
    } catch (fehler) {
      // DER WEG: "catch (Object)" und nicht "catch (Exception)" - auf
      // einem 32-Bit-Gerät fehlt die .so, und das wirft einen Error
      // (UnsatisfiedLinkError), keine Exception. Der Error wäre sonst
      // ungehandelt durchgerutscht.
      if (fehler is MissingPluginException) {
        throw SanctuaryEngineFehler.keineBibliothek;
      }
      // AUDIT 4 (M4) und NUTZERBEFUND 19.12.2026: die URSACHE war
      // bisher weg - kaputte Datei, falsches Format, "unknown model
      // architecture" und "Already loading" hießen alle "Vielleicht
      // ist der Speicher zu voll". GEMELDET wird die Ursache ins
      // CrashJournal, GEZEIGT wird sie ab jetzt auch dem Nutzer
      // (M4: nie still verschlucken).
      try {
        unawaited(
          CrashJournal.capture(
            'sanctuary.laden fehlgeschlagen ($pfad): $fehler',
            StackTrace.current,
          ),
        );
      } catch (stoerung) {
        // Der Fehlerkanal darf selbst nichts auslösen (siehe
        // best_effort.dart) - gestört wird er trotzdem gemeldet.
        appLog('[LlamaEngine] Fehlerkanal gestört: $stoerung');
      }
      throw _ladeFehler(fehler);
    } finally {
      // DIE APP HAT DAS LADEN ÜBERLEBT (mit Erfolg oder mit sichtbarem
      // Fehler): der Merker darf weg. Stirbt die App MITTEN im Laden,
      // erreicht sie diesen Punkt nicht - genau dann bleibt er liegen.
      await _merker.loesenWenn(pfad);
    }
  }

  /// Der Fehler des Ladevorgangs - MIT dem echten Grund (M4).
  ///
  /// NUTZERBEFUND (19.12.2026): "Das KI Modell lässt sich jetzt zwar
  /// importieren aber nicht laden." - mit einer Meldung, die nichts
  /// mit dem Fehler zu tun hatte. Was die Brücke oder die Laufzeit
  /// meldet ("Failed to load model: unknown model architecture:
  /// 'lfm3'"), steht ab jetzt in der Meldung.
  SanctuaryEngineFehler _ladeFehler(Object fehler) {
    if (fehler is StateError && _istWartefehler(fehler.message)) {
      // Der Controller denkt, es sei schon etwas geladen oder ein
      // Ladevorgang liefe - ein reines Warte-/Freigabe-Problem, kein
      // Modellfehler.
      return const SanctuaryEngineFehler(
        'laeuft_noeh',
        'Ein Modell ist noch geladen oder wird gerade geladen - bitte '
            'das Modell entladen und dann erneut versuchen.',
      );
    }
    return SanctuaryEngineFehler.ladenMitGrund(
      SanctuaryEngineFehler.ursache(fehler),
    );
  }

  /// Ist das der bekannte Wartefehler des Controllers ("Already
  /// loading" / "Model already loaded")?
  ///
  /// DER WEG: Nur diese beiden Meldungen bedeuten "zu früh" - alles
  /// andere ist ein echter Fehler und bekommt seinen Grund genannt.
  static bool _istWartefehler(Object nachricht) {
    final text = nachricht.toString().toLowerCase();
    return text.contains('already loading') || text.contains('already loaded');
  }

  /// Der freie Arbeitsspeicher in Bytes (0, wenn er sich nicht lesen
  /// lässt).
  ///
  /// DER WEG: Der native Teil liest ihn aus dem Android-System
  /// (ActivityManager). Schlägt das fehl, ist das kein Grund für einen
  /// Abbruch - dann lädt das Modell eben und meldet seinen Fehler.
  Future<int> _freierRam() async {
    try {
      final info = await _controller.detectGpu();
      return info.freeRamBytes > 0 ? info.freeRamBytes : 0;
    } catch (_) {
      return 0;
    }
  }

  /// Die Bytes als MB (für die Meldung).
  static String _inMb(int bytes) => '${(bytes / (1024 * 1024)).round()}';

  /// Der Dateiname eines Pfads (für die Meldung).
  ///
  /// DER WEG: Auf Windows trennt ein Backslash - deshalb wird auf
  /// beide Trenner geachtet (wie bei SanctuaryModell.name).
  static String _dateiname(String pfad) {
    final datei = pfad.split(RegExp(r'[/\\]')).last;
    return datei.isEmpty ? pfad : datei;
  }

  @override
  Future<String?> ladeUnfall() => _merker.auslesen();

  /// Gilt die Sperre noch? Der Vergleich liegt beim Merker (ein Pfad,
  /// eine Wahrheit) - und er ist build-bezogen (20.12.2026).
  @override
  Future<bool> ladeUnfallGesperrt(String pfad) => _merker.istGesperrt(pfad);

  /// Einmalig freigeben (der Knopf "Trotzdem versuchen"): der Eintrag
  /// geht weg, vor dem nächsten Laden legt die Engine ihn wieder an.
  @override
  Future<void> ladeUnfallLoesen(String pfad) => _merker.loesenWenn(pfad);

  @override
  Stream<String> erzeuge(
    String systemPrompt,
    List<SanctuaryChatNachricht> verlauf, {
    int maxTokens = 384,
    double temperatur = 0.7,
    bool denkstufe = false,
  }) {
    if (!_laeuft) {
      throw SanctuaryEngineFehler.keinModellGeladen;
    }
    // DER SYSTEM-PROMPT GEHT ALS ERSTE NACHRICHT (NUTZERWUNSCH
    // 18.12.2026): mit Rolle 'system' - das ist der Kanal, über den die
    // gewählte Gesprächsrolle das Verhalten des Modells festlegt. Der
    // Verlauf folgt mit seinen Rollen ('user'/'assistant'), damit das
    // Modell wie ein echter Gesprächspartner weiß, was schon gesagt
    // wurde.
    //
    // DIE DENKSTUFE (NUTZERWUNSCH 20.12.2026): [denkstufe] geht als
    // "thinking" an die Chat-Vorlage der Engine - LFM3 öffnet dann den
    // Denk-Block wirklich (offizielle Form), sonst bleibt er leer.
    return _controller.generateChat(
      messages: <ChatMessage>[
        ChatMessage(role: 'system', content: systemPrompt),
        for (final nachricht in verlauf)
          ChatMessage(role: nachricht.rolle.wire, content: nachricht.text),
      ],
      maxTokens: maxTokens,
      temperature: temperatur,
      thinking: denkstufe,
    );
  }

  @override
  Future<void> stopp() async {
    // K2: Die NATIVE Erzeugung anhalten - ohne das läuft llama.cpp bis
    // maxTokens weiter (CPU/Akku), und ein neuer Start meldet
    // "Already generating". Wie das Aufräumen darf das Anhalten nie
    // einen Fehler werfen.
    try {
      await _controller.stop();
    } catch (fehler) {
      // Das Anhalten ist ein Sauber-Machen - es darf nie werfen.
      // GEMELDET wird ein Fehler trotzdem: kein stilles Verschlucken.
      appLog('[LlamaEngine] Anhalten fehlgeschlagen: $fehler');
    }
  }

  @override
  Future<void> aufraeumen() async {
    // WÄHREND eines Ladevorgangs: nicht mitten im Aufbau freigeben
    // (das würde dem nativen Teil den Speicher unter dem Modell
    // wegziehen) - der Wunsch wird gemerkt und gleich nach dem Laden
    // erledigt.
    if (_ladende > 0) {
      _freigabeGewuenscht = true;
      return;
    }
    await _freigeben();
  }

  /// Gibt Modell und Controller frei - der eigentliche Weg.
  ///
  /// NUTZERBEFUND (19.12.2026): Der alte Weg kehrte ab, wenn die
  /// Engine kein Modell "kannte" (`if (!_laeuft) return`). Ein Modell,
  /// das der native Teil NACH einem Entladen noch fertig geladen hat,
  /// blieb dann für immer geladen - jeder weitere Ladeversuch
  /// scheiterte mit "Model already loaded" und einer Meldung ohne
  /// Bezug. Jetzt wird der Controller IMMER freigegeben: er ist der
  /// einzige Weg zum nativen Teil, und sein Dispose ist harmlos, wenn
  /// dort nichts geladen ist.
  Future<void> _freigeben() async {
    _geladenerPfad = null;
    _laeuft = false;
    final alt = _controller;
    // N4: dispose() schließt die Streams des Controllers dauerhaft -
    // ein SELBST erzeugter Controller wird ersetzt, sonst würde jede
    // spätere Fortschrittsmeldung auf einen geschlossenen Strom laufen.
    if (_eigenerController) {
      _controller = LlamaController();
    }
    try {
      await alt.dispose();
    } on Exception catch (fehler) {
      // DER WEG: Das Freigeben darf nie einen Fehler werfen - der
      // Speicher wird beim Beenden des Bildschirms ohnehin freigegeben.
      // GEMELDET wird ein Fehler trotzdem: kein stilles Verschlucken.
      appLog('[LlamaEngine] Freigeben fehlgeschlagen: $fehler');
    }
  }

  @override
  Future<void> entladen() {
    // NUTZERWUNSCH (18.12.2026): "Baue jetzt aber noch ein Entladen-
    // Button vom KI-Modell ein, damit man über Laden und Entladen
    // Kontrolle hat."
    //
    // DER WEG: Das Entladen IST das Aufräumen - ein zweiter Codepfad
    // hätte zwei Wahrheiten über den Speicher. Wie das Aufräumen darf
    // es nie werfen; was nicht sauber frei wird, meldet die Engine
    // nicht als Absturz (genau wie beim Verlassen des Bildschirms).
    return aufraeumen();
  }
}
