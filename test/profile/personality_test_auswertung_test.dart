// Die Auswertung des Persönlichkeitstests (MBTI-Stil).
//
// ANLASS (20.12.2026, Funktions-Inventar): Die Berechnung im Screen war
// falsch verdrahtet - Frage 9 zählte nie mit (dafür Frage 3 doppelt),
// Frage 3 ergab 'T' statt 'F' (a = "Bauchgefühl" ist F!) und Frage 10
// war in der J/P-Polung invertiert (a = "Pläne stehen fest" ist J).
// Der Typ wird gespeichert und fließt ins Matching ein - die Logik
// liegt deshalb jetzt in [MbtiAuswertung] und wird hier festgenagelt.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Polung JEDER Frage entspricht ihrem Text (pt.q1..q10),
//   * alle zehn Fragen zählen mit - jede einzelne Dimension,
//   * die Mehrheit entscheidet, bei Gleichstand die erste Frage,
//   * kaputte Eingaben (null, zu kurz, Fremdwerte) stürzen nicht ab.
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/models/profile/personality_type.dart';

void main() {
  group('Die Auswertung der Antworten', () {
    test('alle A-Antworten ergeben ESFP', () {
      // A-Pole: q1/q4/q8 = E, q5/q9 = S, q3 = F (Bauchgefühl),
      // q7 = T (sachlich) - bei Gleichstand F/T entscheidet die erste
      // Frage der Dimension (q3) = F. q2/q6 = P (spontan) gewinnen
      // gegen q10 a = J (2:1).
      expect(
        MbtiAuswertung.typAusAntworten(List.filled(10, 0)),
        'ESFP',
        reason:
            'Alle A-Antworten: Energie bei Menschen (E), praktisch (S), '
            'Bauchgefühl (F), spontan (P).',
      );
    });

    test('alle B-Antworten ergeben INTJ', () {
      // B-Pole: q1/q4/q8 = I, q5/q9 = N, q3 = T (Fakten) gewinnt den
      // Gleichstand mit q7 b = F, q2/q6 = J (geplant) gegen q10 b = P.
      expect(
        MbtiAuswertung.typAusAntworten(List.filled(10, 1)),
        'INTJ',
        reason:
            'Alle B-Antworten: Ruhe (I), große Zusammenhänge (N), '
            'Fakten (T), geplant (J).',
      );
    });

    test('Frage 3 "Bauchgefühl" zaehlt als F, nicht als T', () {
      // Frage 3 auf A (Bauchgefühl = F), Frage 7 auf A (sachlich = T):
      // Gleichstand - die erste Frage der Dimension (q3) entscheidet
      // für F. Früher (BUG) ergab genau diese Belegung ein 'T'.
      final antworten = List<int?>.filled(10, 1);
      antworten[2] = 0; // q3 a = Bauchgefühl = F
      antworten[6] = 0; // q7 a = sachlich = T
      expect(
        MbtiAuswertung.typAusAntworten(antworten).substring(2, 3),
        'F',
        reason:
            'Bei Gleichstand F/T entscheidet die erste Frage (q3) - '
            'und deren A-Pol ist das Bauchgefühl.',
      );
    });

    test('die Mehrheit entscheidet (E/I ueber drei Fragen)', () {
      // q1 = a (E), q4/q8 = b (I): 1 gegen 2 -> I.
      final antworten = List<int?>.filled(10, 0);
      antworten[0] = 0; // q1 a = E
      antworten[3] = 1; // q4 b = I
      antworten[7] = 1; // q8 b = I
      expect(
        MbtiAuswertung.typAusAntworten(antworten).substring(0, 1),
        'I',
        reason:
            'Zwei von drei Fragen sprechen für I - eine einzelne '
            'A-Antwort darf die Dimension nicht drehen (alter OR-Bug).',
      );
    });

    test('Frage 9 zaehlt fuer S/N mit', () {
      // q5 = b (N), q9 = b (N): beide Fragen der Dimension -> N.
      // Früher (BUG) war Frage 9 wirkungslos.
      final antworten = List<int?>.filled(10, 0);
      antworten[4] = 1; // q5 b = großer Zusammenhang = N
      antworten[8] = 1; // q9 b = worüber wir reden = N
      expect(
        MbtiAuswertung.typAusAntworten(antworten).substring(1, 2),
        'N',
        reason: 'Beide S/N-Fragen sprechen für N.',
      );
    });

    test('Frage 10 "Plaene stehen fest" zaehlt als J', () {
      // q2 = a (P), q6 = b (J), q10 = a (feste Pläne = J): 2 zu 1 -> J.
      // Früher (BUG) war q10 a als P gepolt.
      final antworten = List<int?>.filled(10, 1);
      antworten[1] = 0; // q2 a = spontan = P
      antworten[5] = 1; // q6 b = Routine = J
      antworten[9] = 0; // q10 a = Pläne stehen fest = J
      expect(
        MbtiAuswertung.typAusAntworten(antworten).substring(3, 4),
        'J',
        reason: 'q6 und q10 sprechen für J - die Mehrheit gewinnt.',
      );
    });

    test('Gleichstand entscheidet die erste Frage der Dimension', () {
      // q2 = a (P), q6 = b (J), q10 unbeantwortet: 1 zu 1 -> die erste
      // Frage der Dimension (q2) entscheidet -> P.
      final antworten = List<int?>.filled(10, 1);
      antworten[1] = 0; // q2 a = P
      antworten[5] = 1; // q6 b = J
      antworten[9] = null;
      expect(
        MbtiAuswertung.typAusAntworten(antworten).substring(3, 4),
        'P',
        reason: 'Bei Gleichstand zählt die Antwort der ersten Frage.',
      );
    });

    test('jede der zehn Fragen zaehlt mit ihrer Polung', () {
      // JEDE Frage einzeln beantwortet, alle anderen offen - dann kann
      // nur DIESE Frage die zugehörige Dimension drehen. Erwartet wird
      // das Kürzel bei Antwort A bzw. B (Position 0 = E/I, 1 = S/N,
      // 2 = T/F, 3 = J/P).
      const faelle = <(int, int, String, String)>[
        (0, 0, 'E', 'I'), // q1: Energie
        (1, 3, 'P', 'J'), // q2: spontan / geplant
        (2, 2, 'F', 'T'), // q3: Bauchgefühl / Fakten
        (3, 0, 'E', 'I'), // q4: neue Leute
        (4, 1, 'S', 'N'), // q5: praktisch / Zusammenhang
        (5, 3, 'P', 'J'), // q6: Abwechslung / Routine
        (6, 2, 'T', 'F'), // q7: sachlich / harmonisch
        (7, 0, 'E', 'I'), // q8: Team / allein
        (8, 1, 'S', 'N'), // q9: erleben / reden
        (9, 3, 'J', 'P'), // q10: feste Pläne / spontan
      ];
      for (final (index, position, aPol, bPol) in faelle) {
        for (final (wahl, kuerzel) in [(0, aPol), (1, bPol)]) {
          final antworten = List<int?>.filled(MbtiAuswertung.fragenAnzahl, null)
            ..[index] = wahl;
          expect(
            MbtiAuswertung.typAusAntworten(antworten)
                .substring(position, position + 1),
            kuerzel,
            reason:
                'Frage ${index + 1}, Antwort $wahl muss "$kuerzel" ergeben.',
          );
        }
      }
    });

    test('kaputte Eingaben stuerzen nicht ab', () {
      // Leere Liste: jede Dimension fällt auf die A-Antwort ihrer
      // ersten Frage zurück (E, S, F, P).
      expect(MbtiAuswertung.typAusAntworten(const []), 'ESFP');
      // Zu kurze Liste: nur die vorhandenen Fragen zählen.
      expect(MbtiAuswertung.typAusAntworten(const [0]), 'ESFP');
      // Fremdwerte (weder 0 noch 1) werden wie "unbeantwortet" behandelt.
      // Hier zählen dann nur noch q4..q10 als A: E, S, T (nur q7
      // stimmt ab), und P gewinnt den Gleichstand mit J (q6 gegen q10).
      expect(
        MbtiAuswertung.typAusAntworten(const [5, -1, 2, 0, 0, 0, 0, 0, 0, 0]),
        'ESTP',
      );
    });
  });
}
