// Der Schutzschild für den App-Switcher (Sicherheits-Check Punkt 6).
//
// WAS HIER GEPRÜFT WIRD:
//   * beim Verlassen der App (iOS) liegt ein neutraler Schild über dem
//     Inhalt - der App-Switcher zeigt nicht mehr Chats und Namen,
//   * beim Zurückkommen verschwindet der Schild,
//   * ohne den Schutz (andere Plattformen) bleibt alles unverändert,
//   * die Plattformregel greift nur auf iOS (nicht Web).
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/widgets/common/hintergrund_schutz.dart';

void main() {
  const schild = Key('hintergrund_schutz');

  Future<void> zeigeApp(WidgetTester tester, {bool? aktiv}) async {
    await tester.pumpWidget(
      HintergrundSchutz(
        aktiv: aktiv,
        child: const MaterialApp(home: Text('Chat-Inhalt')),
      ),
    );
    await tester.pump();
  }

  /// Schickt einen Lebenszyklus-Wechsel an alle Beobachter.
  void lebenszyklus(WidgetTester tester, AppLifecycleState zustand) {
    tester.binding.handleAppLifecycleStateChanged(zustand);
  }

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  group('der Schutzschild', () {
    testWidgets('liegt beim Verlassen über dem Inhalt', (tester) async {
      await zeigeApp(tester, aktiv: true);
      expect(find.byKey(schild), findsNothing, reason: 'Start: kein Schild.');

      lebenszyklus(tester, AppLifecycleState.inactive);
      await tester.pump();
      expect(
        find.byKey(schild),
        findsOneWidget,
        reason:
            'Beim Verlassen beginnt der App-Switcher - ab hier deckt der '
            'Schild alles ab (sonst sind Chats und Namen sichtbar).',
      );

      lebenszyklus(tester, AppLifecycleState.paused);
      await tester.pump();
      expect(find.byKey(schild), findsOneWidget);

      lebenszyklus(tester, AppLifecycleState.resumed);
      await tester.pump();
      expect(
        find.byKey(schild),
        findsNothing,
        reason: 'Zurück in der App liegt nichts mehr über dem Inhalt.',
      );
    });

    testWidgets('deckt auch den Hintergrund-Zustand ab', (tester) async {
      await zeigeApp(tester, aktiv: true);

      // GÜLTIGE REIHENFOLGE: resumed -> inactive -> hidden -> paused.
      lebenszyklus(tester, AppLifecycleState.inactive);
      lebenszyklus(tester, AppLifecycleState.hidden);
      await tester.pump();
      expect(find.byKey(schild), findsOneWidget);

      lebenszyklus(tester, AppLifecycleState.resumed);
      await tester.pump();
    });

    testWidgets('bleibt ohne Schutz unverändert (Android)', (tester) async {
      await zeigeApp(tester, aktiv: false);

      lebenszyklus(tester, AppLifecycleState.inactive);
      lebenszyklus(tester, AppLifecycleState.paused);
      await tester.pump();
      expect(
        find.byKey(schild),
        findsNothing,
        reason:
            'Andere Plattformen bleiben wie sie sind (Android hat eigene '
            'Mittel und wurde bewusst nicht umgestellt).',
      );

      lebenszyklus(tester, AppLifecycleState.resumed);
      await tester.pump();
    });

    testWidgets('der Schild bleibt über dem Inhalt liegen', (tester) async {
      await zeigeApp(tester, aktiv: true);

      lebenszyklus(tester, AppLifecycleState.inactive);
      lebenszyklus(tester, AppLifecycleState.paused);
      await tester.pump();

      // DER INHALT IST NOCH DA (die App lebt weiter) - aber der Schild
      // liegt darüber und ist völlig undurchsichtig.
      expect(find.text('Chat-Inhalt'), findsOneWidget);
      final box = tester.widget<ColoredBox>(
        find.descendant(
          of: find.byKey(schild),
          matching: find.byType(ColoredBox),
        ),
      );
      expect(
        box.color,
        const Color(0xFF101010),
        reason: 'Der Schild ist undurchsichtig und neutral.',
      );

      lebenszyklus(tester, AppLifecycleState.resumed);
      await tester.pump();
    });
  });

  group('die Plattformregel', () {
    test('gilt nur auf iOS und nicht im Web', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(HintergrundSchutz.standardmaessigAktiv(), isFalse);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(HintergrundSchutz.standardmaessigAktiv(), isTrue);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(HintergrundSchutz.standardmaessigAktiv(), isFalse);
    });
  });
}
