// Die Eingabe des Reflexions-Chats: einzeilig, mit Plus-Menü in der
// Textblase (NUTZERWUNSCH 21.12.2026).
//
// DER NUTZERWUNSCH: "10. Die Eingabe ist aktuell 3 Zeilen hoch - SOLL:
// standardmässig 1 ZEILE, wächst beim Schreiben bis max. 3-4 Zeilen.
// 11. Die Symbole über der Eingabe (Gluehbirne etc.) nehmen Platz
// weg: NEU gibt es einen PLUS-KNOPF LINKS IN DER TEXTBUBBLE
// (design-mäßig integriert, der Text läuft NICHT darüber). Das
// Plus öffnen ein kleines Menü mit: (a) 'Nachdenken an/aus'
// (Zustand sichtbar), (b) 'Bild hinzufügen' (NUR bei multimodalen
// Modellen sichtbar - es gibt noch keine solchen, also bleibt der
// Punkt versteckt, aber die Halterung fertig). Die alte
// Gluehbirne-Leiste entfällt damit. 12. Tastatur-Wechselsymbol bleibt
// (ggf. etwas weiter nach links), Senden-Knopf rechts DARF weiter nach
// rechts (die Bubble wird so breiter)."
//
// WAS HIER GEPRÜFT WIRD (als MESSUNG, wo es geht):
//   * das leere Feld ist EINZEILIG (Höhe wie eine Zeile, nicht drei)
//     und wächst beim Schreiben bis höchstens vier Zeilen,
//   * der Plus-Knopf sitzt IN der Blase (innerhalb des Feldes, als
//     Präfix - der Text beginnt neben ihm),
//   * das Menü zeigt "Nachdenken" MIT Zustand, "Bild anhängen" bleibt
//   * bei nicht-multimodalen Modellen versteckt (und erscheint bei
//     einem multimodalen Modell),
//   * Tastatur-Wechselsymbol und Senden-Taste sind da (die Blase ist
//     breiter geworden, weil die alte Glühbirne-Leiste weg ist).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/widgets/chat/secure_keyboard.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_plus_menue.dart';

import 'ki_chat_test_helfer.dart';

