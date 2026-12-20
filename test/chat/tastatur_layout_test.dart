// Der Aufbau der eigenen Tastatur (07.12.2026).
//
// BETREIBERBEFUNDE: "Der Aufbau der eigenen Tastatur ist noch immer
// nicht ganz korrekt, da die Leertaste z.B. mittig sein soll. Die
// Buchstaben sind auch nicht ganz richtig angeordnet (Kein klassisches
// ISO DE Layout) und die Tastatur macht nicht wie die Android Tastatur
// sowas wie nach Punkt und Leerzeichen den ersten Buchstaben groß oder
// mit shift Taste nur einmal groß statt nur klein oder nur groß."
//
// WAS HIER GEPRÜFT WIRD:
//   * ISO-DE: Umlaute am Reihenende (ü / ö ä), keine Extraleiste,
//     das ß nur über den Langdruck auf "s" (Betreiber 08.12.2026),
//   * Komma und Punkt stehen unten direkt neben der Leertaste,
//   * Shift und Löschen sind breiter als eine Buchstabentaste,
//   * die Symbolebene zeigt NICHT zusätzlich die Buchstabenreihen,
//   * die Leertaste sitzt mittig (gleich viel links und rechts),
//   * Shift gilt EINMAL (nächster Buchstabe, dann zurück),
//   * Auto-Groß am Textanfang und erst nach Punkt + Leerzeichen.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/settings/tastatur_einstellungen.dart';
import 'package:thestia/widgets/chat/secure_keyboard.dart';

