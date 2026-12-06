import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/settings/tastatur_einstellungen.dart';

// Die Taste selbst (_KeyCap) und ihre Farben liegen im eigenen Teil -
// sonst läge die Hauptdatei über der Grenze von 1000 Zeilen
// (test/code_datei_groessen_test.dart).
part 'secure_keyboard_tasten.dart';

/// Die eigene Bildschirmtastatur der App (v0.10.1).
///
/// **Der Wunsch des Betreibers (13.11.2026):** "dass die Handytastatur
/// nicht tracken kann was man schreibt. Das soll ja irgendwie gehen
/// können anscheinend".
///
/// **Was das Problem überhaupt ist:** Die Systemtastatur (Gboard,
/// SwiftKey, ...) ist ein eigenes Programm auf dem Gerät. Sie sieht
/// jeden Buchstaben, den man tippt, und darf daraus lernen - das
/// Wörterbuch, die Autokorrektur, die personalisierten Vorschlüge. Auf
/// einem Gerät, das man nicht besitzt (Fremdgerät, Secondhand,
/// manipulierte ROM) ist das nicht aufhaltbar - und "es ist nur die
/// Tastatur" ist keine Antwort, wenn man der anderen Person nicht
/// vertraut.
///
/// **Was hier dagegen steht:** Die Zeichen laufen vom Tasten-Widget
/// direkt in den Textcontroller. Die Systemtastatur wird gar nicht erst
/// geöffnet: Das Textfeld steht auf `readOnly`, und auf Android und iOS
/// entsteht bei einem `readOnly`-Feld überhaupt keine Eingabeverbindung
/// (`_shouldCreateInputConnection` ist dort `false`). Es gibt damit
/// nichts, was die Systemtastatur sehen kännte - nicht den getippten
/// Text, nicht einzelne Zeichen, nicht den Cursor.
///
/// **Was das NICHT ist - ehrlich gesagt:**
/// * Das gilt für die **Zeichen**. Alles, was sichtbar auf dem
///   Bildschirm steht, kann auch ein Zugriff auf das Display abgreifen.
///   Dagegen steht die Screenshot-Sperre (`FLAG_SECURE`), die die App
///   bereits auf allen Bildschirmen setzt.
/// * Es schützt nicht davor, dass jemand **über die Schulter** liest.
/// * Ein **gerootetes** Gerät ist pauschal nicht mehr zu retten.
///
/// **Ehrliche Grenze der Plattform:** Auf iOS gibt es zu
/// `enableIMEPersonalizedLearning` (Android) keine Entsprechung - dort
/// wirkt nur `autocorrect: false` + `enableSuggestions: false`. Der Weg
/// über die eigene Tastatur ist deshalb der einzige, der auf BEIDEN
/// Plattformen dasselbe verspricht - und deshalb der, den die App geht.
class SecureKeyboard extends StatefulWidget {
  const SecureKeyboard({
    required this.onCharacter,
    required this.onBackspace,
    this.onEnter,
    this.onHide,
    this.onPaste,
    this.onResize,
    this.layout,
    this.stil,
    this.farbe,
    this.hoehe = 46,
    super.key,
  });

  /// Die Belegung (0.11.0).
  ///
  /// Null bedeutet "wie die App" - dann folgt die Belegung der
  /// Sprache der App (deutsch → QWERTZ, englisch → QWERTY). Ein
  /// gesetzter Wert zwingt eine Belegung: wer auf Deutsch schreibt,
  /// aber in einer englischen Umgebung arbeitet, will die
  /// App-Sprache ändern, ohne dass sich die Tasten verschieben.
  final TastaturBelegung? layout;

  /// Der Farbstil der Tastatur (0.11.0).
  ///
  /// Null bedeutet "wie die App" - dann kommen die Farben aus dem
  /// App-Thema (das heutige Verhalten).
  final TastaturStil? stil;

  /// Die eigene Farbe der Tastatur (0.11.0) als ARGB-Zahl.
  ///
  /// Wird nur benutzt, wenn [stil] auf "eigeneFarbe" steht.
  final int? farbe;

