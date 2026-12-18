// Die Inferenz im Sanctuary (Plan 0.11.0) - der Zustand und der Weg
// zum Modell.
//
// DER WEG: Der Provider hält den Zustand der Reflexion (sie ruht, das
// Modell lädt, die Antwort kommt, ein Fehler). Die Engine kommt von
// außen (im Test eine nachgebaute) - so muss dieser Weg ohne llama.cpp
// prüfbar sein.
//
// DIE SCHUTZSCHICHT: Die Krisen-Erkennung läuft ZWEIMAL - einmal auf
// dem Text des Menschen (das Feld) und einmal auf der Antwort des
// Modells. Die zweite Prüfung ist die, die den Plan verlangt: "die
// Erkennung läuft zusätzlich zum Modell, nicht nur bei einer
// Modellantwort".
import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_krise.dart';
import 'package:thestia/services/sanctuary/sanctuary_llama_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_prompt.dart';

/// Die Engine (im Test eine nachgebaute).
///
/// DER WEG: In der App ist es die llama.cpp-Engine. Der Test setzt
/// eine nachgebaute ein - auf dem Testrechner läuft kein llama.cpp.
final sanctuaryEngineProvider = Provider<SanctuaryEngine>((ref) {
  return SanctuaryLlamaEngine();
});

/// Wie weit die Reflexion ist.
enum InferenzPhase {
  /// Es läuft nichts.
  ruht,

  /// Das Modell wird geladen.
  laedt,

  /// Die Antwort kommt (Token für Token).
  laeuft,

  /// Die Antwort ist fertig.
  fertig,

  /// Es ist etwas schiefgegangen.
  fehler,
}

/// Der Zustand der Reflexion.
class SanctuaryInferenz {
  const SanctuaryInferenz({
    this.phase = InferenzPhase.ruht,
    this.antwort = '',
    this.fehler,
    this.modellGeladen = false,
    this.modellPfad,
  });

  /// Wie weit es ist.
  final InferenzPhase phase;

  /// Die Antwort (bis hierher).
  final String antwort;

  /// Der Fehlertext (null, wenn keiner ist).
  final String? fehler;

  /// Ist das Modell gerade im Speicher?
  ///
  /// NUTZERWUNSCH (18.12.2026): "Baue jetzt aber noch ein Entladen-
  /// Button vom KI-Modell ein, damit man über Laden und Entladen
  /// Kontrolle hat." Die Statuszeile der Oberfläche ("Modell: geladen/
  /// entladen") liest diesen Wert - er wird bei jedem Zustandswechsel
  /// frisch von der Engine geholt (siehe
  /// [SanctuaryInferenzNotifier._mitStatus]).
  final bool modellGeladen;

  /// Der Pfad des geladenen Modells (null = nichts geladen).
  ///
  /// DER WEG: Die Statuszeile nennt auch, WELCHES Modell im Speicher
  /// liegt - nach einem Wechsel der Auswahl sagt sie sonst "geladen",
  /// ohne dass klar ist, von welchem Modell die Rede ist.
  final String? modellPfad;

  /// Läuft gerade etwas?
  bool get laeuft =>
      phase == InferenzPhase.laedt || phase == InferenzPhase.laeuft;
}

/// Der Zustand der Reflexion.
class SanctuaryInferenzNotifier extends StateNotifier<SanctuaryInferenz> {
  SanctuaryInferenzNotifier(this._engine) : super(const SanctuaryInferenz());

  /// Die Engine (siehe [sanctuaryEngineProvider]).
  final SanctuaryEngine _engine;

  /// Zähler der Läufe (Audit 4, K3).
  ///
  /// Jeder Start bekommt eine neue Nummer, jeder Abbruch erhöht den
  /// Zähler - damit ist ein Lauf beendet, sobald ein NEUER beginnt oder
  /// abgebrochen wurde. Ein geteilter Bool genügte nicht: ein zweiter
  /// Start setzte ihn zurück, der erste lief weiter und beide schrieben
  /// in denselben Zustand.
  int _laufId = 0;

  bool _gestoppt(int id) => _laufId != id;

  /// Baut einen Zustand, dessen Lade-Status IMMER frisch von der
  /// Engine kommt.
  ///
  /// DER WEG: Eine eigene Buchführung über "ist geladen" wäre irgend-
  /// wann schiefgegangen (zwei Wege, eine Wahrheit). Die Engine weiß,
  /// was in ihrem Speicher liegt - die Anzeige zeigt, was sie sagt.
  SanctuaryInferenz _mitStatus(
    InferenzPhase phase, {
    String antwort = '',
    String? fehler,
  }) {
    return SanctuaryInferenz(
      phase: phase,
      antwort: antwort,
      fehler: fehler,
      modellGeladen: _engine.istGeladen,
      modellPfad: _engine.geladenerPfad,
    );
  }

