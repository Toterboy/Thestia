// Der Sprachumschalter (Deutsch/Englisch) in beiden Varianten.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/widgets/settings/language_switch.dart 12 offene Zeilen - die
// Auswahl selbst war ungetestet. Ein Schalter, der die Sprache nicht
// umstellt, fällt niemandem auf: die App zeigt weiter Deutsch, obwohl
// der Nutzer Englisch gewählt hat.
//
// DER WEG: Der Startwert der Sprache steht im Provider, die Wahl wird
// zusätzlich in SharedPreferences gespeichert (so überlebt sie einen
// Neustart). Der Test prüft BEIDES - Provider und Speicher.
//
// WAS HIER GEPRÜFT WIRD:
//   * die kompakte Variante (Login) öffnet ihr Menü mit beiden Sprachen,
//   * die Auswahl im Menü schaltet um und klappt zu,
//   * die große Variante (Einstellungen) klappt auf und schaltet um,
//   * die Wahl bleibt in den Einstellungen des Geräts stehen.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/widgets/settings/language_switch.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
  });

  /// Der Container, um die gewählte Sprache auszulesen.
  ProviderContainer containerVon(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(LanguageSwitch)));

  group('Die kompakte Variante (Anmeldung)', () {
    testWidgets('das Menü bietet beide Sprachen an', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: LanguageSwitch(compact: true)),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byIcon(Icons.translate));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('language.german')),
        findsOneWidget,
        reason: 'Im Menü muss die deutsche Sprache zur Wahl stehen.',
      );
      expect(
        find.text(L10n.tWithoutContext('language.english')),
        findsOneWidget,
        reason: 'Im Menü muss die englische Sprache zur Wahl stehen.',
      );
      // Die aktuelle Sprache ist angehakt.
      final deisten = tester
          .widgetList<CheckedPopupMenuItem<String>>(
            find.byType(CheckedPopupMenuItem<String>),
          )
          .toList();
      expect(deisten, hasLength(2));
      expect(deisten.first.checked, isTrue);
      expect(deisten.last.checked, isFalse);
    });

    testWidgets('die Auswahl schaltet auf Englisch um', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: LanguageSwitch(compact: true)),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byIcon(Icons.translate));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(
        find.widgetWithText(
          CheckedPopupMenuItem<String>,
          L10n.tWithoutContext('language.english'),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        containerVon(tester).read(localeProvider).languageCode,
        'en',
        reason:
            'Wer im Menü Englisch wählt, bekommt auch Englisch - sonst '
            'ändert sich die Sprache nicht.',
      );
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('app_locale'),
        'en',
        reason: 'Die Wahl muss den Neustart überleben.',
      );
      // Das Menü ist wieder zu.
      expect(
        find.byType(CheckedPopupMenuItem<String>),
        findsNothing,
        reason: 'Nach der Auswahl bleibt das Feld kompakt.',
      );
    });
  });

  group('Die große Variante (Einstellungen)', () {
    testWidgets('das Feld klappt auf und wieder zu', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: Scaffold(body: LanguageSwitch())),
        ),
      );
      await tester.pump();

      // Das ganze Feld ist tappbar.
      await tester.tap(find.text(L10n.tWithoutContext('settings.language')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.widgetWithText(ListTile, L10n.tWithoutContext('language.english')),
        findsOneWidget,
        reason: 'Nach dem Tipp muss die Auswahl da sein.',
      );

      // Ein zweiter Tipp klappt wieder zu (die Pfeil-Ausrichtung
      // zeigt den Zustand an).
      await tester.tap(find.text(L10n.tWithoutContext('settings.language')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      final pfeil = tester.widget<AnimatedRotation>(
        find.byType(AnimatedRotation),
      );
      expect(
        pfeil.turns,
        0,
        reason: 'Zugeklappt steht der Pfeil wieder auf null.',
      );
    });

    testWidgets('ein Tipp auf die Zeile schaltet die Sprache um', (
      tester,
    ) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: Scaffold(body: LanguageSwitch())),
        ),
      );
      await tester.pump();

      await tester.tap(find.text(L10n.tWithoutContext('settings.language')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(
        find.widgetWithText(ListTile, L10n.tWithoutContext('language.english')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        containerVon(tester).read(localeProvider).languageCode,
        'en',
        reason:
            'Die Auswahl unten muss die Sprache der App ändern - sonst '
            'sieht der Nutzer weiter Deutsch.',
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_locale'), 'en');
      // Das Feld ist zugeklappt und zeigt jetzt Englisch als Stand.
      expect(
        find.text(L10n.tWithoutContext('language.english')),
        findsWidgets,
        reason: 'Der Stand der Sprache steht im Feld.',
      );
    });
  });
}
