// Das generische Fehlerbild (Sicherheits-Check Punkt 3).
//
// WAS HIER GEPRÜFT WIRD:
//   * die Meldung ist freundlich und generisch,
//   * technische Details (Exception-Text) sind im Release NICHT
//     sichtbar - auch nicht, wenn eine übergebene da ist,
//   * im Debug-Betrieb bleiben die Details sichtbar (sonst wäre die
//     Fehlersuche tot),
//   * es gibt einen Rückweg und einen Neu-Laden-Knopf.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/widgets/common/app_fehler_widget.dart';

void main() {
  const geheimnis = 'SecretException: token=abc123 bei /rest/v1/profiles';

  Future<void> zeige(
    WidgetTester tester, {
    required bool zeigeDetails,
    VoidCallback? onRetry,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AppFehlerWidget(
          details: geheimnis,
          onRetry: onRetry,
          zeigeDetails: zeigeDetails,
        ),
      ),
    );
    await tester.pump();
  }

  group('das Fehlerbild', () {
    testWidgets('zeigt eine generische Meldung ohne technische Details', (
      tester,
    ) async {
      await zeige(tester, zeigeDetails: false);

      expect(
        find.text(L10n.tWithoutContext('common.errorRetry')),
        findsOneWidget,
        reason: 'Der Nutzer sieht eine freundliche, generische Meldung.',
      );
      expect(
        find.textContaining('SecretException'),
        findsNothing,
        reason:
            'Technische Einzelheiten dürfen nicht sichtbar sein - sie '
            'gehören ins interne Log und den Fehlerbericht.',
      );
      expect(
        find.textContaining('abc123'),
        findsNothing,
        reason: 'Auch Teile des Rohfehlers bleiben unsichtbar.',
      );
    });

    testWidgets('bietet Neu laden und einen Rückweg an', (tester) async {
      var gedrueckt = false;
      await zeige(tester, zeigeDetails: false, onRetry: () => gedrueckt = true);

      final laden = find.text(L10n.tWithoutContext('error.reload'));
      expect(laden, findsOneWidget);
      await tester.tap(laden);
      await tester.pump();
      expect(gedrueckt, isTrue, reason: 'Der Knopf muss wirken.');

      expect(
        find.text(L10n.tWithoutContext('common.undo')),
        findsOneWidget,
        reason: 'Es gibt immer einen Weg zurück.',
      );
    });

    testWidgets('zeigt die Details nur im Debug-Betrieb', (tester) async {
      await zeige(tester, zeigeDetails: true);

      expect(
        find.textContaining('SecretException'),
        findsOneWidget,
        reason:
            'Im Debug-Betrieb bleiben die Details sichtbar - sonst wäre '
            'die Fehlersuche unmöglich.',
      );
    });

    testWidgets('auch ohne Details nutzbar', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: AppFehlerWidget(zeigeDetails: false)),
      );
      await tester.pump();

      expect(
        find.text(L10n.tWithoutContext('common.errorRetry')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
