// Die Zahlenebene der eigenen Tastatur.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/widgets/chat/secure_keyboard.dart 20 offene Zeilen - die gesamte
// Zahlen- und Zeichenebene (mit den Funktionstasten "Buchstaben",
// "Einfügen", "Löschen", "Eingabe") war ungetestet. Diese Tastatur ist
// der Schutz vor der Systemtastatur: was hier nicht funktioniert, muss
// der Nutzer über die (überwachte) Systemtastatur eingeben. Die
// Leertaste und die Farbe der Buchstabentasten fehlten ebenfalls.
//
// DER WEG: Die Tastatur wird direkt gebaut (ohne Composer, ohne
// Einstellungen) und mit Taps bedient. Die Callbacks zeichnen auf, was
// die Tastatur liefert - geprüft wird damit das, was beim Schreiben
// wirklich ankommt.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Ziffern-Taste schaltet auf die Zeichenebene, und die Zeichen
//     ("7", "§", ...) landen wie alle anderen Zeichen im Text,
//   * auf der Zeichenebene gibt es Einfügen, Löschen und Eingabe -
//     und "Buchstaben" führt zurück,
//   * die Leertaste liefert ein echtes Leerzeichen,
//   * Buchstabentasten liefern ihr Zeichen (die Taste wird dabei mit
//     der gewöhnlichen Tastenfläche gezeichnet - nicht als Funktion
//     und nicht als Eingabetaste).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/widgets/chat/secure_keyboard.dart';

void main() {
  /// Baut die Tastatur und sammelt die Aufrufe.
  ///
  /// Jeder Callback schreibt in seine Liste - der Test prüft damit nicht
  /// nur "es ist etwas passiert", sondern WAS passiert ist.
  Future<({List<String> zeichen, List<int> zaehler})> zeige(
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final zeichen = <String>[];
    final zaehler = <int>[0, 0, 0]; // Backspace, Enter, Einfügen

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SecureKeyboard(
            onCharacter: zeichen.add,
            onBackspace: () => zaehler[0]++,
            onEnter: () => zaehler[1]++,
            onPaste: () => zaehler[2]++,
          ),
        ),
      ),
    );
    await tester.pump();
    return (zeichen: zeichen, zaehler: zaehler);
  }

  /// Der Ebenen-Umschalter "#/ABC" unten (NUTZERBEFUND 20.12.2026) -
  /// über seinem Screenreader-Namen, der mit der Ebene wechselt.
  Finder ebenenTaste() => find.byWidgetPredicate(
    (w) =>
        w is Semantics &&
        (w.properties.label == L10n.tWithoutContext('keyboard.symbols') ||
            w.properties.label == L10n.tWithoutContext('keyboard.letters')),
  );

  group('Die Zahlenebene', () {
    testWidgets('die Zifferntaste zeigt Ziffern und Sonderzeichen', (
      tester,
    ) async {
      final sammel = await zeige(tester);

      // Vorher ist die Buchstabenebene.
      expect(find.text('q'), findsOneWidget);

      await tester.tap(ebenenTaste());
      await tester.pump();

      // Die Zahlenreihe und die Sonderzeichen stehen da.
      expect(find.text('1'), findsOneWidget);
      expect(find.text('0'), findsOneWidget);
      expect(find.text('§'), findsOneWidget);
      expect(find.text('€'), findsOneWidget);

      // Und ein Zeichen davon kommt an - die Ebene ist keine Attrappe.
      await tester.tap(find.text('7'));
      await tester.pump();
      expect(sammel.zeichen, ['7']);
    });

    testWidgets('Einfügen, Löschen und Eingabe funktionieren dort', (
      tester,
    ) async {
      final sammel = await zeige(tester);
      await tester.tap(ebenenTaste());
      await tester.pump();

      await tester.tap(find.byIcon(Icons.content_paste_outlined).first);
      await tester.pump();
      expect(sammel.zaehler[2], 1, reason: 'Einfügen muss ausgelöst werden.');

      await tester.tap(find.byIcon(Icons.backspace_outlined));
      await tester.pump();
      expect(sammel.zaehler[0], 1, reason: 'Löschen muss ausgelöst werden.');

      await tester.tap(find.byIcon(Icons.keyboard_return));
      await tester.pump();
      expect(sammel.zaehler[1], 1, reason: 'Die Eingabe muss ankommen.');
    });

    testWidgets('die Buchstabentaste fuehrt zurueck', (tester) async {
      await zeige(tester);
      await tester.tap(ebenenTaste());
      await tester.pump();
      expect(find.text('§'), findsOneWidget);

      await tester.tap(ebenenTaste());
      await tester.pump();

      expect(
        find.text('§'),
        findsNothing,
        reason:
            'Ohne Rückweg müsste der Nutzer mit Ziffern weiterschreiben - '
            'das kann niemand.',
      );
      expect(find.text('q'), findsOneWidget);
    });
  });

  group('Die Tasten', () {
    testWidgets('die Leertaste liefert ein Leerzeichen', (tester) async {
      final sammel = await zeige(tester);

      // 02.12.2026: Die Leertaste ist sichtbar BLANK (wie beim
      // System) - getippt wird über ihren Screenreader-Namen.
      await tester.tap(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label == L10n.tWithoutContext('keyboard.space'),
        ),
      );
      await tester.pump();

      expect(sammel.zeichen, [' ']);
    });

    testWidgets('eine Buchstabentaste liefert ihr Zeichen', (tester) async {
      final sammel = await zeige(tester);

      await tester.tap(find.text('q'));
      await tester.tap(find.text('w'));
      await tester.pump();

      expect(sammel.zeichen, ['q', 'w']);
    });

    testWidgets(
      'die Umschaltung bleibt beim Ebenenwechsel, gilt aber nur einmal',
      (tester) async {
        await zeige(tester);

        await tester.tap(find.byIcon(Icons.arrow_upward));
        await tester.pump();

        // Die Taste ist aktiv - und die Buchstaben sind groß.
        expect(find.text('Q'), findsOneWidget);

        // Auf die Zeichenebene und zurück: die Umschaltung bleibt
        // gesetzt - wer sie gesetzt hat, hat sie noch nicht verbraucht.
        await tester.tap(ebenenTaste());
        await tester.pump();
        await tester.tap(ebenenTaste());
        await tester.pump();
        expect(find.text('Q'), findsOneWidget);

        // ABER nur einmal (Betreiberwunsch 07.12.2026): nach dem
        // Buchstaben ist die Umschaltung verbraucht.
        await tester.tap(find.text('Q'));
        await tester.pump();
        expect(
          find.text('q'),
          findsOneWidget,
          reason:
              'Shift gilt nur einmal ("mit shift Taste nur einmal groß") - '
              'danach springt die Tastatur zurück auf klein.',
        );
      },
    );
  });
}
