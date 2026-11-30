// Die Fehlermeldungen und Knöpfe des Transit-Funkens (30.11.2026).
//
// ANLASS (30.11.2026): Die Coverage-Messung zeigte für
// lib/screens/swipe/parts/transitradarfunke.dart 57 offene Zeilen. Die
// geprüften Wege (Treffer, bestehender Funke, kein Gerät, fehlender
// Token) stehen in transit_radar_screen_test.dart - offen sind:
//   * ein zu alter Server (die App muss das sagen, nicht "Senden
//     fehlgeschlagen"),
//   * ein NEUER Fehlercode, den die App noch nicht kennt (er muss im
//     Hinweis stehen - sonst ist die Meldung wertlos),
//   * die beiden Knöpfe im Treffer-Dialog ("Später" und "Funken
//     öffnen").
//
// WAS HIER GEPRÜFT WIRD:
//   * ein zu alter Server bekommt eine eigene, verständliche Meldung,
//   * ein unbekannter Fehlercode wird mitgeliefert (nicht verschluckt),
//   * "Funken öffnen" führt wirklich in die Funkenliste,
//   * "Später" schließt nur den Dialog (der Radar bleibt da).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/transit/transit_models.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'hilfen.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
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
    SharedPreferences.setMockInitialValues(<String, Object>{});
    server.rpcAntworten['list_my_soft_pings'] = <dynamic>[];
    server.rpcAntworten.remove('accept_soft_ping');
    server.schreibvorgaenge.clear();
    mockKeystore();
  });

  /// Baut den Radar, startet ihn und öffnet den "Blicke getauscht"-Weg.
  Future<FakeTransit> funke(
    WidgetTester tester, {
    required FakeTransit transit,
  }) async {
    final container = transitRadarScreenContainer(transit: transit);
    addTearDown(container.dispose);
    final router = transitRadarScreenRouter();
    addTearDown(router.dispose);

    await aufbauen(tester, container, router);
    await startTippen(tester);
    await merkmaleWaehlen(tester, <String>['Haarfarbe', 'Haarlänge']);
    await sendenTippen(tester);
    await knopfTippen(tester, 'Blicke getauscht');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await merkmaleWaehlen(tester, <String>['Haarfarbe', 'Haarlänge']);
    await sendenTippen(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return transit;
  }

  group('Die Fehlermeldungen', () {
    testWidgets('ein zu alter Server sagt, was fehlt', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final transit = FakeTransit()
        ..sparkErgebnis = null
        ..sendFehler = 'transit_server_too_old';
      await funke(tester, transit: transit);

      expect(tester.takeException(), isNull);
      await warteAufText(tester, L10n.tWithoutContext('transit.serverTooOld'));
      expect(
        find.text(L10n.tWithoutContext('transit.serverTooOld')),
        findsOneWidget,
        reason:
            'Ein zu alter Server ist eine konkrete Ursache - die darf '
            'nicht in der generischen Meldung verschwinden.',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ein unbekannter Fehler bleibt sichtbar', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const neuerCode = 'server_neuer_fehler_2026';
      final transit = FakeTransit()
        ..sparkErgebnis = null
        ..sendFehler = neuerCode;
      await funke(tester, transit: transit);

      expect(tester.takeException(), isNull);
      // DER WEG: Die App kennt den Code noch nicht - dann muss er im
      // Hinweis stehen. Ohne ihn ist die Meldung "Senden fehlgeschlagen"
      // für den Support wertlos.
      await warteAufText(
        tester,
        '${L10n.tWithoutContext('transit.sendFailed')} ($neuerCode)',
      );
      expect(
        find.textContaining(neuerCode),
        findsWidgets,
        reason: 'Ein neuer Serverfehler darf nicht verschluckt werden.',
      );

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Die Knöpfe im Treffer-Dialog', () {
    testWidgets('"Funken öffnen" führt in die Funkenliste', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final transit = FakeTransit()
        ..sparkErgebnis = const TransitSparkResult(
          matched: true,
          partnerId: 'partner-1',
        );
      await funke(tester, transit: transit);

      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text(L10n.tWithoutContext('transit.openSparks')));
      await tester.pumpAndSettle();

      expect(
        find.text('Funken-Liste'),
        findsOneWidget,
        reason:
            'Der Knopf verspricht die Funkenliste - dann muss er auch '
            'dorthin führen.',
      );
    });

    testWidgets('"Später" schließt nur den Dialog', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final transit = FakeTransit()
        ..sparkErgebnis = const TransitSparkResult(
          matched: true,
          partnerId: 'partner-1',
        );
      await funke(tester, transit: transit);

      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text(L10n.tWithoutContext('transit.later')));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.text('Funken-Liste'),
        findsNothing,
        reason: 'Wer "Später" wählt, bleibt auf dem Radar.',
      );
    });
  });
}
