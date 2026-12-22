// Die Leisten der eigenen Tastatur (0.12.0).
//
// NUTZERBEFUND (19.12.2026): die Werkzeuge gehören nach OBEN in eine
// Leiste (links Emoji/ABC, rechts die Zwischenablage), die Zahlen
// kommen über die Buchstaben, und der Einklappen-Knopf liegt unten
// links UNTER den Tasten (wie bei der originalen Android-Tastatur).
//
// NUTZERBEFUND (20.12.2026): der Ebenen-Umschalter "#/ABC" wandert aus
// dieser Leiste UNTEN in die freie Lücke der untersten Reihe ("da ist
// ja jetzt gerade eine Lücke") - die Leiste trägt deshalb nur noch
// Smiley und Zwischenablage. Und der Systemrand unten (Navi-Leiste)
// gehört zur Einklappen-Leiste statt leer unter ihr zu liegen.
//
// DER WEG: Die Datei ist ein eigener Teil, weil die Hauptdatei sonst
// über der Grenze von 1000 Zeilen läge (test/code_datei_groessen_test.dart).
part of 'secure_keyboard.dart';

/// Die Höhe der Werkzeugleiste oben (0.12.1).
///
/// TOUCH-ZIEL (Audit 4, #11): 48 Pixel - die Leiste ist auch der Griff
/// zum Verstellen. Die Zahl ist zugleich Teil der Kastenhöhe
/// (test/chat/tastatur_ebenen_test.dart hält die Gesamthöhe fest).
const double _werkzeugHoehe = 48;

/// Die Höhe der Einklappen-Leiste unten OHNE Systemrand (0.12.1).
///
/// Die Taste selbst ist 48 Pixel hoch (Touch-Ziel, Audit 4, #11); der
/// Systemrand darunter wird von [_EinklappLeiste] zusätzlich
/// aufgenommen. Die Zahl ist Teil der Kastenhöhe.
const double _einklappHoehe = 48;

/// Die Werkzeugleiste über den Tasten (0.12.0).
///
/// VON OBEN NACH UNTEN ist sie die ERSTE Reihe der Tastatur:
/// * links der Emoji-Umschalter (Smiley - im Emoji-Modus wird er zum
///   Zurück-Button "ABC"),
/// * in der Mitte der Griff zum Verstellen der Tastatur-Höhe,
/// * rechts die Zwischenablage.
///
/// DER EBENEN-UMSCHALTER (NUTZERBEFUND 20.12.2026): "#/ABC" gehört
/// UNTEN in die unterste Reihe ("da ist ja jetzt gerade eine Lücke") -
/// die Leiste trägt deshalb nur noch Emoji und Zwischenablage.
class _Werkzeugleiste extends StatelessWidget {
  const _Werkzeugleiste({
    required this.farben,
    required this.emoji,
    required this.onEmoji,
    required this.onPaste,
    required this.onZiehe,
    required this.onZieheEnde,
    required this.onZuruecksetzen,
  });

  /// Die Farben der Tastatur.
  final _TastaturFarben farben;

  /// Ist die Emoji-Auswahl offen?
  final bool emoji;

  /// Emoji-Auswahl öffnen (bzw. zurück zu den Buchstaben).
  final VoidCallback onEmoji;

  /// Einfügen aus der Zwischenablage (null = keine Taste).
  final VoidCallback? onPaste;

  /// Der Finger zieht am Griff - [dy] ist der Weg in Pixeln.
  final void Function(double dy) onZiehe;

  /// Das Ziehen ist vorbei (dann wird gespeichert).
  final VoidCallback onZieheEnde;

  /// Doppelt tippen auf den Griff: zurück auf die Standard-Höhe.
  final VoidCallback onZuruecksetzen;

