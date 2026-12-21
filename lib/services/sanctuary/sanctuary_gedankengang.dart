// Die Trennung von Gedankengang und Antwort (NUTZERWUNSCH 20.12.2026).
//
// DER NUTZERWUNSCH: "Wenn die Denkstufe AN ist und das Modell nachdenkt,
// soll der Gedankengang IM GESPRÄCH sichtbar sein - aber aufgeräumt:
// als AUFKLAPPBARES Element … Das Antwort-Blasen-Text enthält NUR die
// eigentliche Antwort." Und: "Die Antwort-Verarbeitung muss den
// Denk-Teil vom Antwort-Text TRENNEN."
//
// WARUM DIE TRENNUNG BISHER NICHT GEGRIFFEN HAT (BEFUND 21.12.2026,
// NUTZERBEFUND "Der Denk-Text steht aktuell IN DER ANTWORT"):
//   * DIE MARKEN STIMMEN NICHT: der Parser suchte die Marken
//     "thinking-auf" und "thinking-zu" (die hier früher angenommenen).
//     Die ECHTE Ausgabe der Modelle (und die Chat-Vorlage des Forks,
//     siehe ChatTemplates.kt: QwQTemplate, LFM3Template) schreibt
//     aber die Denk-Marken der LFM3-/QwQ-Familie: auf = "think" in
//     spitzen Klammern, zu = dieselbe Marke mit Schrägstrich davor.
//     Hier im Code heißen die vier Marken [sanctuaryDenkMarkeAuf],
//     [sanctuaryDenkMarkeZu], [sanctuaryDenkMarkeAufAlt] und
//     [sanctuaryDenkMarkeZuAlt] - kein Wunder, dass nichts getrennt
//     wurde und der Denk-Text samt Marke in der Blase landete.
//   * DIE VORLAGE ÖFFNET DEN BLOCK SELBST: bei eingeschalteter
//     Denkstufe endet das Sendeprompt mit einem GEÖFFNETEN Denk-Block
//     (siehe LFM3Template im Fork). Die Modell-Ausgabe beginnt damit
//     MITTEN IM DENK-BLOCK und bringt oft KEINE öffnende Marke mit -
//     nur die schließende. Dieser Fall muss wie der andere mit Marke
//     funktionieren ("die Verarbeitung muss auf beide Fälle
//     vorbereitet sein").
//
// DER WEG (NEU): Die Datei zerlegt den rohen Text in beide Teile -
// auch bei TEIL-Antworten (das Streaming füllt beide Bereiche
// laufend, und die Trennung muss bei jedem Zwischenstand stimmen):
//
//   * ALLES INNERHALB eines Denk-Blocks ist der Gedankengang (mehrere
//     Blöcke werden aneinandergehängt),
//   * alles AUSSERHALB ist die Antwort,
//   * ein noch UNTERBROCHENER Block (kein schließendes Tag) gehört
//     vollständig zum Gedankengang - er wächst sichtbar weiter, bis
//     das Modell das schließende Tag setzt,
//   * beginnt die Ausgabe MITTEN IM BLOCK (die Vorlage hat ihn
//     geöffnet, Parameter [blockOffen]), landet der Text bis zum
//     schließenden Tag im Gedankengang,
//   * Text ohne Denk-Block ist die ganze Antwort (Gedankengang leer),
//   * SCHLUSS-PRÜFUNG ([abgeschlossen]): kam bis zum Ende überhaupt
//     kein schließendes Tag, hat das Modell nicht gedacht, sondern
//     direkt geantwortet (trotz geöffnetem Block) - dann ist der
//     Text die Antwort und kein Gedankengang.
//
// BEIDE MARKENFORMEN: die LFM3-Form (auf = "think" in spitzen
// Klammern, zu = mit Schrägstrich) UND die alte Annahme hier im Code
// ("thinking" in spitzen Klammern) werden verstanden - auch gemischt
// und in anderer Schreibweise (mit Leerzeichen im Tag, groß/klein).
// Eine öffnende Marke mitten im laufenden Block ist ein Fehler des
// Modells und wird ignoriert.
//
// WARUM JEDES MAL NEU: Die Zerlegung bekommt immer den GANZEN Text
// bis hierher (kein Zerlegen der einzelnen Stückchen) - dann kann ein
// Tag, das mitten in einem Stückchen aufgerissen wurde, nichts kaputt
// machen.
//
// SCHREIBWEISE DER MARKEN: sie werden hier aus Zeichen-Escapes
// gebaut (\x3C ist die spitze Klammer auf, \x3E die zu) - als
// wörtliche Tags in Text und Kommentar würden sie an anderer Stelle
// der Werkzeugkette als Denk-Block gelesen und verschluckt.
library;

/// Das Ergebnis der Trennung: Gedankengang und Antwort.
class SanctuaryTrennung {
  const SanctuaryTrennung({required this.gedanke, required this.antwort});

