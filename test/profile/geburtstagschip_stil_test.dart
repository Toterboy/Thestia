// Der Geburtstags-Chip in der Farbe des gewählten Stils.
//
// ANLASS (02.12.2026, Betreiber): "Das Alles Gute zum Geburtstag ist
// außerdem in der falschen Farbe" und "Profilvorschau mit Geburtstag
// ... sieht nicht so aus wie bei der Auswahl".
//
// DER BEFUND: Der Chip liegt AUF dem Stil-Verlauf - im eigenen Profil,
// in der Profilvorschau und beim fremden Profil. Er malte vorher mit
// scheme.tertiaryContainer: einer Material-3-Standardfarbe, die zum
// gewählten Stil nichts sagte (ein grünlicher Pill auf dem dunklen
// Verlauf von midnight). Die Auswahl-Vorschau verwendet
// dagegen
// überall BirthdayStyle.foregroundFor - dieselbe Farbe braucht der
// Chip, sonst weichen Auswahl und Auslieferung voneinander ab.
//
// WAS HIER GEPRÜFT WIRD:
//   * Icon UND Text des Chips tragen je Stil die lesbare Stilfarbe,
//   * die Fläche dahinter ist dieselbe Farbe mit 15 % Deckung und ein
//     Rahmen mit 45 % - lesbar auf hellen UND dunklen Stilen,
//   * ohne Stil-Angabe gilt derselbe Fallback wie überall: Klassisch,
//   * Chip und Auswahl-Vorschau reden dieselbe Farbsprache.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/widgets/common/birthday_style.dart';

void main() {
  /// Baut ein Widget mit Theme-Kontext (Muster aus den anderen
  /// Geburtstags-Tests).
  Widget mitTheme(Widget child) => MaterialApp(
    theme: ThemeData(useMaterial3: true),
    home: Scaffold(body: child),
  );

  group('Der Geburtstags-Chip', () {
    for (final stil in BirthdayStyle.values) {
      testWidgets('$stil: Icon und Text tragen die lesbare Stilfarbe', (
        tester,
      ) async {
        await tester.pumpWidget(mitTheme(BirthdayChip(style: stil)));
        await tester.pumpAndSettle();

        final kontext = tester.element(find.byType(BirthdayChip));
        final erwartet = BirthdayStyle.foregroundFor(stil, kontext);

        final icon = tester.widget<Icon>(find.byType(Icon));
        expect(
          icon.color,
          erwartet,
          reason:
              'Das Torten-Icon muss in der Farbe stehen, die auf dem '
              'Verlauf von "$stil" lesbar ist - vorher eine beliebige '
              'M3-Standardfarbe ohne Bezug zum Stil.',
        );

        final text = tester.widget<Text>(
          find.descendant(
            of: find.byType(BirthdayChip),
            matching: find.byType(Text),
          ),
        );
        expect(
          text.style?.color,
          erwartet,
          reason:
              'Der Gratulationstext muss wie in der Auswahl-Vorschau in '
              'der lesbaren Stilfarbe stehen.',
        );
      });
    }

    testWidgets('die Flaeche ist dieselbe Farbe transparent, mit Rahmen', (
      tester,
    ) async {
      await tester.pumpWidget(mitTheme(const BirthdayChip(style: 'midnight')));
      await tester.pumpAndSettle();

      final kontext = tester.element(find.byType(BirthdayChip));
      final fg = BirthdayStyle.foregroundFor('midnight', kontext);

      final chip = tester.widget<Container>(
        find.descendant(
          of: find.byType(BirthdayChip),
          matching: find.byType(Container),
        ),
      );
      final deko = chip.decoration! as BoxDecoration;

      expect(
        deko.color,
        fg.withValues(alpha: 0.15),
        reason:
            'Die Fläche hinter dem Text ist die Stilfarbe mit 15 % '
            'Deckung - lesbar auf jedem Verlauf.',
      );
      expect(
        deko.border?.top.color,
        fg.withValues(alpha: 0.45),
        reason: 'Der Rahmen fasst den Chip sichtbar vom Verlauf ab.',
      );
    });

    testWidgets('ohne Stil-Angabe gilt Klassisch wie ueberall', (tester) async {
      await tester.pumpWidget(mitTheme(const BirthdayChip()));
      await tester.pumpAndSettle();

      final kontext = tester.element(find.byType(BirthdayChip));
      final icon = tester.widget<Icon>(find.byType(Icon));

      expect(
        icon.color,
        BirthdayStyle.foregroundFor('classic', kontext),
        reason:
            'Ohne Angabe greift derselbe Fallback wie bei orDefault: '
            'Klassisch.',
      );
    });

    testWidgets('derselbe fg wie in der Auswahl-Vorschau', (tester) async {
      await tester.pumpWidget(
        mitTheme(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              BirthdayStylePreview(
                style: 'midnight',
                selected: true,
                onTap: () {},
              ),
              const BirthdayChip(style: 'midnight'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final auswahlText = tester.widget<Text>(
        find.descendant(
          of: find.byType(BirthdayStylePreview),
          matching: find.byType(Text),
        ),
      );
      final chipText = tester.widget<Text>(
        find.descendant(
          of: find.byType(BirthdayChip),
          matching: find.byType(Text),
        ),
      );

      expect(
        chipText.style?.color,
        auswahlText.style?.color,
        reason:
            'Was der Nutzer in der AUSWAHL als Stilfarbe sieht, muss der '
            'Chip später auch tragen - sonst weichen die beiden Welten '
            'ab (Betreiber 02.12.2026).',
      );
    });
  });
}