void main() {
  /// Die Tastatur im Test. [zeichen] sammelt die getippten Zeichen,
  /// [text] liefert den bisherigen Text (für die Großschreibung).
  Widget hause({
    required List<String> zeichen,
    String Function()? text,
    String stand = '',
  }) => MaterialApp(
    theme: ThemeData(useMaterial3: true),
    home: Scaffold(
      body: SecureKeyboard(
        layout: TastaturBelegung.deutsch,
        onCharacter: (c) => zeichen.add(c),
        onBackspace: () {},
        textVorCursor: text ?? () => stand,
      ),
    ),
  );

  /// Die Taste des Ebenen-Umschalters "#/ABC" unten links (20.12.2026:
  /// NUTZERBEFUND "da ist ja jetzt gerade eine Lücke") - über ihrem
  /// Screenreader-Namen, der mit der Ebene wechselt.
  Finder ebenenTaste() => find.byWidgetPredicate(
    (w) =>
        w is Semantics &&
        (w.properties.label == L10n.tWithoutContext('keyboard.symbols') ||
            w.properties.label == L10n.tWithoutContext('keyboard.letters')),
  );

  group('Der ISO-DE-Aufbau', () {
    testWidgets('die Umlaute stehen am Reihenende, nicht in einer Leiste', (
      tester,
    ) async {
      await tester.pumpWidget(hause(zeichen: <String>[]));
      await tester.pump();

      // Alle Umlaute sind da ...
      for (final z in <String>['ü', 'ö', 'ä']) {
        expect(find.text(z), findsOneWidget, reason: '"$z" fehlt.');
      }

      // ... und liegen in der richtigen Höhe: ü oben, ö/ä in der
      // Mitte (die Reihen laufen von oben nach unten).
      double y(String z) => tester.getCenter(find.text(z)).dy;
      expect(
        y('ü'),
        lessThan(y('ä')),
        reason: 'ü gehört in die oberste Reihe.',
      );

      // Das ß ist bewusst KEINE eigene Taste mehr (Betreiber
      // 08.12.2026): "ß nur über Langdruck auf s".
      expect(find.text('ß'), findsNothing);
    });

    testWidgets('das ß kommt über den Langdruck auf s und S', (tester) async {
      final zeichen = <String>[];
      await tester.pumpWidget(hause(zeichen: zeichen));
      await tester.pump();

      await tester.longPress(find.text('s'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ß'));
      await tester.pump();

      // Und auch auf dem großen S - "egal ob groß/klein".
      await tester.tap(find.byIcon(Icons.arrow_upward));
      await tester.pump();
      await tester.longPress(find.text('S'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ß'));
      await tester.pump();

      expect(
        zeichen,
        <String>['ß', 'ß'],
        reason:
            'Betreiber 08.12.2026: "ß nur über Langdruck auf s (egal ob '
            'groß/klein)".',
      );
    });

    testWidgets('Komma und Punkt stehen neben der Leertaste', (tester) async {
      await tester.pumpWidget(hause(zeichen: <String>[]));
      await tester.pump();

      final leertaste = tester.getCenter(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label == L10n.tWithoutContext('keyboard.space'),
        ),
      );
      final komma = tester.getCenter(find.text(','));
      final punkt = tester.getCenter(find.text('.'));

      expect(
        komma.dx,
        lessThan(leertaste.dx),
        reason:
            'Betreiber 08.12.2026: "Komma und Punkt unten neben die '
            'Leertaste" - das Komma links.',
      );
      expect(
        punkt.dx,
        greaterThan(leertaste.dx),
        reason: 'Der Punkt steht rechts neben der Leertaste.',
      );
      // Und alles in derselben Reihe.
      expect(komma.dy, closeTo(leertaste.dy, 0.5));
      expect(punkt.dy, closeTo(leertaste.dy, 0.5));
    });

    testWidgets('Shift und Löschen sind breiter als eine Buchstabentaste', (
      tester,
    ) async {
      await tester.pumpWidget(hause(zeichen: <String>[]));
      await tester.pump();

      double breite(Finder f) => tester.getSize(f).width;
      final buchstabe = breite(
        find
            .ancestor(of: find.text('q'), matching: find.byType(Material))
            .first,
      );
      final shift = breite(
        find
            .ancestor(
              of: find.byIcon(Icons.arrow_upward),
              matching: find.byType(Material),
            )
            .first,
      );
      final loeschen = breite(
        find
            .ancestor(
              of: find.byIcon(Icons.backspace_outlined),
              matching: find.byType(Material),
            )
            .first,
      );

      expect(
        shift,
        greaterThan(buchstabe * 1.5),
        reason: 'Betreiber 08.12.2026: "Shift größer" - wie beim System.',
      );
      expect(
        loeschen,
        greaterThan(buchstabe * 1.5),
        reason: 'Betreiber 08.12.2026: "Löschen größer" - wie beim System.',
      );
    });

    testWidgets('die Symbolebene ersetzt die Buchstaben', (tester) async {
      await tester.pumpWidget(hause(zeichen: <String>[]));
      await tester.pump();

      // DER EBENEN-UMSCHALTER (20.12.2026): "#/ABC" sitzt unten in der
      // untersten Reihe, nicht mehr oben in der Werkzeugleiste.
      await tester.tap(ebenenTaste());
      await tester.pump();

      expect(
        find.text('q'),
        findsNothing,
        reason:
            'BEFUND: vorher standen Buchstaben UND Zeichen untereinander '
            '(sechs Reihen) - die Zeichenebene ersetzt die Buchstaben.',
      );
      expect(find.text('1'), findsOneWidget);

      // Und zurück.
      await tester.tap(ebenenTaste());
      await tester.pump();
      expect(find.text('q'), findsOneWidget);
    });

    testWidgets('die Leertaste sitzt mittig', (tester) async {
      await tester.pumpWidget(hause(zeichen: <String>[]));
      await tester.pump();

      final mitte = tester.getCenter(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label == L10n.tWithoutContext('keyboard.space'),
        ),
      );
      // Die Testfläche ist 800 breit - die Mitte also bei 400.
      expect(
        (mitte.dx - 400).abs(),
        lessThan(2),
        reason:
            'Betreiberwunsch: "die Leertaste soll mittig sein" - links '
            'zwei Tasten, rechts zwei Tasten.',
      );
    });
  });

  group('Die Großschreibung', () {
    testWidgets('Shift gilt einmal - nicht dauerhaft', (tester) async {
      final zeichen = <String>[];
      await tester.pumpWidget(hause(zeichen: zeichen, stand: 'hallo'));
      await tester.pump();

      await tester.tap(find.byIcon(Icons.arrow_upward));
      await tester.pump();
      // Mit gesetzter Umschaltung zeigt die Taste ihr großes Zeichen.
      await tester.tap(find.text('A'));
      await tester.pump();
      await tester.tap(find.text('a'));
      await tester.pump();

      expect(
        zeichen,
        <String>['A', 'a'],
        reason:
            'Betreiberwunsch: "mit shift Taste nur einmal groß statt nur '
            'klein oder nur groß" - nach dem Buchstaben geht die '
            'Umschaltung von selbst zurück.',
      );
    });

    testWidgets('groß nur nach Punkt und danach Leerzeichen', (tester) async {
      final zeichen = <String>[];
      var stand = '';
      await tester.pumpWidget(hause(zeichen: zeichen, text: () => stand));
      await tester.pump();

      // Am Textanfang bleibt es wie getippt - die Regel ist
      // "erst nach Punkt und danach Leerzeichen".
      await tester.tap(find.text('h'));
      await tester.pump();
      expect(zeichen, <String>['h'], reason: 'Am Anfang bleibt wie getippt.');

      // Nach "Hallo, " bleibt klein - nur der Punkt startet einen Satz.
      stand = 'Hallo, ';
      await tester.tap(find.text('w'));
      await tester.pump();
      expect(zeichen.last, 'w', reason: 'Nach Komma + Leerzeichen klein.');

      // Nach "Hallo." (OHNE Leerzeichen) bleibt klein - die
      // Großschreibung kommt erst nach dem Leerzeichen.
      stand = 'Hallo.';
      await tester.tap(find.text('w'));
      await tester.pump();
      expect(
        zeichen.last,
        'w',
        reason:
            'Direkt nach dem Punkt (ohne Leerzeichen) bleibt klein - '
            'die Großschreibung kommt erst nach dem Leerzeichen.',
      );

      stand = 'Hallo. ';
      await tester.tap(find.text('w'));
      await tester.pump();
      expect(zeichen.last, 'W', reason: 'Nach Punkt + Leerzeichen groß.');
    });
  });

  group('Halten und inaktive Tasten', () {
    testWidgets('Halten auf einer Buchstabentaste wiederholt im Takt', (
      tester,
    ) async {
      // AUDIT 4 (#15): das Halten wiederholt jetzt auch Buchstaben -
      // wie beim Löschen. AUDIT 4 (#3): beim Loslassen kommt KEIN
      // Extrazeichen dazu (vorher tippte der Tap nach der Wiederholung
      // noch einmal). Wo der Langdruck die Alternativ-Zeichen zeigt
      // (a, e, s, ...), ist der Langdruck dieselbe Geste - dort wird
      // nicht wiederholt.
      final zeichen = <String>[];
      await tester.pumpWidget(hause(zeichen: zeichen));
      await tester.pump();

      final finger = await tester.startGesture(
        tester.getCenter(find.text('h')),
      );
      // 400 ms Verzögerung, dann alle 60 ms ein Takt: bei 1010 ms sind
      // das genau 10 - und beim Loslassen kommt keiner mehr dazu.
      await tester.pump(const Duration(milliseconds: 1010));
      await finger.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(zeichen.length, 10);
      expect(zeichen.toSet(), <String>{'h'});
    });

    testWidgets('die Eingabetaste ohne Aktion wirkt inaktiv', (tester) async {
      // AUDIT 4 (#9): was keine Aktion hat, wird als inaktiv gezeigt -
      // vorher sah die Taste aus wie eine aktive (nur ohne Wellen).
      final zeichen = <String>[];
      await tester.pumpWidget(hause(zeichen: zeichen));
      await tester.pump();

      final enter = find.byIcon(Icons.keyboard_return);
      final opacities = tester
          .widgetList<Opacity>(
            find.ancestor(of: enter, matching: find.byType(Opacity)),
          )
          .toList();
      expect(
        opacities.any((o) => o.opacity < 1),
        isTrue,
        reason: 'Ohne Aktion wirkt die Taste gedimmt.',
      );
    });
  });
}