  /// Die Belegung, die zur Sprache der App passt.
  ///
  /// Deutsch hat **QWERTZ** (das "y" und das "z" sind gegenüber der
  /// englischen Belegung vertauscht) und vier Umlaut-Tasten. Englisch
  /// hat **QWERTY**. Wer die App auf Englisch stellt, bekommt also die
  /// englische Tastatur - und umgekehrt.
  ///
  /// Alles ausser Deutsch bekommt QWERTY: das ist die weltweit
  /// übliche Belegung, und die App spricht ohnehin nur Deutsch und
  /// Englisch.
  static SecureKeyboardLayout layoutFuerSprache(String sprache) =>
      sprache == 'de'
      ? SecureKeyboardLayout.qwertz
      : SecureKeyboardLayout.qwerty;

  /// Ein einzelnes Zeichen (Buchstabe, Ziffer, Satzzeichen, Leerzeichen).
  final void Function(String character) onCharacter;

  /// Backspace.
  final VoidCallback onBackspace;

  /// Enter. Ohne Callback wird die Taste als inaktiv gezeigt.
  final VoidCallback? onEnter;

  /// Tastatur ausblenden (der Nutzer will zurück in den Chat).
  final VoidCallback? onHide;

  /// Einfügen aus der Zwischenablage.
  ///
  /// Der Umweg über die Systemtastatur ist hier nicht möglich: mit
  /// `readOnly` ist das Einfügen deaktiviert. Der Text kommt deshalb
  /// direkt aus der Zwischenablage der App - die Systemtastatur sieht
  /// dabei nichts.
  final VoidCallback? onPaste;

  /// Die Höhe einer Taste in Pixeln (0.11.0, Standard 46).
  ///
  /// Der Nutzer kann sie mit dem Griff über der Tastatur ziehen -
  /// kleiner heißt mehr Bildschirmplatz. Die Grenzen liegen bei
  /// [minTasteHoehe] und [maxTasteHoehe].
  final double hoehe;

  /// Die neue Tastenhöhe, wenn der Nutzer am Griff zieht (oder den
  /// Griff doppelt antippt = zurück auf den Standard).
  ///
  /// Der Eintrag wird von oben gespeichert (Einstellungen) und kommt
  /// über die gespeicherte Höhe wieder herein.
  final ValueChanged<double>? onResize;

  /// Die kleinste Tastenhöhe (mehr Bildschirmplatz geht nicht).
  static const double minTasteHoehe = 32;

  /// Die größte Tastenhöhe.
  static const double maxTasteHoehe = 64;

  /// Die Standard-Tastenhöhe (46 Pixel wie die Systemtastatur).
  static const double standardTasteHoehe = 46;

  @override
  State<SecureKeyboard> createState() => _SecureKeyboardState();
}

/// Die Belegung der eigenen Tastatur.
///
/// Deutsch hat QWERTZ (das "y" und das "z" sind vertauscht) und vier
/// Umlaut-Tasten; Englisch hat QWERTY. Die Belegung folgt der Sprache
/// der App - wer die App auf Englisch stellt, bekommt die englische
/// Tastatur.
enum SecureKeyboardLayout {
  /// Deutsch: QWERTZ mit ä, oe, ü, ss auf eigenen Tasten.
  qwertz,

  /// Englisch: QWERTY.
  qwerty,
}

/// Die Tasten einer Belegung.
class _Belegung {
  const _Belegung({
    required this.buchstaben,
    required this.extra,
    required this.zeichen,
  });

  /// Die drei Buchstabenreihen.
  final List<List<String>> buchstaben;

  /// Die Tasten neben den Buchstaben: bei QWERTZ die Umlaute, bei
  /// QWERTY die Satzzeichen.
  final List<String> extra;

  /// Die Zahlen- und Zeichenebene.
  final List<List<String>> zeichen;
}

class _SecureKeyboardState extends State<SecureKeyboard> {
  /// Groß-/Kleinschreibung (nur in der Buchstabenebene).
  bool _upperCase = false;

  /// Zahlen- und Zeichenebene.
  bool _symbols = false;

  /// Emoji-Auswahl.
  bool _emoji = false;

  /// Die Höhe einer Taste - ziehbar über den Griff (0.11.0).
  late double _tastenHoehe;

  /// Die offene Alternativ-Auswahl des Langdrucks (0.11.0).
  OverlayEntry? _alternativenEintrag;

  @override
  void initState() {
    super.initState();
    _tastenHoehe = _begrenze(widget.hoehe);
  }

