// Die Trennung von Gedankengang und Antwort (NUTZERWUNSCH 20.12.2026).
//
// DER NUTZERWUNSCH: "Wenn die Denkstufe AN ist und das Modell nachdenkt,
// soll der Gedankengang IM GESPRÄCH sichtbar sein - aber aufgeräumt:
// als AUFKLAPPBARES Element … Das Antwort-Blasen-Text enthält NUR die
// eigentliche Antwort." Und: "Die Antwort-Verarbeitung muss den
// Denk-Teil vom Antwort-Text TRENNEN."
//
// DER WEG: Bei eingeschalteter Denkstufe schreibt das Modell in der
// offiziellen LFM3-Form erst einen Denk-Block (bis zum schließenden
// Tag) und danach die Antwort. Diese Datei zerlegt den rohen Text in
// beide Teile - auch bei TEIL-Antworten (das Streaming füllt beide
// Bereiche laufend, und die Trennung muss bei jedem Zwischenstand
// stimmen):
//
//   * alles AUSSERHALB der Denk-Blöcke ist die Antwort,
//   * alles INNERHALB ist der Gedankengang (mehrere Blöcke werden
//     aneinandergehängt),
//   * ein noch UNTERBROCHENER Block (kein schließendes Tag) gehört
//     vollständig zum Gedankengang - er wächst sichtbar weiter, bis das
//     Modell das schließende Tag setzt,
//   * Text ohne Denk-Block ist die ganze Antwort (Gedankengang leer).
//
// WARUM JEDES MAL NEU: Die Zerlegung bekommt immer den GANZEN Text
// bis hierher (kein Zerlegen der einzelnen Stückchen) - dann kann ein
// Tag, das mitten in einem Stückchen aufgerissen wurde, nichts kaputt
// machen.
library;

/// Das Ergebnis der Trennung: Gedankengang und Antwort.
class SanctuaryTrennung {
  const SanctuaryTrennung({required this.gedanke, required this.antwort});

  /// Der Gedankengang (leer, wenn das Modell nicht gedacht hat).
  final String gedanke;

  /// Die eigentliche Antwort (ohne Denk-Markierung).
  final String antwort;
}

/// Die Marken des Denk-Blocks (die offizielle LFM3-Form).
const String sanctuaryDenkMarkeAuf = '<thinking>';
const String sanctuaryDenkMarkeZu = '</thinking>';

/// Trennt einen rohen Modell-Text in Gedankengang und Antwort.
///
/// DER WEG (NUTZERWUNSCH 20.12.2026): Der Text wird zeichenweise durch
/// die Marken des Denk-Blocks geführt - abwechselnd sammeln Antwort und
/// Gedankengang. Ein noch nicht geschlossener Block landet am Ende
/// vollständig im Gedankengang (er wächst live weiter). Die gesammelten
/// Teile werden sauber zusammengesetzt (jeder Teil ohne seine Ränder,
/// Antwort-Teile mit Leerzeichen, Gedanken-Teile mit Zeilenumbruch) -
/// ein Text ohne Denk-Block bleibt wörtlich erhalten.
SanctuaryTrennung sanctuaryTrenneAntwort(String roh) {
  final gedankeTeile = <String>[];
  final antwortTeile = <String>[];
  var rest = roh;
  var imGedanken = false;
  while (true) {
    final marke = imGedanken ? sanctuaryDenkMarkeZu : sanctuaryDenkMarkeAuf;
    final stelle = rest.indexOf(marke);
    final stueck = stelle < 0 ? rest : rest.substring(0, stelle);
    (imGedanken ? gedankeTeile : antwortTeile).add(stueck);
    if (stelle < 0) break;
    rest = rest.substring(stelle + marke.length);
    imGedanken = !imGedanken;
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
