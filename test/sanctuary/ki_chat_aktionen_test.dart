// Die Aktionen an der Modell-Antwort (NUTZERWUNSCH 21.12.2026).
//
// DER NUTZERWUNSCH: "'Antwort verwerfen' (groß, rechts) ENTFERNEN.
// Stattdessen KLEINE Symbole LINKS unten an der Modell-Antwort:
// KOPIEREN (Zwischenablage, kurze Meldung), NEU GENERIEREN
// (Wiederholungspfeile, runder Kreis - lässt die Antwort neu
// erzeugen), LöSCHEN (Mülleimer). Daumen hoch/runter: bewusst
// NICHT." Und: "14. ACHTUNG Reihenfolge/Platz: die Symbole
// links-bündig, die Antwort-Bubble bleibt aufraeumig; 'Neu
// generieren' muss den Lauf korrekt neu starten (keine doppelten
// Blasen - wie bei 'Trotzdem versuchen' geloest)."
//
// WAS HIER GEPRÜFT WIRD:
//   * es gibt die drei Symbole (Kopieren, Neu generieren, Löschen) -
//     und KEINE "Antwort verwerfen"-Taste und keine Daumen,
//   * KOPIEREN meldet sich mit einer kurzen Zeile,
//   * NEU GENERIEREN startet den Lauf neu - OHNE doppelte Blasen
//     (die letzte Nutzernachricht bleibt eine Blase, die alte Antwort
//     wird verworfen),
//   * LÖSCHEN entfernt die Antwort (das Gespräch bleibt).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/widgets/sanctuary/sanctuary_chat_blase.dart';

import 'ki_chat_test_helfer.dart';

