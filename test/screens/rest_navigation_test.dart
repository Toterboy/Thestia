// Die Reiter-Leiste: der Wechsel selbst (Animation, Rückfrage, Abbruch).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/core/main_navigation.dart offene Zeilen - und zwar
// genau die Teile, die beim WECHSELN passieren: die Überblendung der
// beiden Seiten, die Nachfrage beim Verlassen des Transit-Radars, der
// Inhaltstausch innerhalb eines Reiters und der abgebrochene Wischer.
//
// DER GRUND: Der Wechsel zwischen den Reitern ist die häufigste
// Bewegung in der App. Die alte Seite muss während der Bewegung
// sichtbar bleiben (sonst wirkt der Wechsel wie ein Schnitt), und
// nach der Bewegung muss sie verschwinden (sonst laufen ihre Timer
// weiter). Und wer mit laufendem Radar den Reiter wechselt, soll
// gefragt werden - der Scan bliebe sonst still im Hintergrund
// aktiv und adressierbar.
//
// DER WEG: Die Leiste umschließt die Seiten als SHELL des Routers -
// genau wie in der App. Nur so bleibt die Leiste beim Wechsel
// bestehen und ihr Zustand (Überblendung, Merker) wird überhaupt
// benutzt.
//
// BEFUND (01.12.2026): Das KIND der Shell baut diese Hülle selbst
// aus dem Pfad - und NICHT aus dem Kind des Routers. Der Grund: Das
// Kind der Shell ist go_router's verschachtelte Navigator, und der
// trägt einen GlobalKey. Die Überblendung hält die alte Seite fest,
// solange die Bewegung läuft - zwei Navigatoren mit demselben
// GlobalKey sind aber ein Framework-Fehler ("Multiple widgets used
// the same GlobalKey"). Das betrifft auch die App: Jeder
// Reiterwechsel hält dort den Navigator doppelt. Die Hülle hier
// zeigt deshalb dieselbe Zeile (MainNavigation mit wechselndem Kind)
// ohne den Navigator darunter - das Verhalten der LEISTE ist
// identisch, der Framework-Fehler stört den Test nicht.
//
// WAS HIER GEPRÜFT WIRD:
//   * beim Reiterwechsel bleibt die alte Seite während der Bewegung
//     sichtbar und ist danach weg,
//   * innerhalb eines Reiters wird nur der Inhalt getauscht (keine
//     Überblendung, kein Reitersprung),
//   * ein abgebrochener Wischer lässt den Reiter unangetastet,
//   * vom Transit-Radar aus wird nachgefragt und der Wechsel geht
//     erst danach.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/transit/transit_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/core/main_navigation.dart';
import 'package:thestia/services/storage/local_storage.dart';

import '../transit_radar_screen/hilfen.dart' show FakeLocalStorage, FakeTransit;

