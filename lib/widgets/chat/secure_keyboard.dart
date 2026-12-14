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
    this.textVorCursor,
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

  /// Der Text BIS ZUM CURSOR (für die Großschreibung).
  ///
  /// BETREIBERWUNSCH (07.12.2026): "nach Punkt und Leerzeichen den
  /// ersten Buchstaben groß" - dafür muss die Tastatur den Text vor
  /// dem Cursor kennen. AUDIT 4 (#8): Es zählt die Stelle VOR dem
  /// Cursor, nicht das TextENDE - wer mitten im Text weitermacht,
  /// bekommt die Großschreibung zur Cursor-Position, nicht zum
  /// Zufalls-Ende. Es geht nur der Textstand in die Tastatur, und der
  /// bleibt auf dem Gerät.
  final String Function()? textVorCursor;

  /// Die kleinste Tastenhöhe (mehr Bildschirmplatz geht nicht).
  ///
  /// TOUCH-ZIEL (08.12.2026, UX-Befund): 32 Pixel lagen deutlich unter
  /// den empfohlenen 48 dp. 44 sind der kleinste vernünftige Kompromiss
  /// für die verstellbare Tastatur - die Standardhöhe bleibt bei 46.
  static const double minTasteHoehe = 44;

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
  /// Deutsch: QWERTZ mit ä, ö, ü auf eigenen Tasten - das ß kommt nur
  /// über den Langdruck auf "s" (Betreiber 08.12.2026).
  qwertz,

  /// Englisch: QWERTY.
  qwerty,
}

/// Die Tasten einer Belegung.
class _Belegung {
  const _Belegung({required this.buchstaben, required this.zeichen});

