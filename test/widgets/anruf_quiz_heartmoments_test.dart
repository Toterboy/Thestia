// Die Herzensstärken: Erinnerungs-Momente und die Stillstands-Erinnerung.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/widgets/chat/heart_moments.dart 18 offene Zeilen. Die Datei
// entscheidet ZWEI DINGE, die der Nutzer wirklich sieht: welche
// Jubiläums-Karte im Chat auftaucht (und wann sie verschwindet) und ob
// die App an die gemeinsame Erinnerungsliste erinnert, wenn es still
// geworden ist. Beides ist reine Datumslogik - und Datumslogik ist der
// Klassiker für "im Test getestet, im Alltag falsch".
//
// DER WEG: Alles hier sind statische Methoden ohne Widgets und ohne
// Server - die Logik wird direkt aufgerufen und mit festen Daten
// gefüttert. Der Zeitpunkt wird NICHT manipuliert: die Daten werden
// relativ zu "jetzt" gesetzt (z. B. "vor 20 Tagen"), damit die Tests
// überall und immer gleich laufen.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Quiz-Moment wird angezeigt, wenn beide das Quiz bestanden
//     haben (und der jüngste Moment gewinnt),
//   * Monats-Jubiläen werden nur in einem Fenster von drei Tagen
//     gezeigt (nicht ewig nachgehinkt),
//   * schon gezeigte Momente (dismissed) werden übersprungen,
//   * formattedDate fällt ohne geladene Datums-Symbole auf Zahlen
//     zurück (ein Absturz im Jubiläums-Kärtchen geht gar nicht),
//   * die Stillstands-Erinnerung meldet nur bei beidem: Chat-Stille UND
//     einer seit zwei Wochen unberührten Liste,
//   * idleDays zählt ab der letzten Listen-Änderung.
//
// ANMERKUNG (12/112): Die privaten Konstruktoren `Milestones._()` und
// `BucketReminder._()` sind von außen nicht aufrufbar - die Zeilen der
// beiden Konstruktor-Deklarationen können aus einem Test heraus nicht
// ausgeführt werden (siehe Abschlussbericht).
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/models/chat/find_match_models.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/widgets/chat/heart_moments.dart';

/// Eine Nachricht vor [alter] Tagen.
Message nachricht(int alter) => Message(
  id: 'm-$alter',
  senderId: 'partner-1',
  receiverId: 'ich',
  text: 'hallo',
  timestamp: DateTime.now().subtract(Duration(days: alter)),
);

/// Ein Listen-Eintrag, der vor [alter] Tagen angelegt/erledigt wurde.
BucketItem eintrag(int alter) => BucketItem(
  id: alter,
  text: 'Kaffee trinken',
  createdBy: 'ich',
  done: false,
  createdAt: DateTime.now().subtract(Duration(days: alter)),
);