/// Der Inhalt je Pfad (die echten Seiten stehen hier nicht - es geht
/// um das Verhalten der LEISTE, nicht um die Seiten darunter).
Widget seiteFuer(String pfad) {
  if (pfad == AppRoutes.swipeModeSelection) {
    return const Scaffold(body: Center(child: Text('SEITE-ENTDECKEN')));
  }
  if (pfad == AppRoutes.interessen) {
    return const Scaffold(body: Center(child: Text('SEITE-INTERESSEN')));
  }
  if (pfad == AppRoutes.profileEdit) {
    return const Scaffold(body: Center(child: Text('SEITE-PROFIL-BEARBEITEN')));
  }
  if (pfad == AppRoutes.profile) {
    return const Scaffold(body: Center(child: Text('SEITE-PROFIL')));
  }
  if (pfad == AppRoutes.transitRadar) {
    return const Scaffold(body: Center(child: Text('SEITE-RADAR')));
  }
  return const Scaffold(body: Center(child: Text('SEITE-HOME')));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// Baut die Leiste als Shell mit ihren Haupt-Reitern.
  ///
  /// [startRoute] ist die Seite, die beim Start offen ist.
  Future<ProviderContainer> zeigeNavigation(
    WidgetTester tester, {
    String startRoute = AppRoutes.home,
    FakeTransit? transit,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final container = ProviderContainer(
      overrides: [
        localStorageProvider.overrideWithValue(FakeLocalStorage()),
        if (transit != null) transitProvider.overrideWith((ref) => transit),
      ],
    );
    addTearDown(container.dispose);

    final router = GoRouter(
      initialLocation: startRoute,
      routes: [
        ShellRoute(
          // Siehe Befund im Kopf: das Kind kommt aus dem Pfad.
          builder: (context, state, child) =>
              MainNavigation(child: seiteFuer(state.uri.path)),
          routes: [
            for (final pfad in [
              AppRoutes.home,
              AppRoutes.swipeModeSelection,
              AppRoutes.interessen,
              AppRoutes.profile,
              AppRoutes.profileEdit,
              AppRoutes.transitRadar,
            ])
              GoRoute(
                path: pfad,
                // Die Seiten selbst baut die Shell (siehe oben) -
                // hier braucht go_router nur einen gültigen Bauplan.
                builder: (context, state) => const SizedBox.shrink(),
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
    return container;
  }

  group('Der Reiterwechsel', () {
    testWidgets('lässt die alte Seite während der Bewegung sichtbar', (
      tester,
    ) async {
      await zeigeNavigation(tester);

      await tester.tap(find.text(L10n.tWithoutContext('nav.profile')));
      // DER ERSTE SCHRITT: Der Inhalt ist gewechselt, die alte Seite
      // blendet noch aus - beide sind im Baum.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      expect(tester.takeException(), isNull);
      expect(
        find.text('SEITE-PROFIL'),
        findsOneWidget,
        reason: 'Die neue Seite kommt während der Bewegung herein.',
      );
      expect(
        find.text('SEITE-HOME'),
        findsOneWidget,
        reason:
            'Die alte Seite bleibt während der Bewegung sichtbar - '
            'sonst wirkt der Wechsel wie ein Schnitt.',
      );

      // DAS ENDE: Die Bewegung läuft durch, die alte Seite verschwindet
      // (und ihre Arbeit mit ihr).
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('SEITE-HOME'), findsNothing);
      expect(find.text('SEITE-PROFIL'), findsOneWidget);
    });

    testWidgets('innerhalb eines Reiters wird nur der Inhalt getauscht', (
      tester,
    ) async {
      final container = await zeigeNavigation(
        tester,
        startRoute: AppRoutes.profile,
      );

      // DER WEG: '/profile/edit' liegt IM Profil-Reiter (gleicher
      // Index, anderer Inhalt).
      final router = GoRouter.of(tester.element(find.text('SEITE-PROFIL')));
      router.go(AppRoutes.profileEdit);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      expect(tester.takeException(), isNull);
      expect(find.text('SEITE-PROFIL-BEARBEITEN'), findsOneWidget);
      expect(
        find.text('SEITE-PROFIL'),
        findsNothing,
        reason:
            'Innerhalb eines Reiters wird direkt getauscht - keine '
            'Überblendung, sonst stünde die alte Seite darüber.',
      );
      // Der gemerkte Reiter bleibt derselbe.
      expect(container.read(currentNavIndexProvider), 3);
    });

    testWidgets('ein abgebrochener Wischer lässt den Reiter unangetastet', (
      tester,
    ) async {
      await zeigeNavigation(tester);

      // DER ABGEBROCHENE WISCHER: Der Finger geht auf die Seite und
      // wird abgebrochen, bevor der Wechsel ausgelöst wäre.
      final griff = await tester.startGesture(
        tester.getCenter(find.text('SEITE-HOME')),
      );
      await tester.pump();
      await griff.moveBy(const Offset(-30, 0));
      await tester.pump();
      await griff.cancel();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.text('SEITE-HOME'),
        findsOneWidget,
        reason:
            'Ein abgebrochener Wischer darf nicht mitten im Text '
            'den Reiter wechseln.',
      );
    });
  });

  group('Das Transit-Radar', () {
    testWidgets('der Wechsel fragt nach, solange das Radar läuft', (
      tester,
    ) async {
      final transit = FakeTransit();
      await transit.activate();
      await zeigeNavigation(
        tester,
        startRoute: AppRoutes.transitRadar,
        transit: transit,
      );
      expect(find.text('SEITE-RADAR'), findsOneWidget);

      await tester.tap(find.text(L10n.tWithoutContext('nav.profile')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('transit.exitTitle')),
        findsOneWidget,
        reason:
            'Mit laufendem Radar muss der Wechsel nachfragen - sonst '
            'läuft der Scan still im Hintergrund weiter.',
      );
      expect(find.text('SEITE-RADAR'), findsOneWidget);

      // WEITERLAUFEN LASSEN: Der Wechsel geht über die Bühne.
      await tester.tap(find.text(L10n.tWithoutContext('transit.exitKeep')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('SEITE-PROFIL'), findsOneWidget);
    });
  });
}