  /// Der Text für einen unerwarteten Fehler.
  ///
  /// AUDIT 4 (M4): der Grund wird nicht mehr verschluckt. Ein
  /// StateError ("Already generating/loading") ist KEIN Speicherproblem
  /// - die alte pauschale Meldung "Vielleicht ist der Speicher zu
  /// voll" war irreführend.
  String _fehlerText(Object fehler) => fehler is StateError
      ? 'Das Modell wird gerade geladen oder läuft noch - bitte '
            'einen Moment warten und dann erneut versuchen.'
      : SanctuaryEngineFehler.ladenFehlgeschlagen.text;

  /// Startet die Reflexion (der Text kommt vom Nutzer).
  ///
  /// DER WEG: Das Modell wird nur einmal geladen - danach merkt sich die
  /// Engine, dass es geladen ist, und die zweite Frage läuft sofort.
  /// [modellGroesse] ist die Größe der Datei (die Engine prüft damit
  /// den freien Arbeitsspeicher).
  Future<void> starte(
    String nutzertext, {
    required String modellPfad,
    int? modellGroesse,
  }) async {
    if (state.laeuft) return;
    if (nutzertext.trim().isEmpty) return;
    final id = ++_laufId;
    state = _mitStatus(InferenzPhase.laedt);
    try {
      await _engine.laden(
        modellPfad,
        threads: 4,
        kontext: 2048,
        groesseBytes: modellGroesse,
      );
      if (_gestoppt(id)) return;
      state = _mitStatus(InferenzPhase.laeuft);
      final antwort = StringBuffer();
      await for (final stueck in _engine.erzeuge(
        sanctuarySystemPrompt,
        nutzertext,
      )) {
        if (_gestoppt(id)) return;
        antwort.write(stueck);
        state = _mitStatus(InferenzPhase.laeuft, antwort: antwort.toString());
      }
      if (_gestoppt(id)) return;
      state = _mitStatus(InferenzPhase.fertig, antwort: antwort.toString());
    } on SanctuaryEngineFehler catch (fehler) {
      if (_gestoppt(id)) return;
      state = _mitStatus(
        InferenzPhase.fehler,
        antwort: state.antwort,
        fehler: fehler.text,
      );
    } catch (fehler) {
      if (_gestoppt(id)) return;
      // GEMELDET bleibt der wahre Grund (M4: kein stilles
      // Verschlucken) - angezeigt wird die ruhige Meldung.
      debugPrint('[SanctuaryInferenz] Reflexion: $fehler');
      state = _mitStatus(
        InferenzPhase.fehler,
        antwort: state.antwort,
        fehler: _fehlerText(fehler),
      );
    }
  }

  /// Lädt das gewählte Modell - OHNE eine Reflexion zu starten.
  ///
  /// NUTZERWUNSCH (18.12.2026): "...damit man über Laden und Entladen
  /// Kontrolle hat." Der Knopf "Modell laden" bereitet das Modell vor
  /// (das Laden braucht je nach Modell einige Sekunden) - danach steht
  /// die Statuszeile auf "geladen" und die erste Reflexion startet
  /// sofort.
  ///
  /// [modellGroesse] ist die Größe der Datei (wie bei [starte] prüft
  /// die Engine damit den freien Arbeitsspeicher).
  Future<void> modellLaden({required String pfad, int? modellGroesse}) async {
    // Eine laufende Reflexion hat Vorrang - mitten im Antworten wird
    // nicht neu geladen.
    if (state.laeuft) return;
    final id = ++_laufId;
    state = _mitStatus(InferenzPhase.laedt, antwort: state.antwort);
    try {
      await _engine.laden(
        pfad,
        threads: 4,
        kontext: 2048,
        groesseBytes: modellGroesse,
      );
      if (_gestoppt(id)) return;
      state = _mitStatus(InferenzPhase.ruht, antwort: state.antwort);
    } on SanctuaryEngineFehler catch (fehler) {
      if (_gestoppt(id)) return;
      state = _mitStatus(
        InferenzPhase.fehler,
        antwort: state.antwort,
        fehler: fehler.text,
      );
    } catch (fehler) {
      if (_gestoppt(id)) return;
      // GEMELDET bleibt der wahre Grund (M4: kein stilles
      // Verschlucken) - angezeigt wird die ruhige Meldung.
      debugPrint('[SanctuaryInferenz] Modell laden: $fehler');
      state = _mitStatus(
        InferenzPhase.fehler,
        antwort: state.antwort,
        fehler: _fehlerText(fehler),
      );
    }
  }