  /// Die drei Reihen der Buchstabenebene.
  ///
  /// ISO-DE (07.12.2026, Betreiberwunsch "klassisches ISO DE Layout"):
  /// die Umlaute stehen am Ende ihrer Reihe (ü oben rechts, ö/ä in der
  /// Mitte). Das ß kommt NUR noch über den Langdruck auf "s" (Betreiber
  /// 08.12.2026), und Komma und Punkt stehen unten neben der Leertaste.
  final List<List<String>> buchstaben;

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
        // Durchsichtig: ein Tippen außerhalb schließt die Auswahl.
        // (Die Taste DARUNTER tippt dabei NICHT mit - der Overlay-
        // Finger gewinnt die Geste. Audit 4, #7: der alte Kommentar
        // versprach das zu Unrecht.)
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
                          // AUDIT 4 (#7): über dieselbe Weg wie jeder
                          // andere Tipp - so gelten Auto-Groß und die
                          // Einmal-Umschaltung auch hier ("ä" nach
                          // ". " wird "Ä", Umschaltung wird verbraucht).
                          _tippeZeichen(alt);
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
      <String>['q', 'w', 'e', 'r', 't', 'z', 'u', 'i', 'o', 'p', 'ü'],
      <String>['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l', 'ö', 'ä'],
      <String>['y', 'x', 'c', 'v', 'b', 'n', 'm'],
    ],
    zeichen: <List<String>>[
      <String>['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
      <String>['!', '"', '§', r'$', '%', '&', '/', '(', ')', '='],
      <String>['?', '@', '€', '+', '-', '*', '_'],
    ],
  );

  /// Englische QWERTY-Belegung: das "z" steht unten, das "y" oben.
  static const _Belegung _qwerty = _Belegung(
    buchstaben: <List<String>>[
      <String>['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
      <String>['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l', "'"],
      <String>['z', 'x', 'c', 'v', 'b', 'n', 'm', '-'],
    ],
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
      // DARK MODE (Audit 4, #13): im dunklen Thema war die Hierarchie
      // auf dem Kopf - die Buchstabentasten (surface) waren DUNKLER als
      // der Grund (surfaceContainer). Die Systemtastatur zeigt helle
      // Tasten auf dunklem Grund; jetzt auch diese.
      final dunkel = Theme.of(context).brightness == Brightness.dark;
      return _TastaturFarben(
        // Der Grund ist grau, die Tasten weiß - wie beim System.
        hintergrund: scheme.surfaceContainer,
        taste: dunkel ? scheme.surfaceContainerHighest : scheme.surface,
        // Die Funktionstasten (Umschaltung, Ziffern, Löschen) sind
        // einen Tick dunkler als die Buchstabentasten.
        aktion: dunkel
            ? scheme.surfaceContainerHigh
            : scheme.surfaceContainerHighest,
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
    // AUDIT 4 (#4): Die AKTIVE Taste (Umschaltung an) war von der
    // ruhenden nicht zu unterscheiden (dieselbe Fläche, dieselbe
    // Icon-Farbe). Jetzt ist die aktive Fläche sichtbar aufgehellt
    // (bzw. abgedunkelt) - der Text darauf bleibt lesbar.
    final text = _lesbarerText(flaeche);
    return _TastaturFarben(
      hintergrund: scheme.surfaceContainer,
      taste: flaeche,
      aktion: flaeche,
      aktiv: Color.lerp(flaeche, text, 0.22)!,
      // DER KONTRAST: Auf einer dunklen Fläche braucht es einen hellen
      // Text und umgekehrt. Das rechnet die Helligkeit der Fläche -
      // geraten wäre hier ein Fehler, den der Nutzer sieht.
      text: text,
      aktivText: text,
      enter: flaeche,
      enterText: text,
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

  /// Tippt ein Zeichen - mit Umschaltung und Auto-Großschreibung.
  ///
  /// BETREIBERWUNSCH (07.12.2026): "mit shift Taste nur einmal groß
  /// statt nur klein oder nur groß" und "Auto Groß erst nach Punkt und
  /// danach Leerzeichen". Die Umschaltung gilt deshalb nur für den
  /// nächsten Buchstaben, und NACH ". " setzt die Tastatur die
  /// Großschreibung selbst. Am Textanfang bleibt sie bewusst aus -
  /// die Regel des Betreibers ist "erst nach Punkt und danach
  /// Leerzeichen".
  void _tippeZeichen(String c) {
    final text = widget.textVorCursor?.call() ?? '';
    // AUTO-GROSS: erst nach Punkt + Leerzeichen (die Reihenfolge
    // zählt: direkt nach dem Punkt bleibt es noch klein).
    final satzAnfang = text.endsWith('. ');
    final gross = _upperCase || satzAnfang;
    widget.onCharacter(gross ? _gross(c) : c);
    // SHIFT EINMAL: nach dem nächsten Buchstaben geht die Umschaltung
    // von selbst zurück. Nur Buchstaben zählen - wer mit Umschaltung
    // ein Zeichen setzt, behält sie für den nächsten Buchstaben.
    if (_upperCase && _istBuchstabe(c)) {
      setState(() => _upperCase = false);
    }
  }

  /// Ist das Zeichen ein Buchstabe (Groß-/Kleinschreibung möglich)?
  static bool _istBuchstabe(String c) => c.toLowerCase() != c.toUpperCase();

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

  /// Eine leere Spalte zum Ausgleich der Reihenlängen (Audit 4, #12).
  Widget _leer(int flex) => flex <= 0
      ? const SizedBox.shrink()
      : Expanded(flex: flex, child: const SizedBox.shrink());

  /// Die Breiteneinheit, die alle Reihen bekommen (die breiteste gewinnt).
  static int _zielBreite(List<int> breiten) =>
      breiten.isEmpty ? 0 : breiten.reduce((a, b) => a > b ? a : b);

  Widget _charCap(String c) {
    final alts = _alternativenFuer(c);
    return _KeyCap(
      label: c,
      farben: _farben,
      hoehe: _tastenHoehe,
      onTap: () => _tippeZeichen(c),
      // Langdruck zeigt die Alternativ-Zeichen (ä, é, ß, ...) - nur wo
      // es überhaupt welche gibt.
      onLongPress: alts.isEmpty
          ? null
          : (taste) => _zeigeAlternativen(taste, c),
      // HALTEN WIEDERHOLT (Audit 4, #15): wie beim System - wo der
      // Langdruck die Alternativ-Zeichen zeigt, ist DIESER dieselbe
      // Geste (kein Wiederholen), alle anderen Tasten wiederholen im
      // Takt (die Löschtaste hatte das schon).
      repeatOnHold: alts.isEmpty,
      child: Text(
        c,
        style: TextStyle(
          // DIE SCHRIFT (27.11.2026): Die Buchstaben der Systemtastatur
          // sind groß und normal gewichtet - vorher waren sie klein und
          // fett, das sah nach Tabelle aus.
          //
          // GRÖSSER (08.12.2026, Betreiber: "manche Zeichen zu klein"):
          // 24 statt 22 - die schmalen Zeichen (Komma, Punkt, §)
          // wirkten neben den Buchstaben winzig.
          fontSize: 24,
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
    int flex = 1,
  }) {
    final palette = _farben(context);
    return _KeyCap(
      label: label,
      farben: _farben,
      hoehe: _tastenHoehe,
      flex: flex,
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
        // AUDIT 4 (#4): die AKTIVE Taste (Umschaltung an) zeigt ihren
        // Zustand auch in der Icon-Farbe - vorher war sie unverändert.
        color: enter
            ? palette.enterText
            : active
            ? palette.aktivText
            : palette.text,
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
        // wäre unbrauchbar. TOUCH-ZIEL (Audit 4, #11): 48 statt 40 -
        // die Zellen sind die Tasten der Emoji-Auswahl.
        mainAxisExtent: 48,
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
  /// oder runterziehen ändert die Tastenhöhe (44 bis 64 Pixel - die
  /// Untergrenze liegt bei [minTasteHoehe]), doppelt tippen setzt
  /// zurück auf den Standard. Der Zug wird beim Loslassen gespeichert
  /// - die Tastatur selbst bleibt privat, es verlässt nur die Zahl den
  /// Bildschirm, kein Text.
  ///
  /// 0.11.0 sitzt rechts daneben der Ausblenden-Knopf - in der
  /// Fußzeile war kein Platz mehr, dort steht jetzt die mittige
  /// Leertaste (Betreiberwunsch 07.12.2026).
  Widget _griff(BuildContext context) {
    final griffFarbe = _farben(context).text.withValues(alpha: 0.4);
    return Semantics(
      button: true,
      label: L10n.t(context, 'keyboard.resize'),
      child: SizedBox(
        // TOUCH-ZIEL (Audit 4, #11): 48 Pixel wie empfohlen - vorher
        // war der Griff nur 30 hoch (der Ausblenden-Knopf damit auch).
        // Die Handhabung (ziehen) profitiert direkt davon.
        height: 48,
        child: Stack(
          alignment: Alignment.center,
          children: [
            GestureDetector(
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
            if (widget.onHide != null)
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                child: IconButton(
                  // TOUCH-ZIEL (Audit 4, #11): ohne VisualDensity.compact
                  // hat der Knopf seine 48x48 wie empfohlen (vorher
                  // gedrängt auf 30 Pixel Höhe).
                  icon: const Icon(Icons.keyboard_hide_outlined, size: 20),
                  tooltip: L10n.t(context, 'keyboard.hide'),
                  onPressed: widget.onHide,
                ),
              ),
          ],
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
      // Die Emoji-Auswahl ersetzt die Buchstabenebenen - unten bleibt
      // die gemeinsame Fußzeile.
      rows.add(_emojiPanel(context));
    } else if (_symbols) {
      // Die Zahlen- und Zeichenebene. BEFUND (07.12.2026): vorher
      // standen Buchstaben UND Zeichen untereinander (sechs Reihen) -
      // das war der "nicht korrekte" Aufbau.
      final zeilen = belegung.zeichen;
      // AUSGLEICH (Audit 4, #12): jede Reihe bekommt dieselbe
      // Breiteneinheit - vorher hatten die Reihen verschiedene
      // Flex-Summen, die Zeichentasten der letzten Reihe waren breiter
      // als oben und die Kanten fluchteten nicht.
      final ziel = _zielBreite(<int>[
        for (var i = 0; i < zeilen.length; i++)
          zeilen[i].length + (i == zeilen.length - 1 ? 2 : 0),
      ]);
      for (var i = 0; i < zeilen.length; i++) {
        final letzte = i == zeilen.length - 1;
        final rest = ziel - (zeilen[i].length + (letzte ? 2 : 0));
        rows.add(
          _row(<Widget>[
            _leer(rest ~/ 2),
            for (final z in zeilen[i]) _charCap(z),
            // Das Löschen sitzt am rechten Rand der letzten Reihe -
            // wie bei der Systemtastatur. BREITER (08.12.2026,
            // Betreiber: "Shift und Löschen größer").
            if (letzte)
              _actionCap(
                icon: Icons.backspace_outlined,
                label: L10n.t(context, 'keyboard.backspace'),
                onTap: widget.onBackspace,
                repeat: true,
                flex: 2,
              ),
            _leer(rest - rest ~/ 2),
          ]),
        );
      }
    } else {
      // ISO-DE (Betreiberwunsch 07.12.2026): die Umlaute stehen am
      // Reihenende (ü oben rechts, ö/ä in der Mitte), Umschalten links
      // und Löschen rechts rahmen die dritte Reihe - genau wie bei der
      // Systemtastatur. Beide sind BREITER als eine Buchstabentaste
      // (08.12.2026, Betreiber: "Shift und Löschen größer").
      final buchstaben = _upperCase
          ? _grossZeilen(belegung.buchstaben)
          : belegung.buchstaben;
      // AUSGLEICH (Audit 4, #12): wie oben - alle Reihen bekommen
      // dieselbe Breiteneinheit, damit die Tasten überall gleich breit
      // sind und die Kanten fluchten. Die letzte Reihe trägt Umschaltung
      // (2) und Löschen (2).
      final ziel = _zielBreite(<int>[
        for (var i = 0; i < buchstaben.length; i++)
          buchstaben[i].length + (i == buchstaben.length - 1 ? 4 : 0),
      ]);
      for (var i = 0; i < buchstaben.length; i++) {
        final letzte = i == buchstaben.length - 1;
        final rest = ziel - (buchstaben[i].length + (letzte ? 4 : 0));
        if (letzte) {
          rows.add(
            _row(<Widget>[
              _leer(rest ~/ 2),
              _actionCap(
                icon: Icons.arrow_upward,
                label: L10n.t(context, 'keyboard.shift'),
                active: _upperCase,
                onTap: () => setState(() => _upperCase = !_upperCase),
                flex: 2,
              ),
              for (final z in buchstaben[i]) _charCap(z),
              _actionCap(
                icon: Icons.backspace_outlined,
                label: L10n.t(context, 'keyboard.backspace'),
                onTap: widget.onBackspace,
                repeat: true,
                flex: 2,
              ),
              _leer(rest - rest ~/ 2),
            ]),
          );
        } else {
          rows.add(
            _row(<Widget>[
              _leer(rest ~/ 2),
              for (final z in buchstaben[i]) _charCap(z),
              _leer(rest - rest ~/ 2),
            ]),
          );
        }
      }
    }

    // DIE GEMEINSAME FUSSZEILE (alle Ansichten): links Modus, Emoji
    // und Komma, in der Mitte die Leertaste, rechts Punkt, Einfügen
    // und Enter. BETREIBERWUNSCH (07.12.2026): "die Leertaste soll
    // mittig sein" - gleich viel links und rechts. BETREIBERWUNSCH
    // (08.12.2026): "Komma und Punkt unten neben die Leertaste" - wie
    // bei der Systemtastatur, in jeder Ansicht dieselbe Stelle.
    rows.add(
      _row(<Widget>[
        _actionCap(
          icon: _symbols ? Icons.abc : Icons.numbers,
          label: L10n.t(
            context,
            _symbols ? 'keyboard.letters' : 'keyboard.symbols',
          ),
          onTap: () => setState(() {
            _symbols = !_symbols;
            _emoji = false;
          }),
        ),
        _actionCap(
          icon: _emoji ? Icons.abc : Icons.emoji_emotions_outlined,
          label: L10n.t(
            context,
            _emoji ? 'keyboard.letters' : 'keyboard.emoji',
          ),
          active: _emoji,
          // AUDIT 4 (#10): zurück geht es zu den BUCHSTABEN - das sagt
          // die Taste ("Buchstaben") und so bleibt die Zifferntaste
          // stimmig. Vorher landete, wer von der Zeichenebene in die
          // Emoji-Auswahl ging, wieder auf der Zeichenebene.
          onTap: () => setState(() {
            _emoji = !_emoji;
            if (!_emoji) _symbols = false;
          }),
          // AUDIT 4 (#5): auf der Emoji-Seite ist die Taste breiter -
          // das hält die Leertaste mittig, wenn rechts die Löschtaste
          // dazukommt.
          flex: _emoji ? 2 : 1,
        ),
        // Komma und Punkt rahmen die Leertaste - mit Langdruck auf den
        // Punkt kommen Auslassungspunkt und Aufzählungszeichen.
        _charCap(','),
        _KeyCap(
          flex: 4,
          label: L10n.t(context, 'keyboard.space'),
          farben: _farben,
          hoehe: _tastenHoehe,
          onTap: () => _tippeZeichen(' '),
          // SICHTBAR LEER wie beim System (02.12.2026): Auf der
          // breitesten Taste stand das Wort "Leertaste" gedruckt - die
          // Systemtastatur lässt sie blank. Der Name für den
          // Screenreader bleibt (Semantics-Label über [_KeyCap]).
          child: const SizedBox.shrink(),
        ),
        _charCap('.'),
        // AUDIT 4 (#5): die Emoji-Seite hatte KEINE Löschtaste -
        // falsch getippte Emoji ließen sich nur über den Seitenwechsel
        // löschen. Die Systemtastatur zeigt die Löschtaste auch in der
        // Emoji-Auswahl.
        if (_emoji)
          _actionCap(
            icon: Icons.backspace_outlined,
            label: L10n.t(context, 'keyboard.backspace'),
            onTap: widget.onBackspace,
            repeat: true,
          ),
        if (widget.onPaste != null)
          _actionCap(
            icon: Icons.content_paste_outlined,
            label: L10n.t(context, 'keyboard.paste'),
            onTap: widget.onPaste,
          ),
        _actionCap(
          icon: Icons.keyboard_return,
          label: L10n.t(context, 'keyboard.enter'),
          onTap: widget.onEnter,
          // DIE EINGABETASTE: Sie ist die Akzentfarbe - wie bei der
          // Tastatur des Systems (27.11.2026).
          enter: true,
          flex: widget.onPaste != null ? 1 : 2,
        ),
      ]),
    );

    // AUDIT 4 (#2): Große Systemschrift skalierte die Beschriftungen
    // der Tasten über ihre Fläche (fontSize 24 in 46 Pixel Höhe), die
    // Tastenhöhen selbst wuchsen nicht - die Labels wurden abgeschnitten.
    // Die Tastatur bleibt deshalb bei 1,3 stehen: lesbar, aber nie
    // überlaufend (Emoji-Kacheln und Popup ebenso).
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Material(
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
      ),
    );
  }
}
