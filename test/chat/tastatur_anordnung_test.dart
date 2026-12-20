// Der neue Aufbau der eigenen Tastatur (NUTZERBEFUND 19.12.2026).
//
// DIE BEFUNDE (in der Reihenfolge des Betreibers):
//  1. BREITE: "die links und rechts und nach unten noch ein bisschen
//     Platz hat ... sie können noch ein bisschen breiter sein."
//  2. ZIEHEN: "Das ist zu sensitiv eingestellt. Also ich muss nur so
//     leicht bewegen und dann bewegt sich das schon."
//  3./5. WERKZEUGE: die Zwischenablage kommt nach oben in die Leiste,
//     der Einklappen-Knopf nach ganz unten links unter die Tasten
//     ("wie bei der originalen Android-Tastatur"), oben links bleibt
//     der Emoji/ABC-Umschalter, rechts die Zwischenablage.
//  4. EMOJI-MODUS: "wenn man bei den Emojis ist, sind unten die
//     Buttons ein Problem. Die müssen da eigentlich nicht sein." -
//     die untere Button-Reihe verschwindet, der Smiley wird zum
//     Zurück-Button "ABC".
//  6. ZAHLENREIHE: "die Zahlen von 1 bis 0 ... oben über die
//     Buchstabenzeile noch drüber" - von oben nach unten: Leiste,
//     Zahlenreihe, Buchstabenreihen, darunter unten links der
//     Einklappen-Knopf.
//
// WAS HIER GEPRÜFT WIRD (Mess-Tests, ZAHLEN statt "sieht gut aus"):
//   (a) Anordnung: Werkzeugleiste oben (Emoji-Umschalter links,
//       Zwischenablage rechts), Zahlenreihe über den Buchstaben,
//       Einklappen-Knopf unten links unter den Tasten - und alle
//       Tasten tragen Namen für den Screenreader,
//   (b) Emoji-Modus: die untere Button-Reihe ist weg, der Umschalter
//       heißt "ABC" und führt zurück - und die Werkzeugleiste springt
//       dabei NICHT (Positionen vor/nach dem Umschalten),
//   (c) Zieh-Empfindlichkeit: ein kleiner Fingerweg ändert die Höhe
//       NICHT, ein größerer ändert sie merklich - aber gedämpft,
//   (d) Breite: die Tastatur nutzt mehr der verfügbaren Breite.
//
// GEGEN GERUCKEL: wie in test/widgets/layout_stabilitaet_test.dart
// werden vor und nach jeder Zustandsänderung Positionen und Größen
// gemessen (die Hilfsfunktionen sind von dort übernommen - mit
// Verweis, weil jene Datei zum Bereich der anderen Arbeitsgänge
// gehört und hier keine Abhängigkeit entstehen soll).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/settings/tastatur_einstellungen.dart';
import 'package:thestia/widgets/chat/secure_keyboard.dart';

/// Eine gemessene Lage: Position (dx, dy) und Größe.
typedef Lage = ({double dx, double dy, double breite, double hoehe});

/// Misst die Lage aller Ziele und liefert sie als Karte.
///
/// ÜBERNOMMEN aus test/widgets/layout_stabilitaet_test.dart.
Map<String, Lage> missLage(WidgetTester tester, Map<String, Finder> ziele) {
  final lagen = <String, Lage>{};
  for (final eintrag in ziele.entries) {
    final kasten = tester.getRect(eintrag.value);
    lagen[eintrag.key] = (
      dx: kasten.left,
      dy: kasten.top,
      breite: kasten.width,
      hoehe: kasten.height,
    );
  }
  return lagen;
}

/// Die Unterschiede zweier Messungen - jeder Sprung größer als
/// [toleranz] px als lesbare Zeile.
///
/// ÜBERNOMMEN aus test/widgets/layout_stabilitaet_test.dart.
List<String> lageProbleme(
  Map<String, Lage> vorher,
  Map<String, Lage> nachher, {
  double toleranz = 0.5,
}) {
  String zahl(double wert) =>
      wert.abs().toStringAsFixed(1).replaceAll('.', ',');
  final probleme = <String>[];
  for (final name in vorher.keys) {
    final a = vorher[name]!;
    final b = nachher[name];
    if (b == null) {
      probleme.add('$name fehlt nach der Änderung');
      continue;
    }
    final dx = b.dx - a.dx;
    final dy = b.dy - a.dy;
    if (dx.abs() > toleranz) {
      probleme.add(
        '$name ist um ${zahl(dx)} px ${dx > 0 ? 'nach rechts' : 'nach links'} gewandert',
      );
    }
    if (dy.abs() > toleranz) {
      probleme.add(
        '$name ist um ${zahl(dy)} px ${dy > 0 ? 'nach unten' : 'nach oben'} gewandert',
      );
    }
    final db = b.breite - a.breite;
    if (db.abs() > toleranz) {
      probleme.add(
        '$name ist um ${zahl(db)} px ${db > 0 ? 'breiter' : 'schmaler'} geworden',
      );
    }
    final dh = b.hoehe - a.hoehe;
    if (dh.abs() > toleranz) {
      probleme.add(
        '$name ist um ${zahl(dh)} px ${dh > 0 ? 'höher' : 'niedriger'} geworden',
      );
    }
  }
  return probleme;
}

