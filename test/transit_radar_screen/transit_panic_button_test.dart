// Der Panik-/Pause-Knopf des Transit-Radars (Punkt 1 der Härtung
// "Transit-Schutz").
//
// DER BEFUND: Wer sich bedrängt fühlt, braucht KEINEN Dialog: EIN
// Tipp muss reichen, um unsichtbar zu werden und niemanden mehr zu
// sehen. Bisher führte das nur über die kleine Start/Stop-Taste und
// einen weit entfernten Sichtbarkeits-Schalter.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Knopf ist prominent auf dem Radar-Bildschirm (groß,
//     beschriftet, Screenreader: "Transit pausieren"),
//   * EIN Tipp stoppt Radar/Scan/Beacon UND schaltet die bestehende
//     Pausen-Logik (paused == hidden) ein - ohne Rückfrage,
//   * der Hinweis "Transit ist aus - du wirst nicht gesehen und
//     siehst niemanden." bleibt sichtbar stehen,
//   * "Transit an" dreht beides genauso einfach zurück,
//   * ohne Selbst-Angaben führt das Einschalten in die bekannte
//     Merkmalsauswahl (die Pflicht vor dem Start bleibt bestehen).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Präfix, weil supabase_flutter ein eigenes LocalStorage mitbringt.
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/providers/settings/settings_provider.dart';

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
    server.rpcAufrufe.clear();
    mockKeystore();
  });

  /// Lässt den Tipp ankommen: Anzeige steht, und die entprellte
  /// Ui-Prefs-Spiegelung (1,5 s Timer) läuft ab, bevor der Test endet.
  Future<void> tippenUndWarten(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Das Ende: SnackBar abgelaufen, kein hängender Timer mehr.
  Future<void> ausklingen(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 7));
  }

  group('Der Panik-/Pause-Knopf', () {
    testWidgets(
      'ist prominent da und für den Screenreader "Transit pausieren"',
      (tester) async {
        final transit = FakeTransit();
        final container = transitRadarScreenContainer(transit: transit);
        final router = transitRadarScreenRouter();
        await aufbauen(tester, container, router);
        final semantics = tester.ensureSemantics();

        final knopf = find.byKey(const Key('transit_panic_button'));
        expect(knopf, findsOneWidget);
        // KLAR BESCHRIFTET: der sichtbare Text.
        expect(find.text('Transit aus'), findsOneWidget);
        // Screenreader: "Transit pausieren" (bewusst anders als der
        // Knopf-Text - die Aktion, nicht das Label).
        expect(find.bySemanticsLabel('Transit pausieren'), findsOneWidget);
        semantics.dispose();
        await ausklingen(tester);
      },
    );

    testWidgets('EIN Tipp stoppt Transit und pausiert - ohne Rückfrage', (
      tester,
    ) async {
      final transit = FakeTransit();
      final container = transitRadarScreenContainer(transit: transit);
      final router = transitRadarScreenRouter();
      await aufbauen(tester, container, router);

      await tester.tap(find.byKey(const Key('transit_panic_button')));
      await tippenUndWarten(tester);

      expect(
        transit.stops,
        greaterThanOrEqualTo(1),
        reason: 'Radar/Scan/Beacon stoppen mit einem Tipp.',
      );
      expect(
        container.read(settingsProvider).paused,
        isTrue,
        reason:
            'Der Knopf schaltet die BESTEHENDE Pausen-Logik '
            '(paused == hidden) - kein zweites System.',
      );
      expect(
        find.byType(AlertDialog),
        findsNothing,
        reason: 'Ein Panik-Knopf, der nachfragt, ist keiner.',
      );
      // Der Hinweis bleibt sichtbar (Banner), nicht nur eine Meldung,
      // die wegfliegt.
      expect(
        find.text(
          'Transit ist aus - du wirst nicht gesehen und siehst niemanden.',
        ),
        findsWidgets,
      );
      // Der Knopf kehrt sich um - und der Screenreader mit.
      expect(find.text('Transit an'), findsOneWidget);
      final semantics = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel('Transit wieder einschalten'),
        findsOneWidget,
      );
      semantics.dispose();
      await ausklingen(tester);
    });

    testWidgets('Transit an ist genauso einfach', (tester) async {
      final transit = FakeTransit()..setSelfTags(<String>['haar']);
      final container = transitRadarScreenContainer(transit: transit);
      final router = transitRadarScreenRouter();
      await aufbauen(tester, container, router);

      await tester.tap(find.byKey(const Key('transit_panic_button')));
      await tippenUndWarten(tester);
      expect(container.read(settingsProvider).paused, isTrue);

      await tester.tap(find.byKey(const Key('transit_panic_button')));
      await tippenUndWarten(tester);

      expect(
        container.read(settingsProvider).paused,
        isFalse,
        reason: 'Die Pause ist aufgehoben (dieselbe Steuerung wie vorher).',
      );
      expect(
        transit.starts,
        greaterThanOrEqualTo(1),
        reason: 'Das Radar startet wieder - ein Tipp genügt.',
      );
      expect(find.text('Transit aus'), findsOneWidget);
      await ausklingen(tester);
    });

    testWidgets(
      'ohne Selbst-Angaben führt das Einschalten in die Merkmalsauswahl',
      (tester) async {
        final transit = FakeTransit();
        final container = transitRadarScreenContainer(transit: transit);
        final router = transitRadarScreenRouter();
        await aufbauen(tester, container, router);

        await tester.tap(find.byKey(const Key('transit_panic_button')));
        await tippenUndWarten(tester);

        await tester.tap(find.byKey(const Key('transit_panic_button')));
        await tippenUndWarten(tester);

        // Die Pflicht-Angabe vor dem Start bleibt bestehen: das Blatt
        // zur Selbstbeschreibung kommt wie beim normalen Start.
        expect(find.text('Haarfarbe'), findsWidgets);
        await ausklingen(tester);
      },
    );
  });
}
