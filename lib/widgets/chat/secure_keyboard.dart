import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
// Für das Render-OBJEKT des Kastens (RenderBox, RenderObjectWithChildMixin,
// BoxParentData) - die Widgets-Bibliothek exportiert nur einen Teil davon.
import 'package:flutter/rendering.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/settings/tastatur_einstellungen.dart';

// Die Taste selbst (_KeyCap) und ihre Farben liegen im eigenen Teil -
// sonst läge die Hauptdatei über der Grenze von 1000 Zeilen
// (test/code_datei_groessen_test.dart).
part 'secure_keyboard_tasten.dart';

// Die Leisten (Werkzeugleiste oben, Griff, Einklappen-Leiste unten)
// liegen im eigenen Teil - aus demselben Grund.
part 'secure_keyboard_leiste.dart';

// Die Belegungen (Buchstaben, beide Symbolseiten, Zahlenreihe, Emoji,
// Langdruck-Alternativen) liegen im eigenen Teil - aus demselben Grund.
part 'secure_keyboard_belegung.dart';

// Der Kasten (Rundung, Ausdehnung bis fast an den Bildschirmrand und
// nach unten) liegt im eigenen Teil - aus demselben Grund.
part 'secure_keyboard_kasten.dart';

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
    this.randZuRand = false,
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

  /// "Bis zum Rand" als Option (A1, 22.12.2026).
  ///
  /// NUTZERBEFUND (21.12.2026): "die Tastatur soll die Breite besser
  /// nutzen (bis fast an den Rand)". Das gilt dort, wo die Tastatur am
  /// Bildschirmrand steht: der Composer setzt diesen Schalter, und die
  /// Tastatur füllt ihren Platz von Rand zu Rand aus (2 Pixel Luft zur
  /// Bildschirmkante, siehe [_kastenRand]).
  ///
  /// Im Dialog "Nachricht überdenken" bleibt der Schalter AUS: dort
  /// zählt allein der Platz des Dialogs. Der BEFUND A1
  /// (Sparsamkeits-Prüfung 22.12.2026): die Tastatur rechnete mit der
  /// BILDSCHIRM-Breite und legte ihre Tasten breiter aus als ihren
  /// Platz - im Dialog ragten die äußeren Tasten 38 Pixel über den
  /// Dialog hinaus, waren nicht antippbar und schlossen über die
  /// Barriere den Dialog.
  final bool randZuRand;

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

class _SecureKeyboardState extends State<SecureKeyboard> {
  /// Groß-/Kleinschreibung (nur in der Buchstabenebene).
  bool _upperCase = false;

  /// Zahlen- und Zeichenebene.
  bool _symbols = false;

  /// Die offene Symbolseite (0 oder 1) - NUTZERBEFUND 20.12.2026:
  /// "die zweite Symbolseite fehlt (wie bei der Standard-Tastatur)".
  int _symbolSeite = 0;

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

  /// Die Zieh-Empfindlichkeit des Griffs (NUTZERBEFUND 19.12.2026).
  ///
  /// BEFUND: "man kann die ja so ein bisschen nach oben und unten
  /// ziehen. Das ist zu sensitiv eingestellt. Also ich muss nur so
  /// leicht bewegen und dann bewegt sich das schon."
  ///
  /// DER WEG: Vorher änderte jeder Pixel Fingerweg die Höhe um einen
  /// Pixel (1:1) - ein Zittern der Hand war sofort sichtbar. Jetzt
  /// zählt der Fingerweg in Tranchen: erst alle [_ziehFingerweg] Pixel
  /// Fingerweg bewegt sich die Höhe um [_ziehSchritt] Pixel (eine
  /// Stufe mit Totweg dazwischen). Ein "leichtes Bewegen" ändert damit
  /// GAR nichts, und für den ganzen Höhenbereich (44 bis 64) muss der
  /// Finger eine spürbare Strecke zurücklegen.
  static const double _ziehFingerweg = 24;
  static const double _ziehSchritt = 4;

  /// Der angesammelte Fingerweg des laufenden Zuges.
  double _ziehRest = 0;

