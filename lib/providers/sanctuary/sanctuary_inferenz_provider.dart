// Die Inferenz im Sanctuary (Plan 0.11.0) - der Zustand und der Weg
// zum Modell.
//
// DER WEG: Der Provider hält den Zustand der Reflexion (sie ruht, das
// Modell lädt, die Antwort kommt, ein Fehler) - dazu das Gespräch als
// Verlauf und die gewählte Gesprächsrolle (NUTZERWUNSCH 18.12.2026:
// "Der Chat soll mehr wie der Chat mit anderen echten Personen
// aufgebaut sein." und "dann kann man auswählen zwischen z. B.
// Unterhalten, Unterstützung und co."). Die Engine kommt von außen (im
// Test eine nachgebaute) - so muss dieser Weg ohne llama.cpp prüfbar
// sein.
//
// DIE SCHUTZSCHICHT: Die Krisen-Erkennung läuft ZWEIMAL - einmal auf
// dem Text des Menschen (das Feld) und einmal auf der Antwort des
// Modells. Die zweite Prüfung ist die, die den Plan verlangt: "die
// Erkennung läuft zusätzlich zum Modell, nicht nur bei einer
// Modellantwort".
import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_gedankengang.dart';
import 'package:thestia/services/sanctuary/sanctuary_krise.dart';
import 'package:thestia/services/sanctuary/sanctuary_lade_merker.dart';
import 'package:thestia/services/sanctuary/sanctuary_llama_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/sanctuary/sanctuary_prompt.dart';

