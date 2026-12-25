// Der Sperren-Reiter des Admin-Bereichs: Sperren anlegen, aufheben und
// die Sperrliste durchsuchen.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/admin/parts/banstabstate.dart 35 offene Zeilen. Getestet
// war nur das Anzeigen der Liste - die Formulare (Sperren, Entsperren),
// die Suche und alle Fehlerwege waren unbedeckt. Eine Sperre ist ein
// harter Eingriff: geht sie fehl, ohne dass der Admin es merkt, glaubt
// er, ein Spammer sei gesperrt - und er ist es nicht.
//
// DER WEG: Der Bildschirm läuft gegen den Ersatz-Server aus
// test/support/fake_supabase_server.dart. Die Edge Function
// "admin-ban" beantwortet dieser Fake - mit Erfolg, mit einer
// Fehlermeldung oder mit einem falschen Status. Genau so lässt sich
// stellen, was der Admin im Fehlerfall zu sehen bekommt.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein Ladefehler der Sperrliste wird gezeigt (nicht die Leere),
//   * die Suche filtert, zeigt die Trefferzahl und lässt sich leeren,
//   * ein nicht passender Suchbegriff sagt "nichts gefunden",
//   * das Sperren-Formular lässt sich abbrechen (ohne Wirkung),
//   * eine abgewiesene Sperre wird dem Admin gemeldet,
//   * das Entsperren lässt sich abbrechen,
//   * ein fehlgeschlagenes Entsperren wird dem Admin gemeldet.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/admin/admin_screen.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();

    server = FakeSupabaseServer(userId: 'admin-1');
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
    // ANGEMELDET: Edge Functions brauchen eine Sitzung - ohne sie bleibt
    // der Aufruf beim Token-Holen stehen.
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'admin-1');
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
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
    server.pfade.clear();
    server.rpcAufrufe.clear();
    server.rpcFehler.clear();
    server.funktionsAufrufe.clear();
    server.funktionsAntworten.clear();
    server.fehlerAntworten.clear();
    server.antwortetMitFehler = false;
  });

  /// Zwei gesperrte Adressen - eine mit Werbung, eine mit Beleidigung.
  void sperrlisteVorbereiten() {
    server.rpcAntworten['admin_list_banned_emails'] = <dynamic>[
      <String, dynamic>{
        'email': 'spam@example.de',
        'reason': 'Werbung',
        'bannedBy': 'admin-1',
        'bannedAt': '2026-11-01T10:00:00Z',
      },
      <String, dynamic>{
        'email': 'stoer@example.de',
        'reason': 'Beleidigung',
        'bannedBy': 'admin-2',
        'bannedAt': '2026-11-02T11:00:00Z',
      },
    ];
  }

  /// Baut den Admin-Bereich und öffnet den Sperren-Reiter.
  ///
  /// Der Bildschirm ist BREIT (wie auf einem Tablet): die Reiter-Leiste
  /// ist horizontal scrollbar - auf einem Telefon liegen die hinteren
  /// Reiter außerhalb des Bildschirms.
  Future<void> zeigeSperren(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final r = GoRouter(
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
    // NUTZERWUNSCH 19.12.2026: der Admin-Bereich startet in einer
    // Übersicht (alle Bereiche als Karten). Diese Tests prüfen den
    // Sperren-Bereich - deshalb zuerst eintreten, wie es der Nutzer
    // über die Übersicht täte. Danach ist die Reiter-Leiste da.
    final eintrag = find.text(L10n.tWithoutContext('admin.tabReports'));
    expect(eintrag, findsOneWidget, reason: 'Die Übersicht muss da sein.');
    await tester.tap(eintrag);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    final pille = find.byKey(
      ValueKey('pill_tab_${L10n.tWithoutContext('admin.tabBans')}'),
    );
    expect(pille, findsOneWidget, reason: 'Der Reiter muss erreichbar sein.');
    await tester.tap(pille);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  /// Lässt die echte Ereignisschleife laufen - die Edge-Function-Aufrufe
  /// kommen nur dort an.
  Future<void> lassServerArbeiten(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Füllt das Sperren-Formular aus und drückt "Sperren".
  Future<void> sperreAusfuehren(WidgetTester tester) async {
    await tester.tap(find.text(L10n.tWithoutContext('admin.banUser')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    final felder = find.byType(TextFormField);
    await tester.enterText(felder.at(0), 'neu@example.de');
    await tester.enterText(felder.at(1), 'Werbung im Profil');
    await tester.pump();
    await tester.tap(
      find.widgetWithText(FilledButton, L10n.tWithoutContext('admin.ban')),
    );
    await lassServerArbeiten(tester);
  }

  group('Der Sperren-Reiter', () {
    testWidgets('ein Ladefehler wird gezeigt', (tester) async {
      server.rpcFehler.add('admin_list_banned_emails');
      await zeigeSperren(tester);

      expect(tester.takeException(), isNull);
      // Die Meldung kommt aus dem Schlüssel 'admin.error' (Sicherheits-
      // Runde: der Rohfehler steht nicht mehr im Text, sondern im
      // internen appLog). Geprüft wird deshalb der aktuelle Wortlaut
      // über den Schlüssel - der Prüfgehalt bleibt: DER FEHLER IST
      // SICHTBAR.
      expect(
        find.textContaining(L10n.tWithoutContext('admin.error')),
        findsWidgets,
        reason:
            'Der Admin muss sehen, dass das Laden fehlschlug - sonst '
            'hält er die leere Liste für den Bestand.',
      );
      expect(find.byIcon(Icons.refresh), findsOneWidget);
    });

    testWidgets('die Suche filtert und zeigt die Trefferzahl', (tester) async {
      sperrlisteVorbereiten();
      await zeigeSperren(tester);

      // Beide Einträge stehen da.
      expect(find.textContaining('spam@example.de'), findsOneWidget);
      expect(find.textContaining('stoer@example.de'), findsOneWidget);

      // Tippen filtert über E-Mail, Begründung und Person.
      await tester.enterText(find.byType(TextField), 'Beleidigung');
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('stoer@example.de'), findsOneWidget);
      expect(find.textContaining('spam@example.de'), findsNothing);
      // Die Trefferzahl: der Admin soll wissen, ob er 1 von 2 oder 1 von
      // 300 sieht.
      expect(
        find.textContaining('von 2 Sperren'),
        findsOneWidget,
        reason: 'Die Trefferzahl muss bei aktiver Suche stehen.',
      );
    });

    testWidgets('eine Suche ohne Treffer sagt das', (tester) async {
      sperrlisteVorbereiten();
      await zeigeSperren(tester);

      await tester.enterText(find.byType(TextField), 'gibt-es-nicht');
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.text(L10n.tWithoutContext('admin.searchBansEmpty')),
        findsOneWidget,
        reason:
            'Ein Suchbegriff ohne Treffer darf nicht "Keine Sperren '
            'vorhanden" zeigen - das wäre eine falsche Auskunft.',
      );
    });

    testWidgets('die Suche lässt sich leeren', (tester) async {
      sperrlisteVorbereiten();
      await zeigeSperren(tester);

      await tester.enterText(find.byType(TextField), 'Beleidigung');
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('spam@example.de'), findsNothing);

      // Das Kreuz im Suchfeld setzt den Filter zurück.
      await tester.tap(find.byIcon(Icons.clear));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('spam@example.de'), findsOneWidget);
      expect(find.textContaining('stoer@example.de'), findsOneWidget);
    });

    testWidgets('das Sperren-Formular lässt sich abbrechen', (tester) async {
      sperrlisteVorbereiten();
      await zeigeSperren(tester);

      await tester.tap(find.text(L10n.tWithoutContext('admin.banUser')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(find.byType(AlertDialog), findsOneWidget);

      // Das Kästchen "benachrichtigen" lässt sich abwählen.
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump(const Duration(milliseconds: 150));

      // Abbrechen: der Dialog geht zu, es passiert nichts.
      await tester.tap(find.text(L10n.tWithoutContext('admin.cancel')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        server.funktionsAufrufe.where(
          (c) => c['funktion'] == 'admin-ban' && c['action'] == 'ban',
        ),
        isEmpty,
        reason: 'Beim Abbrechen darf keine Sperre beim Server landen.',
      );
    });

    testWidgets('eine abgewiesene Sperre wird gemeldet', (tester) async {
      sperrlisteVorbereiten();
      // Die Function antwortet mit einem falschen Status und ohne
      // eigene Fehlermeldung - die App baut dann die Meldung selbst.
      server.fehlerAntworten['/functions/v1/admin-ban'] = (
        status: 201,
        body: '{}',
      );
      await zeigeSperren(tester);
      await sperreAusfuehren(tester);

      expect(tester.takeException(), isNull);
      // Der Auftrag ging raus (der Ersatz-Server meldet den Pfad auch
      // dann, wenn er bewusst mit einer Fehlerantwort antwortet) ...
      expect(
        server.pfade,
        contains('/functions/v1/admin-ban'),
        reason: 'Der Sperren-Auftrag muss an den Server gehen.',
      );
      // ... und sein Fehlschlag wurde gemeldet.
      expect(
        find.textContaining('Die Aktion hat nicht geklappt'),
        findsWidgets,
        reason:
            'Der Admin muss erfahren, dass die Sperre nicht zustande '
            'kam - sonst glaubt er, der Spammer sei gesperrt.',
      );
    });

    testWidgets('das Entsperren lässt sich abbrechen', (tester) async {
      sperrlisteVorbereiten();
      await zeigeSperren(tester);

      await tester.tap(find.byIcon(Icons.lock_open).first);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.text(L10n.tWithoutContext('admin.cancel')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }

      expect(tester.takeException(), isNull);
      expect(
        server.funktionsAufrufe.any(
          (c) => c['funktion'] == 'admin-ban' && c['action'] == 'unban',
        ),
        isFalse,
        reason: 'Beim Abbrechen darf die Sperrung nicht aufgehoben werden.',
      );
    });

    testWidgets('ein Serverfehler beim Entsperren wird gemeldet', (
      tester,
    ) async {
      sperrlisteVorbereiten();
      // DIE FUNCTION SCHWEIGT (500): die Meldung kommt dann aus dem
      // allgemeinen Text, nicht aus einer Fehlermeldung der Function.
      server.fehlerAntworten['/functions/v1/admin-ban'] = (
        status: 500,
        body: '{"message":"Serverfehler"}',
      );
      await zeigeSperren(tester);

      await tester.tap(find.byIcon(Icons.lock_open).first);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      await tester.tap(
        find.widgetWithText(FilledButton, L10n.tWithoutContext('admin.unban')),
      );
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('admin.unbanFailed')),
        findsWidgets,
        reason:
            'Ohne eigene Fehlermeldung der Function muss die '
            'allgemeine Meldung stehen.',
      );
    });

    testWidgets('ein fehlgeschlagenes Entsperren wird gemeldet', (
      tester,
    ) async {
      sperrlisteVorbereiten();
      server.fehlerAntworten['/functions/v1/admin-ban'] = (
        status: 201,
        body: '{}',
      );
      await zeigeSperren(tester);

      await tester.tap(find.byIcon(Icons.lock_open).first);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      await tester.tap(
        find.widgetWithText(FilledButton, L10n.tWithoutContext('admin.unban')),
      );
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('Die Aktion hat nicht geklappt'),
        findsWidgets,
        reason: 'Der Admin muss erfahren, dass die Sperrung noch besteht.',
      );
    });

    testWidgets('das Entsperren geht an den Server', (tester) async {
      sperrlisteVorbereiten();
      await zeigeSperren(tester);

      await tester.tap(find.byIcon(Icons.lock_open).first);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      await tester.tap(
        find.widgetWithText(FilledButton, L10n.tWithoutContext('admin.unban')),
      );
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      final aufrufe = server.funktionsAufrufe.where(
        (c) => c['funktion'] == 'admin-ban' && c['action'] == 'unban',
      );
      expect(
        aufrufe,
        isNotEmpty,
        reason: 'Das Entsperren muss beim Server ankommen.',
      );
      expect(aufrufe.first['emailOrUserId'], 'spam@example.de');
    });
  });
}