void main() {
  /// Die Höhe des Eingabefeldes.
  double feldHoehe(WidgetTester tester) =>
      tester.getRect(find.byType(TextField)).height;

  group('Die Eingabe', () {
    testWidgets('ist standardmäßig EINE Zeile und wächst bis vier', (
      tester,
    ) async {
      await baueKiChat(tester);

      // EINZEILIG: das leere Feld ist nur so hoch wie eine Zeile.
      final leer = feldHoehe(tester);
      expect(
        leer,
        lessThan(60),
        reason:
            'Das leere Feld soll EINE Zeile hoch sein (vor dem Fix '
            'waren es rund drei: $leer px).',
      );

      // SCHRIBEN MACHT ES GRÖSSER: drei Zeilen Text, drei Zeilen Höhe.
      final umschalter = find.byIcon(Icons.keyboard_outlined);
      await tester.tap(umschalter);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byType(TextField), 'a\nb\nc');
      await tester.pump();
      final drei = feldHoehe(tester);
      expect(
        drei,
        greaterThan(leer),
        reason: 'Beim Schreiben wächst das Feld mit.',
      );

      // UND HÖCHSTENS VIER ZEILEN: sechs Zeilen Text bleiben bei vier.
      await tester.enterText(find.byType(TextField), 'a\nb\nc\nd\ne\nf');
      await tester.pump();
      final voll = feldHoehe(tester);
      await tester.enterText(find.byType(TextField), 'a\nb\nc\nd');
      await tester.pump();
      expect(
        feldHoehe(tester),
        voll,
        reason: 'Nach oben ist die Grenze vier Zeilen (maxLines).',
      );
      expect(voll, greaterThan(drei));
    });

    testWidgets('das Plus sitzt IN der Blase (der Text läuft nicht darüber)', (
      tester,
    ) async {
      await baueKiChat(tester);

      // ALS PRÄFIX DES FELDES: der Knopf liegt INNERHALB des
      // Eingabefeldes, der Text beginnt neben ihm (dafür sorgt das
      // Präfix-Layout der Eingabe, siehe SecureComposer.knopfInBubble).
      final feld = tester.widget<TextField>(find.byType(TextField));
      expect(feld.decoration?.prefixIcon, isA<SanctuaryPlusKnopf>());
      final blase = tester.getRect(find.byType(TextField));
      final plus = tester.getRect(find.byIcon(Icons.add));
      expect(
        blase.contains(plus.center),
        isTrue,
        reason: 'Der Plus-Knopf sitzt in der Textblase.',
      );

      // ALT WEG: keine Glühbirne-Leiste mehr über der Eingabe.
      expect(find.byIcon(Icons.lightbulb_outline), findsNothing);
      expect(find.byIcon(Icons.lightbulb), findsNothing);
    });

    testWidgets('Tastatur-Wechselsymbol und Senden-Taste bleiben da', (
      tester,
    ) async {
      await baueKiChat(tester);

      expect(find.byIcon(Icons.keyboard_outlined), findsOneWidget);
      expect(find.byIcon(Icons.send), findsOneWidget);
    });

    testWidgets('die Einbettung lässt wenig Rand um Tastatur und Eingabe', (
      tester,
    ) async {
      // ÜBERGABE DES TASTATUR-ARBEITSGANGS (21.12.2026): "12 px
      // Polsterung links/rechts um Tastatur UND Eingabe … die
      // äußersten ~9 px der Randtasten nicht direkt tippbar" und
      // "ein eigener Streifen unter der Tastatur". Gemessen wird die
      // EIGENE Tastatur der App (sie muss bis an die Ränder reichen).
      await baueKiChat(tester);
      await tester.tap(find.byType(TextField));
      await tester.pump(const Duration(milliseconds: 300));

      final bildschirm = tester.getRect(find.byType(Scaffold));
      final tastatur = tester.getRect(find.byType(SecureKeyboard));
      expect(
        tastatur.left - bildschirm.left,
        lessThanOrEqualTo(5),
        reason: 'Wenig Rand links - die Randtasten müssen tippbar sein.',
      );
      expect(
        bildschirm.right - tastatur.right,
        lessThanOrEqualTo(5),
        reason: 'Wenig Rand rechts - die Randtasten müssen tippbar sein.',
      );
      expect(
        bildschirm.bottom - tastatur.bottom,
        lessThanOrEqualTo(8),
        reason:
            'Kein eigener Streifen mehr unter der Tastatur - ihr Kasten '
            'reicht bis an den Bildschirmrand.',
      );
      // UND DIE EINGABELEISTE liegt ebenfalls eng am Rand (vor der
      // Blase steht links nur noch das Tastatur-Wechselsymbol, die
      // Blase wird dadurch breiter, NUTZERWUNSCH 21.12.2026).
      final schalter = tester.getRect(
        find.ancestor(
          of: find.byIcon(Icons.keyboard_outlined),
          matching: find.byType(IconButton),
        ),
      );
      expect(
        schalter.left - bildschirm.left,
        lessThanOrEqualTo(10),
        reason: 'Die Leiste beginnt eng am Rand - die Blase wird breiter.',
      );
    });

    testWidgets('der Senden-Knopf folgt dem Text - ohne Umbau bei jedem '
        'Zeichen', (tester) async {
      // ÜBERGABE DES TASTATUR-ARBEITSGANGS (21.12.2026): "die
      // Chat-Oberfläche baut pro Textänderung um" - der Knopf fragt
      // nur "ist Text da?" (leer oder nicht leer), jedes weitere
      // Zeichen ändert nichts und löst keinen Umbau aus (siehe
      // _pruefe im Bildschirm). Geprüft ist hier, dass die Bedingung
      // bei JEDEM Wechsel noch greift.
      await baueKiChat(tester);
      IconButton knopf() => tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.send),
          matching: find.byType(IconButton),
        ),
      );

      // OHNE TEXT: der Knopf ist aus (ohne Text startet keine
      // Reflexion).
      expect(knopf().onPressed, isNull);

      // MIT TEXT: er ist da ...
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byType(TextField), 'Hallo');
      await tester.pump();
      expect(knopf().onPressed, isNotNull);

      // ... bleibt es bei weiteren Zeichen ...
      await tester.enterText(find.byType(TextField), 'Hallo und noch mehr');
      await tester.pump();
      expect(knopf().onPressed, isNotNull);

      // ... und geht bei leerem Text wieder aus.
      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();
      expect(knopf().onPressed, isNull);
    });
  });

  group('Das Plus-Menü', () {
    testWidgets('zeigt "Nachdenken" mit sichtbarem Zustand', (tester) async {
      await baueKiChat(tester);
      await oeffnePlusMenue(tester);

      // (a) NACHDENKEN: immer da, der Zustand steht dabei (hier aus -
      // die Vorgabe).
      expect(find.text('Nachdenken: aus'), findsOneWidget);
      expect(find.text('Nachdenken: an'), findsNothing);

      // UND ER SCHALTET: beim nächsten Öffnen steht "an".
      await tester.tap(find.text('Nachdenken: aus'));
      await tester.pumpAndSettle();
      await oeffnePlusMenue(tester);
      expect(find.text('Nachdenken: an'), findsOneWidget);
    });

    testWidgets('hält "Bild anhängen" bei gewöhnlichen Modellen versteckt', (
      tester,
    ) async {
      // (b) BILD: NUR bei multimodalen Modellen - die Halterung ist
      // fertig, solche Modelle gibt es erst mit v0.12. Das Plus darf
      // KEINE Funktion ohne Modell anbieten.
      await baueKiChat(tester);
      await oeffnePlusMenue(tester);

      expect(find.text('Bild anhängen'), findsNothing);
    });

    testWidgets('zeigt "Bild anhängen" bei einem multimodalen Modell', (
      tester,
    ) async {
      // DIE HALTERUNG FERTIG (NUTZERWUNSCH 21.12.2026): bei einem
      // Modell mit Bild-Unterstützung (erkennbar am Namen) ist der
      // Punkt da. Das Modell ist frei erfunden - solche Dateien gibt
      // es erst mit v0.12.
      await baueKiChat(
        tester,
        modelle: <SanctuaryModell>[testModell('lfm3-vl-2b-it-q4_k_m.gguf')],
      );
      await oeffnePlusMenue(tester);

      expect(find.text('Bild anhängen'), findsOneWidget);
    });
  });
}
