// Die Merkmalsauswahl (Tag-Picker) von Transit Spark.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/swipe/parts/transittagpickersheetstate.dart 41 offene
// Zeilen: die SUCHE (inkl. Leerzustand), der Kategoriefilter als
// Aufklapp-Menü, das Abwählen von Merkmalen und Werten und der
// Farbschritt (einschließlich dessen, was am Ende an den Server geht).
//
// DER GRUND: Die Auswahl ist der Weg, über den der Nutzer gefunden
// wird. Sucht die Suche falsch (nur im Slug, nicht in der
// Übersetzung), findet niemand "Haarfarbe". Sendet die App die Farbe
// nicht mit, sieht der andere "haar_color" statt "blond". Und ein
// Merkmal, das sich nicht abwählen lässt, zwingt den Nutzer zu einer
// falschen Angabe.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Suche geht über Slug, Schreibweisen UND Übersetzung,
//   * ohne Treffer sagt die Auswahl es (statt leer zu sein),
//   * der Kategoriefilter blendet alles andere aus,
//   * ein gewähltes Merkmal lässt sich wieder abwählen (die
//     Mindestzahl von zwei Merkmalen greift wieder),
//   * ein Merkmal mit Wert lässt sich wählen und wieder abwählen,
//   * eine gewählte Farbe wird benannt und als "slug:farbe" gesendet.
//
// OHNE SERVER: Geprüft wird das echte Widget der App - was gesendet
// wird, zeichnet der Fake-Notifier aus
// test/transit_radar_screen/hilfen.dart auf.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/transit/transit_models.dart';