void main() {
  group('Die Aktionen an der Antwort', () {
    testWidgets('drei kleine Symbole links - kein "Verwerfen", keine '
        'Daumen', (tester) async {
      final engine = TestEngine(
        stuecke: <String>['Das klingt schwer.'],
        haeltOffen: false,
      );
      await baueKiChat(tester, engine: engine);
      await sendeText(tester, 'Mir geht es schlecht.');

      // DIE DREI AKTIONEN (NUTZERWUNSCH 21.12.2026).
      expect(find.byTooltip('Antwort kopieren'), findsOneWidget);
      expect(find.byTooltip('Neu generieren'), findsOneWidget);
      expect(find.byTooltip('Antwort löschen'), findsOneWidget);
      // DER ALTE WEG IST WEG: keine große Taste "Antwort verwerfen".
      expect(find.textContaining('verwerfen'), findsNothing);
      // DAUMEN GIBT ES BEWUSST NICHT.
      expect(find.byIcon(Icons.thumb_up), findsNothing);
      expect(find.byIcon(Icons.thumb_up_outlined), findsNothing);
      expect(find.byIcon(Icons.thumb_down), findsNothing);
      expect(find.byIcon(Icons.thumb_down_outlined), findsNothing);

      // LINKS-BÜNDIG unter der Antwort (die Blase bleibt aufgeräumt).
      final symbole = tester.getCenter(find.byTooltip('Antwort kopieren'));
      final antwort = tester.getCenter(find.text('Das klingt schwer.'));
      expect(
        symbole.dx,
        lessThan(antwort.dx),
        reason: 'Die Symbole stehen links unter der Antwort.',
      );
    });

    testWidgets('Kopieren meldet sich mit einer kurzen Zeile', (tester) async {
      // DIE ZWISCHENABLAGE braucht ihren Kanal (wie in
      // test/dating_hour/spice_questions_screen_test.dart) - gemessen
      // wird auch, WELCHER Text rausgegangen ist.
      String? kopierterText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (anruf) async {
          switch (anruf.method) {
            case 'Clipboard.setData':
              final argumente = anruf.arguments as Map<Object?, Object?>?;
              kopierterText = argumente?['text'] as String?;
              return null;
            case 'Clipboard.hasStrings':
              return <String, dynamic>{'value': kopierterText != null};
            default:
              // Die Status-Abfragen der Eingabe (Live Text) erwarten
              // einen Wahrheitswert.
              return false;
          }
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      final engine = TestEngine(
        stuecke: <String>['Das klingt schwer.'],
        haeltOffen: false,
      );
      await baueKiChat(tester, engine: engine);
      await sendeText(tester, 'Mir geht es schlecht.');

      await tester.tap(find.byTooltip('Antwort kopieren'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // DIE MELDUNG (NUTZERWUNSCH 21.12.2026: "Zwischenablage, kurze
      // Meldung") - und der Text ist wirklich in die Zwischenablage
      // gegangen.
      expect(find.text('Antwort kopiert.'), findsOneWidget);
      expect(kopierterText, 'Das klingt schwer.');
    });

    testWidgets('Neu generieren ersetzt die Antwort - ohne doppelte '
        'Blasen', (tester) async {
      // ZWEI ANTWORTEN: die erste wird verworfen, die zweite kommt
      // als EINZIGE Antwort.
      final engine = TestEngine(
        stuecke: <String>['Das klingt schwer.'],
        haeltOffen: false,
      );
      await baueKiChat(tester, engine: engine);
      await sendeText(tester, 'Mir geht es schlecht.');
      expect(find.text('Das klingt schwer.'), findsOneWidget);

      await tester.tap(find.byTooltip('Neu generieren'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      // DIE ZWEITE ANTWORT: dieselbe Erzeugung, dieselbe Blase (die
      // Engine liefert sofort ihren Text - der Lauf ist von selbst
      // zu Ende).
      await tester.pump(const Duration(milliseconds: 200));

      // KEINE DOPPELTEN BLASEN (NUTZERWUNSCH 21.12.2026): die
      // Nutzernachricht bleibt EINE Blase, die Antwort steht EINMAL.
      expect(
        find.byWidgetPredicate(
          (w) => w is SanctuaryChatBlase && w.text == 'Mir geht es schlecht.',
          description: 'Blase zu "Mir geht es schlecht."',
        ),
        findsOneWidget,
      );
      expect(find.text('Das klingt schwer.'), findsOneWidget);
      // Der Lauf ist korrekt neu gestartet: die Engine wurde ein
      // zweites Mal um eine Antwort gebeten.
      expect(engine.denkstufen, hasLength(2));
    });

    testWidgets('Löschen entfernt die Antwort, das Gespräch bleibt', (
      tester,
    ) async {
      final engine = TestEngine(
        stuecke: <String>['Das klingt schwer.'],
        haeltOffen: false,
      );
      await baueKiChat(tester, engine: engine);
      await sendeText(tester, 'Mir geht es schlecht.');

      await tester.tap(find.byTooltip('Antwort löschen'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Das klingt schwer.'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w is SanctuaryChatBlase && w.text == 'Mir geht es schlecht.',
          description: 'Blase zu "Mir geht es schlecht."',
        ),
        findsOneWidget,
        reason: 'Gelöscht wird die ANTWORT - das Gespräch bleibt.',
      );
    });

    testWidgets('während des Laufs gibt es noch keine Aktionen', (
      tester,
    ) async {
      // Während die KI schreibt, gibt es nur "Abbrechen" an der
      // Eingabe (die Senden-Taste wird zum Stop-Symbol) - die
      // Aktionen erscheinen erst zum Ende.
      final engine = TestEngine();
      await baueKiChat(tester, engine: engine);
      await sendeText(tester, 'Mir geht es schlecht.');

      expect(find.byIcon(Icons.stop), findsOneWidget);
      expect(find.byTooltip('Antwort kopieren'), findsNothing);
      expect(find.byTooltip('Neu generieren'), findsNothing);
      expect(find.byTooltip('Antwort löschen'), findsNothing);
    });
  });
}