void main() {
  group('Die Erinnerungs-Momente', () {
    test('das bestandene Quiz ist ein Moment', () {
      final moment = Milestones.currentFor(
        matchId: 7,
        matchedAt: DateTime.now().subtract(const Duration(days: 30)),
        quizPassedAt: DateTime.now(),
        dismissed: const <String>{},
      );

      expect(moment, isNotNull);
      expect(moment!.type, 'quizPassed');
      expect(moment.titleKey, 'milestone.quizPassed');
      expect(moment.bodyKey, 'milestone.quizPassedBody');
    });

    test('das Monats-Jubilaeum wird im Drei-Tage-Fenster gezeigt', () {
      // DER WEG: Das Jubiläum liegt VOR genau einem Monat - aber so,
      // dass es beim Zurückrechnen (_addMonths) auf einen Zeitpunkt vor
      // zwei Tagen fällt. Damit liegt der Moment im Fenster "<= 3 Tage
      // her", egal wann der Test läuft.
      final jetzt = DateTime.now();
      final ziel = DateTime(
        jetzt.year,
        jetzt.month,
        jetzt.day,
        jetzt.hour,
        jetzt.minute,
        jetzt.second,
      ).subtract(const Duration(days: 2));
      final gematcht = DateTime(
        ziel.year,
        ziel.month - 1,
        ziel.day,
        ziel.hour,
        ziel.minute,
        ziel.second,
      );

      final moment = Milestones.currentFor(
        matchId: 7,
        matchedAt: gematcht,
        quizPassedAt: null,
        dismissed: const <String>{},
      );

      expect(moment!.type, 'month1');
      expect(moment.titleKey, 'milestone.month1');
    });

    test('ein zu alter Moment wird nicht nachgezeigt', () {
      // Ein Jahr her: das Jubiläum ist weit außerhalb des Fensters.
      final moment = Milestones.currentFor(
        matchId: 7,
        matchedAt: DateTime.now().subtract(const Duration(days: 400)),
        quizPassedAt: null,
        dismissed: const <String>{},
      );

      // Übrig bleibt der Funken-Tag selbst (immer ein Kandidat) -
      // aber KEIN Monats-Jubiläum.
      expect(moment!.type, 'sparkDay');
    });

    test('gezeigte Momente werden uebersprungen', () {
      // 60 Tage her: kein Monats-Jubiläum liegt im Drei-Tage-Fenster -
      // also sind Quiz und Funken-Tag die einzigen Kandidaten.
      final moment = Milestones.currentFor(
        matchId: 7,
        matchedAt: DateTime.now().subtract(const Duration(days: 60)),
        quizPassedAt: DateTime.now(),
        dismissed: const <String>{'7:quizPassed', '7:sparkDay'},
      );

      expect(
        moment,
        isNull,
        reason:
            'Was schon gezeigt wurde, kommt nicht wieder - sonst wäre der '
            'Chat jedes Mal voller alter Karten.',
      );
    });

    test('ohne Datums-Symbole faellt die Datumsanzeige auf Zahlen zurueck', () {
      final moment = Milestone(
        type: 'sparkDay',
        date: DateTime(1998, 5, 4, 10, 30),
        titleKey: 'milestone.sparkDay',
        bodyKey: 'milestone.sparkDayBody',
      );

      // DER GRUND: Die Anzeige nutzt intl mit einem festen Locale. Ohne
      // geladene Symbole wirft der Formatierer - der Rückfall auf
      // Zahlen ("4.5.1998") ist der einzige Weg, der das Kärtchen vor
      // einem Absturz rettet.
      expect(moment.formattedDate('de'), '4.5.1998');
    });
  });

  group('Die Stillstands-Erinnerung', () {
    test('eine leere Liste erinnert nicht', () {
      expect(
        BucketReminder.shouldRemind(items: const [], messages: const []),
        isFalse,
      );
    });

    test('junge Nachrichten halten die Erinnerung zurueck', () {
      expect(
        BucketReminder.shouldRemind(
          items: [eintrag(20)],
          messages: [nachricht(0)],
        ),
        isFalse,
        reason:
            'Solange im Chat noch etwas passiert, gibt es nichts zu '
            'erinnern.',
      );
    });

    test('nach zwei stillen Wochen wird erinnert', () {
      expect(
        BucketReminder.shouldRemind(
          items: [eintrag(20)],
          messages: [nachricht(10)],
        ),
        isTrue,
        reason:
            'Die Liste ist seit über 14 Tagen unberührt und im Chat '
            'ist seit über 7 Tagen Stille.',
      );
    });

    test('die juengste Listen-Aenderung zaehlt', () {
      expect(
        BucketReminder.shouldRemind(
          items: [eintrag(20), eintrag(5)],
          messages: const [],
        ),
        isFalse,
        reason: 'Der neuere Eintrag (vor 5 Tagen) ist die letzte Änderung.',
      );
    });

    test('Eintraege ohne Datum halten nicht auf', () {
      const ohneDatum = BucketItem(
        id: 1,
        text: 'Alt',
        createdBy: 'ich',
        done: true,
      );
      expect(
        BucketReminder.shouldRemind(
          items: [ohneDatum, eintrag(20)],
          messages: const [],
        ),
        isTrue,
        reason:
            'Ein Eintrag ohne Datum ist keine Änderung - es zählt der '
            'letzte Eintrag MIT Datum.',
      );
    });

    test('idleDays zaehlt ab der letzten Aenderung', () {
      expect(BucketReminder.idleDays(const []), 0);
      expect(BucketReminder.idleDays([eintrag(20), eintrag(5)]), 5);
      expect(BucketReminder.idleDays([eintrag(20)]), 20);
    });
  });
}
