// Die Taste der eigenen Tastatur (0.11.0).
//
// DER WEG: Die Datei ist ein eigener Teil, weil die Hauptdatei sonst
// über der Grenze von 1000 Zeilen läge (test/code_datei_groessen_test.dart).
part of 'secure_keyboard.dart';

/// Die Farben der Tastatur (0.11.0).
///
/// DER WEG: Die Tastatur holt ihre Farben nicht selbst aus dem Theme -
/// sie bekommt sie von oben (der Einstellung). So verändert sie das
/// Theme der anderen Bildschirme nicht.
class _TastaturFarben {
  const _TastaturFarben({
    required this.hintergrund,
    required this.taste,
    required this.aktion,
    required this.aktiv,
    required this.text,
    required this.aktivText,
    required this.enter,
    required this.enterText,
  });

  /// Der Hintergrund der Tastatur.
  final Color hintergrund;

  /// Die Farbe einer Taste.
  final Color taste;

  /// Die Farbe einer Funktionstaste (Umschaltung, Ziffern, Löschen).
  final Color aktion;

  /// Die Farbe einer aktiven Taste (Umschaltung).
  final Color aktiv;

  /// Der Text auf den Tasten.
  final Color text;

  /// Der Text auf einer aktiven Taste.
  final Color aktivText;

  /// Die Farbe der Eingabetaste.
  final Color enter;

  /// Der Text auf der Eingabetaste.
  final Color enterText;
}

