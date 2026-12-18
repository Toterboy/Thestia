// REITERLEISTE BEIM WISCHEN: der Übergangswert wandert mit dem Finger
// (NUTZERWUNSCH 19.12.2026).
//
// DER BEFUND: "Wenn man zwischen den vier Reitern swiped soll unten in
// der Reiterleiste es sich auch gleich mitverschieben und nicht 'neu
// aufploppen'. Auch wenn man zwischen zwei screens ist, soll das
// unten sichtbar sein."
//
// WAS HIER GEPRÜFT WIRD (am Wert gemessen, nicht "sieht gut aus"):
//   * MITTEN im Wischen liegt der Übergangswert der Leiste zwischen
//     0 und 1 (die Pille also zwischen den Reitern - sie ploppt nicht
//     erst am Ziel neu auf), und zwar am Finger (die Hälfte des Weges
//     ist die Hälfte des Wertes),
//   * während des Wischens bleibt die Pille sichtbar,
//   * nach dem Einrasten steht der Wert auf dem Ziel-Reiter,
//   * auch ein TIPP lässt die Hervorhebung gleiten (statt zu springen).
//
// Der Aufbau ist derselbe wie in main_navigation_wischen_test (eine
// ShellRoute wie in der Produktion).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/core/main_navigation.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/chat/dock_tab_bar.dart';

import '../support/router_harness.dart';

/// Die Seite eines Nachbar-Reiters für den Wisch-Übergang.
Widget _nachbarSeite(int index) => switch (index) {
  0 => const Scaffold(body: Center(child: Text('SEITE-HOME'))),
  1 => const Scaffold(body: Center(child: Text('SEITE-ENTDECKEN'))),
  2 => const Scaffold(body: Center(child: Text('SEITE-INTERESSEN'))),
  3 => const Scaffold(body: Center(child: Text('SEITE-PROFIL'))),
  _ => const SizedBox.shrink(),
};

void main() {
  /// Baut die Reiter-Leiste mit einem Router (wie in der Produktion).
  Future<void> zeigeNavigation(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(TestSpeicher()),
      ],
    );
    addTearDown(container.dispose);

    final router = GoRouter(
      initialLocation: AppRoutes.home,
      routes: [
        ShellRoute(
          builder: (context, state, child) =>
              MainNavigation(nachbarBuilder: _nachbarSeite, child: child),
          routes: [
            GoRoute(
              path: AppRoutes.home,
              builder: (context, state) =>
                  const Scaffold(body: Center(child: Text('SEITE-HOME'))),
            ),
            GoRoute(
              path: AppRoutes.swipeModeSelection,
              builder: (context, state) =>
                  const Scaffold(body: Center(child: Text('SEITE-ENTDECKEN'))),
            ),
            GoRoute(
              path: AppRoutes.interessen,
              builder: (context, state) =>
                  const Scaffold(body: Center(child: Text('SEITE-INTERESSEN'))),
            ),
            GoRoute(
              path: AppRoutes.profile,
              builder: (context, state) =>
                  const Scaffold(body: Center(child: Text('SEITE-PROFIL'))),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Der Übergangswert der Leiste (siehe DockTabBar.lage).
  double wert(WidgetTester tester) {
    final dock = tester.widget<DockTabBar>(find.byType(DockTabBar));
    expect(dock.lage, isNotNull, reason: 'Die Leiste bekommt den Wert.');
    return dock.lage!.value;
  }

  testWidgets('mitten im Wischen liegt die Hervorhebung ZWISCHEN den '
      'Reitern', (tester) async {
    await zeigeNavigation(tester);

    // HALBES ZIEHEN OHNE LOSLASSEN: die Hälfte des Weges ist die
    // Hälfte des Übergangswertes (NUTZERWUNSCH 19.12.2026: "es soll
    // unten in der Reiterleiste es sich auch gleich mitverschieben").
    final geste = await tester.startGesture(
      tester.getCenter(find.text('SEITE-HOME')),
    );
    await geste.moveBy(const Offset(-195, 0));
    await tester.pump();

    expect(
      wert(tester),
      closeTo(0.5, 0.02),
      reason:
          'Nach der Hälfte der Breite (195 von 390 px) gehört die '
          'Hervorhebung auf die Hälfte zwischen erstem und zweitem '
          'Reiter - nicht erst nach dem Einrasten.',
    );
    // UND SICHTBAR: zwischen den Screens bleibt die Leiste da (die
    // Pille liegt mittig unter dem Finger).
    expect(
      find.byKey(const ValueKey<String>('dock-pille')),
      findsOneWidget,
      reason:
          'Auch wenn man zwischen zwei screens ist, soll das unten '
          'sichtbar sein.',
    );

    // EINRASTEN: nach dem Loslassen steht der Wert auf dem Ziel.
    await geste.up();
    await tester.pumpAndSettle();
    expect(
      wert(tester),
      closeTo(1, 0.02),
      reason: 'Der zweite Reiter ist eingerastet.',
    );
  });

  testWidgets('ein kurzer Zurück-Wisch federt auf den alten Reiter', (
    tester,
  ) async {
    await zeigeNavigation(tester);

    // Unter der Einrast-Grenze: es wird nicht gewechselt - und der
    // Wert kehrt auf 0 zurück.
    final geste = await tester.startGesture(
      tester.getCenter(find.text('SEITE-HOME')),
    );
    await geste.moveBy(const Offset(-60, 0));
    await tester.pump();
    expect(wert(tester), greaterThan(0));

    await geste.up();
    await tester.pumpAndSettle();
    expect(
      wert(tester),
      closeTo(0, 0.02),
      reason: 'Nichts hat sich getan - die Hervorhebung bleibt.',
    );
  });

  testWidgets('ein TIPP lässt die Hervorhebung gleiten', (tester) async {
    await zeigeNavigation(tester);

    // NUTZERWUNSCH (19.12.2026): "nicht 'neu aufploppen'" - auch ein
    // TIPP gleitet: mitten in der Bewegung liegt der Wert zwischen
    // altem und neuem Reiter.
    await tester.tap(find.text(L10n.tWithoutContext('nav.interests')));
    // Der Wechsel baut sich (Frame 1), dann läuft die Bewegung
    // (Frame 2) - erst dann ist der Wert unterwegs.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    final unterwegs = wert(tester);
    expect(
      unterwegs,
      greaterThan(0),
      reason: 'Die Hervorhebung ist unterwegs - sie springt nicht.',
    );
    expect(
      unterwegs,
      lessThan(2),
      reason: '... aber noch nicht am dritten Reiter.',
    );

    await tester.pumpAndSettle();
    expect(wert(tester), closeTo(2, 0.02), reason: 'Am Ziel angelangt.');
  });
}
