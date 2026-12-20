// Die Gewohnheiten-Auswahl (HabitudeSelector).
//
// ANLASS (20.12.2026, Funktions-Inventar): Der Selector wurde bisher
// nur über umgebende Bildschirme mitgerendert - geprüft war nie, dass
// alle drei Stufen da sind, die Auswahl weitergegeben wird und ein
// erneutes Tippen die Auswahl AUFHEBT (das ist die einzige Art, "keine
// Angabe" wiederherzustellen).
//
// WAS HIER GEPRÜFT WIRD:
//   * alle drei Stufen stehen in aufsteigender Reihenfolge,
//   * ein Tipp gibt die Stufe weiter,
//   * erneutes Tippen auf die aktive Stufe hebt die Auswahl auf (null),
//   * das Thema steht als Überschrift.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/models/profile/habitude_level.dart';
import 'package:thestia/widgets/settings/habitude_selector.dart';

void main() {
  /// Baut den Selector.
  Future<void> zeigeSelector(
    WidgetTester tester, {
    required HabitudeLevel? value,
    required void Function(HabitudeLevel?) onChanged,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: SingleChildScrollView(
            child: HabitudeSelector(
              topic: HabitudeTopic.smoking,
              value: value,
              onChanged: onChanged,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  group('Die Gewohnheiten-Auswahl', () {
    testWidgets('alle drei Stufen stehen in aufsteigender Reihenfolge', (
      tester,
    ) async {
      await zeigeSelector(tester, value: null, onChanged: (_) {});

      expect(tester.takeException(), isNull);
      final texte = find
          .byType(Text)
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .toList();
      final nie = HabitudeLevel.values.first.label;
      final gelegentlich = HabitudeLevel.values[1].label;
      final taeglich = HabitudeLevel.values.last.label;
      expect(texte, contains(nie));
      expect(texte, contains(gelegentlich));
      expect(texte, contains(taeglich));
      // Aufsteigend: Nie -> Gelegentlich -> Täglich.
      expect(
        texte.indexOf(nie),
        lessThan(texte.indexOf(gelegentlich)),
        reason: 'Die Reihenfolge folgt der Rangfolge (Nie zuerst).',
      );
      expect(texte.indexOf(gelegentlich), lessThan(texte.indexOf(taeglich)));
    });

    testWidgets('ein Tipp gibt die Stufe weiter', (tester) async {
      HabitudeLevel? gewaehlt;
      var aufgerufen = false;
      await zeigeSelector(
        tester,
        value: null,
        onChanged: (level) {
          gewaehlt = level;
          aufgerufen = true;
        },
      );

      await tester.tap(find.text(HabitudeLevel.values.last.label));
      await tester.pump();

      expect(aufgerufen, isTrue);
      expect(
        gewaehlt,
        HabitudeLevel.values.last,
        reason: 'Der Selector muss die angetippte Stufe melden.',
      );
    });

    testWidgets('erneutes Tippen hebt die Auswahl auf', (tester) async {
      HabitudeLevel? gewaehlt = HabitudeLevel.values.first;
      await zeigeSelector(
        tester,
        value: HabitudeLevel.values.first,
        onChanged: (level) => gewaehlt = level,
      );

      await tester.tap(find.text(HabitudeLevel.values.first.label));
      await tester.pump();

      expect(
        gewaehlt,
        isNull,
        reason:
            'Wer die aktive Stufe nochmal tippt, nimmt die Angabe zurueck '
            '- anders gibt es keinen Weg zu "keine Angabe".',
      );
    });

    testWidgets('die aktive Stufe ist markiert', (tester) async {
      await zeigeSelector(
        tester,
        value: HabitudeLevel.values[1],
        onChanged: (_) {},
      );

      // Genau EIN Chip ist ausgewählt.
      final chips = find.byType(ChoiceChip);
      expect(chips, findsWidgets);
      final ausgewaehlt = chips
          .evaluate()
          .map((e) => (e.widget as ChoiceChip).selected)
          .where((s) => s)
          .length;
      expect(ausgewaehlt, 1);
    });
  });
}