  /// Eine Werkzeug-Taste der Leiste (48x48 wie empfohlen).
  Widget _knopf({
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
  }) => Tooltip(
    message: label,
    child: IconButton(
      icon: Icon(icon),
      color: farben.text,
      style: IconButton.styleFrom(
        backgroundColor: farben.aktion,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: farben.text.withValues(alpha: 0.3)),
        ),
      ),
      onPressed: onTap,
    ),
  );

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      // TOUCH-ZIEL (Audit 4, #11): 48 Pixel hoch - die Leiste ist auch
      // der Griff zum Verstellen der Tastatur.
      height: _werkzeugHoehe,
      child: Row(
        children: [
          // DER UMSCHALTER LINKS (NUTZERWUNSCH 19.12.2026): im
          // Emoji-Modus wird der Smiley zum Zurück-Button "ABC" -
          // "dann wechselt das da einfach".
          _knopf(
            icon: emoji ? Icons.abc : Icons.emoji_emotions_outlined,
            label: L10n.t(context, emoji ? 'keyboard.abc' : 'keyboard.emoji'),
            onTap: onEmoji,
          ),
          // DER GRIFF in der Mitte (ziehen = Höhe, doppelt tippen =
          // zurück auf den Standard).
          Expanded(
            child: Semantics(
              button: true,
              label: L10n.t(context, 'keyboard.resize'),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // Der Zug klebt SOFORT am Finger (siehe Hauptdatei).
                dragStartBehavior: DragStartBehavior.down,
                onVerticalDragUpdate: (details) => onZiehe(details.delta.dy),
                onVerticalDragEnd: (_) => onZieheEnde(),
                onDoubleTap: onZuruecksetzen,
                child: SizedBox.expand(
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: farben.text.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          // DIE ZWISCHENABLAGE RECHTS (NUTZERWUNSCH 19.12.2026).
          if (onPaste != null)
            _knopf(
              icon: Icons.content_paste_outlined,
              label: L10n.t(context, 'keyboard.clipboard'),
              onTap: onPaste,
            ),
        ],
      ),
    );
  }
}

/// Die Leiste UNTER den Tasten (0.12.0).
///
/// NUTZERWUNSCH (19.12.2026): "dass einfach die ganze Tastatur ein
/// Ticken weiter oben ist ... und dann unten drunter unten links
/// einfach dieser Einklapp-Button ist" - wie bei der originalen
/// Android-Tastatur.
///
/// UNTERER RAND (NUTZERBEFUND 20.12.2026): "nach unten ist es nicht
/// vollständig platzeingenommen" - die Leiste reicht mit dem
/// Systemrand (Navi-Leiste) bis an den Bildschirmrand. Die Taste selbst
/// bleibt die gewohnten 48 Pixel oben links; der Streifen darunter
/// gehört zu ihrer Trefferfläche und ist kein toter Platz mehr.
class _EinklappLeiste extends StatelessWidget {
  const _EinklappLeiste({
    required this.farben,
    required this.onTap,
    required this.systemRand,
  });

  /// Die Farben der Tastatur.
  final _TastaturFarben farben;

  /// Die Tastatur einklappen (null = keine Taste, dann keine Leiste).
  final VoidCallback? onTap;

  /// Der Systemrand unten (Navi-Leiste), den die Leiste aufnimmt.
  ///
  /// AUSGEZEICHNET (21.12.2026): der Wert kommt von oben, nicht mehr
  /// aus der MediaQuery dieser Leiste - die Tastatur rechnet ihn in
  /// ihre feste Höhe ein (siehe [_TastaturKasten]), und nur so füllt
  /// der Kasten den Platz nach unten aus ("nach unten den Platz
  /// füllen", NUTZERBEFUND 21.12.2026).
  ///
  /// A1 (22.12.2026): der "versteckte" Anteil einer Einbettung, die
  /// den Systemrand unterschlägt, zählt nicht mehr - er wurde über den
  /// gemeldeten Rahmen hinaus gezeichnet und lag ohnehin hinter dem
  /// Bildschirmrand. Inhalt und Rahmen der Tastatur sind gleich hoch.
  final double systemRand;

  @override
  Widget build(BuildContext context) {
    if (onTap == null) return const SizedBox.shrink();
    return SizedBox(
      // TOUCH-ZIEL (Audit 4, #11): 48 Pixel - die Taste darin hat ihre
      // volle Trefferfläche, und der Systemrand darunter schließt
      // direkt an.
      height: _einklappHoehe + systemRand,
      child: Align(
        alignment: Alignment.topLeft,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.keyboard_hide_outlined, size: 20),
              color: farben.text,
              tooltip: L10n.t(context, 'keyboard.collapse'),
              onPressed: onTap,
            ),
            // Der Systemrand als Fortsetzung der Taste: ein Tippen
            // darunter klappt die Tastatur ebenfalls ein.
            if (systemRand > 0)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: SizedBox(width: 48, height: systemRand),
              ),
          ],
        ),
      ),
    );
  }
}