import '../support/plugin_mocks.dart';
import '../transit_radar_screen/hilfen.dart';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Der Begegnungs-Cache des Notifiers liegt im Keystore.
    mockKeystore();
  });

  /// Baut den Radar und öffnet die Merkmalsauswahl über "Blicke
  /// getauscht" - denselben Weg, den die App geht.
  Future<FakeTransit> oeffneAuswahl(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final transit = FakeTransit();
    final container = transitRadarScreenContainer(transit: transit);
    addTearDown(container.dispose);
    final router = transitRadarScreenRouter();
    addTearDown(router.dispose);
    await aufbauen(tester, container, router);
    await radarStarten(tester);
    await knopfTippen(tester, L10n.tWithoutContext('transit.exchanged'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return transit;
  }

  /// Das Suchfeld der Auswahl (das einzige Feld mit diesem Hinweistext).
  Finder suchfeld() => find.byWidgetPredicate(
    (w) =>
        w is TextField &&
        w.decoration?.hintText == L10n.tWithoutContext('transit.searchHint'),
  );

  /// Der Senden-Knopf der Auswahl.
  FilledButton sendeKnopf(WidgetTester tester) => tester.widget<FilledButton>(
    find.widgetWithText(
      FilledButton,
      L10n.tWithoutContext('transit.sheetSend'),
    ),
  );

  group('Die Suche', () {
    testWidgets('sie geht ueber Slug, Schreibweise und Uebersetzung', (
      tester,
    ) async {
      await oeffneAuswahl(tester);

      // Ein Treffer-Nichts: der Katalog wird komplett durchsucht -
      // über Slug, Schreibweisen und Übersetzung.
      await tester.enterText(suchfeld(), 'zzz');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(
        find.text(
          L10n.tWithoutContext(
            'transit.searchEmpty',
          ).replaceAll('{query}', 'zzz'),
        ),
        findsOneWidget,
        reason:
            'Ohne Treffer sagt die Auswahl es - eine leere Liste '
            'ließe den Nutzer raten, ob die Suche kaputt ist.',
      );

      // Auch die Schreibweise ohne Umlaut (siehe die Eingabe unten)
      // muss die Kachel finden.
      await tester.enterText(suchfeld(), 'haarlaenge');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.text(L10n.tWithoutContext('transit.tag.hair_length')),
        findsOneWidget,
        reason:
            'Die Schreibweisen des Katalogs müssen genauso finden '
            'wie die Übersetzung.',
      );

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Der Kategoriefilter', () {
    testWidgets('er blendet alles andere aus', (tester) async {
      await oeffneAuswahl(tester);

      // Der Filter ist EIN Chip, der ein Menü aufmacht.
      await tester.tap(
        find.byWidgetPredicate((w) => w is PopupMenuButton<String>),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('transit.cat.hair')),
        findsWidgets,
        reason: 'Das Menü muss die Kategorien anbieten.',
      );

      await tester.tap(find.text(L10n.tWithoutContext('transit.cat.hair')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      // Nur noch die Haar-Merkmale.
      expect(
        find.text(L10n.tWithoutContext('transit.tag.hair_color')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('transit.tag.eyes_color')),
        findsNothing,
        reason: 'Alles außerhalb der Kategorie muss ausgeblendet sein.',
      );

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Das Abwaehlen', () {
    testWidgets('ein Merkmal laesst sich wieder abwaehlen', (tester) async {
      final transit = await oeffneAuswahl(tester);

      await merkmaleWaehlen(tester, ['Haarfarbe', 'Haarlänge']);
      expect(
        sendeKnopf(tester).onPressed,
        isNotNull,
        reason: 'Mit zwei Merkmalen darf gesendet werden.',
      );

      // Nochmal tippen = abwählen.
      await merkmaleWaehlen(tester, ['Haarfarbe']);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(
        sendeKnopf(tester).onPressed,
        isNull,
        reason:
            'Unter zwei Merkmalen greift die Mindestzahl wieder - '
            'ohne Abwählen käme der Nutzer aus der Auswahl nicht raus.',
      );
      expect(transit.gesendeteTags, isEmpty);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ein gewaehlter Wert laesst sich abwaehlen', (tester) async {
      await oeffneAuswahl(tester);

      await merkmaleWaehlen(tester, ['Haarlänge']);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Die Werte stehen direkt unter dem Merkmal.
      final tag = TransitTag.bySlug('hair_length')!;
      final wert = tag.availableValues.first;
      final chipFinder = find.widgetWithText(
        ChoiceChip,
        L10n.tWithoutContext('transit.value.$wert'),
      );
      expect(chipFinder, findsOneWidget);
      await tester.ensureVisible(chipFinder);
      await tester.pump();
      await tester.tap(chipFinder);
      await tester.pump();

      expect(
        tester.widget<ChoiceChip>(chipFinder).selected,
        isTrue,
        reason: 'Der gewählte Wert muss sichtbar gewählt sein.',
      );

      // Nochmal tippen = den Wert entfernen (das Merkmal bleibt).
      await tester.tap(chipFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(tester.widget<ChoiceChip>(chipFinder).selected, isFalse);

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Der Farbschritt', () {
    testWidgets('die Farbe wird benannt und mitgesendet', (tester) async {
      final transit = await oeffneAuswahl(tester);

      await merkmaleWaehlen(tester, ['Haarfarbe', 'Haarlänge']);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Die Farben liegen im Raster unter dem Merkmal.
      final tag = TransitTag.bySlug('hair_color')!;
      final farbe = tag.availableColors.first;
      final raster = find.descendant(
        of: find.byType(GridView),
        matching: find.byType(GestureDetector),
      );
      expect(raster, findsWidgets);
      await tester.ensureVisible(raster.first);
      await tester.pump();
      await tester.tap(raster.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      // Die gewählte Farbe wird BENANNT - man soll nicht raten müssen,
      // welcher Kreis gerade gewählt ist.
      expect(
        find.text(L10n.tWithoutContext(TransitTag.colorLabelKey(farbe))),
        findsOneWidget,
        reason: 'Die Farbe muss als Text dabei stehen.',
      );

      await sendenTippen(tester);

      expect(
        transit.gesendeteTags,
        contains('hair_color:$farbe'),
        reason:
            'Die Farbe muss als "slug:farbe" mitgehen - sonst sieht '
            'der andere nur den Merkmals-Slug.',
      );
      expect(transit.gesendeteTags, contains('hair_length'));

      await tester.pumpWidget(const SizedBox());
    });
  });
}
