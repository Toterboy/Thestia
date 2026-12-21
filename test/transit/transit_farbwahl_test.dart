// Die Farbwahl und das "Alle"-Menü der Merkmalsauswahl.
//
// NUTZERRUECKMELDUNG 21.12.2026:
//   * Punkt 5: "'Alle'-Button oben öffnet ein Menü, das nicht so schön
//     abgerundet ist" -> abgerundetes Design im App-Stil,
//   * Punkt 6: "FARB-AWAHL unten: dünne Randung in der Akzentfarbe +
//     AUSGEWÄHLTE Farbe deutlicher hervorheben (jetzt 'nackig und
//     hart'). Ausgewählt muss auf einen Blick klar sein."
//
// WAS HIER GEPRÜFT WIRD (gemessen, nicht behauptet):
//   * JEDE Kachel trägt eine DÜNNE Randung in der Akzentfarbe,
//   * gewählt und ungewählt sind klar unterscheidbar: Rahmen 3 statt 1
//     PLUS Haken - die Feldgröße bleibt gleich (feste Rasterzellen,
//     nichts darf springen),
//   * der Haken hat KONTRAST zur Farbfläche (immer weiß war auf
//     weiß/gelb unsichtbar),
//   * das "Alle"-Menü ist abgerundet (Radius wie in der App).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/transit/transit_models.dart';
import 'package:thestia/screens/swipe/transit_radar_screen.dart';

