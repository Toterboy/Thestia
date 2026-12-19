// Die Übersicht des Admin-Bereichs (NUTZERWUNSCH 19.12.2026):
// "Mache bitte den Admin Screen noch etwas übersichtlicher, da man
// durch das Swipen oben in den Kategorien nicht mehr so schnell
// erkennt, was es alles gibt. Also am besten eine Übersichtsseite,
// von der man dann zu den anderen Punkten kommt oder so halt."
//
// WAS HIER GEPRÜFT WIRD:
//   * der Admin-Bereich startet in der Übersicht (nicht in einem
//     Reiter),
//   * ALLE acht Bereiche stehen als Karten da, jede mit Namen und
//     einer Beschreibung, was dahinter ist,
//   * jeder Eintrag führt wirklich in seinen Bereich,
//   * die Einträge benennen sich für den Screenreader
//     ("Meldungen, öffnen"),
//   * der Knopf "Zur Übersicht" führt von jedem Bereich zurück,
//   * die Kennzahlen-Zeile springt ebenfalls in einen Bereich,
//   * der llama.cpp-Punkt (Werkzeuge) ist Teil der Übersicht.
//
// DER SERVER: wie in den anderen Admin-Tests der Ersatz-Server aus
// test/support/fake_supabase_server.dart.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/admin/admin_screen.dart';
import 'package:thestia/widgets/chat/pill_tab_bar.dart';
import 'package:thestia/widgets/common/llama_update_karte.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

