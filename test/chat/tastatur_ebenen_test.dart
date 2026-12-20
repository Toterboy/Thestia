// Die Ebenen der eigenen Tastatur (NUTZERBEFUND 20.12.2026).
//
// DIE BEFUNDE (in der Reihenfolge des Betreibers):
//  1. UMSCHALTER UNTEN: "#/ABC" (Zeichen-/Buchstaben-Ebene) soll unten
//     angesiedelt werden - "da ist ja jetzt gerade eine Lücke" (die
//     untere Reihe hatte links freien Platz).
//  2. BREITE: "der Bereich kann noch mehr nach rechts und links
//     ausgeweitet werden - die Tastatur nimmt nicht die gesamte
//     Bildschirmbreite ein. Und auch nach unten ist es nicht
//     vollständig platzeingenommen."
//  3. HÖHE STABIL: "wenn ich auf Smiley drückt, verändert sich die
//     Höhe der Tastatur - auch bei #/ABC. Das ist nervig."
//  4. ZEICHEN-VOLLSTÄNDIGKEIT: "großer und kleiner als fehlt (> <),
//     die zweite Symbolseite fehlt (wie bei der Standard-Tastatur),
//     Wurzelzeichen fehlt".
//  5. BREITENVERTEILUNG UNTEN: "Komma und Punkt neben der Leertaste
//     können weniger breit sein, dadurch bekommt Enter rechts ein
//     bisschen mehr Platz".
//
// WAS HIER GEPRÜFT WIRD (Mess-Tests, ZAHLEN statt "sieht gut aus"):
//   (a) die Höhe der Tastatur ist vor und nach JEDEM Ebenen- und
//       Moduswechsel identisch (Toleranz 0,5 Pixel) - Buchstaben,
//       Symbolseite 1, Symbolseite 2, Emoji, zurück - und auch bei
//       einer anderen Tastenhöhe,
//   (b) die Tastatur füllt die Bildschirmbreite: die erste Taste
//       beginnt 1 Pixel vom Rand entfernt (vorher 7, dann 4), jede
//       Taste wird dadurch breiter,
//   (c) Komma und Punkt sind schmaler als Enter (feste Maße),
//   (d) beide Symbolseiten sind da, der Umschalter blättert zwischen
//       ihnen, und alle Schlüsselzeichen stehen irgendwo auf ihnen
//       (<, >, √, ×, ÷, ±, ≤, ≥, ≠, ∞, Anführungszeichen, Klammern),
//   (e) alle neuen Tasten haben Namen für den Screenreader,
//   (f) die Einklappen-Leiste nimmt den Systemrand unten auf: die
//       Taste bleibt 48 Pixel oben links, darunter ist kein toter
//       Platz mehr (die Fläche klappt ebenfalls ein).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/settings/tastatur_einstellungen.dart';
import 'package:thestia/widgets/chat/secure_keyboard.dart';

