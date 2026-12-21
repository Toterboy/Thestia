// Die Ortsangabe des Transit-Radars ("Wo bist du gerade?").
//
// DER WEG: Die Tests wandern aus transit_radar_screen_test.dart heraus
// - die Datei war über die Grenze von 1000 Zeilen gewachsen (siehe
// test/technical/code_datei_groessen_test.dart).
//
// NUTZERRUECKMELDUNG 21.12.2026 (Punkt 3): "prüfen ob die Eingabe
// überhaupt ankommt/gespeichert/angezeigt wird (Nutzero war unsicher)".
//
// WAS HIER GEPRÜFT WIRD:
//   * die Art des Ortes (Chip) und der freie Text landen im Zustand,
//   * der Text bleibt beim An- und Ausschalten IM Feld stehen
//     (BEFUND: ohne Controller verschwand er bei jedem Zustandswechsel,
//     weil bedingte Abschnitte darüber die Kinderliste verschoben),
//   * beim Zuwinken geht die Ortsangabe an die andere Person mit.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Präfix, weil supabase_flutter ein eigenes LocalStorage mitbringt.
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;
import 'package:thestia/models/transit/transit_models.dart';
import 'package:thestia/providers/transit/transit_provider.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

import 'hilfen.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    server = FakeSupabaseServer(userId: 'ich');
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
      authOptions: const supabase.FlutterAuthClientOptions(
        detectSessionInUri: false,
        persistSession: false,
        autoRefreshToken: false,
      ),
    );
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    server.rpcAntworten['list_my_soft_pings'] = <dynamic>[];
    server.schreibvorgaenge.clear();
    mockKeystore();
  });

  group('Die Ortsangabe', () {
    testWidgets('der Ort wird uebernommen - er wird nicht ermittelt', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final transit = FakeTransit();
      final container = transitRadarScreenContainer(transit: transit);
      addTearDown(container.dispose);
      final router = transitRadarScreenRouter();
      addTearDown(router.dispose);

      await aufbauen(tester, container, router);

      // Die Art des Ortes wird als Chip gewählt.
      await tester.ensureVisible(find.text('Zug'));
      await tester.pump();
      await tester.tap(find.text('Zug'));
      await tester.pump();

      expect(container.read(transitProvider).placeKind, 'zug');

      // Und der Ort selbst wird frei getextet.
      final feld = find.byKey(const Key('transit.placeText'));
      await tester.ensureVisible(feld);
      await tester.pump();
      await tester.enterText(feld, 'Wagen 3');
      await tester.pump();

      expect(container.read(transitProvider).placeText, 'Wagen 3');
      // Der Datenschutz-Hinweis steht daneben - der Ort ist eine
      // Selbstauskunft, keine Ortung.
      expect(find.textContaining('selbst'), findsWidgets);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Rundlauf: die Eingabe bleibt stehen und geht mit', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final transit = FakeTransit()
        ..kandidaten = const [
          TransitCandidate(
            id: 'kandidat-1',
            tags: ['hemd'],
            selfTags: ['schal'],
            name: 'Mira',
            placeText: 'Halle 2',
          ),
        ];
      final container = transitRadarScreenContainer(transit: transit);
      addTearDown(container.dispose);
      final router = transitRadarScreenRouter();
      addTearDown(router.dispose);

      await aufbauen(tester, container, router);

      // 1) Art und Text eingeben.
      await tester.ensureVisible(find.text('Zug'));
      await tester.pump();
      await tester.tap(find.text('Zug'));
      await tester.pump();
      final feld = find.byKey(const Key('transit.placeText'));
      await tester.ensureVisible(feld);
      await tester.pump();
      await tester.enterText(feld, 'Wagen 3');
      await tester.pump();
      expect(container.read(transitProvider).placeText, 'Wagen 3');

      // 2) Zustandswechsel (Radar AN): der Text muss IM Feld stehen
      //    bleiben. BEFUND: ohne Controller verschwand der Text, sobald
      //    das Radar anging - bedingte Abschnitte über dem Feld
      //    verschoben die Kinderliste und bauten das Feld neu.
      await startTippen(tester);
      await merkmaleWaehlen(tester, ['Haarfarbe', 'Haarlänge']);
      await sendenTippen(tester);
      expect(container.read(transitProvider).active, isTrue);
      expect(
        find.text('Wagen 3'),
        findsOneWidget,
        reason:
            'Der getippte Ort darf beim Einschalten nicht aus dem '
            'Feld verschwinden.',
      );
      expect(container.read(transitProvider).placeText, 'Wagen 3');

      // 3) Und beim Ausschalten ebenso wenig (zweiter Zustandswechsel).
      await tester.ensureVisible(find.byKey(const Key('transit_panic_button')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('transit_panic_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Wagen 3'), findsOneWidget);
      expect(container.read(transitProvider).placeText, 'Wagen 3');

      // 4) Beim Zuwinken geht die Ortsangabe an die Person mit.
      await tester.ensureVisible(find.byKey(const Key('transit_panic_button')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('transit_panic_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await knopfTippen(tester, 'Blicke getauscht');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await merkmaleWaehlen(tester, ['Haarfarbe', 'Haarlänge']);
      await sendenTippen(tester);
      await knopfTippen(tester, 'Zuwinken');
      await warteAufText(tester, 'Zugewinkt');

      expect(
        transit.letzteOrtsText,
        'Wagen 3',
        reason: 'Die Ortsangabe muss mit dem Zuwinken gesendet werden.',
      );
      expect(transit.letzteOrtsArt, 'zug');

      await tester.pumpWidget(const SizedBox());
    });
  });
}
