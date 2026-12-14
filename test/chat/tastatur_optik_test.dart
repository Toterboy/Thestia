// Die Optik der eigenen Tastatur (27.11.2026).
//
// ANLASS: Der Betreiber meldete: "Die eigene App Tastatur sieht auf dem
// Smartphone nicht ansatzweise so aus wie die normale von Android."
//
// WAS HIER GEPRÜFT WIRD:
//   * die Buchstaben sind groß und normal gewichtet (wie beim System),
//   * die Buchstabentasten und die Funktionstasten haben verschiedene
//     Farben (wie beim System),
//   * die Eingabetaste ist die Akzentfarbe der App (wie beim System),
//   * die Tasten stehen reliefartig (ein feiner Schatten),
//   * die Tastenfelder sind sichtbar abgegrenzt (08.12.2026),
//   * die eigene Farbe (die Wahl des Nutzers) bleibt erhalten - der
//     Kontrast wird daraus berechnet.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/settings/tastatur_einstellungen.dart';
import 'package:thestia/widgets/chat/secure_keyboard.dart';

void main() {
  /// Die Tastatur im Test.
  Widget hause({TastaturStil? stil, int? farbe}) => MaterialApp(
    theme: ThemeData(useMaterial3: true),
    home: Scaffold(
      body: SecureKeyboard(
        layout: TastaturBelegung.deutsch,
        stil: stil,
        farbe: farbe,
        onCharacter: (_) {},
        onBackspace: () {},
        // Wie in der App hat die Eingabetaste eine Aktion - nur dann
        // zeigt sie die Akzentfarbe (ohne Aktion wirkt sie inaktiv,
        // Audit 4, #9).
        onEnter: () {},
      ),
    ),
  );

  group('Die Optik wie beim System', () {
    testWidgets('die Buchstaben sind groß und normal gewichtet', (
      tester,
    ) async {
      await tester.pumpWidget(hause());
      await tester.pump();

      final text = tester.widget<Text>(find.text('q'));
      expect(
        text.style?.fontSize,
        24,
        reason:
            'Die Buchstaben der Systemtastatur sind groß - mit 18 Pixeln '
            'sah die Tastatur aus wie eine Tabelle, und 22 waren den '
            'schmalen Zeichen (Komma, Punkt, §) noch zu klein '
            '(Betreiber 08.12.2026).',
      );
      expect(
        text.style?.fontWeight,
        FontWeight.w400,
        reason: 'Die Buchstaben des Systems sind normal gewichtet.',
      );
    });

    testWidgets('die Funktionstasten haben eine eigene Farbe', (tester) async {
      await tester.pumpWidget(hause());
      await tester.pump();

      final scheme = Theme.of(tester.element(find.text('q'))).colorScheme;

      // Die Buchstabentaste ist weiß (die Fläche des Systems), die
      // Funktionstaste einen Tick dunkler.
      final taste = tester.widget<Material>(
        find.ancestor(of: find.text('q'), matching: find.byType(Material)).last,
      );
      final funktion = tester.widget<Material>(
        find
            .ancestor(
              of: find.byIcon(Icons.arrow_upward),
              matching: find.byType(Material),
            )
            .first,
      );

      expect(taste.color, scheme.surface);
      expect(funktion.color, scheme.surfaceContainerHighest);
      expect(
        funktion.color,
        isNot(taste.color),
        reason:
            'Die Funktionstasten müssen sich von den Buchstabentasten '
            'unterscheiden - sonst sieht die Tastatur flach aus.',
      );
    });

    testWidgets('die Eingabetaste ist die Akzentfarbe', (tester) async {
      await tester.pumpWidget(hause());
      await tester.pump();

      final scheme = Theme.of(tester.element(find.text('q'))).colorScheme;

      final taste = tester.widget<Material>(
        find
            .ancestor(
              of: find.byIcon(Icons.keyboard_return),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(
        taste.color,
        scheme.primary,
        reason:
            'Die Eingabetaste ist beim System die Akzentfarbe - daran '
            'erkennt man sie auf einen Blick.',
      );

      // Und das Symbol darauf ist lesbar (hell auf der Akzentfarbe).
      final icon = tester.widget<Icon>(find.byIcon(Icons.keyboard_return));
      expect(icon.color, scheme.onPrimary);
    });

    testWidgets('die Tasten stehen reliefartig', (tester) async {
      await tester.pumpWidget(hause());
      await tester.pump();

      final taste = tester.widget<Material>(
        find
            .ancestor(of: find.text('q'), matching: find.byType(Material))
            .first,
      );
      expect(
        taste.elevation,
        greaterThan(0),
        reason:
            'Ohne Schatten kleben die Tasten aneinander - das ist der '
            'größte Unterschied zur Systemtastatur.',
      );
    });

    testWidgets('die Tastenfelder sind sichtbar abgegrenzt', (tester) async {
      await tester.pumpWidget(hause());
      await tester.pump();

      // BEFUND (08.12.2026, Betreiber: "die Tastenfelder sollen
      // sichtbar abgegrenzt sein"). Jede Taste trägt einen feinen
      // Rand - sonst verschwimmen die Felder im Hintergrund.
      final taste = tester.widget<Material>(
        find
            .ancestor(of: find.text('q'), matching: find.byType(Material))
            .first,
      );
      final rand = (taste.shape as RoundedRectangleBorder?)?.side;
      expect(
        rand,
        isNotNull,
        reason: 'Ohne Rand ist das Tastenfeld nicht abgegrenzt.',
      );
      expect(
        rand!.color.a,
        greaterThan(0),
        reason: 'Der Rand muss sichtbar sein - nicht transparent.',
      );
    });

    // BEFUND (02.12.2026, Betreiber): "Die eigene In-App-Tastatur
    // sieht noch immer grauenhaft aus!" Die Höhe der Tasten wuchs mit
    // dem Inhalt - Buchstaben- und Symbolzeilen lagen auf verschiedenen
    // Grundlinien, die Tastatur wirkte unruhig wie eine Tabelle.
    testWidgets('jede Taste steht auf fester Hoehe wie beim System', (
      tester,
    ) async {
      await tester.pumpWidget(hause());
      await tester.pump();

      final taste = tester.getSize(
        find
            .ancestor(of: find.text('q'), matching: find.byType(Material))
            .first,
      );
      expect(
        taste.height,
        46,
        reason:
            '46 Pixel wie die Systemtastatur - alle Zeilen auf einer '
            'Grundlinie, unabhängig vom Inhalt der Taste.',
      );

      // Die Leertaste hat dieselbe Höhe - obwohl sie sichtbar blank
      // ist (der Name steht nur im Semantics-Label).
      final leertaste = tester.getSize(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label == L10n.tWithoutContext('keyboard.space'),
        ),
      );
      expect(
        leertaste.height,
        46,
        reason: 'Auch die blanke Leertaste steht auf derselben Grundlinie.',
      );

      // Und sie ist sichtbar LEER wie beim System.
      expect(
        find.text(L10n.tWithoutContext('keyboard.space')),
        findsNothing,
        reason:
            'Die Systemtastatur schreibt kein Wort auf die Leertaste - '
            'auf der breitesten Taste wirkte "Leertaste" gedruckt.',
      );
    });
  });

  group('Die eigene Farbe des Nutzers', () {
    testWidgets('bleibt erhalten und bleibt lesbar', (tester) async {
      await tester.pumpWidget(
        hause(stil: TastaturStil.eigeneFarbe, farbe: 0xFF1B5E20),
      );
      await tester.pump();

      final taste = tester.widget<Material>(
        find
            .ancestor(of: find.text('q'), matching: find.byType(Material))
            .first,
      );
      expect(taste.color, const Color(0xFF1B5E20));

      // Auf der dunklen Fläche muss der Text hell sein.
      final text = tester.widget<Text>(find.text('q'));
      expect(text.style?.color, Colors.white);
    });

    testWidgets('der Name der Taste bleibt vorlesbar', (tester) async {
      await tester.pumpWidget(hause());
      await tester.pump();

      // Der Screenreader muss die Taste benennen können.
      final name = L10n.tWithoutContext('keyboard.space');
      expect(
        find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == name,
        ),
        findsOneWidget,
        reason: 'Die Leertaste braucht einen Namen für den Screenreader.',
      );
    });
  });
}