/// Eine einzelne Taste. Die [flex] bestimmt, wie breit sie wird
/// (die Leertaste ist breiter als ein Buchstabe).
class _KeyCap extends StatefulWidget {
  const _KeyCap({
    required this.child,
    required this.onTap,
    required this.label,
    required this.farben,
    required this.hoehe,
    this.flex = 1,
    this.active = false,
    this.aktion = false,
    this.enter = false,
    this.onLongPress,
    this.repeatOnHold = false,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// Vorlesetext für den Screenreader (Barrierefreiheit).
  final String label;

  final int flex;

  /// Hervorgehobene Taste (aktive Umschaltung).
  final bool active;

  /// Eine Funktionstaste (Umschaltung, Ziffern, Löschen).
  final bool aktion;

  /// Die Eingabetaste (sie ist die Akzentfarbe).
  final bool enter;

  /// Die Farben der Tastatur (kommen von oben - die Tastatur hängt
  /// sich nicht selbst um).
  ///
  /// PERFORMANCE (NUTZERBEFUND 21.12.2026): "die Tastatur reagiert
  /// teilweise ein bisschen langsam" - vorher bekam jede Taste eine
  /// RECHENFUNKTION, die ihre Farben bei jedem Aufbau neu aus dem
  /// Theme holte (rund 50 Theme-Aufrufe und 50 Objekte je Aufbau).
  /// Jetzt wird die Palette einmal pro Aufbau der Tastatur gerechnet
  /// und als fertiges Objekt durchgereicht.
  final _TastaturFarben farben;

  /// Die Höhe dieser Taste (0.11.0 ziehbar über den Griff - Standard
  /// 46 Pixel wie die Systemtastatur).
  final double hoehe;

  /// Langdruck: bekommt den Kontext der Taste selbst (für die
  /// Alternativ-Auswahl über der Taste).
  final void Function(BuildContext context)? onLongPress;

  /// Halten wiederholt [onTap] (die Löschen-Taste wie beim System).
  final bool repeatOnHold;

  @override
  State<_KeyCap> createState() => _KeyCapState();
}

class _KeyCapState extends State<_KeyCap> {
  /// Die Startverzögerung, bevor das Halten zu wiederholen beginnt.
  static const _halteVerzoegerung = Duration(milliseconds: 400);

  /// Das Tempo der Wiederholung beim Halten.
  static const _halteTempo = Duration(milliseconds: 60);

  Timer? _halteStart;
  Timer? _halteWiederholung;

  /// Hat die Wiederholung beim Halten schon getippt? (Audit 4, #3)
  ///
  /// DER WEG: Nach langem Halten feuert beim Loslassen zusätzlich der
  /// Tap der Taste - es wurde ein Zeichen ZU VIEL gelöscht (beim System
  /// löscht das Loslassen nichts). Dieser Merker schluckt genau diesen
  /// Trailing-Tap.
  bool _wiederholt = false;

  /// Halten beginnt: nach der Verzögerung läuft [onTap] im Takt.
  void _starteWiederholung() {
    _wiederholt = false;
    if (!widget.repeatOnHold || widget.onTap == null) return;
    _stoppeWiederholung();
    _halteStart = Timer(_halteVerzoegerung, () {
      _halteWiederholung = Timer.periodic(_halteTempo, (_) {
        _wiederholt = true;
        widget.onTap?.call();
      });
    });
  }

  void _stoppeWiederholung() {
    _halteStart?.cancel();
    _halteStart = null;
    _halteWiederholung?.cancel();
    _halteWiederholung = null;
  }

  /// Der Tipp auf die Taste (Audit 4, #3): nach einer Wiederholung beim
  /// Halten ist das Loslassen KEIN neuer Tipp mehr.
  void _tippe() {
    if (_wiederholt) {
      _wiederholt = false;
      return;
    }
    widget.onTap?.call();
  }

  @override
  void dispose() {
    _stoppeWiederholung();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.farben;
    // AUDIT 4 (#9): eine Taste OHNE Aktion (z. B. Enter ohne onEnter)
    // wird als inaktiv gezeigt - vorher sah sie aus wie eine aktive
    // (nur ohne Wellen-Effekt). Das Dokumentierte gilt jetzt auch.
    final inaktiv = widget.onTap == null;
    final flaeche = widget.enter
        ? palette.enter
        : widget.aktion
        ? palette.aktion
        : widget.active
        ? palette.aktiv
        : palette.taste;
    return Expanded(
      flex: widget.flex,
      child: Semantics(
        button: true,
        label: widget.label,
        // AUDIT 4 (#16): ohne [excludeSemantics] las der Screenreader
        // Buchstabentasten doppelt (Label + eigener Text des Kindes).
        excludeSemantics: true,
        child: Padding(
          // DER ABSTAND (27.11.2026): Die Systemtastatur lässt zwischen
          // den Tasten etwas Luft - ohne sie kleben die Tasten
          // aneinander und die Tastatur sieht aus wie eine Tabelle.
          // Vertikal gibt der Abstand jetzt die Zeilenluft (die Höhe
          // der Taste selbst steht als Parameter daneben).
          padding: const EdgeInsets.symmetric(
            // BREITER (NUTZERBEFUND 20.12.2026): "der Bereich kann noch
            // mehr nach rechts und links ausgeweitet werden" - die Luft
            // zwischen den Tasten geht von 2 auf 1 Pixel, zusammen mit
            // dem Rand um die Tastatur (2 auf 0, siehe
            // secure_keyboard.dart) beginnt die erste Taste 1 Pixel
            // vom Bildschirmrand entfernt.
            horizontal: 1,
          ),
          child: Listener(
            // Halten (0.11.0): die Löschen-Taste löscht im Takt weiter,
            // solange der Finger liegt - wie beim System. Der [Listener]
            // liegt außerhalb der Geste-Erkennung, damit Tippen und
            // Langdruck ungestört bleiben.
            onPointerDown: (_) => _starteWiederholung(),
            onPointerUp: (_) => _stoppeWiederholung(),
            onPointerCancel: (_) => _stoppeWiederholung(),
            child: SizedBox(
              // DIE FESTE HÖHE (02.12.2026): 46 Pixel wie beim System -
              // vorher wuchs die Taste mit ihrem Inhalt, Buchstaben-
              // und Symbolzeilen hatten unterschiedliche Höhen, und die
              // Tastatur wirkte zusammenhanglos ("grauenhaft"). Jetzt
              // steht jede Taste auf derselben Grundlinie. Die Höhe ist
              // seit 0.11.0 ziehbar (der Griff über der Tastatur).
              height: widget.hoehe,
              child: Material(
                color: inaktiv ? flaeche.withValues(alpha: 0.5) : flaeche,
                // Etwas rundere Ecken als vorher (8 -> 10): die Tasten
                // sind jetzt höher, mit 8 wirkten sie gedrückt.
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  // SICHTBARE ABGRENZUNG (08.12.2026, Betreiber: "die
                  // Tastenfelder sollen sichtbar abgegrenzt sein"): ein
                  // feiner Rand in der Textfarbe. Der hält auf hellem
                  // wie auf eigenem farbigem Grund, weil er aus dem
                  // Kontrast der Taste selbst gerechnet wird.
                  side: BorderSide(color: palette.text.withValues(alpha: 0.3)),
                ),
                // DER SCHATTEN: Die Tasten der Systemtastatur stehen
                // reliefartig - vorher elevation 1 bei 25 % Schwarz,
                // was bei der neuen Höhe verpuffte. Inaktive Tasten
                // bleiben flach (Audit 4, #9).
                elevation: inaktiv ? 0 : 2,
                shadowColor: Colors.black.withValues(alpha: 0.3),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: inaktiv ? null : _tippe,
                  // Langdruck (0.11.0): die Alternativ-Zeichen über der
                  // Taste (ä, é, ß, die Striche, ...). Der Kontext der
                  // Taste selbst wandert mit - darüber wird die Auswahl
                  // positioniert.
                  onLongPress: widget.onLongPress == null
                      ? null
                      : () => widget.onLongPress!(context),
                  child: Center(
                    child: inaktiv
                        ? Opacity(opacity: 0.55, child: widget.child)
                        : widget.child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