void main() {
  late FakeSupabaseServer server;

  /// Die acht Bereiche als (Name-Key, Beschreibungs-Key) in
  /// Reiter-Reihenfolge - die Pfade der Übersicht.
  const bereiche = <(String, String)>[
    ('admin.tabReports', 'admin.uebersichtDescReports'),
    ('admin.tabBugs', 'admin.uebersichtDescBugs'),
    ('admin.tabVerification', 'admin.uebersichtDescVerification'),
    ('admin.tabModeration', 'admin.uebersichtDescModeration'),
    ('admin.tabAppeals', 'admin.uebersichtDescAppeals'),
    ('admin.tabBans', 'admin.uebersichtDescBans'),
    ('admin.tabLocations', 'admin.uebersichtDescLocations'),
    ('admin.tabMail', 'admin.uebersichtDescMail'),
  ];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();

    server = FakeSupabaseServer(userId: 'admin-1');
    server.rpcAntworten['is_current_user_admin'] = true;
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
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'admin-1');
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Alle Listen sind zuerst leer - jeder Test stellt seine eigene.
    server.rpcAntworten.clear();
    server.rpcAntworten['is_current_user_admin'] = true;
    for (final rpc in [
      'admin_list_user_reports',
      'admin_list_bug_reports',
      'admin_list_pending_verifications',
      'admin_list_auto_verifications',
      'admin_list_banned_emails',
      'admin_list_photo_appeals',
      'admin_list_location_checks',
      'admin_list_mail_messages',
    ]) {
      server.rpcAntworten[rpc] = <dynamic>[];
    }
    // DIE MODERATIONS-QUEUE: die Liste der gemeldeten Fotos wird über
    // eine Tabelle gelesen (nicht über eine RPC). Ohne vorbereitete
    // Zeile antwortet der Ersatz-Server mit einer leeren Zeile, und
    // die Liste erwartet eine echte ID (wie in admin_screen_test).
    server.zeilen['photo_moderation'] = <String, dynamic>{
      'id': 5,
      'user_id': 'user-9',
      'status': 'pending_review',
      'photo_hash': 'abcdef0123456789',
      'created_at': '2026-11-16T09:00:00Z',
      'user': <String, dynamic>{'name': 'Jonas'},
    };
  });

  /// Der Router: der Admin-Bereich wird per `go` erreicht.
  GoRouter router() {
    return GoRouter(
      initialLocation: AppRoutes.admin,
      routes: [
        GoRoute(
          path: AppRoutes.admin,
          builder: (context, state) => const AdminScreen(),
        ),
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Startseite'))),
        ),
      ],
    );
  }

  /// Pumpt eine feste Zahl von Frames.
  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  /// Baut den Admin-Bereich (er startet in der Übersicht).
  Future<void> zeigeScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final r = router();
    addTearDown(r.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [adminAccessProvider.overrideWithValue(true)],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: r,
        ),
      ),
    );
    await pumpFrames(tester);
  }

  /// Der Eintrag der Übersicht zum Namens-Key.
  Finder eintrag(String nameKey) => find.byKey(ValueKey('uebersicht_$nameKey'));

  /// Scrollt den Eintrag sichtbar (die Karte kann unten stehen).
  Future<void> scrolleZu(WidgetTester tester, Finder ziel) async {
    await tester.scrollUntilVisible(
      ziel,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
  }

  /// Der geöffnete Bereich als Reiter-Index.
  int reiterIndex(WidgetTester tester) =>
      DefaultTabController.of(tester.element(find.byType(PillTabBar))).index;

  group('Die Admin-Übersicht', () {
    testWidgets('ist der Einstieg: zuerst stehen die Karten da', (
      tester,
    ) async {
      await zeigeScreen(tester);

      expect(tester.takeException(), isNull);
      // Die Reiter-Leiste kommt erst im Bereich - auf der Übersicht
      // gibt es nichts umzuschalten.
      expect(find.byType(PillTabBar), findsNothing);
      expect(eintrag('admin.tabReports'), findsOneWidget);
    });

    testWidgets('zeigt alle acht Bereiche mit Namen und Beschreibung', (
      tester,
    ) async {
      await zeigeScreen(tester);

      for (final (nameKey, descKey) in bereiche) {
        final kachel = eintrag(nameKey);
        expect(
          kachel,
          findsOneWidget,
          reason: 'Der Eintrag $nameKey muss auf der Übersicht stehen.',
        );
        expect(
          find.descendant(
            of: kachel,
            matching: find.text(L10n.tWithoutContext(nameKey)),
          ),
          findsOneWidget,
          reason: 'Der Eintrag $nameKey muss benannt sein.',
        );
        expect(
          find.descendant(
            of: kachel,
            matching: find.text(L10n.tWithoutContext(descKey)),
          ),
          findsOneWidget,
          reason:
              'Zum Eintrag $nameKey gehört eine Beschreibung, '
              'was dahinter ist.',
        );
      }
      // Genau acht Kacheln - keine neunte, die nirgendwo hinführt.
      expect(find.byType(ListTile), findsNWidgets(8));
    });

    testWidgets('jeder Eintrag führt in seinen Bereich', (tester) async {
      await zeigeScreen(tester);

      for (var i = 0; i < bereiche.length; i++) {
        final (nameKey, _) = bereiche[i];
        final kachel = eintrag(nameKey);
        await scrolleZu(tester, kachel);
        await tester.tap(kachel);
        await pumpFrames(tester);

        expect(tester.takeException(), isNull);
        // Der Bereich ist offen: die Reiter-Leiste ist da und der
        // passende Reiter ist ausgewählt.
        expect(find.byType(PillTabBar), findsOneWidget);
        expect(
          reiterIndex(tester),
          i,
          reason: 'Der Eintrag $nameKey muss den Reiter $i öffnen.',
        );

        // Und zurück geht es auch - die Übersicht steht wieder da.
        // (Der Eintrag selbst ist dann wieder am Listenanfang und muss
        // nicht gebaut sein - die Liste baut ihre Zeilen erst beim
        // Scrollen.)
        await tester.tap(
          find.byTooltip(L10n.tWithoutContext('admin.uebersichtZurueck')),
        );
        await pumpFrames(tester);
        expect(
          find.text(L10n.tWithoutContext('admin.uebersichtBereiche')),
          findsOneWidget,
          reason: 'Nach "Zur Übersicht" muss die Übersicht wieder da sein.',
        );
        expect(find.byType(PillTabBar), findsNothing);
      }
    });

    testWidgets('die Einträge benennen sich für den Screenreader', (
      tester,
    ) async {
      final halt = tester.ensureSemantics();

      await zeigeScreen(tester);

      for (final (nameKey, _) in bereiche) {
        // Erst sichtbar machen: die Liste baut ihre Zeilen beim
        // Scrollen - nur Gebautes hat auch eine Beschriftung.
        final kachel = eintrag(nameKey);
        await scrolleZu(tester, kachel);
        // "Meldungen, öffnen" o. Ä. - Name und Handlung, wie es der
        // Nutzerwunsch verlangt.
        expect(
          find.bySemanticsLabel(
            L10n.tWithoutContext('admin.uebersichtOeffnen')
                .replaceAll('{bereich}', L10n.tWithoutContext(nameKey)),
          ),
          findsOneWidget,
          reason: 'Der Eintrag $nameKey muss sich benennen.',
        );
      }
      // Der Semantics-Handle geht am Ende des Tests zurück - sonst
      // meckert das Test-Gerüst über die offene Prüfung.
      halt.dispose();
    });

    testWidgets('die Kennzahlen-Zeile springt in den Bereich', (tester) async {
      await zeigeScreen(tester);

      // Die Kachel "Offene Meldungen" führt in die Meldungen.
      await tester.tap(
        find.text(L10n.tWithoutContext('admin.metricOpenReports')),
      );
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(PillTabBar), findsOneWidget);
      expect(reiterIndex(tester), 0);
    });

    testWidgets('der llama.cpp-Punkt steht im Abschnitt Werkzeuge', (
      tester,
    ) async {
      await zeigeScreen(tester);

      expect(
        find.text(L10n.tWithoutContext('admin.uebersichtBereiche')),
        findsOneWidget,
      );
      // Nach unten: die Liste baut ihre Zeilen erst beim Scrollen.
      await scrolleZu(tester, find.byType(LlamaUpdateKarte));
      expect(
        find.text(L10n.tWithoutContext('admin.uebersichtWerkzeuge')),
        findsOneWidget,
      );
      expect(find.byType(LlamaUpdateKarte), findsOneWidget);
    });
  });
}
