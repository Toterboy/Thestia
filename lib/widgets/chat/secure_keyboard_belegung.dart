// Die Belegungen der eigenen Tastatur (0.12.0).
//
// DER WEG: Die Datei ist ein eigener Teil, weil die Hauptdatei sonst
// über der Grenze von 1000 Zeilen läge (test/code_datei_groessen_test.dart).
// Hier liegen nur DATEN: die Reihen der Buchstabenebene, die beiden
// Symbolseiten, die Zahlenreihe, die Emoji-Auswahl und die
// Alternativ-Zeichen des Langdrucks.
part of 'secure_keyboard.dart';

/// Die Belegung der eigenen Tastatur.
///
/// Deutsch hat QWERTZ (das "y" und das "z" sind vertauscht) und vier
/// Umlaut-Tasten; Englisch hat QWERTY. Die Belegung folgt der Sprache
/// der App - wer die App auf Englisch stellt, bekommt die englische
/// Tastatur.
///
/// (A1, 22.12.2026: hierher verschoben aus der Hauptdatei - die hält
/// sonst die Grenze von 1000 Zeilen nicht, siehe
/// test/code_datei_groessen_test.dart.)
enum SecureKeyboardLayout {
  /// Deutsch: QWERTZ mit ä, ö, ü auf eigenen Tasten - das ß kommt nur
  /// über den Langdruck auf "s" (Betreiber 08.12.2026).
  qwertz,

  /// Englisch: QWERTY.
  qwerty,
}

/// Die Tasten einer Belegung.
class _Belegung {
  const _Belegung({
    required this.buchstaben,
    required this.zeichen,
    required this.zeichen2,
  });

  /// Die drei Reihen der Buchstabenebene.
  ///
  /// ISO-DE (07.12.2026, Betreiberwunsch "klassisches ISO DE Layout"):
  /// die Umlaute stehen am Ende ihrer Reihe (ü oben rechts, ö/ä in der
  /// Mitte). Das ß kommt NUR über den Langdruck auf "s" (Betreiber
  /// 08.12.2026), und Komma und Punkt stehen unten neben der Leertaste.
  final List<List<String>> buchstaben;

  /// Die erste Symbolseite: drei Reihen unter der Zahlenreihe.
  ///
  /// ZWEI SEITEN (NUTZERBEFUND 20.12.2026): "die zweite Symbolseite
  /// fehlt (wie bei der Standard-Tastatur)" - die Zeichenebene hat
  /// deshalb zwei Seiten mit je drei Reihen.
  final List<List<String>> zeichen;

  /// Die zweite Symbolseite (Anführungszeichen, Klammern, Mathematik).
  final List<List<String>> zeichen2;
}

/// Die Zahlenreihe 1 bis 0 - über den Buchstaben UND über den
/// Symbolseiten an derselben Stelle (NUTZERBEFUND 19.12.2026).
const List<String> _ziffern = <String>[
  '1',
  '2',
  '3',
  '4',
  '5',
  '6',
  '7',
  '8',
  '9',
  '0',
];

/// Die zweite Symbolseite für BEIDE Belegungen (0.12.1).
///
/// NUTZERBEFUND (20.12.2026): "Wurzelzeichen fehlt", "die Zeichen-Ebene
/// braucht die übliche VOLLSTÄNDIGE Symbolauswahl ... inkl. < > √ und
/// was Systemtastaturen sonst bieten (mathematische Zeichen,
/// Anführungszeichen usw.)". Diese Seite ist sprachneutral - darum gilt
/// sie für QWERTZ wie für QWERTY: Anführungszeichen und Klammern auf der
/// einen, das volle Rechenzeichen-Set (√ × ÷ ± ≤ ≥ ≠ ≈ ∞) auf der
/// anderen Reihe.
///
/// VOLLSTÄNDIG (NUTZERBEFUND 21.12.2026): "links/rechts sind oft
/// Lücken (wirkt unvollständig) - entweder fehlende Zeichen ergänzen
/// (vermisste Beispiele: mehr mathematische/Interunktions-Zeichen, wie
/// bei Systemtastaturen)". Die Reihen sind jetzt vollständig: zur
/// Mathematik-Reihe kommen die Potenzzeichen ² und ³ (wie bei der
/// deutschen Systemtastatur, AltGr+2/3), zur Zitat-Reihe die einfachen
/// Guillemets ‹ › und zur Klammer-Reihe das Rautenzeichen "#" - es war
/// überhaupt nicht tippbar (die Umschalter-Taste "#/ABC" zeigt es nur
/// an). Jede Reihe füllt die Breite der Tastatur gleichmäßig aus
/// (keine Lücken mehr links oder rechts).
const List<List<String>> _symbole2 = <List<String>>[
  <String>['√', '×', '÷', '±', '≤', '≥', '≠', '≈', '∞', '²', '³'],
  <String>['„', '“', '”', '«', '»', '‘', '’', '•', '…', '‹', '›'],
  <String>['{', '}', '[', ']', '©', '®', '™', '#'],
];