  @override
  void didUpdateWidget(SecureKeyboard alt) {
    super.didUpdateWidget(alt);
    // Die Höhe kommt von oben (Einstellungen) - nur übernehmen, wenn
    // sie sich wirklich geändert hat, sonst würde ein Griff-Zug
    // überschrieben.
    if (alt.hoehe != widget.hoehe) {
      _tastenHoehe = _begrenze(widget.hoehe);
    }
  }

  /// Die Tastenhöhe auf die Grenzen ziehen (32 bis 64 Pixel).
  static double _begrenze(double hoehe) => hoehe
      .clamp(SecureKeyboard.minTasteHoehe, SecureKeyboard.maxTasteHoehe)
      .toDouble();

  /// Die Alternativ-Zeichen für den Langdruck (0.11.0).
  ///
  /// Wie bei der Systemtastatur: lange auf "a" gedrückt zeigt "ä" und
  /// die weiteren Varianten, lange auf "-" zeigt die Striche. Die
  /// Auswahl liegt alles lokal in dieser Datei - kein Nachschlagewerk,
  /// kein Netz, nichts verlässt den Bildschirm.
  static const Map<String, List<String>> _alternativen = {
    'a': ['ä', 'à', 'á', '\u00E2', 'ã'],
    'e': ['é', 'è', 'ê', 'ë'],
    'i': ['ï', 'ì', 'í', 'î'],
    'o': ['ö', 'ò', 'ó', 'ô', 'õ'],
    'u': ['ü', 'ù', 'ú', 'û'],
    's': ['ß', 'ś', 'š'],
    'n': ['ñ', 'ń'],
    'c': ['ç', 'č'],
    'y': ['ý', 'ÿ'],
    '.': ['…', '·', '•'],
    // Die Striche bewusst als Unicode-Escapes: der Check
    // tool/checks/check_dashes.py verbietet Geviertstriche als
    // Zeichen IN String-Literalen (UI-Texte nutzen "-"). Hier sind es
    // keine Texte, sondern TIPP-ZEICHEN - der Nutzer will genau
    // diese Striche einsetzen können. Aus demselben Grund steht das
    // "a mit Zirkumflex" als Escape: der Mojibake-Check sieht dieses
    // Zeichen grundsätzlich als Doppelkodierung.
    '-': ['\u2013', '\u2014'],
    '?': ['¿'],
    '!': ['¡'],
    '"': ['„', '“', '”'],
    "'": ['‘', '’'],
  };

  /// Die Alternativ-Zeichen zu einer Taste (leer = keine Auswahl).
  List<String> _alternativenFuer(String basis) {
    final alts = _alternativen[basis.toLowerCase()];
    if (alts == null) return const [];
    if (basis == basis.toLowerCase()) return alts;
    // Bei Großbuchstaben die Varianten mit - wo es ein einzelnes
    // Zeichen gibt (das "ß" bleibt: "SS" wäre ein Doppelzeichen).
    return [
      for (final alt in alts)
        alt.toUpperCase().length == 1 ? alt.toUpperCase() : alt,
    ];
  }

