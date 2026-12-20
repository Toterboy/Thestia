// Die Farbschema-Auswahl (ThemePicker).
//
// ANLASS (20.12.2026, Funktions-Inventar): Der Picker wurde bisher nur
// mitgerendert ("die Farbe lässt sich wählen") - geprüft war nie,
// dass JEDES Schema da ist, die Auswahl weitergegeben wird und das
// aktive Schema erkennbar markiert ist. Genau das brauchen Einrichtung
// und Einstellungen gemeinsam.
//
// WAS HIER GEPRÜFT WIRD:
//   * alle Farbschemata stehen als Kreis zur Wahl,
//   * ein Tipp gibt genau dieses Schema weiter,
//   * das gewählte Schema ist markiert (Haken + Semantics),
//   * ein nicht gewaehltes Schema ist nicht markiert.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/theme/app_theme.dart';
import 'package:thestia/widgets/settings/theme_picker.dart';

void main() {
  /// Baut den Picker mit dem gewählten Schema.
  Future<void> zeigePicker(
    WidgetTester tester, {
    required String selectedName,
    required void Function(ThestiaTheme) onChanged,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ThemePicker(
              selectedName: selectedName,
              onChanged: onChanged,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  group('Die Farbschema-Auswahl', () {
    testWidgets('alle Schemata stehen zur Wahl', (tester) async {
      await zeigePicker(
        tester,
        selectedName: ThestiaTheme.values.first.name,
        onChanged: (_) {},
      );

      expect(tester.takeException(), isNull);
      for (final theme in ThestiaTheme.values) {
        expect(
          find.text(L10n.tWithoutContext(theme.labelKey)),
          findsOneWidget,
          reason: 'Das Schema "${theme.label}" muss zur Wahl stehen.',
        );
      }
    });

    testWidgets('ein Tipp gibt das Schema weiter', (tester) async {
      ThestiaTheme? gewaehlt;
      await zeigePicker(
        tester,
        selectedName: ThestiaTheme.values.first.name,
        onChanged: (t) => gewaehlt = t,
      );

      final ziel = ThestiaTheme.values.last;
      await tester.tap(find.text(L10n.tWithoutContext(ziel.labelKey)));
      await tester.pump();

      expect(
        gewaehlt,
        ziel,
        reason: 'Der Picker muss genau das angetippte Schema melden.',
      );
    });

    testWidgets('das gewaehlte Schema ist markiert', (tester) async {
      final aktiv = ThestiaTheme.values.first;
      await zeigePicker(tester, selectedName: aktiv.name, onChanged: (_) {});

      // Das Haken-Symbol steht nur beim gewählten Kreis.
      expect(
        find.byIcon(Icons.check),
        findsOneWidget,
        reason: 'Das aktive Schema braucht eine sichtbare Markierung.',
      );

      // Und auch für Screenreader ist es als gewählt erkennbar.
      final handle = tester.ensureSemantics();
      final markierungen = find
          .byType(Semantics)
          .evaluate()
          .map((e) => e.widget as Semantics)
          .where((s) => s.properties.selected == true)
          .toList();
      expect(
        markierungen,
        hasLength(1),
        reason: 'Genau das aktive Schema ist als "gewaehlt" markiert.',
      );
      expect(
        markierungen.single.properties.label,
        contains(L10n.tWithoutContext(aktiv.labelKey)),
      );
      handle.dispose();
    });

    testWidgets('nicht gewaehlte Schemata sind nicht markiert', (tester) async {
      final aktiv = ThestiaTheme.values.first;
      await zeigePicker(tester, selectedName: aktiv.name, onChanged: (_) {});

      for (final theme in ThestiaTheme.values.skip(1)) {
        final kreis = find.ancestor(
          of: find.text(L10n.tWithoutContext(theme.labelKey)),
          matching: find.byIcon(Icons.check),
        );
        expect(
          kreis,
          findsNothing,
          reason: 'Nur das aktive Schema darf einen Haken tragen.',
        );
      }
    });
  });
}