  /// Ein Ziehen am Griff: nur alle 24 Pixel Fingerweg ändert sich die
  /// Tastenhöhe um 4 Pixel - rund sechs Mal langsamer als früher.
  void _zieheHoehe(double dy) {
    // Nach oben ziehen = größer (wie beim System).
    _ziehRest -= dy;
    var schritte = 0;
    while (_ziehRest >= _ziehFingerweg) {
      _ziehRest -= _ziehFingerweg;
      schritte++;
    }
    while (_ziehRest <= -_ziehFingerweg) {
      _ziehRest += _ziehFingerweg;
      schritte--;
    }
    if (schritte == 0) return;
    setState(() {
      _tastenHoehe = _begrenze(_tastenHoehe + schritte * _ziehSchritt);
    });
  }

  /// Das Ziehen ist vorbei: der angesammelte Rest zählt nicht mehr,
  /// die Höhe wird gemeldet - erst beim Loslassen, nicht bei jedem
  /// Millimeter.
  void _zieheEnde() {
    _ziehRest = 0;
    widget.onResize?.call(_tastenHoehe);
  }

  /// Doppelt tippen auf den Griff: zurück auf die Standard-Höhe.
  void _hoeheZuruecksetzen() {
    _ziehRest = 0;
    setState(() => _tastenHoehe = SecureKeyboard.standardTasteHoehe);
    widget.onResize?.call(_tastenHoehe);
  }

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

  /// Die Großschreibung der Buchstabenreihen.
  ///
  /// PERFORMANCE (NUTZERBEFUND 21.12.2026): gerechnet wird nur noch
  /// dann neu, wenn sich die Belegung ändert (ihre Listen sind Konstanten
  /// - der Vergleich geht über die Identität). Vorher entstanden bei
  /// eingeschalteter Umschaltung bei JEDEM Aufbau 33 neue Listen.
  List<List<String>>? _grossZwischen;
  List<List<String>>? _grossZwischenQuelle;

  List<List<String>> _grossZeilen(List<List<String>> zeilen) {
    if (identical(_grossZwischenQuelle, zeilen)) return _grossZwischen!;
    final neu = zeilen.map((zeile) => zeile.map(_gross).toList()).toList();
    _grossZwischenQuelle = zeilen;
    _grossZwischen = neu;
    return neu;
  }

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

  /// Die Zeilenluft über und unter jeder Taste.
  ///
  /// GEHÖRT ZUR HÖHE (NUTZERBEFUND 20.12.2026): eine Reihe ist
  /// [_tastenHoehe] + 2 * [_zeilenLuft] hoch - fünf Reihen ergeben die
  /// Höhe des Tastenfeldes, die alle Ebenen und Modi teilen (siehe
  /// [_feldHoehe]).
  static const double _zeilenLuft = 3;

  /// Eine Tastaturzeile.
  ///
  /// FESTE TASTENHÖHE (02.12.2026, Betreiber: "Die eigene
  /// In-App-Tastatur sieht noch immer grauenhaft aus!"): Die Höhe der
  /// Tasten steht jetzt in [_KeyCap] - vorher ergab sie sich aus dem
  /// Inhalt, die Buchstabenzeilen waren höher als die Symbolzeilen und
  /// die Tastatur wirkte unruhig. Der Zeilenabstand wächst von 2 auf 3
  /// (die Tasten stehen jetzt ohnehin auf fester Höhe).
  ///
  /// VOLLE BREITE (NUTZERBEFUND 21.12.2026): jede Reihe füllt die
  /// Breite des Kastens VOLL aus - die Tasten einer Reihe teilen sie
  /// sich gleichmäßig (die Funktionstasten bekommen zwei Anteile).
  /// Vorher glichen kurze Reihen ihre Länge mit leeren Spalten aus:
  /// "links/rechts sind oft Lücken (wirkt unvollständig)".
  Widget _row(List<Widget> children) => Padding(
    padding: const EdgeInsets.symmetric(vertical: _zeilenLuft),
    child: Row(children: children),
  );

