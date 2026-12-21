// Die llama.cpp-Karte im Admin-Screen (NUTZERWUNSCH 19.12.2026):
// "Baue im Adminscreen ein, dass dort angezeigt wird, wenn es ein
// llama.cpp update gibt."
//
// DER SERVER IST ERSETZT: Die GitHub-Antwort kommt vom MockClient
// (package:http/testing.dart) über die Test-Naht
// LlamaUpdateCheck.clientFactory. Damit sind die drei Zustände ohne
// echtes Netz prüfbar:
//   * aktuell (gleicher Tag wie der eingebaute),
//   * Update verfügbar (neuerer Tag),
//   * keine Verbindung (Serverfehler),
//   * und: ohne Netz gibt es KEINEN Absturz,
//   * und: gesucht wird NIE von selbst, nur auf den Knopf - die App
//     macht keinen Hintergrund-Verkehr,
//   * und: das Ergebnis bleibt stehen, bis erneut gesucht wird.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/admin/admin_screen.dart';
import 'package:thestia/services/server/llama_update_check.dart';
import 'package:thestia/utils/common/llama_version.dart';
import 'package:thestia/widgets/common/llama_update_karte.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Ein L10n-Text mit ersetzten {platzhaltern} (für die Erwartungen).
String text(String key, [Map<String, String> params = const {}]) {
  var s = L10n.tWithoutContext(key);
  params.forEach((k, v) => s = s.replaceAll('{$k}', v));
  return s;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Jeder Test setzt seine eigene Antwort - die Naht darf nie
    // zwischen den Tests stehen bleiben.
    LlamaUpdateCheck.clientFactory = null;
    addTearDown(() => LlamaUpdateCheck.clientFactory = null);
  });

  /// Die GitHub-Antwort nachbauen. [tagName] ist der Tag des
  /// "neuesten Release"; null erzeugt eine defekte Antwort.
  http.Client Function() github(String? tagName, {int status = 200}) {
    return () => MockClient((anfrage) async {
      expect(anfrage.url.host, 'api.github.com');
      expect(anfrage.url.path, contains('ggml-org/llama.cpp'));
      final koerper = tagName == null
          ? '<html>kaputt</html>'
          : '{"tag_name": "$tagName"}';
      return http.Response(koerper, status);
    });
  }

  /// Die Karte allein, in einem schlichten Gerüst.
  Future<void> baueKarte(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LlamaUpdateKarte())),
    );
    await tester.pump();
  }

  /// Drückt den Such-Knopf und lässt die Suche fertig werden.
  Future<void> suche(WidgetTester tester) async {
    await tester.tap(find.text(text('admin.llamaSucheKnopf')));
    await tester.pumpAndSettle();
  }

  /// Scrollt im Admin-Screen zur llama.cpp-Karte.
  ///
  /// Sie steht auf der Übersicht unten im Abschnitt "Werkzeuge" -
  /// unter den acht Bereichs-Karten.
  Future<void> scrolleZurKarte(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.byType(LlamaUpdateKarte),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
  }

  group('Die llama.cpp-Karte', () {
    testWidgets('zeigt die eingebaute Version und den Such-Knopf', (
      tester,
    ) async {
      await baueKarte(tester);

      expect(tester.takeException(), isNull);
      expect(find.text(text('admin.llamaTitle')), findsOneWidget);
      expect(
        find.text(text('admin.llamaEingebaut', {'tag': llamaCppTag})),
        findsOneWidget,
      );
      expect(find.text(text('admin.llamaSucheKnopf')), findsOneWidget);
    });

    testWidgets('sucht NIE von selbst, nur auf Knopfdruck', (tester) async {
      var aufrufe = 0;
      LlamaUpdateCheck.clientFactory = () {
        aufrufe++;
        return MockClient((_) async => http.Response('{}', 200));
      };

      await baueKarte(tester);
      // Mehrere Bilder lang warten: ohne Knopfdruck darf keine Anfrage
      // rausgehen (NUTZERWUNSCH: bewusst auf Abruf).
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(aufrufe, 0);
    });

    testWidgets('Zustand aktuell: der Tag ist wie der eingebaute', (
      tester,
    ) async {
      LlamaUpdateCheck.clientFactory = github(llamaCppTag);

      await baueKarte(tester);
      await suche(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(text('admin.llamaAktuell', {'tag': llamaCppTag})),
        findsOneWidget,
      );
    });

    testWidgets('Zustand Update verfügbar: ein neuerer Tag', (tester) async {
      LlamaUpdateCheck.clientFactory = github('b13999');

      await baueKarte(tester);
      await suche(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(
          text('admin.llamaUpdateVerfuegbar', {
            'neu': 'b13999',
            'tag': llamaCppTag,
          }),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Zustand keine Verbindung: der Server antwortet nicht', (
      tester,
    ) async {
      LlamaUpdateCheck.clientFactory = github('b13999', status: 503);

      await baueKarte(tester);
      await suche(tester);

      expect(tester.takeException(), isNull);
      expect(find.text(text('admin.llamaKeineVerbindung')), findsOneWidget);
    });

    testWidgets('ohne Netz gibt es keinen Absturz', (tester) async {
      LlamaUpdateCheck.clientFactory = () => MockClient((_) async {
        throw const SocketException('kein Netz');
      });

      await baueKarte(tester);
      await suche(tester);

      expect(tester.takeException(), isNull);
      expect(find.text(text('admin.llamaKeineVerbindung')), findsOneWidget);
    });

    testWidgets('eine kaputte Antwort heißt auch: keine Verbindung', (
      tester,
    ) async {
      LlamaUpdateCheck.clientFactory = github(null);

      await baueKarte(tester);
      await suche(tester);

      expect(tester.takeException(), isNull);
      expect(find.text(text('admin.llamaKeineVerbindung')), findsOneWidget);
    });

    testWidgets('das Ergebnis bleibt stehen, bis erneut gesucht wird', (
      tester,
    ) async {
      LlamaUpdateCheck.clientFactory = github('b13999');

      await baueKarte(tester);
      await suche(tester);
      expect(
        find.text(
          text('admin.llamaUpdateVerfuegbar', {
            'neu': 'b13999',
            'tag': llamaCppTag,
          }),
        ),
        findsOneWidget,
      );

      // Weiter warten ohne erneute Suche: das Ergebnis verschwindet
      // nicht und wird auch nicht ersetzt.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(
        find.text(
          text('admin.llamaUpdateVerfuegbar', {
            'neu': 'b13999',
            'tag': llamaCppTag,
          }),
        ),
        findsOneWidget,
      );
    });

    testWidgets('ein ÄLTERES Release täuscht kein Update vor', (tester) async {
      // PRÜFAUFGABE 9 (21.12.2026): "funktioniert er (Anzeige/Wechsel
      // auf Update vorhanden)?" - der Vergleich geht nach den Zahlen
      // der Tags: ein ALTERES offizielles Release ist kein Update.
      LlamaUpdateCheck.clientFactory = github('b13000');

      await baueKarte(tester);
      await suche(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(text('admin.llamaAktuell', {'tag': llamaCppTag})),
        findsOneWidget,
        reason:
            'b13000 ist kleiner als das eingebaute $llamaCppTag - '
            'die Karte darf da kein Update erfinden.',
      );
    });

    testWidgets('der Wechsel auf "Update vorhanden" ist sichtbar', (
      tester,
    ) async {
      LlamaUpdateCheck.clientFactory = github('b13999');

      await baueKarte(tester);
      // VORHER: die eingebaute Version, ohne Behauptung über Releases.
      expect(
        find.text(text('admin.llamaEingebaut', {'tag': llamaCppTag})),
        findsOneWidget,
        reason: 'Vor der Suche steht die eingebaute Version.',
      );

      await suche(tester);

      // NACHHER: die alte Zeile ist weg, der neue Tag steht da.
      expect(
        find.text(text('admin.llamaEingebaut', {'tag': llamaCppTag})),
        findsNothing,
      );
      expect(
        find.text(
          text('admin.llamaUpdateVerfuegbar', {
            'neu': 'b13999',
            'tag': llamaCppTag,
          }),
        ),
        findsOneWidget,
      );
    });

    testWidgets('die Statuszeile meldet das Ergebnis dem Screenreader', (
      tester,
    ) async {
      // DER NUTZER IST BLIND: die Statuszeile ist eine Live-Region,
      // damit der Screenreader das Such-Ergebnis ohne Nachfrage
      // vorliest. Das gilt für BEIDE Anzeigen (vor und nach der Suche).
      LlamaUpdateCheck.clientFactory = github('b13999');

      /// Trägt der Text zu [key] eine Live-Region?
      bool liveRegion(String key, Map<String, String> parameter) {
        return tester
            .widgetList<Semantics>(
              find.ancestor(
                of: find.text(text(key, parameter)),
                matching: find.byType(Semantics),
              ),
            )
            .any((s) => s.properties.liveRegion == true);
      }

      await baueKarte(tester);
      expect(
        liveRegion('admin.llamaEingebaut', {'tag': llamaCppTag}),
        isTrue,
        reason: 'Die Anzeige vor der Suche ist eine Live-Region.',
      );

      await suche(tester);
      expect(
        liveRegion('admin.llamaUpdateVerfuegbar', {
          'neu': 'b13999',
          'tag': llamaCppTag,
        }),
        isTrue,
        reason: 'Das Such-Ergebnis wird vorgelesen.',
      );
    });
  });

  group('Der Admin-Screen', () {
    late FakeSupabaseServer server;

    setUpAll(() async {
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

    Future<void> baueScreen(WidgetTester tester) async {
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
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    testWidgets('zeigt die eingebaute Version und den Such-Knopf', (
      tester,
    ) async {
      await baueScreen(tester);
      await scrolleZurKarte(tester);

      expect(tester.takeException(), isNull);
      expect(find.text(text('admin.llamaTitle')), findsOneWidget);
      expect(
        find.text(text('admin.llamaEingebaut', {'tag': llamaCppTag})),
        findsOneWidget,
      );
      expect(find.text(text('admin.llamaSucheKnopf')), findsOneWidget);
    });

    testWidgets('die Suche im Screen meldet das Update', (tester) async {
      LlamaUpdateCheck.clientFactory = github('b13999');

      await baueScreen(tester);
      await scrolleZurKarte(tester);
      await tester.tap(find.text(text('admin.llamaSucheKnopf')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.text(
          text('admin.llamaUpdateVerfuegbar', {
            'neu': 'b13999',
            'tag': llamaCppTag,
          }),
        ),
        findsOneWidget,
      );
    });

    testWidgets('ohne Netz im Screen: kein Absturz, klare Meldung', (
      tester,
    ) async {
      LlamaUpdateCheck.clientFactory = () => MockClient((_) async {
        throw const SocketException('kein Netz');
      });

      await baueScreen(tester);
      await scrolleZurKarte(tester);
      await tester.tap(find.text(text('admin.llamaSucheKnopf')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(text('admin.llamaKeineVerbindung')), findsOneWidget);
    });
  });
}