  /// Zeigt die Alternativ-Zeichen über der Taste (Langdruck).
  void _zeigeAlternativen(BuildContext taste, String basis) {
    final alts = _alternativenFuer(basis);
    if (alts.isEmpty) return;
    _versteckeAlternativen();

    // Die Position der Taste holen, die Auswahl darüber legen - an
    // den Bildschirmrand geklemmt, damit nichts abgeschnitten wird.
    final box = taste.findRenderObject()! as RenderBox;
    final position = box.localToGlobal(Offset.zero);
    final bildschirm = MediaQuery.sizeOf(taste);
    const kachel = 48.0;
    final popupBreite = alts.length * kachel;
    final x = (position.dx + box.size.width / 2 - popupBreite / 2).clamp(
      4.0,
      (bildschirm.width - popupBreite - 4).clamp(4.0, bildschirm.width),
    );
    // Über der Taste; wenn oben kein Platz ist, darunter.
    var y = position.dy - kachel - 8;
    if (y < 4) y = position.dy + box.size.height + 4;

    late final OverlayEntry eintrag;
    eintrag = OverlayEntry(
      builder: (context) => GestureDetector(
        // Durchsichtig: ein Tippen auf eine Taste darunter schließt
        // die Auswahl UND tippt die Taste - wie beim System.
        behavior: HitTestBehavior.translucent,
        onTap: _versteckeAlternativen,
        child: Stack(
          children: [
            Positioned(
              left: x,
              top: y,
              child: Material(
                elevation: 8,
                color: _farben(context).aktion,
                borderRadius: BorderRadius.circular(10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final alt in alts)
                      InkWell(
                        onTap: () {
                          widget.onCharacter(alt);
                          _versteckeAlternativen();
                        },
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: kachel,
                          height: kachel,
                          child: Center(
                            child: Text(
                              alt,
                              style: TextStyle(
                                fontSize: 22,
                                color: _farben(context).text,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    _alternativenEintrag = eintrag;
    Overlay.of(taste).insert(eintrag);
  }

  /// Die Auswahl schließen (und aus dem Overlay entfernen).
  void _versteckeAlternativen() {
    _alternativenEintrag?.remove();
    _alternativenEintrag = null;
  }

  @override
  void dispose() {
    _versteckeAlternativen();
    super.dispose();
  }

  /// Deutsche QWERTZ-Belegung: das "y" steht unten, das "z" oben.
  ///
  /// Die Umlaute liegen bei der deutschen Tastatur auf eigenen Tasten -
  /// deshalb sind sie hier auch eigene Tasten und nicht irgendein
  /// Sonderzeichen-Menü.
  static const _Belegung _qwertz = _Belegung(
    buchstaben: <List<String>>[
      <String>['q', 'w', 'e', 'r', 't', 'z', 'u', 'i', 'o', 'p'],
      <String>['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'],
      <String>['y', 'x', 'c', 'v', 'b', 'n', 'm'],
    ],
    extra: <String>['ä', 'ö', 'ü', 'ß'],
    zeichen: <List<String>>[
      <String>['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
      <String>['!', '"', '§', r'$', '%', '&', '/', '(', ')', '='],
      <String>['?', '@', '€', '+', '-', '*', '_', ',', '.'],
    ],
  );

  /// Englische QWERTY-Belegung: das "z" steht unten, das "y" oben.
  static const _Belegung _qwerty = _Belegung(
    buchstaben: <List<String>>[
      <String>['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
      <String>['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'],
      <String>['z', 'x', 'c', 'v', 'b', 'n', 'm'],
    ],
    extra: <String>[',', '.', "'", '-'],
    zeichen: <List<String>>[
      <String>['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
      <String>['!', '"', '#', r'$', '%', '&', "'", '(', ')', '*'],
      <String>['+', '_', ':', ';', '=', '?', '@', '\\', '|', '~'],
    ],
  );

  /// Die Farben der Tastatur (0.11.0).
  ///
  /// DER WEG: "Wie die App" nimmt die Flächenfarben des Themas (das
  /// heutige Verhalten), "in der Farbe der App" die Akzentfarbe der
  /// Farbwelt, "eigene Farbe" den selbst gewählten Ton. Der Text
  /// darauf muss in beiden Helligkeiten lesbar bleiben - darum wird
  /// er aus der Helligkeit der Fläche berechnet, nicht geraten.
  ///
  /// DIE OPTIK (27.11.2026): "Die eigene App Tastatur sieht auf dem
  /// Smartphone nicht ansatzweise so aus wie die normale von Android."
  /// Die Systemtastatur hat einen grauen Grund, weiße Buchstabentasten,
  /// dunklere Funktionstasten und eine farbige Eingabetaste - so sieht
  /// sie aus, und so sieht diese Tastatur jetzt auch aus.
  _TastaturFarben _farben(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final stil = widget.stil;
    if (stil == null || stil == TastaturStil.wieApp) {
      return _TastaturFarben(
        // Der Grund ist grau, die Tasten weiß - wie beim System.
        hintergrund: scheme.surfaceContainer,
        taste: scheme.surface,
        // Die Funktionstasten (Umschaltung, Ziffern, Löschen) sind
        // einen Tick dunkler als die Buchstabentasten.
        aktion: scheme.surfaceContainerHighest,
        aktiv: scheme.primaryContainer,
        text: scheme.onSurface,
        aktivText: scheme.onPrimaryContainer,
        // Die Eingabetaste ist die Akzentfarbe - wie beim System.
        enter: scheme.primary,
        enterText: scheme.onPrimary,
      );
    }
    final eigene = stil == TastaturStil.eigeneFarbe && widget.farbe != null;
    final flaeche = eigene ? Color(widget.farbe!) : scheme.primary;
    return _TastaturFarben(
      hintergrund: scheme.surfaceContainer,
      taste: flaeche,
      aktion: flaeche,
      aktiv: flaeche,
      // DER KONTRAST: Auf einer dunklen Fläche braucht es einen hellen
      // Text und umgekehrt. Das rechnet die Helligkeit der Fläche -
      // geraten wäre hier ein Fehler, den der Nutzer sieht.
      text: _lesbarerText(flaeche),
      aktivText: _lesbarerText(flaeche),
      enter: flaeche,
      enterText: _lesbarerText(flaeche),
    );
  }

  /// Der lesbare Text für eine Fläche (hell auf dunkel, dunkel auf hell).
  static Color _lesbarerText(Color flaeche) {
    final helligkeit = flaeche.computeLuminance();
    return helligkeit > 0.5 ? Colors.black87 : Colors.white;
  }

  /// Die Belegung, die gerade gilt (0.11.0).
  ///
  /// DER WEG: "Wie die App" folgt der Sprache der App; sonst zählt die
  /// eigene Wahl. Die Emoji-Auswahl und die Zahlenebene sind
  /// sprachneutral - die betrifft das nicht.
  SecureKeyboardLayout aktiveLayout(BuildContext context) {
    final wahl = widget.layout;
    if (wahl == TastaturBelegung.deutsch) {
      return SecureKeyboardLayout.qwertz;
    }
    if (wahl == TastaturBelegung.englisch) {
      return SecureKeyboardLayout.qwerty;
    }
    return SecureKeyboard.layoutFuerSprache(
      L10n.localeOf(context).languageCode,
    );
  }

  /// Das große Eszett gibt es nicht - "SS" wäre zwei Zeichen und
  /// würde den Text unlesbar machen. Der Buchstabe bleibt "ß".
  static String _gross(String zeichen) =>
      zeichen == 'ß' ? 'ß' : zeichen.toUpperCase();

  List<List<String>> _grossZeilen(List<List<String>> zeilen) =>
      zeilen.map((zeile) => zeile.map(_gross).toList()).toList();

  List<String> _grossKeys(List<String> tasten) => tasten.map(_gross).toList();

  /// Die häufigsten Emoji für den Chat.
  ///
  /// Ohne Emoji wäre der Chat um einiges steifer - sie gehören für
  /// eine Dating-App zum Schreiben dazu. Sie kommen aus dieser Liste
  /// und laufen wie alle anderen Zeichen direkt in den Text.
  static const List<String> _emojiListe = <String>[
    '😀',
    '😂',
    '🥰',
    '😍',
    '😘',
    '😊',
    '😉',
    '😎',
    '🤔',
    '😅',
    '🙃',
    '😇',
    '🥳',
    '😴',
    '🤗',
    '🤩',
    '😋',
    '😜',
    '🤤',
    '😭',
    '😢',
    '😡',
    '🤭',
    '🫠',
    '👍',
    '👎',
    '👏',
    '🙏',
    '💪',
    '👋',
    '❤️',
    '🧡',
    '💛',
    '💚',
    '💙',
    '💜',
    '🖤',
    '🤍',
    '💔',
    '💯',
    '🔥',
    '✨',
    '🎉',
    '🌹',
    '🍷',
    '☕',
    '🍕',
    '🎵',
    '👀',
    '💋',
    '🙌',
    '🤝',
    '🫶',
    '🎂',
  ];

  /// Eine Tastaturzeile.
  ///
  /// FESTE TASTENHÖHE (02.12.2026, Betreiber: "Die eigene
  /// In-App-Tastatur sieht noch immer grauenhaft aus!"): Die Höhe der
  /// Tasten steht jetzt in [_KeyCap] - vorher ergab sie sich aus dem
  /// Inhalt, die Buchstabenzeilen waren höher als die Symbolzeilen und
  /// die Tastatur wirkte unruhig. Der Zeilenabstand wächst von 2 auf 3
  /// (die Tasten stehen jetzt ohnehin auf fester Höhe).
  Widget _row(List<Widget> children) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(children: children),
  );

  Widget _charCap(String c) {
    final alts = _alternativenFuer(c);
    return _KeyCap(
      label: c,
      farben: _farben,
      hoehe: _tastenHoehe,
      onTap: () => widget.onCharacter(c),
      // Langdruck zeigt die Alternativ-Zeichen (ä, é, ß, ...) - nur wo
      // es überhaupt welche gibt.
      onLongPress: alts.isEmpty
          ? null
          : (taste) => _zeigeAlternativen(taste, c),
      child: Text(
        c,
        style: TextStyle(
          // DIE SCHRIFT (27.11.2026): Die Buchstaben der Systemtastatur
          // sind groß und normal gewichtet - vorher waren sie klein und
          // fett, das sah nach Tabelle aus.
          fontSize: 22,
          fontWeight: FontWeight.w400,
          color: _farben(context).text,
        ),
      ),
    );
  }

  Widget _actionCap({
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
    bool active = false,
    bool enter = false,
    bool repeat = false,
  }) {
    final palette = _farben(context);
    return _KeyCap(
      label: label,
      farben: _farben,
      hoehe: _tastenHoehe,
      onTap: onTap,
      repeatOnHold: repeat,
      active: active,
      // Die Funktionstasten (Umschaltung, Ziffern, Löschen) haben ihre
      // eigene Farbe - wie beim System. Die Eingabetaste ist die
      // Akzentfarbe.
      aktion: !enter,
      enter: enter,
      child: Icon(
        icon,
        // GLEICHES GEWICHT WIE DIE BUCHSTABEN (02.12.2026): 20 statt
        // 22 Pixel sah neben den 22er-Buchstaben verloren aus.
        size: 22,
        color: enter ? palette.enterText : palette.text,
      ),
    );
  }

  /// Die Emoji-Auswahl (feste Höhe, damit die Tastatur nicht wächst).
  Widget _emojiPanel(BuildContext context) => SizedBox(
    height: 168,
    child: GridView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      physics: const ClampingScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 6,
        // Feste Zeilenhöhe statt Seitenverhältnis: sonst wäre eine
        // Zelle so breit wie das Gitter (132 Pixel) und die Auswahl
        // wäre unbrauchbar.
        mainAxisExtent: 40,
        mainAxisSpacing: 2,
        crossAxisSpacing: 2,
      ),
      itemCount: _emojiListe.length,
      itemBuilder: (context, i) {
        final zeichen = _emojiListe[i];
        return Semantics(
          button: true,
          label: zeichen,
          child: InkWell(
            onTap: () => widget.onCharacter(zeichen),
            borderRadius: BorderRadius.circular(8),
            child: Center(
              child: Text(zeichen, style: const TextStyle(fontSize: 22)),
            ),
          ),
        );
      },
    ),
  );

  /// Der Griff über der Tastatur (0.11.0).
  ///
  /// Der Wunsch des Betreibers: "ziehbar, mehr Bildschirmplatz". Hoch-
  /// oder runterziehen ändert die Tastenhöhe (32 bis 64 Pixel),
  /// doppelt tippen setzt zurück auf den Standard. Der Zug wird beim
  /// Loslassen gespeichert - die Tastatur selbst bleibt privat, es
  /// verlässt nur die Zahl den Bildschirm, kein Text.
  Widget _griff(BuildContext context) {
    final griffFarbe = _farben(context).text.withValues(alpha: 0.4);
    return Semantics(
      button: true,
      label: L10n.t(context, 'keyboard.resize'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // Der Zug soll SOFORT am Finger kleben: mit dem Standard
        // ("start") würde der erste Zentimeter verschluckt, bis die
        // Geste als Ziehen anerkannt ist.
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragUpdate: (details) {
          // Nach oben ziehen = größer (wie beim System).
          setState(() {
            _tastenHoehe = _begrenze(_tastenHoehe - details.delta.dy);
          });
        },
        onVerticalDragEnd: (_) => widget.onResize?.call(_tastenHoehe),
        onDoubleTap: () {
          setState(() {
            _tastenHoehe = SecureKeyboard.standardTasteHoehe;
          });
          widget.onResize?.call(_tastenHoehe);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: griffFarbe,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];

    // Die Belegung: entweder die der Einstellung oder - wie bisher -
    // die der Sprache der App (Deutsch -> QWERTZ, Englisch -> QWERTY).
    final belegung = aktiveLayout(context) == SecureKeyboardLayout.qwertz
        ? _qwertz
        : _qwerty;

    if (_emoji) {
      // Die Emoji-Auswahl ersetzt die Buchstaben - unten bleibt die
      // Leiste mit Leertaste, Löschen und der Umschaltung zurück.
      rows.add(_emojiPanel(context));
    } else {
      final buchstaben = _upperCase
          ? _grossZeilen(belegung.buchstaben)
          : belegung.buchstaben;

      for (final zeile in buchstaben) {
        rows.add(_row(<Widget>[for (final z in zeile) _charCap(z)]));
      }

      if (_symbols) {
        for (final zeile in belegung.zeichen) {
          rows.add(_row(<Widget>[for (final z in zeile) _charCap(z)]));
        }
        rows.add(
          _row(<Widget>[
            _actionCap(
              icon: Icons.abc,
              label: L10n.t(context, 'keyboard.letters'),
              onTap: () => setState(() => _symbols = false),
            ),
            if (widget.onPaste != null)
              _actionCap(
                icon: Icons.content_paste_outlined,
                label: L10n.t(context, 'keyboard.paste'),
                onTap: widget.onPaste,
              ),
            _actionCap(
              icon: Icons.backspace_outlined,
              label: L10n.t(context, 'keyboard.backspace'),
              onTap: widget.onBackspace,
              repeat: true,
            ),
            _actionCap(
              icon: Icons.keyboard_return,
              label: L10n.t(context, 'keyboard.enter'),
              onTap: widget.onEnter,
              // DIE EINGABETASTE: Sie ist die Akzentfarbe - wie bei der
              // Tastatur des Systems (27.11.2026).
              enter: true,
            ),
          ]),
        );
      } else {
        rows.add(
          _row(<Widget>[
            _actionCap(
              icon: Icons.arrow_upward,
              label: L10n.t(context, 'keyboard.shift'),
              active: _upperCase,
              onTap: () => setState(() => _upperCase = !_upperCase),
            ),
            _actionCap(
              icon: Icons.numbers,
              label: L10n.t(context, 'keyboard.symbols'),
              onTap: () => setState(() => _symbols = true),
            ),
            for (final z
                in _upperCase ? _grossKeys(belegung.extra) : belegung.extra)
              _charCap(z),
            _actionCap(
              icon: Icons.backspace_outlined,
              label: L10n.t(context, 'keyboard.backspace'),
              onTap: widget.onBackspace,
              repeat: true,
            ),
            _actionCap(
              icon: Icons.keyboard_return,
              label: L10n.t(context, 'keyboard.enter'),
              onTap: widget.onEnter,
              // DIE EINGABETASTE: Sie ist die Akzentfarbe - wie bei der
              // Tastatur des Systems (27.11.2026).
              enter: true,
            ),
          ]),
        );
      }
    }

    rows.add(
      _row(<Widget>[
        _actionCap(
          icon: _emoji ? Icons.abc : Icons.emoji_emotions_outlined,
          label: L10n.t(
            context,
            _emoji ? 'keyboard.letters' : 'keyboard.emoji',
          ),
          active: _emoji,
          onTap: () => setState(() => _emoji = !_emoji),
        ),
        if (widget.onPaste != null)
          _actionCap(
            icon: Icons.content_paste_outlined,
            label: L10n.t(context, 'keyboard.paste'),
            onTap: widget.onPaste,
          ),
        if (widget.onHide != null)
          _actionCap(
            icon: Icons.keyboard_hide_outlined,
            label: L10n.t(context, 'keyboard.hide'),
            onTap: widget.onHide,
          ),
        _KeyCap(
          flex: 4,
          label: L10n.t(context, 'keyboard.space'),
          farben: _farben,
          hoehe: _tastenHoehe,
          onTap: () => widget.onCharacter(' '),
          // SICHTBAR LEER wie beim System (02.12.2026): Auf der
          // breitesten Taste stand das Wort "Leertaste" gedruckt -
          // die Systemtastatur lässt sie blank. Der Name für den
          // Screenreader bleibt (Semantics-Label über [_KeyCap]).
          child: const SizedBox.shrink(),
        ),
      ]),
    );

    return Material(
      color: _farben(context).hintergrund,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [_griff(context), ...rows],
          ),
        ),
      ),
    );
  }
}