  Widget _charCap(_TastaturFarben palette, String c) {
    final alts = _alternativenFuer(c);
    return _KeyCap(
      label: c,
      farben: palette,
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
          color: palette.text,
        ),
      ),
    );
  }

  Widget _actionCap({
    required _TastaturFarben palette,
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
    bool active = false,
    bool enter = false,
    bool repeat = false,
    int flex = 1,
  }) {
    return _KeyCap(
      label: label,
      farben: palette,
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

  /// Die Höhe des Tastenfeldes - dieselbe in ALLEN Modi.
  ///
  /// FESTE HÖHE ÜBER ALLE EBENEN (NUTZERBEFUND 20.12.2026): "wenn ich
  /// auf Smiley drückt, verändert sich die Höhe der Tastatur - auch bei
  /// #/ABC. Das ist nervig." Das Tastenfeld ist immer fünf Reihen
  /// (Zahlenreihe, drei Tastenreihen, untere Reihe) auf je einer Taste
  /// plus Zeilenluft. Die Emoji-Auswahl füllt deshalb dieselbe Höhe -
  /// statt zu schrumpfen, und die Zeichenebene zeigt wie die
  /// Buchstabenebene drei Reihen unter der Zahlenreihe.
  double get _feldHoehe => 5 * (_tastenHoehe + 2 * _zeilenLuft);

  /// Die Emoji-Auswahl (genau so hoch wie das Tastenfeld).
  Widget _emojiPanel(BuildContext context) => SizedBox(
    height: _feldHoehe,
    child: GridView.builder(
      // RANDLOS (NUTZERBEFUND 21.12.2026): dieselbe Randbreite wie
      // die Tastenreihen (1 Pixel) - vorher standen 4 Pixel Luft am
      // Rand, die Emoji-Auswahl nutzte die Breite schlechter als die
      // Tasten.
      padding: const EdgeInsets.symmetric(horizontal: 1),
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

  /// Der Ebenen-Umschalter "#/ABC" (20.12.2026).
  ///
  /// NUTZERBEFUND (20.12.2026): "#/ABC" (Zeichen-/Buchstaben-Ebene)
  /// soll UNTEN angesiedelt werden - "da ist ja jetzt gerade eine
  /// Lücke". Die Taste füllt deshalb die frühere Lücke links in der
  /// untersten Reihe; oben in der Werkzeugleiste bleiben nur noch der
  /// Smiley und die Zwischenablage. Die Taste zeigt, WOHIN sie führt:
  /// "#" öffnet die Zeichenebene, "ABC" führt zurück zu den Buchstaben.
  Widget _ebenenTaste(BuildContext context, _TastaturFarben palette) {
    final anzeige = _symbols ? 'ABC' : '#';
    return _KeyCap(
      flex: 2,
      label: _symbols
          ? L10n.t(context, 'keyboard.letters')
          : L10n.t(context, 'keyboard.symbols'),
      farben: palette,
      hoehe: _tastenHoehe,
      // Wie die Funktionstasten (Umschaltung, Löschen) gefärbt.
      aktion: true,
      onTap: () => setState(() {
        _symbols = !_symbols;
        // Wie der Smiley-Umschalter: die Emoji-Auswahl schließt beim
        // Ebenenwechsel immer.
        _emoji = false;
      }),
      child: Text(
        anzeige,
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w500,
          color: palette.text,
        ),
      ),
    );
  }

  /// Der Blätter-Knopf zwischen den beiden Symbolseiten (20.12.2026).
  ///
  /// NUTZERBEFUND (20.12.2026): "die zweite Symbolseite fehlt (wie bei
  /// der Standard-Tastatur)". Die Taste sitzt an derselben Stelle wie
  /// die Umschalt-Taste der Buchstabenebene (links in der letzten
  /// Reihe) und blättert vor und zurück: "→" führt zu Seite 2, "←"
  /// zurück zu Seite 1.
  Widget _seitenTaste(BuildContext context, _TastaturFarben palette) =>
      _actionCap(
        palette: palette,
        icon: _symbolSeite == 0 ? Icons.arrow_forward : Icons.arrow_back,
        label: _symbolSeite == 0
            ? L10n.t(context, 'keyboard.symbolPage2')
            : L10n.t(context, 'keyboard.symbolPage1'),
        onTap: () => setState(() => _symbolSeite = _symbolSeite == 0 ? 1 : 0),
        flex: 2,
      );

  /// Die untere Tastenreihe: "#/ABC", Komma, Leertaste, Punkt, Enter.
  ///
  /// NUTZERBEFUND (20.12.2026): der Ebenen-Umschalter "#/ABC" kommt in
  /// die frühere Lücke links ("da ist ja jetzt gerade eine Lücke"), und
  /// "Komma und Punkt neben der Leertaste können weniger breit sein,
  /// dadurch bekommt Enter rechts ein bisschen mehr Platz". Die
  /// BREITENVERTEILUNG auf elf Anteile (wie jede Tastenreihe):
  /// Umschalter 2, Komma 1, Leertaste 5, Punkt 1, Enter 2. BETREIBER-
  /// WUNSCH (07.12.2026): "die Leertaste soll mittig sein" - links und
  /// rechts davon stehen je drei Anteile, ihre Mitte ist also die Mitte
  /// der Tastatur. Die Reihe füllt die Breite wie alle anderen
  /// vollständig aus (NUTZERBEFUND 21.12.2026).
  ///
  /// Gilt für die Buchstaben- UND beide Zeichenseiten. Im Emoji-Modus
  /// gibt es diese Reihe bewusst NICHT (NUTZERWUNSCH 19.12.2026:
  /// "wenn man bei den Emojis ist, sind unten die Buttons ein Problem.
  /// Die müssen da eigentlich nicht sein.").
  Widget _untereReihe(BuildContext context, _TastaturFarben palette) =>
      _row(<Widget>[
        _ebenenTaste(context, palette),
        _charCap(palette, ','),
        _KeyCap(
          flex: 5,
          label: L10n.t(context, 'keyboard.space'),
          farben: palette,
          hoehe: _tastenHoehe,
          onTap: () => _tippeZeichen(' '),
          // SICHTBAR LEER wie beim System (02.12.2026): Auf der breitesten
          // Taste stand das Wort "Leertaste" gedruckt - die Systemtastatur
          // lässt sie blank. Der Name für den Screenreader bleibt
          // (Semantics-Label über [_KeyCap]).
          child: const SizedBox.shrink(),
        ),
        _charCap(palette, '.'),
        _actionCap(
          palette: palette,
          icon: Icons.keyboard_return,
          label: L10n.t(context, 'keyboard.enter'),
          onTap: widget.onEnter,
          // DIE EINGABETASTE: Sie ist die Akzentfarbe - wie bei der
          // Tastatur des Systems (27.11.2026). BREITER (20.12.2026):
          // "dadurch bekommt Enter rechts ein bisschen mehr Platz".
          enter: true,
          flex: 2,
        ),
      ]);

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];

    // DIE FARBEN (PERFORMANCE, NUTZERBEFUND 21.12.2026): "die Tastatur
    // reagiert teilweise ein bisschen langsam" - vorher rechnete JEDE
    // Taste ihre Farben selbst aus dem Theme (rund 50 Theme-Aufrufe
    // und 50 Objekte je Aufbau). Jetzt wird die Palette EINMAL hier
    // gerechnet und an alles durchgereicht.
    final palette = _farben(context);

    // DER SYSTEMRAND (NUTZERBEFUND 21.12.2026): "nach unten den Platz
    // füllen" - den Systemrand unten (Navi-Leiste) nimmt die
    // Einklappen-Leiste selbst auf (siehe secure_keyboard_leiste.dart).
    // A1 (22.12.2026): der "versteckte" Anteil einer Einbettung, die
    // den Rand über `MediaQuery.removePadding` unterschlägt, zählt
    // NICHT mehr - er wurde bisher über den gemeldeten Rahmen hinaus
    // gezeichnet und lag in der App-Einbettung ohnehin hinter dem
    // Bildschirmrand (gemessen: Kasten bis y=868 auf einem Bildschirm,
    // der bei y=844 endet). Inhalt und Rahmen sind jetzt gleich hoch.
    final sichtbarerRand = MediaQuery.viewPaddingOf(context).bottom;

    // Die Belegung: entweder die der Einstellung oder - wie bisher -
    // die der Sprache der App (Deutsch -> QWERTZ, Englisch -> QWERTY).
    final belegung = aktiveLayout(context) == SecureKeyboardLayout.qwertz
        ? _qwertz
        : _qwerty;

    if (_emoji) {
      // DIE EMOJI-AUSWAHL (NUTZERWUNSCH 19.12.2026): sie ersetzt die
      // Tastenreihen UND die untere Reihe - "wenn man bei den Emojis
      // ist, sind unten die Buttons ein Problem. Die müssen da
      // eigentlich nicht sein." Zurück geht es über den Umschalter
      // oben links ("dann wechselt das da einfach").
      rows.add(_emojiPanel(context));
    } else {
      // DIE EBENEN: Buchstaben oder eine der beiden Symbolseiten -
      // je drei Reihen unter der Zahlenreihe (FESTE HÖHE über alle
      // Ebenen, NUTZERBEFUND 20.12.2026: "auch bei #/ABC ... Das ist
      // nervig").
      final reihen = _symbols
          ? (_symbolSeite == 0 ? belegung.zeichen : belegung.zeichen2)
          : (_upperCase
                ? _grossZeilen(belegung.buchstaben)
                : belegung.buchstaben);
      // DIE ZAHLENREIHE (NUTZERBEFUND 19.12.2026): "die Zahlen von 1
      // bis 0 ... oben über die Buchstabenzeile noch drüber" - sie
      // steht in BEIDEN Ebenen und auf beiden Symbolseiten an
      // derselben Stelle.
      //
      // VOLLE BREITE (NUTZERBEFUND 21.12.2026): "bei 1-0 bleibt rechts
      // ein Platz frei - die Zahlen sollen den Platz VOLL nutzen
      // (linker Rand bis rechter Rand wie die Buchstaben darunter).
      // Zahlen ebenfalls breiter/gleich verteilt." Vorher glichen zwei
      // leere Spalten die kürzere Reihe aus - jetzt teilen sich die
      // zehn Ziffern die VOLLE Breite gleichmäßig und sind dadurch
      // breiter als die Buchstabentasten.
      rows.add(_row(<Widget>[for (final z in _ziffern) _charCap(palette, z)]));

      // DIE DREI TASTENREIHEN. ISO-DE (Betreiberwunsch 07.12.2026):
      // die Umlaute stehen am Reihenende (ü oben rechts, ö/ä in der
      // Mitte), Umschalten links und Löschen rechts rahmen die letzte
      // Buchstabenreihe - genau wie bei der Systemtastatur. Auf den
      // Symbolseiten rahmen Blättern (zwischen den Seiten) und Löschen
      // die letzte Reihe an derselben Stelle. Beide Funktionstasten
      // sind BREITER als eine Buchstabentaste (08.12.2026, Betreiber:
      // "Shift und Löschen größer").
      //
      // KEINE LÜCKEN (NUTZERBEFUND 21.12.2026): "links/rechts sind oft
      // Lücken (wirkt unvollständig)". Jede Reihe füllt die Breite
      // vollständig aus - was eine kürzere Reihe an Platz hat, teilen
      // sich ihre Tasten (statt leerer Spalten am Rand).
      for (var i = 0; i < reihen.length; i++) {
        final letzte = i == reihen.length - 1;
        rows.add(
          _row(<Widget>[
            if (letzte)
              _symbols
                  ? _seitenTaste(context, palette)
                  : _actionCap(
                      palette: palette,
                      icon: Icons.arrow_upward,
                      label: L10n.t(context, 'keyboard.shift'),
                      active: _upperCase,
                      onTap: () => setState(() => _upperCase = !_upperCase),
                      flex: 2,
                    ),
            for (final z in reihen[i]) _charCap(palette, z),
            // Das Löschen sitzt am rechten Rand der letzten Reihe -
            // wie bei der Systemtastatur.
            if (letzte)
              _actionCap(
                palette: palette,
                icon: Icons.backspace_outlined,
                label: L10n.t(context, 'keyboard.backspace'),
                onTap: widget.onBackspace,
                repeat: true,
                flex: 2,
              ),
          ]),
        );
      }

      // DIE UNTERE REIHE ("#/ABC", Komma, Leertaste, Punkt, Enter) -
      // im Emoji-Modus gibt es sie bewusst nicht (NUTZERWUNSCH
      // 19.12.2026).
      rows.add(_untereReihe(context, palette));
    }

    // AUDIT 4 (#2): Große Systemschrift skalierte die Beschriftungen
    // der Tasten über ihre Fläche (fontSize 24 in 46 Pixel Höhe), die
    // Tastenhöhen selbst wuchsen nicht - die Labels wurden abgeschnitten.
    // Die Tastatur bleibt deshalb bei 1,3 stehen: lesbar, aber nie
    // überlaufend (Emoji-Kacheln und Popup ebenso).
    final inhalt = MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Material(
        color: palette.hintergrund,
        // RUNDUNGEN (NUTZERBEFUND 21.12.2026): "der Hintergrund der
        // Tastatur ist ein eckiger Kasten - ABGERUNDET machen (Radius
        // im Stil der App, weiche Karten)" - der Radius entspricht den
        // Karten des Themas, abgeschnitten wird, was in den Ecken liegt
        // (die Randtasten bekommen so weiche Ecken wie der Kasten).
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(_kastenRadius),
        ),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          // DER UNTERE RAND (NUTZERBEFUND 20.12.2026): "nach unten ist
          // es nicht vollständig platzeingenommen" - den Systemrand
          // unten (Navi-Leiste) nimmt die Einklappen-Leiste selbst auf
          // (siehe secure_keyboard_leiste.dart), deshalb wird hier
          // nicht zusätzlich gepolstert.
          bottom: false,
          child: Padding(
            // BREITER (NUTZERBEFUND 20.12.2026): "der Bereich kann noch
            // mehr nach rechts und links ausgeweitet werden - die
            // Tastatur nimmt nicht die gesamte Bildschirmbreite ein" -
            // der Rand um die Tastatur geht von 2 auf 0 Pixel, dazu
            // kommt die engere Luft zwischen den Tasten (2 auf 1, siehe
            // secure_keyboard_tasten.dart). Die erste Taste beginnt
            // damit 1 Pixel vom Rand entfernt (vorher 7, dann 4).
            padding: const EdgeInsets.fromLTRB(0, _kastenRandOben, 0, 0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // VON OBEN NACH UNTEN (0.12.0, NUTZERBEFUND 20.12.2026):
                // die Werkzeugleiste (Smiley/ABC links, Griff in der
                // Mitte, Zwischenablage rechts) - darüber nichts.
                // Darunter die Zahlenreihe, die drei Tastenreihen der
                // Ebene, die untere Reihe mit dem Ebenen-Umschalter
                // "#/ABC" in ihrer Lücke links - und ganz unten links
                // der Einklappen-Knopf (Android-Style).
                _Werkzeugleiste(
                  farben: palette,
                  emoji: _emoji,
                  onEmoji: () => setState(() {
                    _emoji = !_emoji;
                    // AUDIT 4 (#10): zurück geht es zu den BUCHSTABEN -
                    // vorher landete, wer von der Zeichenebene in die
                    // Emoji-Auswahl ging, wieder auf der Zeichenebene.
                    // Deshalb zählt die Emoji-Auswahl immer als
                    // "von und zu den Buchstaben".
                    _symbols = false;
                  }),
                  onPaste: widget.onPaste,
                  onZiehe: _zieheHoehe,
                  onZieheEnde: _zieheEnde,
                  onZuruecksetzen: _hoeheZuruecksetzen,
                ),
                ...rows,
                // Die Einklappen-Leiste nimmt den sichtbaren Systemrand
                // auf - der Kasten endet damit am unteren Rand seines
                // Platzes ("nach unten den Platz füllen", 21.12.2026).
                // A1: der versteckte Anteil zählt nicht mehr (er lag
                // hinter dem Bildschirmrand, siehe oben).
                _EinklappLeiste(
                  farben: palette,
                  onTap: widget.onHide,
                  systemRand: sichtbarerRand,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    // DER KASTEN: rund, in seinem Platz bis an die Ränder reichend und
    // nach unten den Platz füllend (NUTZERBEFUND 21.12.2026). A1
    // (22.12.2026): die Größe kommt aus dem PLATZ, nicht aus dem
    // Bildschirm - "bis zum Rand" nur als Option [randZuRand] dort, wo
    // der Platz bis zum Rand reicht (der Composer). Die gemeldete
    // Größe der Tastatur bleibt die ihres Platzes - die Höhe springt
    // in keinem Modus (siehe test/chat/tastatur_ebenen_test.dart).
    return _TastaturKasten(
      inhalt: inhalt,
      platzHoehe:
          _kastenRandOben +
          _werkzeugHoehe +
          _feldHoehe +
          // Ohne Einklappen-Knopf (onHide == null) gibt es auch keine
          // Leiste unter den Tasten - dann bleibt die Tastatur so
          // dicht wie ihr Inhalt.
          (widget.onHide == null ? 0 : _einklappHoehe + sichtbarerRand),
      randZuRand: widget.randZuRand,
      bildschirmBreite: MediaQuery.sizeOf(context).width,
    );
  }
}
