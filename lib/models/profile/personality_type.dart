/// MBTI-Persönlichkeitstypen und Kompatibilitätsmatrix.
///
/// Vereinfachte Kompatibilitätsbewertung für den Matching-Algorithmus:
/// Jeder Typ erhält für jeden anderen Typ einen Wert von 0.0 bis 1.0.
/// Dies ist bewusst eine heuristische Demo-Matrix, keine psychologische
/// Aussage.
class PersonalityType {
  PersonalityType._(this.code);

  /// Vierbuchstabiger Typ-Code, z. B. "ENFP".
  final String code;

  /// Alle 16 MBTI-Typen.
  static const List<String> allTypes = [
    'INTJ',
    'INTP',
    'ENTJ',
    'ENTP',
    'INFJ',
    'INFP',
    'ENFJ',
    'ENFP',
    'ISTJ',
    'ISFJ',
    'ESTJ',
    'ESFJ',
    'ISTP',
    'ISFP',
    'ESTP',
    'ESFP',
  ];

  /// Liefert den [PersonalityType] für einen Code (null-safe).
  static PersonalityType? fromCode(String? code) {
    if (code == null) return null;
    final upper = code.toUpperCase();
    return allTypes.contains(upper) ? PersonalityType._(upper) : null;
  }
}

/// Die Auswertung des Persönlichkeitstests (MBTI-Stil).
///
/// DIE FRAGEN (siehe lib/l10n/strings/personentest.dart, pt.q1..q10):
/// jede Frage hat zwei Pole (A/B), die zu einer der vier Dimensionen
/// E/I, S/N, T/F, J/P gehören. Die Polung ist NICHT überall gleich -
/// sie steht in den Frage-Texten:
///   * q1/q4/q8 (Energie, Leute, Arbeit): A = E, B = I
///   * q5/q9 (Zugang, Kennenlernen):     A = S, B = N
///   * q3 (Entscheidungen):              A = F (Bauchgefühl), B = T (Fakten)
///   * q7 (Konflikte):                   A = T (sachlich), B = F (harmonisch)
///   * q2/q6 (Pläne, Freizeit):          A = P (spontan), B = J (geplant)
///   * q10 (Wochenende):                 A = J (fest), B = P (spontan)
///
/// BEFUND (20.12.2026): Die alte Auswertung im Screen war falsch
/// verdrahtet - Frage 9 zählte nie mit (dafür Frage 3 doppelt), Frage 3
/// ergab 'T' statt 'F' und Frage 10 war in der J/P-Polung invertiert.
/// Der Typ wird aber gespeichert und fließt ins Matching ein - deshalb
/// liegt die Logik jetzt hier mit eigenen Tests.
class MbtiAuswertung {
  MbtiAuswertung._();

  /// Anzahl der Fragen des Tests.
  static const int fragenAnzahl = 10;

  /// Die vier Dimensionen als Frage-Beiträge:
  /// (Fragen-Index, Kürzel bei Antwort A, Kürzel bei Antwort B).
  static const List<List<(int, String, String)>> _dimensionen = [
    [(0, 'E', 'I'), (3, 'E', 'I'), (7, 'E', 'I')],
    [(4, 'S', 'N'), (8, 'S', 'N')],
    [(2, 'F', 'T'), (6, 'T', 'F')],
    [(1, 'P', 'J'), (5, 'P', 'J'), (9, 'J', 'P')],
  ];

  /// Rechnet die Antworten (0 = A, 1 = B) in einen vierbuchstabigen
  /// MBTI-Typ um.
  ///
  /// PRO DIMENSION GEWINNT DIE MEHRHEIT der Antworten. Bei Gleichstand
  /// (oder ganz ohne Antwort) entscheidet die ERSTE Frage der Dimension.
  /// Zu kurze Listen und unbeantwortete Fragen werden übersprungen -
  /// fremde Eingaben dürfen die App nicht abstürzen lassen.
  static String typAusAntworten(List<int?> antworten) {
    final typ = StringBuffer();
    for (final dimension in _dimensionen) {
      final zaehler = <String, int>{};
      for (final (index, aPol, bPol) in dimension) {
        if (index >= antworten.length) continue;
        final wahl = antworten[index];
        if (wahl != 0 && wahl != 1) continue;
        final kuerzel = wahl == 0 ? aPol : bPol;
        zaehler[kuerzel] = (zaehler[kuerzel] ?? 0) + 1;
      }
      final (ersteIndex, ersteA, ersteB) = dimension.first;
      final ersteWahl = ersteIndex < antworten.length
          ? antworten[ersteIndex]
          : null;
      final ersatz = ersteWahl == 1 ? ersteB : ersteA;
      var gewinner = ersatz;
      var beste = 0;
      for (final eintrag in zaehler.entries) {
        if (eintrag.value > beste) {
          beste = eintrag.value;
          gewinner = eintrag.key;
        }
      }
      typ.write(gewinner);
    }
    return typ.toString();
  }
}

/// Statische Kompatibilitätsmatrix zwischen MBTI-Typen.
///
/// Schlüssel = eigener Typ, Wert = Map mit (anderer Typ -> Score 0..1).
/// Bekannte "klassische" Paare (z. B. NF/NT-Komplemente) werden höher
/// gewichtet, ansonsten ein neutraler Basiswert.
class MbtiCompatibility {
  MbtiCompatibility._();

  /// Liefert die Kompatibilität (0..1) zwischen zwei Typen.
  static double score(String a, String b) {
    if (a == b) return 0.9; // Gleichgesinnte passen oft gut.
    final ra = _dichotomy(a);
    final rb = _dichotomy(b);
    var s = 0.5;
    // Energie: Entgegengesetzt (E/I) gilt oft als ergänzend.
    if (ra[0] != rb[0]) s += 0.1;
    // Wahrnehmung: S/N-Mix wird oft als spannend empfunden.
    if (ra[1] != rb[1]) s += 0.1;
    // Entscheidung: T/F-Mix fördert Ausgleich.
    if (ra[2] != rb[2]) s += 0.1;
    // Lebensweise: Gleich (J/J oder P/P) gibt Struktur.
    if (ra[3] == rb[3]) s += 0.1;
    return s.clamp(0.0, 1.0);
  }

  /// Zerlegt einen Typ in seine 4 Buchstaben.
  static List<String> _dichotomy(String code) {
    if (code.length < 4) return ['', '', '', ''];
    return [code[0], code[1], code[2], code[3]];
  }
}
