// Die übrigen Wege des Sicherheitscenters (Links und Einstiege).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/safety/safety_center_screen.dart 12 offene Zeilen - die
// vier Hilfsangebote (Telefon und Web), der Hinweis bei einem
// scheiternden Öffnen und die beiden Einstiege zu den eigenen Listen
// waren ungetestet.
//
// DER WEG: `launchUrl` spricht das url_launcher-Plugin an - im Test
// gibt es weder Telefon noch Browser. Die Attrappe merkt sich die
// Adressen UND kann ein Scheitern melden, so wie am Gerät, wenn kein
// Programm für den Link da ist.
//
// WAS HIER GEPRÜFT WIRD:
//   * die vier Hilfsangebote öffnen genau die hinterlegte Nummer bzw.
//     Adresse (die Nummer muss stimmen - sonst ruft jemand die
//     falsche Stelle an),
//   * ein Scheitern wird dem Nutzer gesagt (statt still zu schweigen),
//   * blockierte Nutzer und eigene Meldungen haben je einen Einstieg
//     mit eigenem Screen.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;
// Die Schnittstelle kommt als Transitivum über url_launcher.
// ignore_for_file: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/safety/safety_center_screen.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Link-Öffner als Ersatz: merkt sich die Adressen und kann
/// scheitern (wie am Gerät, wenn kein Programm für den Link da ist).
class _FakeLauncher extends UrlLauncherPlatform {
  /// Meldet die Plattform Erfolg?
  bool klappt = true;

  /// Die geöffneten Adressen.
  final List<String> adressen = <String>[];

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    adressen.add(url);
    return klappt;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    // Die übrigen Mitglieder braucht dieser Test nicht - sie bleiben
    // ein No-Operation.
    return null;
  }
}

void main() {
  late UrlLauncherPlatform originalLauncher;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();

    final server = FakeSupabaseServer(userId: 'ich');
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    originalLauncher = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = _FakeLauncher();
  });

  tearDown(() {
    UrlLauncherPlatform.instance = originalLauncher;
  });

  /// Der Öffner des aktuellen Tests.
  _FakeLauncher launcher() => UrlLauncherPlatform.instance as _FakeLauncher;

  /// Baut den Bildschirm mit Router (die Einstiege schieben einen
  /// eigenen Screen darüber).
  Future<void> zeigeScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/sicherheit',
      routes: [
        GoRoute(
          path: '/sicherheit',
          builder: (context, state) => const SafetyCenterScreen(),
        ),
        GoRoute(
          path: AppRoutes.blockedUsers,
          builder: (context, state) => Scaffold(
            appBar: AppBar(title: const Text('Blockierungen')),
            body: const Center(child: Text('Die Liste der Sperrungen')),
          ),
        ),
        GoRoute(
          path: AppRoutes.myReports,
          builder: (context, state) => Scaffold(
            appBar: AppBar(title: const Text('Eigene Meldungen')),
            body: const Center(child: Text('Die Liste der Meldungen')),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
  }

  /// Scrollt, bis [finder] sichtbar ist.
  Future<void> scrollZu(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
  }

  group('Das Sicherheitscenter', () {
    testWidgets('die vier Hilfsangebote öffnen genau die richtige Stelle', (
      tester,
    ) async {
      await zeigeScreen(tester);

      final nummern = <String, String>{
        L10n.tWithoutContext('safety.hotline1'): 'tel:116016',
        L10n.tWithoutContext('safety.hotline2'): 'tel:08001110111',
        L10n.tWithoutContext('safety.hotline3'): 'https://www.klicksafe.de',
        L10n.tWithoutContext('safety.hotline4'): 'https://weisser-ring.de',
      };
      for (final eintrag in nummern.entries) {
        final kachel = find.text(eintrag.key);
        await scrollZu(tester, kachel);
        await tester.tap(kachel);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(tester.takeException(), isNull);
      expect(
        launcher().adressen,
        containsAll(nummern.values),
        reason:
            'Die Nummern und Adressen müssen stimmen - sonst ruft jemand in '
            'der Not die falsche Stelle an.',
      );
    });

    testWidgets('ein Scheitern beim Öffnen wird dem Nutzer gesagt', (
      tester,
    ) async {
      (UrlLauncherPlatform.instance as _FakeLauncher).klappt = false;
      await zeigeScreen(tester);

      final kachel = find.text(L10n.tWithoutContext('safety.hotline3'));
      await scrollZu(tester, kachel);
      await tester.tap(kachel);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('safety.linkFailed')),
        findsOneWidget,
        reason:
            'Wer auf einen Link tippt und nichts passiert, braucht eine '
            'Erklärung - sonst versucht er es endlos.',
      );
    });

    testWidgets('die beiden Listen haben je einen eigenen Einstieg', (
      tester,
    ) async {
      await zeigeScreen(tester);

      final blockiert = find.text(L10n.tWithoutContext('safety.blockedUsers'));
      await scrollZu(tester, blockiert);
      await tester.tap(blockiert);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Blockierungen'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();

      final gemeldet = find.text(L10n.tWithoutContext('safety.myReports'));
      await scrollZu(tester, gemeldet);
      await tester.tap(gemeldet);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(
        find.text('Eigene Meldungen'),
        findsOneWidget,
        reason:
            'Die Listen stehen in eigenen Screens - hier führt nur der '
            'Einstieg hin.',
      );
    });
  });
}
