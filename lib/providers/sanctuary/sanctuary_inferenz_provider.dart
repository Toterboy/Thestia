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
  });

  /// Wie weit es ist.
  final InferenzPhase phase;

  /// Die Antwort (bis hierher).
  final String antwort;

  /// Der Fehlertext (null, wenn keiner ist).
  final String? fehler;

  /// Läuft gerade etwas?
  bool get laeuft =>
      phase == InferenzPhase.laedt || phase == InferenzPhase.laeuft;
}

/// Der Zustand der Reflexion.
class SanctuaryInferenzNotifier extends StateNotifier<SanctuaryInferenz> {
  SanctuaryInferenzNotifier(this._engine) : super(const SanctuaryInferenz());

  /// Die Engine (siehe [sanctuaryEngineProvider]).
  final SanctuaryEngine _engine;

  /// Der Abbruch der laufenden Erzeugung.
  bool _abgebrochen = false;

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
    _abgebrochen = false;
    state = const SanctuaryInferenz(phase: InferenzPhase.laedt);
    try {
      await _engine.laden(
        modellPfad,
        threads: 4,
        kontext: 2048,
        groesseBytes: modellGroesse,
      );
      if (_abgebrochen) return;
      state = const SanctuaryInferenz(phase: InferenzPhase.laeuft);
      final antwort = StringBuffer();
      await for (final stueck in _engine.erzeuge(
        sanctuarySystemPrompt,
        nutzertext,
      )) {
        if (_abgebrochen) return;
        antwort.write(stueck);
        state = SanctuaryInferenz(
          phase: InferenzPhase.laeuft,
          antwort: antwort.toString(),
        );
      }
      if (_abgebrochen) return;
      state = SanctuaryInferenz(
        phase: InferenzPhase.fertig,
        antwort: antwort.toString(),
      );
    } on SanctuaryEngineFehler catch (fehler) {
      if (_abgebrochen) return;
      state = SanctuaryInferenz(
        phase: InferenzPhase.fehler,
        antwort: state.antwort,
        fehler: fehler.text,
      );
    } catch (_) {
      if (_abgebrochen) return;
      state = SanctuaryInferenz(
        phase: InferenzPhase.fehler,
        antwort: state.antwort,
        fehler: SanctuaryEngineFehler.ladenFehlgeschlagen.text,
      );
    }
  }

  /// Bricht die laufende Erzeugung ab.
  void abbrechen() {
    _abgebrochen = true;
    // DER WEG: Auch während des Ladens muss der Abbruch gelten - sonst
    // bliebe der Bildschirm im Zustand "lädt" stehen.
    if (state.laeuft || state.phase == InferenzPhase.laedt) {
      state = SanctuaryInferenz(
        phase: InferenzPhase.ruht,
        antwort: state.antwort,
      );
    }
  }

  /// Setzt den Zustand zurück (der Screen wird verlassen).
  Future<void> zuruecksetzen() async {
    _abgebrochen = true;
    state = const SanctuaryInferenz();
    await _engine.aufraeumen();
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