  /// Der Gedankengang (leer, wenn das Modell nicht gedacht hat).
  final String gedanke;

  /// Die eigentliche Antwort (ohne Denk-Markierung).
  final String antwort;
}

/// Die öffnende Marke des Denk-Blocks (die offizielle LFM3-Form:
/// \x3Cthink\x3E).
const String sanctuaryDenkMarkeAuf = '\x3Cthink\x3E';

/// Die schließende Marke des Denk-Blocks (die offizielle LFM3-Form:
/// \x3C/think\x3E).
const String sanctuaryDenkMarkeZu = '\x3C/think\x3E';

/// Die öffnende Marke der alten Annahme (\x3Cthinking\x3E).
///
/// DER WEG: Manche Modelle schreiben "thinking" statt "think" -
/// beide Formen werden gelesen, damit keine Ausgabe wieder in der
/// Blase landet.
const String sanctuaryDenkMarkeAufAlt = '\x3Cthinking\x3E';

/// Die schließende Marke der alten Annahme (\x3C/thinking\x3E).
const String sanctuaryDenkMarkeZuAlt = '\x3C/thinking\x3E';

/// Jede Marke, öffnend oder schließend (auch "Think", mit Leerzeichen
/// im Tag, in jeder Schreibweise).
///
/// DER WEG: Ein gemeinsamer Ausdruck findet beide Formen in einem
/// Durchlauf - die Richtung (auf/zu) entscheidet der Schrägstrich.
final RegExp sanctuaryDenkMarken = RegExp(
  r'\x3C\s*/?\s*(?:thinking|think)\s*\x3E',
  caseSensitive: false,
);

/// Trennt einen rohen Modell-Text in Gedankengang und Antwort.
///
/// [blockOffen]: die Chat-Vorlage hat den Denk-Block schon geöffnet
/// (Denkstufe an) - die Ausgabe beginnt dann MITTEN IM BLOCK, auch
/// ohne öffnende Marke.
///
/// [abgeschlossen]: der Lauf ist vorbei. Kam bis hierher KEINE
/// schließende Marke, gab es keine Denkpause - dann ist der ganze
/// Text die Antwort (siehe die Schluss-Prüfung oben).
///
/// DER WEG (NUTZERWUNSCH 20.12.2026): Der Text wird an den Marken
/// durchgeführt - abwechselnd sammeln Antwort und Gedankengang. Ein
/// noch nicht geschlossener Block landet am Ende vollständig im
/// Gedankengang (er wächst live weiter). Die gesammelten Teile werden
/// sauber zusammengesetzt (jeder Teil ohne seine Ränder, Antwort-
/// Teile mit Leerzeichen, Gedanken-Teile mit Zeilenumbruch) - ein
/// Text ohne Denk-Block bleibt wörtlich erhalten.
SanctuaryTrennung sanctuaryTrenneAntwort(
  String roh, {
  bool blockOffen = false,
  bool abgeschlossen = false,
}) {
  final gedankeTeile = <String>[];
  final antwortTeile = <String>[];
  var imGedanken = blockOffen;
  var hatZuMarke = false;
  var stelle = 0;
  for (final treffer in sanctuaryDenkMarken.allMatches(roh)) {
    final stueck = roh.substring(stelle, treffer.start);
    (imGedanken ? gedankeTeile : antwortTeile).add(stueck);
    stelle = treffer.end;
    final istZu = treffer.group(0)!.contains('/');
    if (istZu) {
      hatZuMarke = true;
      imGedanken = false;
    } else if (!imGedanken) {
      // Eine öffnende Marke mitten im laufenden Block (doppelt
      // geöffnet) ist ein Fehler des Modells - der Block läuft weiter.
      imGedanken = true;
    }
  }
  (imGedanken ? gedankeTeile : antwortTeile).add(roh.substring(stelle));
  // DIE SCHLUSS-PRÜFUNG: bis zum Ende kam keine schließende Marke,
  // und die Ausgabe begann in einem offenen Block - dann hat das
  // Modell nicht gedacht, sondern direkt geantwortet (die Vorlage
  // lässt den Block bei manchen Modellen offen stehen).
  if (abgeschlossen && blockOffen && !hatZuMarke) {
    return SanctuaryTrennung(gedanke: '', antwort: roh.trim());
  }
  return SanctuaryTrennung(
    gedanke: _setzeZusammen(gedankeTeile, '\n'),
    antwort: _setzeZusammen(antwortTeile, ' '),
  );
}

/// Die Teile ohne ihre leeren Ränder, mit [trenner] zusammengesetzt.
String _setzeZusammen(List<String> teile, String trenner) {
  final sauber = <String>[
    for (final t in teile)
      if (t.trim().isNotEmpty) t.trim(),
  ];
  return sauber.join(trenner);
}