  /// Entlädt das Modell (der Knopf des Nutzers).
  ///
  /// NUTZERWUNSCH (18.12.2026): "Baue jetzt aber noch ein Entladen-
  /// Button vom KI-Modell ein, damit man über Laden und Entladen
  /// Kontrolle hat."
  ///
  /// DER WEG: Läuft gerade eine Reflexion, wird ZUERST angehalten -
  /// das Entladen unter einer laufenden nativen Erzeugung würde
  /// llama.cpp in schon freigegebenen Speicher schreiben lassen. Die
  /// Oberfläche graut den Knopf in diesem Fall aus und nennt den Weg
  /// ("erst abbrechen, dann entladen"); hier fängt die zweite
  /// Sicherung ab, falls doch jemand direkt ruft.
  Future<void> entladen() async {
    // ERST ABBRECHEN, DANN ENTLADEN: wie `abbrechen` wird der Lauf
    // über den Zähler stillgelegt - das Anhalten der nativen Erzeugung
    // (K2) wird hier aber ABGEWARTET, damit das Entladen nicht neben
    // dem Anhalten auf demselben Controller landet.
    final laeuftGerade = state.laeuft;
    _laufId++;
    if (laeuftGerade) await _engine.stopp();
    await _engine.entladen();
    // Die Antwort bleibt lesbar - verworfen wird sie über das
    // Zurücksetzen (`zuruecksetzen`). Der Fehler eines vorigen Laufs
    // gehört nicht zum Speicherstand und fällt weg.
    state = _mitStatus(InferenzPhase.ruht, antwort: state.antwort);
  }

  /// Bricht die laufende Erzeugung ab.
  void abbrechen() {
    _laufId++;
    // AUDIT 4 (K2): auch die NATIVE Erzeugung anhalten - sonst
    // dekodiert llama.cpp bis zum Ende weiter (CPU/Akku) und ein
    // neuer Start meldet "Already generating".
    unawaited(_engine.stopp());
    // DER WEG: Auch während des Ladens muss der Abbruch gelten - sonst
    // bliebe der Bildschirm im Zustand "lädt" stehen.
    if (state.laeuft || state.phase == InferenzPhase.laedt) {
      state = _mitStatus(InferenzPhase.ruht, antwort: state.antwort);
    }
  }

  /// Setzt den Zustand zurück (die Antwort wird verworfen).
  Future<void> zuruecksetzen() async {
    _laufId++;
    await _engine.aufraeumen();
    state = _mitStatus(InferenzPhase.ruht);
  }

  /// Gibt das Modell frei, OHNE den Zustand anzufassen (Audit 4, H1).
  ///
  /// DER WEG: Das ist der Aufruf beim Verlassen des Bildschirms. Ein
  /// Zustands-Schreiben wäre hier falsch: beim Weggehen ist das
  /// Element schon abgebaut, und der Notify liefe auf ein totes
  /// Element (live gesehen: "markNeedsBuild on defunct element").
  /// Sehen kann den Zustand ohnehin niemand. Eine noch laufende
  /// Erzeugung hält der Lauf-Zähler an - sie schreibt nicht mehr.
  ///
  /// WEG ZURÜCK (NUTZERWUNSCH 18.12.2026): Weil hier bewusst nicht
  /// geschrieben wird, kann die Anzeige beim Wiederkommen veraltet
  /// sein - [statusAbgleichen] holt sie dann auf den Stand der Engine.
  Future<void> modellFreigeben() async {
    _laufId++;
    await _engine.aufraeumen();
  }

  /// Gleicht die Anzeige an die Engine an (der Bildschirm kommt
  /// zurück).
  ///
  /// DER WEG: [modellFreigeben] darf beim Verlassen nicht in den
  /// Zustand schreiben (H1) - deshalb prüft der zurückkehrende
  /// Bildschirm den echten Stand nach. Ohne diesen Abgleich stünde
  /// "Modell: geladen" da, wo die Engine längst freigegeben hat.
  void statusAbgleichen() {
    final status = _engine.istGeladen;
    final pfad = _engine.geladenerPfad;
    if (state.modellGeladen == status && state.modellPfad == pfad) return;
    state = _mitStatus(
      state.phase,
      antwort: state.antwort,
      fehler: state.fehler,
    );
  }
}

/// Der Zustand der Reflexion.
final sanctuaryInferenzProvider =
    StateNotifierProvider<SanctuaryInferenzNotifier, SanctuaryInferenz>((ref) {
      return SanctuaryInferenzNotifier(ref.watch(sanctuaryEngineProvider));
    });

/// Prüft einen Text auf einen Krisenhinweis (für die Oberfläche).
///
/// DER WEG: Die Erkennung ist eine eigene Funktion (im Dienst), damit
/// Text und Modellantwort auf dem WEG geprüft werden - nicht nur das
/// eine.
SanctuaryKrise? sanctuaryPruefeKrise(String text) => SanctuaryKrise.finde(text);
