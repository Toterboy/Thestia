// DOCK: die Pille gleitet während des Wischens mit (NUTZERWUNSCH
// 19.12.2026).
//
// DER BEFUND: "Wenn man zwischen den vier Reitern swiped soll unten in
// der Reiterleiste es sich auch gleich mitverschieben und nicht 'neu
// aufploppen'. Auch wenn man zwischen zwei screens ist, soll das
// unten sichtbar sein. Es soll leicht leuchten/heller hervorgehoben
// sein, wo man gerade ist."
//
// WAS HIER GEPRÜFT WIRD:
//   * mit Übergangswert steht die Pille MITTIG ZWISCHEN zwei Reitern
//     (gemessen an den Slot-Mitten - nicht "sieht gut aus"),
//   * ohne Übergangswert bleibt alles wie gehabt (alle anderen
//     Nutzungen sind unverändert),
//   * die Pille trägt den weichen Schein des aktiven Reiters.
//
// Der Übergangswert selbst kommt beim Wischen aus _TabSwipe
// (lib/screens/core/main_navigation.dart) - die Messung am Wert
// selbst prüft test/screens/dock_wischen_lage_test.dart.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/widgets/chat/dock_tab_bar.dart';

/// Die Reiter der Leiste (wie im Dock der App).
List<DockTab> _tabs() => const [
  DockTab(route: '/a', icon: Icons.newspaper, labelKey: 'nav.home'),
  DockTab(route: '/b', icon: Icons.favorite, labelKey: 'nav.discover'),
  DockTab(route: '/c', icon: Icons.people, labelKey: 'nav.interests'),
  DockTab(route: '/d', icon: Icons.person, labelKey: 'nav.profile'),
];

/// Die x-Mitte eines Reiter-Slots (vier feste Slots, siehe
/// DockTabBar).
double _slotMitte(Size flaeche, int i) => flaeche.width * (i + 0.5) / 4;

/// Die Pille (sie trägt ihren festen Schlüssel).
Finder _pille() => find.byKey(const ValueKey<String>('dock-pille'));

void main() {
  /// Baut die Leiste in einer festen Breite.
  Future<Size> baueLeiste(
    WidgetTester tester, {
    ValueNotifier<double>? lage,
    int index = 0,
  }) async {
    const flaeche = Size(400, 120);
    await tester.binding.setSurfaceSize(flaeche);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 400,
              child: DockTabBar(
                index: index,
                tabs: _tabs(),
                lage: lage,
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return flaeche;
  }

  group('Der Übergangswert', () {
    testWidgets('die Pille steht auf dem Reiter', (tester) async {
      final lage = ValueNotifier<double>(0);
      final flaeche = await baueLeiste(tester, lage: lage);

      final mitte = tester.getCenter(_pille()).dx;
      expect(
        mitte,
        closeTo(_slotMitte(flaeche, 0), 0.5),
        reason: 'Bei 0.0 gehört die Pille in den ersten Reiter.',
      );
    });

    testWidgets('die Pille gleitet MITTIG zwischen zwei Reitern', (
      tester,
    ) async {
      // NUTZERWUNSCH (19.12.2026): "Auch wenn man zwischen zwei
      // screens ist, soll das unten sichtbar sein" - die Pille liegt
      // dann HALBWEGS zwischen den Reitern und ploppt nicht erst am
      // Ziel neu auf.
      final lage = ValueNotifier<double>(0);
      final flaeche = await baueLeiste(tester, lage: lage);

      lage.value = 0.5;
      await tester.pumpAndSettle();

      final mitte = tester.getCenter(_pille()).dx;
      final zwischens = (_slotMitte(flaeche, 0) + _slotMitte(flaeche, 1)) / 2;
      expect(
        mitte,
        closeTo(zwischens, 0.5),
        reason:
            'Bei 0.5 muss die Pille GENAU zwischen dem ersten und '
            'zweiten Reiter sitzen - gemessen an den Slot-Mitten.',
      );
    });

    testWidgets('jeder Zwischenwert landet an derselben Stelle', (
      tester,
    ) async {
      // Die Interpolation ist linear zum Finger: 0.25 ist ein
      // Viertel, 1.75 drei Viertel zwischen zweitem und drittem
      // Reiter.
      final lage = ValueNotifier<double>(0);
      final flaeche = await baueLeiste(tester, lage: lage);

      lage.value = 0.25;
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(_pille()).dx,
        closeTo((_slotMitte(flaeche, 0) * 3 + _slotMitte(flaeche, 1)) / 4, 0.5),
      );

      lage.value = 1.75;
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(_pille()).dx,
        closeTo((_slotMitte(flaeche, 1) + _slotMitte(flaeche, 2) * 3) / 4, 0.5),
      );
    });
  });

  group('Die anderen Nutzungen', () {
    testWidgets('ohne Übergangswert steht die Pille auf dem Index', (
      tester,
    ) async {
      // DockTabBar ohne [lage] (z. B. die Vorschau-Tests) bleibt
      // unverändert: die Pille sitzt auf dem angegebenen Reiter.
      final flaeche = await baueLeiste(tester, index: 2);

      expect(
        tester.getCenter(_pille()).dx,
        closeTo(_slotMitte(flaeche, 2), 0.5),
      );
    });

    testWidgets('jeder Reiter trägt Symbol UND Beschriftung', (tester) async {
      await baueLeiste(tester);

      // NUTZERWUNSCH (30.10.2026): die Beschriftung steht IMMER da.
      for (final key in [
        'nav.home',
        'nav.discover',
        'nav.interests',
        'nav.profile',
      ]) {
        expect(
          find.text(L10n.tWithoutContext(key)),
          findsOneWidget,
          reason: 'Der Reiter "$key" trägt seine Beschriftung.',
        );
      }
    });
  });

  group('Das Leuchten', () {
    testWidgets('die Pille trägt den weichen Schein', (tester) async {
      // NUTZERWUNSCH (19.12.2026): "Es soll leicht leuchten/heller
      // hervorgehoben sein, wo man gerade ist." Die Pille bekommt
      // dafür zwei weiche Schatten in der Primärfarbe.
      await baueLeiste(tester, index: 1);

      final pille = tester.widget<DecoratedBox>(_pille());
      final schmuck = pille.decoration as BoxDecoration;
      expect(
        schmuck.boxShadow,
        hasLength(2),
        reason: 'Ein enger Schatten trägt, ein weiterer leuchtet.',
      );
      for (final schatten in schmuck.boxShadow!) {
        expect(
          schatten.color.a,
          greaterThan(0),
          reason: 'Der Schein muss sichtbar sein - nicht transparent.',
        );
        expect(
          schatten.blurRadius,
          greaterThan(0),
          reason: 'Ein harter Schatten leuchtet nicht.',
        );
      }
    });
  });
}