void main() {
  /// Öffnet das Merkmals-Sheet wie die App (über die öffentliche
  /// Zeigefunktion - derselbe Weg wie im echten Bildschirm).
  Future<void> oeffneSheet(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 4800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  await showTransitTagPickerSheet(
                    context,
                    titleKey: 'transit.self.title',
                    hintKey: 'transit.self.hint',
                    requireSelection: false,
                  );
                },
                child: const Text('oeffnen'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('oeffnen'));
    await tester.pumpAndSettle();
  }

  /// Das erste farbige Merkmal und ein Farbname aus seiner Palette.
  final tag = TransitTag.catalog.firstWhere((t) => t.colorizable);
  String farbName(String farbe) =>
      L10n.tWithoutContext(TransitTag.colorLabelKey(farbe));

  /// Die Kachel hinter dem Farb-Tooltip.
  AnimatedContainer kachel(WidgetTester tester, String name) {
    return tester.widget<AnimatedContainer>(
      find.descendant(
        of: find.byTooltip(name),
        matching: find.byType(AnimatedContainer),
      ),
    );
  }

  group('Die Farbwahl', () {
    testWidgets('jede Kachel hat eine dünne Randung in der Akzentfarbe', (
      tester,
    ) async {
      await oeffneSheet(tester);
      await tester.ensureVisible(find.text(L10n.tWithoutContext(tag.labelKey)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(L10n.tWithoutContext(tag.labelKey)));
      await tester.pumpAndSettle();

      for (final farbe in tag.availableColors) {
        final name = farbName(farbe);
        await tester.ensureVisible(find.byTooltip(name));
        await tester.pump();
        final dekoration = kachel(tester, name).decoration! as BoxDecoration;
        final rahmen = dekoration.border! as Border;
        expect(
          rahmen.top.width,
          1,
          reason:
              'Ungewählte Kacheln tragen eine DÜNNE Randung ($name) - '
              'vorher war der Rand transparent ("nackig").',
        );
        expect(
          rahmen.top.color.a,
          greaterThan(0),
          reason: 'Die Randung von $name muss sichtbar sein.',
        );
        expect(
          rahmen.top.color.a,
          lessThan(1),
          reason: 'Die Randung von $name bleibt DÜNN (halbtransparent).',
        );
      }
    });

    testWidgets('gewählt ist auf einen Blick klar: Rahmen und Haken', (
      tester,
    ) async {
      await oeffneSheet(tester);
      await tester.ensureVisible(find.text(L10n.tWithoutContext(tag.labelKey)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(L10n.tWithoutContext(tag.labelKey)));
      await tester.pumpAndSettle();

      final farbe = tag.availableColors.first;
      final name = farbName(farbe);
      await tester.ensureVisible(find.byTooltip(name));
      await tester.pumpAndSettle();

      // VORHER: dünn, kein Haken.
      final vorher = kachel(tester, name);
      final randVorher =
          (vorher.decoration! as BoxDecoration).border! as Border;
      final groesseVorher = tester.getSize(find.byTooltip(name));
      expect(randVorher.top.width, 1);
      expect(
        find.descendant(
          of: find.byTooltip(name),
          matching: find.byIcon(Icons.check),
        ),
        findsNothing,
      );

      await tester.tap(find.byTooltip(name));
      await tester.pumpAndSettle();

      // NACHHER: der Rahmen wächst auf das Dreifache, der Haken kommt
      // dazu - ZWEI Merkmale, nicht nur ein Haarlinien-Unterschied.
      final nachher = kachel(tester, name);
      final randNachher =
          (nachher.decoration! as BoxDecoration).border! as Border;
      expect(
        randNachher.top.width,
        3,
        reason: 'Die Auswahl braucht einen deutlich dickeren Rahmen.',
      );
      expect(
        randNachher.top.width - randVorher.top.width,
        greaterThanOrEqualTo(2),
        reason:
            'Gemessen: der Rahmen-Unterschied zwischen gewählt und '
            'ungewählt muss deutlich sein.',
      );
      expect(
        find.descendant(
          of: find.byTooltip(name),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );
      // Und die Fläche bleibt gleich groß - ein wachsendes Feld würde
      // die Nachbarn verschieben (Nutzerbefund 18.12.2026: "verschieben
      // sich die Felder"). Gemessen über die tatsächliche Größe.
      final groesseNachher = tester.getSize(find.byTooltip(name));
      expect(groesseNachher, groesseVorher);

      // Zurück: ein zweiter Tipp hebt die Auswahl auf.
      await tester.tap(find.byTooltip(name));
      await tester.pumpAndSettle();
      final zurueck = kachel(tester, name);
      expect(
        ((zurueck.decoration! as BoxDecoration).border! as Border).top.width,
        1,
      );
    });

    testWidgets('der Haken hat Kontrast zur Farbfläche (Messung)', (
      tester,
    ) async {
      await oeffneSheet(tester);
      await tester.ensureVisible(find.text(L10n.tWithoutContext(tag.labelKey)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(L10n.tWithoutContext(tag.labelKey)));
      await tester.pumpAndSettle();

      // Gemessen auf einer HELL und einer DUNKLEN Farbe.
      for (final farbe in ['white', 'black']) {
        if (!tag.availableColors.contains(farbe)) continue;
        final name = farbName(farbe);
        await tester.ensureVisible(find.byTooltip(name));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip(name));
        await tester.pumpAndSettle();

        final grund = TransitTag.swatchOf(farbe);
        final haken = tester.widget<Icon>(
          find.descendant(
            of: find.byTooltip(name),
            matching: find.byIcon(Icons.check),
          ),
        );
        final abstand =
            (grund.computeLuminance() - haken.color!.computeLuminance()).abs();
        expect(
          abstand,
          greaterThan(0.4),
          reason:
              'Der Haken auf "$name" braucht Kontrast zur Fläche - '
              'immer weiß war dort unsichtbar (Nutzerbefund).',
        );
        await tester.tap(find.byTooltip(name));
        await tester.pumpAndSettle();
      }
    });
  });

  group('Das "Alle"-Menü', () {
    testWidgets('ist abgerundet wie in der App', (tester) async {
      await oeffneSheet(tester);

      final menue = tester.widget<PopupMenuButton<String>>(
        find.byType(PopupMenuButton<String>),
      );
      expect(
        menue.shape,
        isA<RoundedRectangleBorder>(),
        reason:
            'NUTZERRUECKMELDUNG 21.12.2026: das Menü war "nicht so schön '
            'abgerundet" - jetzt ein gerundeter Rahmen im App-Stil.',
      );
      final form = menue.shape! as RoundedRectangleBorder;
      expect(form.borderRadius, BorderRadius.circular(16));

      // Und es öffnet sich weiterhin sauber mit allen Kategorien. Der
      // Finder ist auf die MENÜPUNKTE eingegrenzt - "Schuhe" steht auch
      // als Gruppen-Überschrift im Blatt dahinter.
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(
          PopupMenuItem<String>,
          L10n.tWithoutContext('transit.cat.shoes'),
        ),
        findsOneWidget,
      );
    });
  });
}