void main() {
  /// Die Tastatur im Test (Telefonfläche wie im Ernstfall).
  ///
  /// [systemRand] ist der Systemrand unten (Navi-Leiste) - im Test
  /// nachgebaut über die MediaQuery, damit sich messen lässt, was die
  /// Tastatur mit diesem Platz macht.
  Future<void> zeige(
    WidgetTester tester, {
    double hoehe = SecureKeyboard.standardTasteHoehe,
    double systemRand = 0,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData.fromView(tester.view)
                .copyWith(viewPadding: EdgeInsets.only(bottom: systemRand)),
            child: SecureKeyboard(
              layout: TastaturBelegung.deutsch,
              hoehe: hoehe,
              onCharacter: (_) {},
              onBackspace: () {},
              onEnter: () {},
              onHide: () {},
              onPaste: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Eine Taste der Tastatur über ihren Screenreader-Namen.
  Finder taste(String name) => find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == L10n.tWithoutContext(name),
  );

  /// Der Ebenen-Umschalter "#/ABC" unten (sein Name wechselt mit der
  /// Ebene: "Zahlen und Zeichen" / "Buchstaben").
  Finder ebenenTaste() => find.byWidgetPredicate(
    (w) =>
        w is Semantics &&
        (w.properties.label == L10n.tWithoutContext('keyboard.symbols') ||
            w.properties.label == L10n.tWithoutContext('keyboard.letters')),
  );

  /// Die Taste, die zur Symbolseite [nummer] blättert ("→" / "←").
  Finder seitenTaste(int nummer) => taste('keyboard.symbolPage$nummer');

  /// Die Höhe der ganzen Tastatur (Messwert für die Stabilität).
  double tastaturHoehe(WidgetTester tester) =>
      tester.getSize(find.byType(SecureKeyboard)).height;

  /// Der sichtbare Text aller Tasten der Tastatur.
  Set<String> tastenTexte(WidgetTester tester) => tester
      .widgetList<Text>(
        find.descendant(
          of: find.byType(SecureKeyboard),
          matching: find.byType(Text),
        ),
      )
      .map((t) => t.data ?? '')
      .toSet();

  group('Die Höhe über alle Ebenen', () {
    testWidgets('jeder Ebenen- und Moduswechsel lässt die Höhe unverändert', (
      tester,
    ) async {
      await zeige(tester);
      final basis = tastaturHoehe(tester);

      // Die feste Zahl festhalten: 2 Rand + 48 Werkzeugleiste + fünf
      // Reihen à 52 (46 Taste + 6 Zeilenluft) + 48 Einklappen-Leiste.
      expect(
        basis,
        closeTo(358, 0.5),
        reason:
            'NUTZERBEFUND 20.12.2026: die Höhe steht fest - und sie '
            'endet unten am Rand der Tastatur (kein Absatz darunter).',
      );

      // Buchstaben -> Symbolseite 1.
      await tester.tap(ebenenTaste());
      await tester.pump();
      expect(
        tastaturHoehe(tester),
        closeTo(basis, 0.5),
        reason:
            'NUTZERBEFUND 20.12.2026: "auch bei #/ABC ... Das ist nervig" '
            '- vorher schrumpfte die Zeichenebene um eine Reihe.',
      );

      // -> Symbolseite 2.
      await tester.tap(seitenTaste(2));
      await tester.pump();
      expect(
        tastaturHoehe(tester),
        closeTo(basis, 0.5),
        reason: 'Auch die zweite Symbolseite hat drei Reihen unter den Zahlen.',
      );

      // Zurück zu Symbolseite 1 und zu den Buchstaben.
      await tester.tap(seitenTaste(1));
      await tester.pump();
      expect(tastaturHoehe(tester), closeTo(basis, 0.5));
      await tester.tap(ebenenTaste());
      await tester.pump();
      expect(tastaturHoehe(tester), closeTo(basis, 0.5));

      // Buchstaben -> Emoji -> Buchstaben.
      await tester.tap(find.byIcon(Icons.emoji_emotions_outlined));
      await tester.pump();
      expect(
        tastaturHoehe(tester),
        closeTo(basis, 0.5),
        reason:
            'NUTZERBEFUND 20.12.2026: "wenn ich auf Smiley drückt, '
            'verändert sich die Höhe der Tastatur" - die Emoji-Auswahl '
            'füllt jetzt dieselbe Höhe wie das Tastenfeld.',
      );
      await tester.tap(find.byIcon(Icons.abc));
      await tester.pump();
      expect(tastaturHoehe(tester), closeTo(basis, 0.5));
    });

    testWidgets('auch bei einer anderen Tastenhöhe bleibt sie identisch', (
      tester,
    ) async {
      // Die Höhe kommt aus dem Griff (Einstellungen) - die Stabilität
      // muss auch dann gelten.
      await zeige(tester, hoehe: 58);
      final basis = tastaturHoehe(tester);
      expect(
        basis,
        closeTo(2 + 48 + 5 * (58 + 6) + 48, 0.5),
        reason: 'Die Höhe folgt der Tastenhöhe - fünf Reihen plus Leisten.',
      );

      await tester.tap(ebenenTaste());
      await tester.pump();
      expect(tastaturHoehe(tester), closeTo(basis, 0.5));
      await tester.tap(seitenTaste(2));
      await tester.pump();
      expect(tastaturHoehe(tester), closeTo(basis, 0.5));
      await tester.tap(find.byIcon(Icons.emoji_emotions_outlined));
      await tester.pump();
      expect(tastaturHoehe(tester), closeTo(basis, 0.5));
    });
  });

  group('Die Breite', () {
    testWidgets('die Tastatur füllt die Bildschirmbreite aus', (tester) async {
      await zeige(tester);

      final tastatur = tester.getRect(find.byType(SecureKeyboard));
      expect(
        tastatur.width,
        closeTo(390, 0.5),
        reason:
            'NUTZERBEFUND 20.12.2026: "die Tastatur nimmt nicht die '
            'gesamte Bildschirmbreite ein" - die Fläche ist von Anfang '
            'an breit genug, gefüllt wird sie jetzt auch.',
      );

      // Die erste Taste beginnt 1 Pixel vom Rand entfernt (vorher 7,
      // dann 4) - GEMESSEN am "q" der ersten Buchstabenreihe.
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
        closeTo(1, 0.5),
        reason:
            'Der Rand links ist auf 1 Pixel geschrumpft (vorher 7, dann '
            '4) - der Wert wird hier festgehalten.',
      );
      expect(
        390 - ue.right,
        closeTo(1, 0.5),
        reason: 'Rechts gilt dasselbe wie links.',
      );
      expect(
        q.width,
        closeTo(33.5, 0.5),
        reason:
            'Jede Taste ist dadurch breiter als vorher (31,1 Pixel auf '
            '390er Fläche) - die Zahl wird hier festgehalten.',
      );
    });
  });

  group('Die untere Reihe', () {
    testWidgets('Komma und Punkt sind schmaler als Enter', (tester) async {
      await zeige(tester);

      double breiteVon(String text) => tester
          .getSize(
            find
                .ancestor(of: find.text(text), matching: find.byType(Material))
                .first,
          )
          .width;
      final komma = breiteVon(',');
      final punkt = breiteVon('.');

      // Die Enter-Taste zeigt nur ein Icon - gemessen wird ihr
      // Tastenfeld über dem Icon.
      final enterFeld = tester.getSize(
        find
            .ancestor(
              of: find.byIcon(Icons.keyboard_return),
              matching: find.byType(Material),
            )
            .first,
      );

      expect(
        komma,
        closeTo(33.5, 0.5),
        reason:
            'NUTZERBEFUND 20.12.2026: "Komma und Punkt ... können weniger '
            'breit sein" - sie stehen jetzt auf einer Breiteneinheit wie '
            'die Buchstaben (vorher 48,3 Pixel). Der Wert wird festgehalten.',
      );
      expect(punkt, closeTo(komma, 0.5), reason: 'Punkt wie Komma.');
      expect(
        enterFeld.width,
        closeTo(68.9, 1),
        reason:
            'NUTZERBEFUND 20.12.2026: "dadurch bekommt Enter rechts ein '
            'bisschen mehr Platz" - zwei Breiteneinheiten (vorher 48,3 '
            'Pixel). Der Wert wird festgehalten.',
      );
      expect(
        komma,
        lessThan(enterFeld.width),
        reason: 'Komma und Punkt sind schmaler als Enter.',
      );

      // Die Leertaste bleibt mittig (Betreiberwunsch 07.12.2026).
      final mitte = tester.getCenter(taste('keyboard.space'));
      expect(
        (mitte.dx - 195).abs(),
        lessThan(1),
        reason:
            'Die Leertaste sitzt mittig: links Umschalter + Komma, rechts '
            'Punkt + Enter - je drei Breiteneinheiten.',
      );
    });

    testWidgets('der Umschalter #/ABC sitzt in der Lücke unten links', (
      tester,
    ) async {
      await zeige(tester);

      // SICHTBAR: "#" auf den Buchstaben, "ABC" auf den Zeichen.
      expect(
        find.text('#'),
        findsOneWidget,
        reason: 'Die Taste zeigt das Ziel: "#" öffnet die Zeichenebene.',
      );
      expect(find.text('ABC'), findsNothing);

      // GEMESSEN: dieselbe Reihe wie die Leertaste, links daneben.
      final umschalter = tester.getRect(ebenenTaste());
      final leertaste = tester.getRect(taste('keyboard.space'));
      expect(
        umschalter.center.dy,
        closeTo(leertaste.center.dy, 0.5),
        reason:
            'NUTZERBEFUND 20.12.2026: "die untere Reihe hat freien Platz, '
            'dort hinein" - der Umschalter sitzt IN der untersten Reihe.',
      );
      expect(
        umschalter.right,
        lessThanOrEqualTo(leertaste.left),
        reason: 'Er steht links in der früheren Lücke, vor dem Komma.',
      );

      await tester.tap(ebenenTaste());
      await tester.pump();
      expect(
        find.text('ABC'),
        findsOneWidget,
        reason: 'Auf der Zeichenebene zeigt die Taste "ABC" - zurück.',
      );
      expect(find.text('#'), findsNothing);
    });
  });

  group('Die Symbolseiten', () {
    testWidgets('beide Seiten sind da, der Umschalter blättert', (
      tester,
    ) async {
      await zeige(tester);
      await tester.tap(ebenenTaste());
      await tester.pump();

      var texte = tastenTexte(tester);
      expect(
        texte,
        containsAll(<String>['<', '>', ':', ';', '°', '§', '€']),
        reason:
            'NUTZERBEFUND 20.12.2026: "großer und kleiner als fehlt (> <)" '
            '- Seite 1 trägt jetzt die üblichen Satz- und Währungszeichen.',
      );

      // Die zweite Seite ist NICHT sichtbar, bevor geblättert wird.
      expect(texte, isNot(contains('√')));

      await tester.tap(seitenTaste(2));
      await tester.pump();
      texte = tastenTexte(tester);
      expect(
        texte,
        containsAll(<String>[
          '√',
          '×',
          '÷',
          '±',
          '≤',
          '≥',
          '≠',
          '≈',
          '∞',
          '„',
          '“',
          '”',
          '«',
          '»',
          '{',
          '}',
          '[',
          ']',
        ]),
        reason:
            'NUTZERBEFUND 20.12.2026: "Wurzelzeichen fehlt" - Seite 2 '
            'trägt das volle Rechenzeichen-Set und die Anführungszeichen.',
      );
      expect(
        texte,
        isNot(contains('<')),
        reason: 'Seite 1 ist weg - die Seiten ersetzen sich, sie stapeln sich nicht.',
      );

      // Und zurück blättert wieder auf Seite 1.
      await tester.tap(seitenTaste(1));
      await tester.pump();
      texte = tastenTexte(tester);
      expect(texte, contains('<'));
      expect(texte, isNot(contains('√')));
    });
  });

  group('Die Screenreader-Namen', () {
    testWidgets('alle neuen Tasten sind benannt', (tester) async {
      await zeige(tester);

      // "#" auf den Buchstaben heißt "Zahlen und Zeichen".
      expect(taste('keyboard.symbols'), findsOneWidget);
      await tester.tap(ebenenTaste());
      await tester.pump();

      // "ABC" auf den Zeichen heißt "Buchstaben".
      expect(taste('keyboard.letters'), findsOneWidget);
      expect(taste('keyboard.symbols'), findsNothing);

      // Und die Blätter-Tasten beider Seiten.
      expect(seitenTaste(2), findsOneWidget);
      await tester.tap(seitenTaste(2));
      await tester.pump();
      expect(seitenTaste(1), findsOneWidget);
    });
  });

  group('Der untere Rand', () {
    testWidgets('die Einklappen-Leiste nimmt den Systemrand unten auf', (
      tester,
    ) async {
      // Ein Gerät mit Navi-Leiste: 48 Pixel Systemrand unter der Taste.
      const systemRand = 48.0;
      var eingeblendet = 0;
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            // Wie in der App steht die Tastatur am unteren Rand (der
            // Composer hängt unten im Bildschirm).
            body: Align(
              alignment: Alignment.bottomCenter,
              child: MediaQuery(
                data: MediaQueryData.fromView(tester.view).copyWith(
                  viewPadding: const EdgeInsets.only(bottom: systemRand),
                ),
                child: SecureKeyboard(
                  layout: TastaturBelegung.deutsch,
                  onCharacter: (_) {},
                  onBackspace: () {},
                  onHide: () => eingeblendet++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Die Taste bleibt die gewohnten 48 Pixel oben links ...
      final taste48 = tester.getSize(
        find.widgetWithIcon(IconButton, Icons.keyboard_hide_outlined),
      );
      expect(taste48.height, 48, reason: 'Die Taste selbst bleibt 48 hoch.');

      // ... die Leiste DARUNTER endet aber am Bildschirmrand: die
      // Tastatur nimmt den Systemrand mit auf, statt ihn leer zu lassen.
      final tastatur = tester.getRect(find.byType(SecureKeyboard));
      expect(
        tastatur.height,
        closeTo(358 + systemRand, 0.5),
        reason:
            'NUTZERBEFUND 20.12.2026: "nach unten ist es nicht '
            'vollständig platzeingenommen" - der Systemrand gehört zur '
            'Tastatur (358 + 48 Pixel).',
      );
      expect(
        tastatur.bottom,
        closeTo(844, 0.5),
        reason: 'Die Tastatur endet am unteren Bildschirmrand.',
      );

      // Und der Platz unter der Taste ist KEIN toter Platz: ein
      // Tippen dort klappt die Tastatur ebenfalls ein.
      await tester.tapAt(const Offset(24, 844 - systemRand / 2));
      await tester.pump();
      expect(
        eingeblendet,
        1,
        reason:
            'Der Streifen unter dem Einklappen-Knopf gehört zu seiner '
            'Trefferfläche.',
      );
    });
  });
}