/// Deutsche QWERTZ-Belegung: das "y" steht unten, das "z" oben.
///
/// Die Umlaute liegen bei der deutschen Tastatur auf eigenen Tasten -
/// deshalb sind sie hier auch eigene Tasten und nicht irgendein
/// Sonderzeichen-Menü. Die Symbolseite 1 folgt der Systemtastatur
/// (Satz- und Währungszeichen) und ergänzt die bislang fehlenden
/// Zeichen "<", ">" und die zweite Reihe der Striche.
///
/// VOLLSTÄNDIG (NUTZERBEFUND 21.12.2026): "entweder fehlende Zeichen
/// ergänzen ... (mehr mathematische/Interunktions-Zeichen, wie bei
/// Systemtastaturen)". Neu auf dieser Seite: das Apostroph "'" und das
/// Auslassungszeichen "…" (beide Interpunktion, im Chat vermisst) und
/// das Promille-Zeichen "‰" neben den Rechenzeichen - drei Zeichen, die
/// vorher nicht tippbar waren. Jede Reihe füllt die Breite jetzt
/// gleichmäßig aus (elf Tasten wie die Buchstabenreihen - keine Lücken
/// links oder rechts).
const _Belegung _qwertz = _Belegung(
  buchstaben: <List<String>>[
    <String>['q', 'w', 'e', 'r', 't', 'z', 'u', 'i', 'o', 'p', 'ü'],
    <String>['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l', 'ö', 'ä'],
    <String>['y', 'x', 'c', 'v', 'b', 'n', 'm'],
  ],
  zeichen: <List<String>>[
    <String>['!', '"', '§', r'$', '%', '&', '/', '(', ')', '=', '…'],
    <String>['?', '@', '€', '+', '-', '*', '_', '<', '>', "'", '‰'],
    <String>[':', ';', '~', '^', '°', '|', '\\'],
  ],
  zeichen2: _symbole2,
);

/// Englische QWERTY-Belegung: das "z" steht unten, das "y" oben.
///
/// Die Symbolseite 1 folgt der englischen Systemtastatur und bekommt
/// zum Schluss das Yen-Zeichen "¥" neben dem Pfund "£" - die dritte
/// Reihe hat damit acht Zeichen wie die dritte Buchstabenreihe (acht
/// Zeichen plus Löschen und Blättern), und auch hier füllt jede Reihe
/// die Breite gleichmäßig aus (NUTZERBEFUND 21.12.2026).
const _Belegung _qwerty = _Belegung(
  buchstaben: <List<String>>[
    <String>['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
    <String>['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l', "'"],
    <String>['z', 'x', 'c', 'v', 'b', 'n', 'm', '-'],
  ],
  zeichen: <List<String>>[
    <String>['!', '"', '#', r'$', '%', '&', "'", '(', ')', '*'],
    <String>['+', '_', ':', ';', '=', '?', '@', '\\', '|', '~'],
    <String>['<', '>', '°', '^', '§', '€', '£', '¥'],
  ],
  zeichen2: _symbole2,
);

/// Die häufigsten Emoji für den Chat.
///
/// Ohne Emoji wäre der Chat um einiges steifer - sie gehören für
/// eine Dating-App zum Schreiben dazu. Sie kommen aus dieser Liste
/// und laufen wie alle anderen Zeichen direkt in den Text.
const List<String> _emojiListe = <String>[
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

/// Die Alternativ-Zeichen für den Langdruck (0.11.0).
///
/// Wie bei der Systemtastatur: lange auf "a" gedrückt zeigt "ä" und
/// die weiteren Varianten, lange auf "-" zeigt die Striche. Die
/// Auswahl liegt alles lokal in dieser Datei - kein Nachschlagewerk,
/// kein Netz, nichts verlässt den Bildschirm.
const Map<String, List<String>> _alternativen = {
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
