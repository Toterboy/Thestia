// Der Panik-Knopf des Transit-Radars (Punkt 1 der Härtung
// "Transit-Schutz").
//
// NUTZERRUECKMELDUNG 21.12.2026: "Wenn ich 'Transit aus' drücke, wird
// mein Profil automatisch unsichtbar/pausiert - das ist ein Bug, das
// sollte nicht so sein." Und: "Zustands-Wirrwarr - nach 'Transit aus'
// erscheinen 'Radar aus' + 'Transit ist aus ...' (doppelt), beim
// Einschalten zwei Buttons."
//
// WAS HIER GEPRÜFT WIRD:
//   * KERN: EIN Tipp stoppt Radar/Scan/Beacon - die PROFIL-
//     SICHTBARKEIT bleibt unangetastet (in BEIDEN Richtungen: sichtbar
//     bleibt sichtbar, pausiert bleibt pausiert),
//   * kein Bestätigungs-Dialog, kein zweiter Hinweis (genau EIN
//     Status-Hinweis, der Zustand steht genau EINMAL),
//   * EIN Aktionsknopf: "Transit an" (aus) / "Transit aus" (an) -
//     kein zweites Knopfpaar mehr,
//   * "Transit an" startet wieder (mit vorhandenen Selbst-Angaben
//     direkt, sonst über die Merkmalsauswahl),
//   * Transit startet nie von selbst beim Öffnen.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Präfix, weil supabase_flutter ein eigenes LocalStorage mitbringt.
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/profile/profile_visibility.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/providers/transit/transit_provider.dart';
import 'package:thestia/widgets/transit_panic_button.dart';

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

  /// Das Ende: Meldungen abgelaufen, kein hängender Timer mehr.
  Future<void> ausklingen(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 7));
  }

  /// Baut den Bildschirm auf und startet Transit per Tipp auf "Transit
  /// an" (mit vorhandenen Selbst-Angaben - also ohne Rückfrage).
  Future<(FakeTransit, ProviderContainer)> mitLaufendemTransit(
    WidgetTester tester,
  ) async {
    final transit = FakeTransit()..setSelfTags(<String>['haar']);
    final container = transitRadarScreenContainer(transit: transit);
    final router = transitRadarScreenRouter();
    await aufbauen(tester, container, router);
    await tester.tap(find.byKey(const Key('transit_panic_button')));
    await tippenUndWarten(tester);
    return (transit, container);
  }

  group('Der Panik-Knopf', () {
    testWidgets('ist prominent da und für den Screenreader "Transit stoppen"', (
      tester,
    ) async {
      final transit = FakeTransit();
      final container = transitRadarScreenContainer(transit: transit);
      final router = transitRadarScreenRouter();
      await aufbauen(tester, container, router);
      final semantics = tester.ensureSemantics();

      final knopf = find.byKey(const Key('transit_panic_button'));
      expect(knopf, findsOneWidget);
      // KLAR BESCHRIFTET: der sichtbare Text sagt, was beim Tippen
      // passiert - Transit ist aus, also "Transit an".
      expect(find.text('Transit an'), findsOneWidget);
      // Screenreader: "Transit starten" (die Aktion).
      expect(find.bySemanticsLabel('Transit starten'), findsOneWidget);
      semantics.dispose();
      await ausklingen(tester);
    });

    testWidgets('Transit startet nie von selbst beim Öffnen', (tester) async {
      final transit = FakeTransit();
      final container = transitRadarScreenContainer(transit: transit);
      final router = transitRadarScreenRouter();
      await aufbauen(tester, container, router);

      expect(
        transit.starts,
        0,
        reason:
            'Radar/Beacon nur nach bewusstem Start - beim Öffnen darf '
            'nichts anlaufen.',
      );
      expect(container.read(transitProvider).active, isFalse);
      await ausklingen(tester);
    });

    testWidgets(
      'KERN: EIN Tipp stoppt Transit - die Sichtbarkeit bleibt unangetastet',
      (tester) async {
        final (transit, container) = await mitLaufendemTransit(tester);
        expect(
          container.read(settingsProvider).profileVisibility,
          ProfileVisibility.everyone,
        );
        final sichtbarkeitVorher = container
            .read(settingsProvider)
            .profileVisibility;

        await tester.tap(find.byKey(const Key('transit_panic_button')));
        await tippenUndWarten(tester);

        expect(
          transit.stops,
          greaterThanOrEqualTo(1),
          reason: 'Radar/Scan/Beacon stoppen mit einem Tipp.',
        );
        expect(
          container.read(transitProvider).active,
          isFalse,
          reason: 'Transit ist nach dem Tipp aus.',
        );
        expect(
          container.read(settingsProvider).profileVisibility,
          sichtbarkeitVorher,
          reason:
              'NUTZERRUECKMELDUNG 21.12.2026: der Panik-Knopf darf die '
              'PROFIL-SICHTBARKEIT nicht ändern - die Pause bleibt eine '
              'Sache der Einstellungen.',
        );
        expect(
          container.read(settingsProvider).paused,
          isFalse,
          reason: 'Der Knopf setzt NICHT den Ruhe-Modus (paused == hidden).',
        );
        expect(
          find.byType(AlertDialog),
          findsNothing,
          reason: 'Ein Panik-Knopf, der nachfragt, ist keiner.',
        );
        await ausklingen(tester);
      },
    );

    testWidgets(
      'KERN: auch eine pausiertes Profil bleibt pausiert (kein Umweg)',
      (tester) async {
        final (transit, container) = await mitLaufendemTransit(tester);
        // Das Profil ist in den Einstellungen pausiert (hidden).
        await container
            .read(settingsProvider.notifier)
            .setProfileVisibility(ProfileVisibility.hidden);
        expect(container.read(settingsProvider).paused, isTrue);

        await tester.tap(find.byKey(const Key('transit_panic_button')));
        await tippenUndWarten(tester);

        expect(container.read(transitProvider).active, isFalse);
        expect(
          container.read(settingsProvider).profileVisibility,
          ProfileVisibility.hidden,
          reason:
              'Der Knopf dreht die Pause weder an noch aus - sie bleibt, '
              'was die Einstellungen sagen.',
        );
        expect(container.read(settingsProvider).paused, isTrue);
        await ausklingen(tester);
      },
    );

    testWidgets('Zustand eindeutig: ein Knopf, ein Hinweis', (tester) async {
      await mitLaufendemTransit(tester);

      await tester.tap(find.byKey(const Key('transit_panic_button')));
      await tippenUndWarten(tester);

      // EIN Aktionsknopf - das alte zweite Paar ("Radar aktivieren")
      // ist weg.
      expect(find.byType(TransitPanicButton), findsOneWidget);
      expect(find.text('Transit an'), findsOneWidget);
      expect(find.text('Radar aktivieren'), findsNothing);
      expect(find.text('Radar stoppen'), findsNothing);
      // Der ZUSTAND steht genau einmal ...
      expect(find.text('Transit ist aus.'), findsOneWidget);
      // ... und der kurze Hinweis auch - vorher kam dazu noch eine
      // SnackBar mit demselben Text (doppelt/unverständlich).
      expect(
        find.text('Du wirst bei Transit nicht gefunden und findest niemanden.'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Transit ist aus - du wirst nicht gesehen und siehst niemanden.',
        ),
        findsNothing,
        reason: 'Der alte, doppelte Hinweis-Text ist Geschichte.',
      );
      await ausklingen(tester);
    });

    testWidgets('Transit an ist genauso einfach', (tester) async {
      final (transit, container) = await mitLaufendemTransit(tester);

      await tester.tap(find.byKey(const Key('transit_panic_button')));
      await tippenUndWarten(tester);
      expect(container.read(transitProvider).active, isFalse);

      await tester.tap(find.byKey(const Key('transit_panic_button')));
      await tippenUndWarten(tester);

      expect(
        transit.starts,
        greaterThanOrEqualTo(2),
        reason: 'Das Radar startet wieder - ein Tipp genügt.',
      );
      expect(container.read(transitProvider).active, isTrue);
      expect(find.text('Transit aus'), findsOneWidget);
      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Transit stoppen'), findsOneWidget);
      semantics.dispose();
      // Und wieder gilt: die Sichtbarkeit wurde nicht angerührt.
      expect(
        container.read(settingsProvider).profileVisibility,
        ProfileVisibility.everyone,
      );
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

        // Die Pflicht-Angabe vor dem Start bleibt bestehen: das Blatt
        // zur Selbstbeschreibung kommt wie beim normalen Start.
        expect(find.text('Wie siehst du gerade aus?'), findsOneWidget);
        expect(find.text('Haarfarbe'), findsWidgets);
        expect(transit.starts, 0, reason: 'Erst beschreiben, dann starten.');
        await ausklingen(tester);
      },
    );
  });
}
