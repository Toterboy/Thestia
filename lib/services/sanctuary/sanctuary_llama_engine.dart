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

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:llama_flutter_android/llama_flutter_android.dart';

import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/server/crash_journal.dart';

/// Die Engine auf llama.cpp.
class SanctuaryLlamaEngine implements SanctuaryEngine {
  SanctuaryLlamaEngine({LlamaController? controller, bool? verfuegbar})
    : _controller = controller ?? LlamaController(),
      _eigenerController = controller == null,
      // ignore: prefer_initializing_formals
      _verfuegbar = verfuegbar;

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
    final lauf = Future<void>(() async {
      if (vorher != null) {
        try {
          await vorher;
        } catch (fehler) {
          // Der Fehler des vorigen Laufs interessiert nicht - dieser
          // Lauf lädt jetzt. GEMELDET wird er trotzdem: kein stilles
          // Verschlucken (Gate: check_no_empty_catches).
          debugPrint('[LlamaEngine] voriger Ladevorgang: $fehler');
        }
      }
      await _laden(
        pfad,
        threads: threads,
        kontext: kontext,
        groesseBytes: groesseBytes,
      );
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
    // K1: ein ANDERES Modell? Erst das alte freigeben - sonst wäre der
    // Wechsel ein stiller No-Op, und die Antwort käme weiter vom alten
    // Modell, obwohl der Nutzer ein anderes gewählt hat.
    if (_laeuft) {
      await aufraeumen();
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
      // AUDIT 4 (M4): die URSACHE war bisher weg - kaputte Datei,
      // falsches Format und "Already loading" hießen alle "Vielleicht
      // ist der Speicher zu voll". Der Nutzer sieht weiter die ruhige
      // Meldung, aber die echte Ursache landet im CrashJournal.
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
        debugPrint('[LlamaEngine] Fehlerkanal gestört: $stoerung');
      }
      throw SanctuaryEngineFehler.ladenFehlgeschlagen;
    }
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

  @override
  Stream<String> erzeuge(
    String systemPrompt,
    List<SanctuaryChatNachricht> verlauf, {
    int maxTokens = 384,
    double temperatur = 0.7,
  }) {
    if (!_laeuft) {
      throw SanctuaryEngineFehler.ladenFehlgeschlagen;
    }
    // DER SYSTEM-PROMPT GEHT ALS ERSTE NACHRICHT (NUTZERWUNSCH
    // 18.12.2026): mit Rolle 'system' - das ist der Kanal, über den die
    // gewählte Gesprächsrolle das Verhalten des Modells festlegt. Der
    // Verlauf folgt mit seinen Rollen ('user'/'assistant'), damit das
    // Modell wie ein echter Gesprächspartner weiß, was schon gesagt
    // wurde.
    return _controller.generateChat(
      messages: <ChatMessage>[
        ChatMessage(role: 'system', content: systemPrompt),
        for (final nachricht in verlauf)
          ChatMessage(role: nachricht.rolle.wire, content: nachricht.text),
      ],
      maxTokens: maxTokens,
      temperature: temperatur,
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
      debugPrint('[LlamaEngine] Anhalten fehlgeschlagen: $fehler');
    }
  }

  @override
  Future<void> aufraeumen() async {
    _geladenerPfad = null;
    if (!_laeuft) return;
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
    } on Exception {
      // DER WEG: Das Aufräumen darf nie einen Fehler werfen - der
      // Speicher wird beim Beenden des Bildschirms ohnehin freigegeben.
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
