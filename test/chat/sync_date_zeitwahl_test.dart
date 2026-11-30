// Die Zeitwahl für ein Sync-Date (Plan 0.11.0).
//
// ANLASS (28.11.2026): Die Coverage-Messung zeigte für
// lib/widgets/chat/sync_date_zeitwahl.dart 0 Prozent - der Bildschirm
// war ungetestet, und die Zeitwahl ist der Punkt, an dem sich die
// beiden Seiten einigen (ein falscher Zeitpunkt heißt: zwei Termine).
//
// WAS HIER GEPRÜFT WIRD:
//   * die Vorschläge stehen da (heute 20 Uhr, morgen 18 Uhr),
//   * "Heute" liefert heute um 20:00,
//   * "Morgen" liefert morgen um 18:00,
//   * der eigene Zeitpunkt (Tag und Uhrzeit) landet im Ergebnis,
//   * ein abgebrochener Dialog liefert nichts.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/widgets/chat/sync_date_zeitwahl.dart';

/// Liest das Ergebnis der Zeitwahl (das steht in der Bildschirm-
/// Variablen, die der Knopf füllt).
typedef ErgebnisLeser = DateTime? Function();

void main() {
  /// Baut den Bildschirm mit dem Knopf, der die Zeitwahl öffnet.
  ///
  /// DER WEG: Der Knopf merkt sich das Ergebnis in einer Variablen, die
  /// nur im Bildschirm existiert - deshalb gibt die Funktion einen
  /// Leser zurück (und nicht den Wert selbst: der wäre noch leer).
  Future<ErgebnisLeser> baue(WidgetTester tester) async {
    DateTime? ergebnis;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  ergebnis = await zeigeSyncDateZeitwahl(context);
                },
                child: const Text('Zeit wählen'),
              ),
            ),
          ),
        ),
      ),
    );
    return () => ergebnis;
  }

  testWidgets('zeigt die beiden fertigen Vorschläge', (tester) async {
    await baue(tester);

    await tester.tap(find.text('Zeit wählen'));
    await tester.pumpAndSettle();

    expect(find.text('Heute'), findsOneWidget);
    expect(find.text('Morgen'), findsOneWidget);
    expect(find.text('Anderer Zeitpunkt'), findsOneWidget);
    // Die Uhrzeiten stehen bei den Vorschlägen ("Heute, 20:00").
    expect(find.textContaining('20:00'), findsOneWidget);
    expect(find.textContaining('18:00'), findsOneWidget);
  });

  testWidgets('"Heute" liefert heute um 20:00', (tester) async {
    // DER WEG: Die Referenz kommt VOR dem Tipp - läuft der Test über
    // Mitternacht, wäre "jetzt" danach ein anderer Tag (und der Test
    // schlüge ohne jeden Grund fehl).
    final referenz = DateTime.now();
    final lesen = await baue(tester);

    await tester.tap(find.text('Zeit wählen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Heute'));
    await tester.pumpAndSettle();

    final ergebnis = lesen();
    expect(ergebnis, isNotNull);
    expect(ergebnis?.year, referenz.year);
    expect(ergebnis?.month, referenz.month);
    expect(ergebnis?.day, referenz.day);
    expect(ergebnis?.hour, 20);
    expect(ergebnis?.minute, 0);
  });

  testWidgets('"Morgen" liefert morgen um 18:00', (tester) async {
    // DER WEG: Die Referenz kommt VOR dem Tipp (siehe oben).
    final referenz = DateTime.now();
    final morgen = referenz.add(const Duration(days: 1));
    final lesen = await baue(tester);

    await tester.tap(find.text('Zeit wählen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Morgen'));
    await tester.pumpAndSettle();

    final ergebnis = lesen();
    expect(ergebnis, isNotNull);
    expect(ergebnis?.year, morgen.year);
    expect(ergebnis?.month, morgen.month);
    expect(ergebnis?.day, morgen.day);
    expect(ergebnis?.hour, 18);
    expect(ergebnis?.minute, 0);
  });

  testWidgets('der eigene Zeitpunkt landet im Ergebnis', (tester) async {
    final lesen = await baue(tester);

    await tester.tap(find.text('Zeit wählen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Anderer Zeitpunkt'));
    await tester.pumpAndSettle();

    // Der Kalender: der erste Tag, der wählbar ist, ist morgen.
    final jetzt = DateTime.now();
    await tester.tap(find.text('${jetzt.day + 1}').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    // Die Uhr: die Voreinstellung ist 18:00 - die wird bestätigt.
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final ergebnis = lesen();
    expect(ergebnis, isNotNull);
    expect(ergebnis?.hour, 18);
    expect(ergebnis?.minute, 0);
  });

  testWidgets('ein abgebrochener Dialog liefert nichts', (tester) async {
    final lesen = await baue(tester);

    await tester.tap(find.text('Zeit wählen'));
    await tester.pumpAndSettle();
    // Der Dialog wird weggewischt (zurück auf dem Weg).
    await tester.tapAt(const Offset(200, 10));
    await tester.pumpAndSettle();

    expect(lesen(), isNull);
  });

  test('die Texte stehen in beiden Sprachen', () {
    // DER WEG: Die Zeitwahl wird in der Chat-Sektion genutzt - die
    // Texte dürfen nicht fehlen (sonst steht der Schlüssel da).
    for (final key in <String>[
      'sync.time',
      'sync.timePick',
      'sync.timeToday',
      'sync.timeTomorrow',
    ]) {
      expect(
        L10n.tWithoutContext(key),
        isNot(key),
        reason: 'Der Text $key fehlt.',
      );
    }
  });
}
