// Die gekoppelten Alters-Regler (AgeRangeSliders).
//
// ANLASS (20.12.2026, Funktions-Inventar): Die Regler wurden bisher nur
// indirekt mitgetestet - die Kopplung ("Mindestalter über das
// Hoechstalter gezogen -> Hoechstalter wandert mit") war nie geprüft.
// Ohne sie frieren die Werte bei gleichen Grenzen ein (das war der
// Grund für bewusst KEINEN RangeSlider).
//
// WAS HIER GEPRÜFT WIRD:
//   * beide Werte werden angezeigt,
//   * Mindestalter über das Hoechstalter zieht dieses mit,
//   * Hoechstalter unter das Mindestalter zieht dieses mit,
//   * innerhalb der Grenzen wird übernommen, was gewählt wurde.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/widgets/settings/age_range_sliders.dart';

void main() {
  /// Baut die Regler und merkt sich die Auswahl.
  Future<void> zeigeRegler(
    WidgetTester tester, {
    required int minValue,
    required int maxValue,
    required void Function(int min, int max) onChanged,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: SingleChildScrollView(
            child: AgeRangeSliders(
              minValue: minValue,
              maxValue: maxValue,
              boundsMin: 18,
              boundsMax: 99,
              onChanged: onChanged,
              minLabelPrefix: 'Mindestalter',
              maxLabelPrefix: 'Hoechstalter',
              labelSuffix: 'Jahre',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Zieht am Reglerknopf (nicht auf der Spur - ein Tap auf die Spur
  /// springt zum getippten Wert und würde die Messung verfälschen).
  Future<void> zieheAmKnopf(
    WidgetTester tester,
    Finder regler,
    Offset versatz, {
    required int wert,
  }) async {
    final rect = tester.getRect(regler);
    final start = Offset(
      rect.left + (wert - 18) / (99 - 18) * rect.width,
      rect.center.dy,
    );
    final geste = await tester.startGesture(start);
    await tester.pump();
    await geste.moveBy(versatz);
    await tester.pump();
    await geste.up();
    await tester.pump();
  }

  group('Die Alters-Regler', () {
    testWidgets('beide Werte stehen da', (tester) async {
      await zeigeRegler(
        tester,
        minValue: 25,
        maxValue: 40,
        onChanged: (min, max) {},
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Mindestalter: 25 Jahre'), findsOneWidget);
      expect(find.text('Hoechstalter: 40 Jahre'), findsOneWidget);
    });

    testWidgets('das Hoechstalter wandert mit', (tester) async {
      (int, int)? gewaehlt;
      await zeigeRegler(
        tester,
        minValue: 25,
        maxValue: 30,
        onChanged: (min, max) => gewaehlt = (min, max),
      );

      // Der ERSTE Regler (Mindestalter) ganz nach oben über das
      // Hoechstalter schieben.
      await zieheAmKnopf(
        tester,
        find.byType(Slider).first,
        const Offset(500, 0),
        wert: 25,
      );
      await tester.pump();

      expect(gewaehlt, isNotNull);
      final (min, max) = gewaehlt!;
      expect(
        max,
        greaterThanOrEqualTo(min),
        reason:
            'Das Hoechstalter darf nicht unter das Mindestalter fallen - '
            'es schiebt mit.',
      );
      expect(
        min,
        greaterThan(25),
        reason: 'Das Mindestalter wurde nach oben gezogen.',
      );
    });

    testWidgets('das Mindestalter wandert mit', (tester) async {
      (int, int)? gewaehlt;
      await zeigeRegler(
        tester,
        minValue: 25,
        maxValue: 30,
        onChanged: (min, max) => gewaehlt = (min, max),
      );

      // Der ZWEITE Regler (Hoechstalter) weit nach unten unter das
      // Mindestalter schieben.
      await zieheAmKnopf(
        tester,
        find.byType(Slider).last,
        const Offset(-500, 0),
        wert: 30,
      );
      await tester.pump();

      expect(gewaehlt, isNotNull);
      final (min, max) = gewaehlt!;
      expect(
        min,
        lessThanOrEqualTo(max),
        reason: 'Das Mindestalter darf nicht ueber das Hoechstalter fallen.',
      );
      expect(
        max,
        lessThan(30),
        reason: 'Das Hoechstalter wurde runtergezogen.',
      );
    });

    testWidgets('innerhalb der Grenzen wird uebernommen', (tester) async {
      (int, int)? gewaehlt;
      await zeigeRegler(
        tester,
        minValue: 25,
        maxValue: 40,
        onChanged: (min, max) => gewaehlt = (min, max),
      );

      // Ein kleiner Zug am Mindestalter bleibt in den Grenzen.
      await zieheAmKnopf(
        tester,
        find.byType(Slider).first,
        const Offset(20, 0),
        wert: 25,
      );
      await tester.pump();

      expect(gewaehlt, isNotNull);
      final (min, max) = gewaehlt!;
      expect(min, inInclusiveRange(18, 99));
      expect(max, inInclusiveRange(18, 99));
      expect(max, 40, reason: 'Nur das Mindestalter wurde bewegt.');
    });
  });
}