/// Die Engine (im Test eine nachgebaute).
///
/// DER WEG: In der App ist es die llama.cpp-Engine. Der Test setzt
/// eine nachgebaute ein - auf dem Testrechner läuft kein llama.cpp.
final sanctuaryEngineProvider = Provider<SanctuaryEngine>((ref) {
  return SanctuaryLlamaEngine(merker: ref.watch(sanctuaryLadeMerkerProvider));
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
    this.gedankengang = '',
    this.gedankDauer,
    this.absender,
    this.fehler,
    this.modellGeladen = false,
    this.modellPfad,
    this.verlauf = const <SanctuaryChatNachricht>[],
    this.rolle = sanctuaryStandardRolle,
    this.denkstufe = false,
    this.ladeUnfallPfad,
    this.ladeUnfallGesperrt = true,
  });

  /// Wie weit es ist.
  final InferenzPhase phase;

  /// Die Antwort (bis hierher).
  final String antwort;

  /// Der Gedankengang der laufenden Antwort (Denkstufe an).
  ///
  /// NUTZERWUNSCH (20.12.2026): "Der Gedankengang IM GESPRÄCH sichtbar
  /// - … als AUFKLAPPBARES Element ('Denkt nach…' während des Laufs)."
  /// Er wächst live mit und bleibt von der Antwort getrennt (siehe
  /// sanctuaryTrenneAntwort).
  final String gedankengang;

  /// Wie lange der Gedankengang gedauert hat (in Sekunden).
  ///
  /// NUTZERWUNSCH (21.12.2026): "Nachgedacht für X Sekunden" - gemessen
  /// ab Lade-/Antwortstart. Gesetzt, sobald der Lauf fertig ist.
  final int? gedankDauer;

  /// Der Anzeige-Name des Modells, das die aktuelle Antwort schreibt
  /// (null, wenn noch nichts geschrieben wird).
  ///
  /// NUTZERWUNSCH (20.12.2026): "Die Modell-Antworten sollen das MODELL
  /// ALS ABSENDER zeigen (wie eine Person im Chat)."
  final String? absender;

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

  /// Das Gespräch bis hierher (die Blasen des Verlaufs).
  ///
  /// NUTZERWUNSCH (18.12.2026): "Der Chat soll mehr wie der Chat mit
  /// anderen echten Personen aufgebaut sein." Der Verlauf ist das
  /// Gedächtnis des Gesprächs - die vorige Antwort wandert beim
  /// nächsten Senden hinein (siehe
  /// [SanctuaryInferenzNotifier.starte]), damit die ANTWORT-Karte
  /// immer die jüngste Antwort zeigt und der Rest als Blasen steht.
  final List<SanctuaryChatNachricht> verlauf;

  /// Die gewählte Gesprächsrolle (der System-Prompt).
  ///
  /// NUTZERWUNSCH (18.12.2026): "dann kann man auswählen zwischen z. B.
  /// Unterhalten, Unterstützung und co." Die Wahl bleibt während der
  /// Sitzung erhalten - sie liegt hier im Provider-Zustand und nicht im
  /// Bildschirm.
  final SanctuaryGespraechsrolle rolle;

  /// Ist die Denkstufe eingeschaltet?
  ///
  /// NUTZERWUNSCH (20.12.2026): "ein-/ausschaltbar, als GLÜHBIRNE auf
  /// der Ebene des Chatfelds … Die Einstellung wirkt auf den nächsten
  /// Lade-/Antwortlauf und bleibt pro Gespräch gespeichert." AN = das
  /// Modell überlegt sichtbar (LFM3-Familie), AUS = direkte Antwort.
  final bool denkstufe;

  /// Der Pfad des Modells, bei dem der letzte Ladeversuch die App
  /// beendet hat (null = keiner bekannt).
  ///
  /// DER WEG (19.12.2026, NUTZERBEFUND "Wenn ich das KI Modell lade
  /// schließt sich die App"): Der Lade-Merker macht diesen Fall
  /// sichtbar - die Oberfläche zeigt eine Hinweiszeile, und dieses
  /// Modell wird nicht noch einmal geladen (siehe
  /// [SanctuaryInferenzNotifier.ladeUnfallPruefen]).
  final String? ladeUnfallPfad;

  /// Gilt die Sperre für den Unfall noch (derselbe Build)?
  ///
  /// DER WEG (20.12.2026, NUTZERBEFUND "wenn jetzt ein fix machst und
  /// es dann trotzdem nicht starten können weil das Zeug verweigert
  /// wurde"): Der Merker ist build-bezogen. Nach einem Update (anderer
  /// Build als beim Absturz) ist [ladeUnfallPfad] noch gesetzt - die
  /// Hinweiszeile erscheint dann einmalig, gesperrt wird aber NICHT
  /// mehr ([ladeUnfallFuer] bleibt falsch).
  final bool ladeUnfallGesperrt;

  /// Hat der letzte Ladeversuch MIT diesem Modell die App beendet -
  /// und gilt die Sperre in diesem Build noch?
  ///
  /// DER WEG: Die Oberfläche sperrt damit den Knopf "Modell laden" -
  /// ein erneuter Versuch wäre der nächste Absturz. Der Vergleich
  /// selbst liegt beim Merker (ein Pfad, eine Wahrheit).
  bool ladeUnfallFuer(String pfad) =>
      ladeUnfallPfad != null &&
      ladeUnfallGesperrt &&
      SanctuaryLadeMerker.gleicherPfad(ladeUnfallPfad!, pfad);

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

  /// Der Start des laufenden Laufs (für die Dauer des Gedankengangs).
  ///
  /// NUTZERWUNSCH (21.12.2026): "Nachgedacht für X Sekunden (gemessen
  /// ab Lade-/Antwortstart)" - gemessen wird ab dem Start des Laufs.
  DateTime? _denkStart;

  bool _gestoppt(int id) => _laufId != id;

  /// Der Lauf, der gerade am Zug ist (null = keiner).
  ///
  /// DER WEG (19.12.2026, NUTZERBEFUND "das Modell lädt sich nicht"):
  /// Ein Lauf, der beim Verlassen des Bildschirms stillgelegt wurde,
  /// konnte den Zustand auf "lädt" stehen lassen - und weil die
  /// Oberfläche den Knopf "Modell laden" während "läuft" sperrt, war
  /// danach ALLES still tot: kein Laden, keine Meldung. Der Merker
  /// unterscheidet einen LAUFENDEN Lauf von einem geisternden
  /// Zustand - nur ein lebendiger Lauf sperrt noch.
  int? _aktiverLauf;

  /// Läuft wirklich etwas? Ein Lauf ist lebendig, solange seine
  /// Nummer die aktuelle ist - abbrechen, entladen und das Verlassen
  /// des Bildschirms zählen den Zähler hoch und legen ihn still.
  bool get _laufLebt => _aktiverLauf != null && _aktiverLauf == _laufId;

  /// Der Merker "unverändert" für [_mitStatus].
  ///
  /// DER WEG: Ein `String?`-Parameter kann "nicht angegeben" nicht von
  /// "ausdrücklich null" unterscheiden - der Lade-Unfall soll aber
  /// beides können (unverändert lassen ODER gezielt wegnehmen). Ein
  /// eigener Marker-Wert kann das unterscheiden.
  static const Object _unveraendert = Object();

  /// Baut einen Zustand, dessen Lade-Status IMMER frisch von der
  /// Engine kommt.
  ///
  /// DER WEG: Eine eigene Buchführung über "ist geladen" wäre irgend-
  /// wann schiefgegangen (zwei Wege, eine Wahrheit). Die Engine weiß,
  /// was in ihrem Speicher liegt - die Anzeige zeigt, was sie sagt.
  /// Gespräch und Rolle wandern unverändert durch (wer sie ändert,
  /// sagt es ausdrücklich).
  SanctuaryInferenz _mitStatus(
    InferenzPhase phase, {
    String antwort = '',
    String? gedankengang,
    Object? gedankeDauer = _unveraendert,
    String? absender,
    String? fehler,
    List<SanctuaryChatNachricht>? verlauf,
    SanctuaryGespraechsrolle? rolle,
    bool? denkstufe,
    Object? ladeUnfallPfad = _unveraendert,
    bool? ladeUnfallGesperrt,
  }) {
    return SanctuaryInferenz(
      phase: phase,
      antwort: antwort,
      // Gedankengang und Absender wandern wie Gespräch und Rolle
      // unverändert durch - wer sie ändert, sagt es ausdrücklich (ein
      // leerer String ist eine echte Änderung, kein "unverändert").
      gedankengang: gedankengang ?? state.gedankengang,
      // Die Dauer gehört zum Gedankengang: ein neuer Lauf setzt beide
      // zurück (explizites null), sonst bleibt der Wert stehen.
      gedankDauer: identical(gedankeDauer, _unveraendert)
          ? state.gedankDauer
          : gedankeDauer as int?,
      absender: absender ?? state.absender,
      fehler: fehler,
      modellGeladen: _engine.istGeladen,
      modellPfad: _engine.geladenerPfad,
      verlauf: verlauf ?? state.verlauf,
      rolle: rolle ?? state.rolle,
      denkstufe: denkstufe ?? state.denkstufe,
      ladeUnfallPfad: identical(ladeUnfallPfad, _unveraendert)
          ? state.ladeUnfallPfad
          : ladeUnfallPfad as String?,
      // Der Sperre-Wert reist IMMER mit dem Pfad (beide zusammen sagen
      // "Hinweis" oder "Hinweis und Sperre") - wer nur den Pfad setzt,
      // lässt den Wert unverändert.
      ladeUnfallGesperrt: ladeUnfallGesperrt ?? state.ladeUnfallGesperrt,
    );
  }

  /// Der Text für einen unerwarteten Fehler.
  ///
  /// AUDIT 4 (M4): der Grund wird nicht mehr verschluckt. Ein
  /// StateError ("Already generating/loading") ist KEIN Speicherproblem
  /// - die alte pauschale Meldung "Vielleicht ist der Speicher zu
  /// voll" war irreführend. Alles andere nennt ab jetzt seinen Grund
  /// (NUTZERBEFUND 19.12.2026: "Das KI Modell lässt sich jetzt zwar
  /// importieren aber nicht laden" - mit einer Meldung ohne Bezug).
  String _fehlerText(Object fehler) => fehler is StateError
      ? 'Das Modell wird gerade geladen oder läuft noch - bitte '
            'einen Moment warten und dann erneut versuchen.'
      : 'Das hat nicht geklappt. Grund: '
            '${SanctuaryEngineFehler.ursache(fehler)}';

  /// Startet die Reflexion (der Text kommt vom Nutzer).
  ///
  /// DER WEG: Das Modell wird nur einmal geladen - danach merkt sich die
  /// Engine, dass es geladen ist, und die zweite Frage läuft sofort.
  /// [modellGroesse] ist die Größe der Datei (die Engine prüft damit
  /// den freien Arbeitsspeicher).
  ///
  /// AUTO-LADEN (NUTZERWUNSCH 20.12.2026): "es lädt AUTOMATISCH beim
  /// Senden der ersten Nachricht" - das Laden steckt schon in
  /// [_ablauf]: wer sendet, lädt (sichtbar als "Modell wird geladen").
  /// Ein eigener "Modell laden"-Knopf ist damit nicht mehr nötig. Gegen
  /// eine Endlosschleife schützt der Lade-Merker (ein gescheiterter
  /// Versuch sperrt bis "Trotzdem versuchen").
  ///
  /// [modellName] ist der Anzeige-Name des Modells - er wird der
  /// Absender der Antwort (NUTZERWUNSCH 20.12.2026: "das MODELL ALS
  /// ABSENDER").
  ///
  /// DER VERLAUF (NUTZERWUNSCH 18.12.2026): "Der Chat soll mehr wie der
  /// Chat mit anderen echten Personen aufgebaut sein." Beim Senden
  /// wandert die vorige Antwort als Blase in den Verlauf, die neue
  /// Nachricht des Menschen gleich hinterher - so sieht die ANTWORT-
  /// Karte immer die jüngste Antwort, und das Modell bekommt das ganze
  /// Gespräch mit (als Nachrichten mit ihren Rollen).
  Future<void> starte(
    String nutzertext, {
    required String modellPfad,
    int? modellGroesse,
    String? modellName,
  }) async {
    // Ein LEIBHAFTER Lauf hat Vorrang - ein geisternder Zustand
    // ("lädt" von einem stillgelegten Lauf) sperrt hier nicht mehr
    // still (siehe [_laufLebt]).
    if (_laufLebt) return;
    if (nutzertext.trim().isEmpty) return;
    final verlauf = <SanctuaryChatNachricht>[
      ...state.verlauf,
      // Die abgebrochene oder gelesene Antwort bleibt im Gespräch -
      // wie in einem echten Chat, wo nichts einfach verschwindet.
      // (Mit ihrem Gedankengang, ihrer Dauer und ihrem Absender,
      // NUTZERWUNSCH 20.12.2026 und 21.12.2026.)
      if (state.antwort.trim().isNotEmpty ||
          state.gedankengang.trim().isNotEmpty)
        _antwortAlsNachricht(),
      SanctuaryChatNachricht.nutzer(nutzertext),
    ];
    await _ablauf(
      verlauf,
      modellPfad: modellPfad,
      modellGroesse: modellGroesse,
      modellName: modellName,
    );
  }

  /// Startet den Versuch erneut - die Nachricht steht schon im Gespräch.
  ///
  /// DER WEG (20.12.2026, NUTZERBEFUND "Beim Laden, also ich gebe eine
  /// Nachricht ein, dann lädt ja das Modell"): Das Modell wird über das
  /// SENDEN geladen. Trifft der Versuch auf die Sperre des Lade-Merkers
  /// (die App starb beim letzten Laden), hebt dieser Weg sie einmalig
  /// auf und wagt den Versuch SOFORT mit der Nachricht, die schon im
  /// Gespräch steht. NOCH EINMAL SENDEN wäre falsch: die Nachricht des
  /// ersten Versuchs liegt bereits im Verlauf - sie käme als zweite
  /// Blase dazu.
  ///
  /// ENDLOSSCHLEIFE GEHT NICHT: Auch dieser Versuch hängt den Merker
  /// vor dem Laden wieder ein - stirbt die App ein zweites Mal, sperrt
  /// sie wieder, und jeder weitere Versuch braucht einen neuen Tipp.
  Future<void> versuchWiederholen({
    required String modellPfad,
    int? modellGroesse,
    String? modellName,
  }) async {
    if (_laufLebt) return;
    if (state.verlauf.isEmpty) {
      // OHNE NACHRICHT gibt es nichts zu erzeugen - dann ist es ein
      // reines Laden, wie es der Weg über das Senden sonst tut.
      await modellLaden(
        pfad: modellPfad,
        modellGroesse: modellGroesse,
        trotzdem: true,
      );
      return;
    }
    final verlauf = <SanctuaryChatNachricht>[
      ...state.verlauf,
      // Die noch nicht übernommene Antwort bleibt als Blase - eine
      // NEUE Nutzernachricht kommt nicht dazu.
      if (state.antwort.trim().isNotEmpty ||
          state.gedankengang.trim().isNotEmpty)
        _antwortAlsNachricht(),
    ];
    await _ablauf(
      verlauf,
      modellPfad: modellPfad,
      modellGroesse: modellGroesse,
      modellName: modellName ?? state.absender,
      trotzdem: true,
    );
  }

  /// Lässt die Antwort auf die letzte Nachricht NEU erzeugen.
  ///
  /// NUTZERWUNSCH (21.12.2026): "NEU GENERIEREN (Wiederholungspfeile,
  /// runder Kreis - lässt die Antwort neu erzeugen)." Der Weg ist wie
  /// bei "Trotzdem versuchen" gelöst (NUTZERWUNSCH 21.12.2026: "keine
  /// doppelten Blasen"): die letzte Nutzernachricht steht schon im
  /// Verlauf, die alte Antwort wird VERWORFEN (sie wandert nicht als
  /// Blase hinein) und der Lauf startet mit demselben Gespräch neu.
  Future<void> neuGenerieren({
    required String modellPfad,
    int? modellGroesse,
    String? modellName,
  }) async {
    if (_laufLebt) return;
    if (state.verlauf.isEmpty) return;
    await _ablauf(
      List<SanctuaryChatNachricht>.of(state.verlauf),
      modellPfad: modellPfad,
      modellGroesse: modellGroesse,
      modellName: modellName ?? state.absender,
    );
  }

  /// Löscht die sichtbare Antwort (der Mülleimer an der Antwort).
  ///
  /// NUTZERWUNSCH (21.12.2026): "Löschen (Mülleimer)" - die Antwort
  /// der Modells verschwindet (sie ist noch nicht ins Gespräch
  /// übernommen). Das GESPRÄCH bleibt erhalten, und das geladene
  /// Modell bleibt im Speicher (anders als beim alten "Antwort
  /// verwerfen" - hier wird nur die Antwort entfernt, nicht alles
  /// zurückgesetzt).
  void antwortLoeschen() {
    if (_laufLebt) return;
    state = _mitStatus(
      state.phase,
      antwort: '',
      gedankengang: '',
      gedankeDauer: null,
    );
  }

  /// Die laufende oder eben fertige Antwort als Blase für den Verlauf
  /// (mit Gedankengang, Dauer und Absender).
  SanctuaryChatNachricht _antwortAlsNachricht() => SanctuaryChatNachricht.ki(
    state.antwort,
    gedanke: state.gedankengang.trim().isEmpty ? null : state.gedankengang,
    gedankeDauer: state.gedankDauer,
    absender: state.absender,
  );

  /// Der gemeinsame Lauf: Modell laden, dann erzeugen (siehe [starte]).
  ///
  /// [trotzdem] hebt die Sperre des Lade-Merkers einmalig auf (der
  /// Knopf "Trotzdem versuchen", 20.12.2026, NUTZERBEFUND "wenn jetzt
  /// ein fix machst und es dann trotzdem nicht starten können weil das
  /// Zeug verweigert wurde").
  ///
  /// DIE DENKSTUFE (NUTZERWUNSCH 20.12.2026): Sie wirkt auf diesen
  /// Lauf - AN heißt, das Modell denkt WIRKLICH (offizielle LFM3-Form
  /// mit geöffnetem Denk-Block, siehe ChatTemplates.kt im Fork), und
  /// der Gedankengang wird vom Antwort-Text getrennt. Bei AUS bleibt
  /// alles wie besprochen (leerer Block, direkte Antwort, keine
  /// Anzeige). Nur Modelle mit Reasoning-Unterstützung bekommen die
  /// Weiche überhaupt mit ([sanctuaryKannDenken]).
  Future<void> _ablauf(
    List<SanctuaryChatNachricht> verlauf, {
    required String modellPfad,
    int? modellGroesse,
    String? modellName,
    bool trotzdem = false,
  }) async {
    final id = ++_laufId;
    _aktiverLauf = id;
    final denkstufeLauf = state.denkstufe && sanctuaryKannDenken(modellPfad);
    // DIE DAUER (NUTZERWUNSCH 21.12.2026): "Nachgedacht für X
    // Sekunden (gemessen ab Lade-/Antwortstart)" - die Uhr läuft also
    // ab dem Start des Laufs (inklusive Laden).
    _denkStart = DateTime.now();
    if (trotzdem) {
      // EINMALIG FREIGEGEBEN: der Eintrag des Merkers geht weg - die
      // Engine legt ihn vor dem Laden ohnehin wieder an. Stirbt die
      // App ein zweites Mal, gilt die Sperre wieder.
      await _engine.ladeUnfallLoesen(modellPfad);
      if (!mounted) return;
    }
    state = _mitStatus(
      InferenzPhase.laedt,
      verlauf: verlauf,
      // Ein neuer Lauf beginnt ohne Gedankengang - der vorige gehört
      // zur vorigen Antwort (die als Blase im Verlauf liegt). Auch die
      // Dauer gehört dorthin und beginnt neu.
      gedankengang: '',
      gedankeDauer: null,
      absender: modellName,
      // Mit dem Knopf ist die Warnzeile abgeräumt: sie gehört zum
      // Merker, und der ist für diesen Versuch gegangen.
      ladeUnfallPfad: trotzdem ? null : _unveraendert,
      ladeUnfallGesperrt: trotzdem ? false : null,
    );
    try {
      await _engine.laden(
        modellPfad,
        threads: 4,
        kontext: 2048,
        groesseBytes: modellGroesse,
      );
      if (_gestoppt(id)) return;
      state = _mitStatus(InferenzPhase.laeuft);
      final roh = StringBuffer();
      await for (final stueck in _engine.erzeuge(
        sanctuarySystemPromptFuer(state.rolle),
        verlauf,
        denkstufe: denkstufeLauf,
      )) {
        if (_gestoppt(id)) return;
        roh.write(stueck);
        state = _antwortschritt(roh.toString(), denkstufeLauf);
      }
      if (_gestoppt(id)) return;
      state = _antwortschritt(roh.toString(), denkstufeLauf, fertig: true);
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
    } finally {
      // Der Lauf ist vorbei (auch über einen Abbruch oder einen
      // frühen Ausstieg) - der Sperr-Merker geht zurück.
      if (_aktiverLauf == id) _aktiverLauf = null;
      // UND der Lade-Merker wird abgeglichen (19.12.2026): Hat der
      // Versuch die App getötet (Merker noch da), erscheint die
      // Hinweiszeile - und wurde sauber geladen, verschwindet sie.
      unawaited(ladeUnfallPruefen());
    }
  }

  /// Ein Schritt der laufenden Antwort: der rohe Text wird in
  /// Gedankengang und Antwort getrennt.
  ///
  /// NUTZERWUNSCH (20.12.2026): "die Trennung muss auch bei
  /// Teil-Antworten stabil sein" - deshalb wird bei JEDEM Stückchen der
  /// ganze Text bis hierher neu zerlegt (siehe sanctuaryTrenneAntwort).
  ///
  /// NUTZERWUNSCH (21.12.2026, "die Blase enthält NUR die eigentliche
  /// Antwort"): getrennt wird IMMER - auch bei ausgeschalteter
  /// Denkstufe darf kein Denk-Text in der Blase landen ("die
  /// Verarbeitung muss auf beide Fälle vorbereitet sein"). Bei
  /// eingeschalteter Denkstufe hat die Chat-Vorlage den Block schon
  /// geöffnet ([blockOffen] in der Zerlegung).
  SanctuaryInferenz _antwortschritt(
    String roh,
    bool denkstufeLauf, {
    bool fertig = false,
  }) {
    final teile = sanctuaryTrenneAntwort(
      roh,
      blockOffen: denkstufeLauf,
      abgeschlossen: fertig,
    );
    // DIE DAUER: erst mit dem Ende des Laufs steht sie fest
    // (NUTZERWUNSCH 21.12.2026: "Nachgedacht für X Sekunden"). Ohne
    // Gedankengang gibt es auch keine Dauer.
    final dauer = fertig && teile.gedanke.trim().isNotEmpty
        ? _denkDauerSekunden()
        : _unveraendert;
    return _mitStatus(
      fertig ? InferenzPhase.fertig : InferenzPhase.laeuft,
      antwort: teile.antwort,
      gedankengang: teile.gedanke,
      gedankeDauer: dauer,
    );
  }

  /// Die Dauer seit dem Start des Laufs in vollen Sekunden (mindestens
  /// eine, null wenn kein Start bekannt).
  int? _denkDauerSekunden() {
    final start = _denkStart;
    if (start == null) return null;
    final sek = DateTime.now().difference(start).inMilliseconds / 1000;
    final gerundet = sek.round();
    return gerundet < 1 ? 1 : gerundet;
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
  ///
  /// [trotzdem] hebt die Verweigerung des Lade-Merkers EINMALIG für
  /// diesen Versuch auf (der Knopf "Trotzdem versuchen", 20.12.2026,
  /// NUTZERBEFUND "wenn jetzt ein fix machst und es dann trotzdem
  /// nicht starten können weil das Zeug verweigert wurde").
  Future<void> modellLaden({
    required String pfad,
    int? modellGroesse,
    bool trotzdem = false,
  }) async {
    // Eine laufende Reflexion hat Vorrang - mitten im Antworten wird
    // nicht neu geladen. Ein geisternder Zustand ("lädt" von einem
    // stillgelegten Lauf) sperrt hier nicht mehr still - ohne diesen
    // Unterschied blieb der Knopf "Modell laden" für immer gesperrt
    // (NUTZERBEFUND 19.12.2026, siehe [_laufLebt]).
    if (_laufLebt) return;
    if (trotzdem) {
      // EINMALIG FREIGEGEBEN: der Eintrag des Merkers geht weg - die
      // Engine legt ihn vor dem Laden ohnehin wieder an. Stirbt die
      // App ein zweites Mal, gilt die Sperre wieder (genau ein
      // Versuch, keine Dauerfreigabe).
      await _engine.ladeUnfallLoesen(pfad);
      if (!mounted) return;
      state = _mitStatus(
        state.phase,
        antwort: state.antwort,
        fehler: state.fehler,
        ladeUnfallPfad: null,
        ladeUnfallGesperrt: false,
      );
    }
    final id = ++_laufId;
    _aktiverLauf = id;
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
    } finally {
      if (_aktiverLauf == id) _aktiverLauf = null;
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
    // dem Anhalten auf demselben Controller landet. Ob wirklich etwas
    // läuft, sagt der Lauf-Merker (nicht der Zustand - der kann einen
    // geisternden "lädt"-Stand haben).
    final laeuftGerade = _laufLebt;
    _laufId++;
    _aktiverLauf = null;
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
  ///
  /// DER WEG: Wie das Verwerfen in der Oberfläche heißt es "Antwort
  /// verwerfen" - verworfen wird die ANTWORT, das Gespräch bleibt als
  /// Verlauf erhalten. Das Modell wird dabei freigegeben (der alte Weg
  /// zurück zum leeren Feld).
  Future<void> zuruecksetzen() async {
    _laufId++;
    await _engine.aufraeumen();
    state = _mitStatus(
      InferenzPhase.ruht,
      gedankengang: '',
      gedankeDauer: null,
    );
  }

  /// Wählt die Gesprächsrolle (der System-Prompt des nächsten Laufs).
  ///
  /// NUTZERWUNSCH (18.12.2026): "...und dann kann man auswählen
  /// zwischen z. B. Unterhalten, Unterstützung und co." Die Wahl liegt
  /// im Provider-Zustand - sie bleibt während der Sitzung erhalten und
  /// wandert mit dem Bildschirm.
  void rolleWaehlen(SanctuaryGespraechsrolle rolle) {
    state = _mitStatus(
      state.phase,
      antwort: state.antwort,
      fehler: state.fehler,
      rolle: rolle,
    );
  }

  /// Schaltet die Denkstufe um (die Glühbirne an der Eingabe).
  ///
  /// NUTZERWUNSCH (20.12.2026): "ein-/ausschaltbar … Die Einstellung
  /// wirkt auf den nächsten Lade-/Antwortlauf und bleibt pro Gespräch
  /// gespeichert." Der laufende Lauf wird nicht umgestellt - seine
  /// Weiche hat er beim Start bekommen.
  void denkstufeWechseln() {
    state = _mitStatus(
      state.phase,
      antwort: state.antwort,
      fehler: state.fehler,
      denkstufe: !state.denkstufe,
    );
  }

  /// Der Gesprächsstand für die Gesprächs-Verwaltung
  /// (lib/providers/sanctuary/sanctuary_gespraeche_provider.dart).
  ///
  /// NUTZERWUNSCH (19.12.2026): "Wenn ich ein Gespräch starte, soll es
  /// entweder nach dem Rausgehen gelöscht werden ... oder es bleibt auf
  /// dem Gerät, bis man es selbst löscht." Der Stand wird beim
  /// Verlassen gebraucht - die laufende Antwort gehört dazu (wie im
  /// Verlauf verschwindet nichts einfach), samt Gedankengang und
  /// Absender (NUTZERWUNSCH 20.12.2026).
  List<SanctuaryChatNachricht> get verlaufFuerGespraech =>
      <SanctuaryChatNachricht>[
        ...state.verlauf,
        if (state.antwort.trim().isNotEmpty ||
            state.gedankengang.trim().isNotEmpty)
          _antwortAlsNachricht(),
      ];

  /// Die gewählte Rolle für die Gesprächs-Verwaltung.
  SanctuaryGespraechsrolle get rolleFuerGespraech => state.rolle;

  /// Die Denkstufe für die Gesprächs-Verwaltung (NUTZERWUNSCH 20.12.2026:
  /// "bleibt pro Gespräch gespeichert").
  bool get denkstufeFuerGespraech => state.denkstufe;

  /// Lädt ein gespeichertes Gespräch in den Zustand (der Verlauf der
  /// Blasen wird ersetzt).
  ///
  /// NUTZERWUNSCH (20.12.2026): "Auch in gespeicherten Gesprächen soll
  /// der Gedankengang mit wiederhergestellt werden." - er steckt in den
  /// Nachrichten ([SanctuaryChatNachricht.gedanke]), die Denkstufe des
  /// Gesprächs wird mit übernommen.
  void gespraechLaden(
    List<SanctuaryChatNachricht> nachrichten, {
    SanctuaryGespraechsrolle? rolle,
    bool? denkstufe,
  }) {
    if (!mounted) return;
    state = _mitStatus(
      InferenzPhase.ruht,
      verlauf: nachrichten,
      rolle: rolle,
      denkstufe: denkstufe,
      gedankengang: '',
      gedankeDauer: null,
    );
  }

  /// Leert das Gespräch (der nächste Besuch beginnt neu).
  void gespraechLeeren() {
    if (!mounted) return;
    state = _mitStatus(
      InferenzPhase.ruht,
      verlauf: const [],
      gedankengang: '',
      gedankeDauer: null,
    );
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
    // DER LADE-UNFALL (19.12.2026): Beim Wiederkommen wird auch der
    // Merker geprüft - ist einer da, hat der letzte Ladeversuch die
    // App beendet. Die Hinweiszeile erscheint dann OHNE einen neuen
    // Ladeversuch (der wäre der nächste Absturz).
    unawaited(ladeUnfallPruefen());
    // EIN GEISTERNDER "LÄDT"-STAND (19.12.2026): Wurde ein Lauf beim
    // Verlassen des Bildschirms stillgelegt (modellFreigeben), blieb
    // der Zustand auf "lädt" stehen - und die Oberfläche sperrt
    // solange den Knopf "Modell laden". Ein solcher Stand wird hier
    // auf "ruht" zurückgesetzt: nur ein LEIBHAFTER Lauf darf noch
    // als "läuft" gelten. Andere Stände (fertig, fehler) bleiben.
    final phase = state.laeuft && !_laufLebt ? InferenzPhase.ruht : state.phase;
    final status = _engine.istGeladen;
    final pfad = _engine.geladenerPfad;
    if (phase == state.phase &&
        state.modellGeladen == status &&
        state.modellPfad == pfad) {
      return;
    }
    state = _mitStatus(phase, antwort: state.antwort, fehler: state.fehler);
  }

  /// Bringt die Hinweiszeile zum Lade-Unfall auf den Stand des Merkers.
  ///
  /// DER WEG (19.12.2026, NUTZERBEFUND "Wenn ich das KI Modell lade
  /// schließt sich die App"): Der Merker sagt, ob die App beim letzten
  /// Ladeversuch gestorben ist. Hier wird daraus der sichtbare
  /// Hinweis - gelesen wird beim Erscheinen des Bildschirms (siehe
  /// [statusAbgleichen]) und nach jedem Ladeversuch. Der Nutzer sieht
  /// die Ursache, OHNE dass die App es noch einmal versucht.
  Future<void> ladeUnfallPruefen() async {
    final pfad = await _engine.ladeUnfall();
    if (!mounted) return;
    // DIE SPERRE IST BUILD-BEZUGEN (20.12.2026): Erst mit dem
    // Sperre-Wert sagt die Engine, ob der Unfall in DIESEM Build
    // passiert ist. Ein Eintrag aus einem anderen Build (nach einem
    // Update) warnt nur noch.
    var gesperrt = false;
    if (pfad != null) {
      gesperrt = await _engine.ladeUnfallGesperrt(pfad);
      if (!mounted) return;
    }
    // OHNE EINTRAG ist der Sperre-Wert egal (gesperrt gibt es nur mit
    // einem Unfall) - dann gilt wie bisher: nichts zu tun, kein
    // Schreiben (H1: beim Verlassen wird nicht geschrieben).
    if (pfad == state.ladeUnfallPfad &&
        (pfad == null || gesperrt == state.ladeUnfallGesperrt)) {
      return;
    }
    state = _mitStatus(
      state.phase,
      antwort: state.antwort,
      fehler: state.fehler,
      ladeUnfallPfad: pfad,
      ladeUnfallGesperrt: gesperrt,
    );
    // EINMALIG (20.12.2026): Ein veralteter Eintrag (anderer Build)
    // räumt sich hier selbst ab - die Warnzeile erscheint genau
    // einmal, danach ist der Merker weg. Ein GÜLTIGER Eintrag
    // (gesperrt) bleibt stehen: er ist das Sicherheitsnetz.
    if (pfad != null && !gesperrt) {
      unawaited(_engine.ladeUnfallLoesen(pfad));
    }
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