/// Misst die Lage - NACH dem Settle und einem weiteren Pump.
///
/// ÜBERNOMMEN aus test/widgets/layout_stabilitaet_test.dart.
Future<Map<String, Lage>> missStabil(
  WidgetTester tester,
  Map<String, Finder> ziele,
) async {
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 400));
  return missLage(tester, ziele);
}

/// Die Hauptprüfung: vorher und nachher müssen dieselbe Lage haben.
void erwarteGleicheLage(
  Map<String, Lage> vorher,
  Map<String, Lage> nachher, {
  required String anlass,
}) {
  expect(
    lageProbleme(vorher, nachher),
    isEmpty,
    reason: 'Geruckel $anlass:\n${lageProbleme(vorher, nachher).join('\n')}',
  );
}

/// Prüft zusätzlich: nach einem erneuten Pump bewegt sich nichts mehr.
Future<void> erwarteOhneNachschwingen(
  WidgetTester tester,
  Map<String, Lage> stand,
  Map<String, Finder> ziele, {
  required String anlass,
}) async {
  await tester.pump(const Duration(milliseconds: 600));
  erwarteGleicheLage(
    stand,
    await missStabil(tester, ziele),
    anlass: '$anlass (nach erneutem Pumpen)',
  );
}

void main() {
  /// Die Tastatur im Test (Telefonbreite wie im Ernstfall).
  Future<void> zeige(
    WidgetTester tester, {
    double hoehe = SecureKeyboard.standardTasteHoehe,
    List<double>? hoehen,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: SecureKeyboard(
            layout: TastaturBelegung.deutsch,
            hoehe: hoehe,
            onCharacter: (_) {},
            onBackspace: () {},
            onEnter: () {},
            onHide: () {},
            onPaste: () {},
            onResize: (h) => hoehen?.add(h),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Der Griff in der Werkzeugleiste (über seinen Screenreader-Namen).
  Finder griff() => find.byWidgetPredicate(
    (w) =>
        w is Semantics &&
        w.properties.label == L10n.tWithoutContext('keyboard.resize'),
  );

  /// Der Einklappen-Knopf unten (über seinen Tooltip-Namen).
  Finder einklappen() =>
      find.byTooltip(L10n.tWithoutContext('keyboard.collapse'));

  /// Eine Taste der Tastatur über ihren Screenreader-Namen.
  Finder tastaturTaste(String name) => find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == L10n.tWithoutContext(name),
  );

  /// Der Ebenen-Umschalter "#/ABC" in der untersten Reihe (20.12.2026:
  /// "da ist ja jetzt gerade eine Lücke") - über seinem
  /// Screenreader-Namen, der mit der Ebene wechselt.
  Finder ebenenTaste() => find.byWidgetPredicate(
    (w) =>
        w is Semantics &&
        (w.properties.label == L10n.tWithoutContext('keyboard.symbols') ||
            w.properties.label == L10n.tWithoutContext('keyboard.letters')),
  );

  /// Die Höhe einer Buchstabentaste (Messwert für die Empfindlichkeit).
  double tastenHoehe(WidgetTester tester) => tester
      .getSize(
        find
            .ancestor(of: find.text('q'), matching: find.byType(Material))
            .first,
      )
      .height;

  group('Die Anordnung von oben nach unten', () {
    testWidgets(
      'die Werkzeugleiste sitzt oben: Emoji links, Zwischenablage rechts',
      (tester) async {
        await zeige(tester);

        final emoji = tester.getCenter(
          find.byIcon(Icons.emoji_emotions_outlined),
        );
        final ablage = tester.getCenter(
          find.byIcon(Icons.content_paste_outlined),
        );
        final griffMitte = tester.getCenter(griff());
        final ziffern = tester.getCenter(find.text('1'));

        expect(
          emoji.dy,
          lessThan(ziffern.dy),
          reason:
              'NUTZERBEFUND 19.12.2026: "darüber kommt dann das mit den '
              'Symbolen, mit dem Emoji-Symbol und so" - die Werkzeugleiste '
              'ist die oberste Reihe, die Zahlen liegen darunter.',
        );
        expect(
          emoji.dx,
          lessThan(ablage.dx),
          reason:
              'NUTZERBEFUND 19.12.2026: "dort: ... links der Emoji/ABC-'
              'Umschalter, rechts die Zwischenablage".',
        );
        expect(
          griffMitte.dx,
          greaterThan(emoji.dx),
          reason: 'Der Griff zum Verstellen sitzt in der Mitte der Leiste.',
        );
        expect(
          griffMitte.dx,
          lessThan(ablage.dx),
          reason: 'Der Griff bleibt zwischen den Werkzeug-Tasten.',
        );
      },
    );

    testWidgets('die Zahlenreihe liegt über den Buchstaben', (tester) async {
      await zeige(tester);

      double oben(String text) => tester.getTopLeft(find.text(text)).dy;
      final eins = oben('1');
      final nullTaste = oben('0');
      final q = oben('q');
      final y = oben('y');

      expect(
        eins,
        lessThan(q),
        reason:
            'NUTZERBEFUND 19.12.2026: "die Zahlen von 1 bis 0 ... oben '
            'über die Buchstabenzeile noch drüber".',
      );
      expect(
        eins,
        closeTo(nullTaste, 0.5),
        reason: '1 und 0 stehen in derselben Reihe.',
      );
      expect(
        q,
        lessThan(y),
        reason: 'Die Buchstabenreihen laufen darunter weiter (q über y).',
      );
    });

    testWidgets('der Einklappen-Knopf sitzt unten links unter den Tasten', (
      tester,
    ) async {
      await zeige(tester);

      final knopf = tester.getRect(einklappen());
      final enter = tester.getRect(find.byIcon(Icons.keyboard_return));

      expect(
        knopf.top,
        greaterThanOrEqualTo(enter.bottom),
        reason:
            'NUTZERBEFUND 19.12.2026: "unten drunter unten links einfach '
            'dieser Einklapp-Button ist" - er steht UNTER den Tasten, '
            'nicht in ihrer Reihe.',
      );
      expect(
        knopf.center.dx,
        lessThan(100),
        reason:
            'Der Knopf gehört nach UNTEN LINKS - wie bei der originalen '
            'Android-Tastatur.',
      );
      expect(
        find.byIcon(Icons.keyboard_hide_outlined),
        findsOneWidget,
        reason: 'Das Einklappen-Symbol bleibt dasselbe wie bisher.',
      );
    });

    testWidgets('alle Tasten haben Namen für den Screenreader', (tester) async {
      await zeige(tester);

      for (final name in <String>[
        'keyboard.emoji',
        'keyboard.clipboard',
        'keyboard.collapse',
      ]) {
        expect(
          find.byTooltip(L10n.tWithoutContext(name)),
          findsOneWidget,
          reason: 'Die Taste "$name" braucht einen Vorlesetext.',
        );
      }
      expect(
        griff(),
        findsOneWidget,
        reason: 'Auch der Griff zum Verstellen ist benannt.',
      );
      // DER EBENEN-UMSCHALTER (20.12.2026): "#/ABC" sitzt unten in der
      // untersten Reihe und trägt dort seinen Namen - in der
      // Buchstabenebene "Zahlen und Zeichen", auf der Zeichenebene
      // "Buchstaben".
      expect(
        ebenenTaste(),
        findsOneWidget,
        reason: 'Der Ebenen-Umschalter "#/ABC" braucht einen Vorlesetext.',
      );

      // Und die Blätter-Tasten der beiden Symbolseiten.
      await tester.tap(ebenenTaste());
      await tester.pumpAndSettle();
      expect(
        tastaturTaste('keyboard.symbolPage2'),
        findsOneWidget,
        reason: 'Die Taste zu Symbolseite 2 braucht einen Vorlesetext.',
      );
      await tester.tap(tastaturTaste('keyboard.symbolPage2'));
      await tester.pumpAndSettle();
      expect(
        tastaturTaste('keyboard.symbolPage1'),
        findsOneWidget,
        reason: 'Die Taste zurück zu Symbolseite 1 braucht einen Vorlesetext.',
      );
    });
  });

  group('Der Emoji-Modus', () {
    testWidgets('die untere Button-Reihe verschwindet', (tester) async {
      await zeige(tester);

      // Vorher ist die untere Reihe da: Komma, Leertaste, Punkt, Enter.
      expect(find.text(','), findsOneWidget);
      expect(find.text('.'), findsOneWidget);
      expect(find.byIcon(Icons.keyboard_return), findsOneWidget);

      await tester.tap(find.byIcon(Icons.emoji_emotions_outlined));
      await tester.pumpAndSettle();

      expect(
        find.text(','),
        findsNothing,
        reason:
            'NUTZERBEFUND 19.12.2026: "wenn man bei den Emojis ist, sind '
            'unten die Buttons ein Problem. Die müssen da eigentlich '
            'nicht sein."',
      );
      expect(find.text('.'), findsNothing);
      expect(find.byIcon(Icons.keyboard_return), findsNothing);
      expect(find.byIcon(Icons.backspace_outlined), findsNothing);
      // Die Werkzeuge oben bleiben - und die Emoji-Auswahl ist da.
      expect(find.byIcon(Icons.content_paste_outlined), findsOneWidget);
      expect(find.text('😀'), findsOneWidget);
    });

    testWidgets('der Umschalter heißt "ABC" und führt zurück', (tester) async {
      await zeige(tester);

      await tester.tap(find.byIcon(Icons.emoji_emotions_outlined));
      await tester.pumpAndSettle();

      // DER ZURÜCK-BUTTON: der Smiley ist zum "ABC"-Knopf geworden
      // ("dann wechselt das da einfach").
      expect(
        find.byIcon(Icons.abc),
        findsOneWidget,
        reason: 'Das Symbol des Umschalters zeigt "ABC".',
      );
      final name = L10n.tWithoutContext('keyboard.abc');
      expect(
        name,
        contains('ABC'),
        reason: 'Und der Vorlesetext klingt wie "ABC".',
      );
      expect(
        find.byTooltip(name),
        findsOneWidget,
        reason: 'Der Umschalter trägt genau diesen Namen.',
      );

      await tester.tap(find.byIcon(Icons.abc));
      await tester.pumpAndSettle();

      expect(
        find.text('q'),
        findsOneWidget,
        reason:
            'NUTZERBEFUND 19.12.2026: der Umschalter "führt zurück zur '
            'Buchstabentastatur" - nicht auf eine andere Ecke.',
      );
      expect(find.text(','), findsOneWidget);
      expect(find.text('😀'), findsNothing);
    });

    testWidgets('die Werkzeugleiste springt beim Umschalten nicht', (
      tester,
    ) async {
      await zeige(tester);

      // GEMESSEN WIRD, WAS SICHTBAR BLEIBT: der Umschalter (er wechselt
      // nur sein Symbol), der Griff, die Zwischenablage und der
      // Einklappen-Knopf. Was beim Umschalten verschwindet (die
      // Tastenreihen), darf das nicht verschieben.
      Map<String, Finder> ziele() => <String, Finder>{
        'Umschalter': find.byTooltip(L10n.tWithoutContext('keyboard.emoji')),
        'Griff': griff(),
        'Zwischenablage': find.byTooltip(
          L10n.tWithoutContext('keyboard.clipboard'),
        ),
      };
      final vorher = await missStabil(tester, ziele());

      await tester.tap(find.byIcon(Icons.emoji_emotions_outlined));
      final imEmoji = await missStabil(tester, <String, Finder>{
        'Umschalter': find.byTooltip(L10n.tWithoutContext('keyboard.abc')),
        'Griff': griff(),
        'Zwischenablage': find.byTooltip(
          L10n.tWithoutContext('keyboard.clipboard'),
        ),
      });

      erwarteGleicheLage(
        vorher,
        imEmoji,
        anlass: 'beim Umschalten in die Emoji-Auswahl',
      );

      await tester.tap(find.byIcon(Icons.abc));
      final zurueck = await missStabil(tester, ziele());

      erwarteGleicheLage(
        vorher,
        zurueck,
        anlass: 'beim Zurückwechseln auf die Buchstaben',
      );
      await erwarteOhneNachschwingen(
        tester,
        zurueck,
        ziele(),
        anlass: 'beim Zurückwechseln auf die Buchstaben',
      );
    });

    testWidgets('die Zahlenreihe behält Ort und Breite auf der Zeichenebene', (
      tester,
    ) async {
      await zeige(tester);

      final ziele = <String, Finder>{
        'Zahlentaste 1': find
            .ancestor(of: find.text('1'), matching: find.byType(Material))
            .first,
      };
      final vorher = await missStabil(tester, ziele);

      // DER EBENEN-UMSCHALTER (20.12.2026): "#/ABC" in der untersten
      // Reihe schaltet auf die Zeichenebene.
      await tester.tap(ebenenTaste());
      final aufZeichen = await missStabil(tester, ziele);

      erwarteGleicheLage(
        vorher,
        aufZeichen,
        anlass: 'beim Wechsel auf die Zeichenebene',
      );
    });
  });

  group('Die Zieh-Empfindlichkeit', () {
    testWidgets('ein kleiner Fingerweg ändert die Höhe nicht', (tester) async {
      final hoehen = <double>[];
      await zeige(tester, hoehen: hoehen);
      final alt = tastenHoehe(tester);

      // EIN LEICHTES BEWEGEN: 20 Pixel Fingerweg - ungefähr der
      // kürzeste Zug, den die Geste überhaupt als Ziehen annimmt.
      await tester.drag(griff(), const Offset(0, 20));
      await tester.pump();

      final neu = tastenHoehe(tester);
      expect(
        neu - alt,
        closeTo(0, 0.01),
        reason:
            'NUTZERBEFUND 19.12.2026: "ich muss nur so leicht bewegen '
            'und dann bewegt sich das schon" - ein leichtes Bewegen darf '
            'die Höhe GAR NICHT ändern. Früher war jeder Pixel Fingerweg '
            'ein Pixel Höhe (1:1).',
      );
      expect(
        hoehen.every((h) => h == alt),
        isTrue,
        reason: 'Gespeichert wird nur, was sich wirklich geändert hat.',
      );

      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets(
      'ein größerer Fingerweg ändert die Höhe merklich - aber gedämpft',
      (tester) async {
        final hoehen = <double>[];
        await zeige(tester, hoehen: hoehen);
        final alt = tastenHoehe(tester);

        // 96 Pixel Fingerweg - eine deutliche, aber kurze Bewegung.
        await tester.drag(griff(), const Offset(0, -96));
        await tester.pump();

        final aenderung = tastenHoehe(tester) - alt;
        expect(
          aenderung,
          greaterThanOrEqualTo(12),
          reason:
              'Ein klarer Zug muss die Höhe merklich ändern - sonst hätte '
              'die Dämpfung die Verstellung unbrauchbar gemacht.',
        );
        expect(
          aenderung / 96,
          lessThanOrEqualTo(0.25),
          reason:
              'GEDÄMPFT (NUTZERBEFUND 19.12.2026): höchstens ein Viertel '
              'der Fingerstrecke geht in die Höhe - vorher 1:1. Der Rest '
              'ist der Totweg der Stufen (24 Pixel Fingerweg = 4 Pixel '
              'Höhe).',
        );
        expect(hoehen, <double>[
          tastenHoehe(tester),
        ], reason: 'Beim Loslassen wird die neue Höhe gemeldet.');

        await tester.pump(const Duration(milliseconds: 300));
      },
    );
  });

  group('Die Breite', () {
    testWidgets('die Tastatur nutzt mehr der verfügbaren Breite', (
      tester,
    ) async {
      await zeige(tester);

      // GEMESSEN auf einer Telefonfläche von 390 Pixeln. Vor dem
      // Nutzerbefund (19.12.2026) stand die erste Taste 7 Pixel vom
      // Rand entfernt (4 Rand + 3 Tastenluft) und war 28,7 Pixel breit
      // - jetzt müssen die Tasten näher ran und breiter sein.
      final q = tester.getRect(
        find
            .ancestor(of: find.text('q'), matching: find.byType(Material))
            .first,
      );
      final ue = tester.getRect(
        find
            .ancestor(of: find.text('ü'), matching: find.byType(Material))
            .first,
      );

      expect(
        q.left,
        lessThanOrEqualTo(5),
        reason:
            'NUTZERBEFUND 19.12.2026: "die links und rechts ... noch ein '
            'bisschen Platz hat" - die erste Taste rückt näher an den '
            'Rand (vorher 7 Pixel Abstand).',
      );
      expect(
        390 - ue.right,
        lessThanOrEqualTo(5),
        reason: 'Rechts gilt dasselbe wie links (vorher 7 Pixel).',
      );
      expect(
        q.width,
        greaterThan(28.7 + 1),
        reason:
            'Und jede Taste wird dadurch breiter als vorher (28,7 Pixel '
            'auf 390 Pixel Fläche) - mehr Trefferfläche zum Tippen.',
      );
    });
  });
}
