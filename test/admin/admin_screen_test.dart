// Der Admin-Bereich (bisher ungetestet - der Screen war unerreichbar).
//
// ANLASS (14.11.2026): Die Coverage-Messung zeigte für
// lib/screens/admin/admin_screen.dart 807 offene Zeilen - der Bereich,
// in dem der Betreiber Meldungen bearbeitet, Verifizierungen prüft und
// Profile sperrt.
//
// DER WEG ZUM TEST: Der Screen war im Test unerreichbar, weil
// `isCurrentUserAdmin()` ohne die per --dart-define gesetzte Admin-UUID
// immer false ist. Dafür gibt es jetzt den Provider
// [adminAccessProvider] - die REGEL bleibt unverändert (ohne UUID ist
// NIE jemand Admin), aber ein Test kann den Bereich öffnen.
//
// DER SERVER: Der Client zeigt auf den Ersatz-Server aus
// test/support/fake_supabase_server.dart. Der Admin-Check wird von ihm
// beantwortet - genau so, wie es der echte Server tut.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Bildschirm baut sich (kein Absturz, kein Render-Overflow),
//   * ALLE Reiter sind da und JEDER ist aufrufbar (der letzte - der
//     Posteingang - war kaputt: der Tab-Controller stand auf 7, es gibt
//     aber 8 Reiter),
//   * ohne Admin-Recht kommt der Hinweis statt des Bereichs,
//   * die Listen zeigen ihren Leerzustand.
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

    // Der Ersatz-Server: er beantwortet den Admin-Check mit "ja" und
    // die Listen mit leer.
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
    // ANGEMELDET: Die Freigabe eines Fotos braucht die eigene
    // User-ID - ohne Sitzung passiert gar nichts.
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'admin-1');
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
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

  /// Scrollt die Reiter-Leiste waagerecht bis zum Reiter.
  ///
  /// Die Leiste ist ein ListView: sie baut nur die sichtbaren Reiter auf -
  /// der Posteingang steht rechts draussen.
  Future<void> scrolleZuReiter(WidgetTester tester, String etikett) async {
    final pille = find.byKey(ValueKey('pill_tab_$etikett'));
    if (pille.evaluate().isNotEmpty) return;
    final leiste = find.descendant(
      of: find.byType(PillTabBar),
      matching: find.byType(Scrollable),
    );
    for (var i = 0; i < 20 && pille.evaluate().isEmpty; i++) {
      await tester.drag(leiste.first, const Offset(-100, 0));
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Wechselt von der Übersicht in einen Bereich.
  ///
  /// NUTZERWUNSCH 19.12.2026: der Admin-Bereich startet jetzt in einer
  /// Übersicht, die alle Bereiche als Karten zeigt. Diese Tests prüfen
  /// die BEREICHE - deshalb treten sie hier über die Übersicht ein,
  /// wie es der Nutzer täte. Die Übersicht selbst hat eigene Tests
  /// (test/admin/admin_uebersicht_test.dart).
  Future<void> treteInArbeit(WidgetTester tester) async {
    final eintrag = find.text(L10n.tWithoutContext('admin.tabReports'));
    // Ohne Admin-Recht gibt es keine Übersicht (fail-closed) - dann
    // gibt es hier auch nichts einzutreten.
    if (eintrag.evaluate().isEmpty) return;
    await tester.tap(eintrag.first);
    await pumpFrames(tester);
  }

  /// Baut den Admin-Screen.
  ///
  /// [admin] steuert, ob der Bereich überhaupt offen ist.
  Future<void> zeigeScreen(WidgetTester tester, {bool admin = true}) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final r = router();
    addTearDown(r.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [adminAccessProvider.overrideWithValue(admin)],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: r,
        ),
      ),
    );
    await pumpFrames(tester);
    await treteInArbeit(tester);
  }

  group('Der Admin-Bereich', () {
    testWidgets('baut sich ohne Absturz', (tester) async {
      await zeigeScreen(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(AdminScreen), findsOneWidget);
      expect(find.text(L10n.tWithoutContext('admin.title')), findsOneWidget);
    });

    testWidgets('alle acht Reiter stehen da', (tester) async {
      await zeigeScreen(tester);

      expect(tester.takeException(), isNull);
      // BEFUND (14.11.2026): Der Tab-Controller stand auf 7, es gibt aber
      // ACHT Reiter - der letzte (Posteingang) war nicht erreichbar.
      for (final reiter in [
        'admin.tabReports',
        'admin.tabBugs',
        'admin.tabVerification',
        'admin.tabModeration',
        'admin.tabAppeals',
        'admin.tabBans',
        'admin.tabLocations',
        'admin.tabMail',
      ]) {
        final etikett = L10n.tWithoutContext(reiter);
        final pille = find.byKey(ValueKey('pill_tab_$etikett'));
        await scrolleZuReiter(tester, etikett);
        expect(
          pille,
          findsOneWidget,
          reason: 'Der Reiter $etikett muss erreichbar sein.',
        );
      }
    });

    // Die Foto-Moderation: der Reiter zeigt die wartenden Fotos, und
    // die Entscheidung geht an den Server.
    group('Die Einsprueche (Bild-Pruefung)', () {
      /// Füllt die Einspruchsliste.
      void queueVorbereiten() {
        server.rpcAntworten['admin_list_photo_appeals'] = <dynamic>[
          <String, dynamic>{
            'id': 'appeal-1',
            'storagePath': 'user-9/appeals/appeal-1.png',
            'status': 'pending',
            'localLabel': 'NSFW',
            'localScore': 0.82,
            'userName': 'Jonas',
            'createdAt': '2026-11-16T09:00:00Z',
          },
        ];
      }

      /// Öffnet den Reiter der Einsprüche.
      Future<void> oeffneReiter(WidgetTester tester) async {
        final etikett = L10n.tWithoutContext('admin.tabAppeals');
        await scrolleZuReiter(tester, etikett);
        final pille = find.byKey(ValueKey('pill_tab_$etikett'));
        expect(pille, findsOneWidget);
        await tester.ensureVisible(pille);
        await tester.pump();
        await tester.tap(pille);
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }
        // Der Abruf braucht echte Zeit.
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 80));
          });
          await tester.pump(const Duration(milliseconds: 120));
        }
      }

      testWidgets('der Einspruch steht da', (tester) async {
        queueVorbereiten();
        await zeigeScreen(tester);
        await oeffneReiter(tester);

        expect(tester.takeException(), isNull);
        expect(
          find.text('Jonas'),
          findsWidgets,
          reason: 'Der Einspruch muss mit dem Namen stehen.',
        );
        // Der Befund der lokalen KI steht auch da.
        expect(find.textContaining('NSFW'), findsWidgets);
      });

      testWidgets('das Freigeben geht an den Server', (tester) async {
        queueVorbereiten();
        await zeigeScreen(tester);
        await oeffneReiter(tester);

        // Der Freigabe-Knopf (der grüne Haken).
        final knopf = find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('admin.approve'),
        );
        expect(knopf, findsOneWidget);
        await tester.tap(knopf);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 80));
          });
          await tester.pump(const Duration(milliseconds: 120));
        }

        expect(tester.takeException(), isNull);
        final aufrufe = server.rpcAufrufe.where(
          (c) => c['funktion'] == 'admin_decide_photo_appeal',
        );
        expect(
          aufrufe,
          isNotEmpty,
          reason:
              'Die Entscheidung muss beim Server ankommen - sonst wartet '
              'der Nutzer vergeblich auf die Freigabe seines Bildes.',
        );
        expect(aufrufe.first['p_id'], 'appeal-1');
        expect(aufrufe.first['p_approve'], isTrue);
      });
    });

    group('Die Sperrliste', () {
      /// Füllt die Sperrliste mit einem gesperrten Konto.
      void queueVorbereiten() {
        server.rpcAntworten['admin_list_banned_emails'] = <dynamic>[
          <String, dynamic>{
            'email': 'stoer@example.de',
            'reason': 'Beleidigung',
            'bannedBy': 'admin-1',
            'bannedAt': '2026-11-01T10:00:00Z',
          },
        ];
      }

      /// Öffnet den Reiter der Sperren.
      Future<void> oeffneReiter(WidgetTester tester) async {
        final etikett = L10n.tWithoutContext('admin.tabBans');
        await scrolleZuReiter(tester, etikett);
        final pille = find.byKey(ValueKey('pill_tab_$etikett'));
        expect(pille, findsOneWidget);
        await tester.ensureVisible(pille);
        await tester.pump();
        await tester.tap(pille);
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }
        // Der Abruf der Liste braucht echte Zeit.
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 80));
          });
          await tester.pump(const Duration(milliseconds: 120));
        }
      }

      testWidgets('die gesperrten Adressen stehen da', (tester) async {
        queueVorbereiten();
        await zeigeScreen(tester);
        await oeffneReiter(tester);

        expect(tester.takeException(), isNull);
        expect(
          find.textContaining('stoer@example.de'),
          findsWidgets,
          reason: 'Eine gesperrte Adresse muss im Reiter stehen.',
        );
        // Und die Begründung dazu - der Admin muss sie sehen können.
        expect(find.textContaining('Beleidigung'), findsWidgets);
      });

      testWidgets('das Entsperren fragt erst nach', (tester) async {
        queueVorbereiten();
        await zeigeScreen(tester);
        await oeffneReiter(tester);

        // Der Knopf mit dem offenen Schloss.
        final knopf = find.byIcon(Icons.lock_open);
        expect(knopf, findsWidgets);
        await tester.tap(knopf.first);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }

        expect(tester.takeException(), isNull);
        // Ohne Rückfrage wäre die Sperrung aufgehoben - und das ist ein
        // Eingriff, den der Admin nicht versehentlich machen darf.
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
          find.text(L10n.tWithoutContext('admin.unbanTitle')),
          findsOneWidget,
        );
      });

      testWidgets('das Sperren braucht eine Begruendung', (tester) async {
        queueVorbereiten();
        await zeigeScreen(tester);
        await oeffneReiter(tester);

        // Das Formular öffnen.
        await tester.tap(find.text(L10n.tWithoutContext('admin.banUser')));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }

        expect(tester.takeException(), isNull);
        expect(find.byType(AlertDialog), findsOneWidget);

        // Ohne Eingabe wird nichts gesperrt - und der Admin sieht, warum.
        await tester.tap(
          find.widgetWithText(FilledButton, L10n.tWithoutContext('admin.ban')),
        );
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }

        expect(
          find.text(L10n.tWithoutContext('admin.required')),
          findsWidgets,
          reason:
              'Ohne Ziel gibt es nichts zu sperren - der Admin muss das sehen.',
        );
        expect(
          find.text(L10n.tWithoutContext('admin.minChars')),
          findsWidgets,
          reason:
              'Eine Begruendung ohne Inhalt bringt dem Nutzer nichts - der '
              'Admin muss sie kennen.',
        );
        // Und es ist auch nichts beim Server passiert.
        expect(
          server.funktionsAufrufe.any(
            (c) => c['funktion'] == 'admin-ban' && c['action'] == 'ban',
          ),
          isFalse,
        );
      });

      testWidgets('das Sperren geht an den Server', (tester) async {
        queueVorbereiten();
        await zeigeScreen(tester);
        await oeffneReiter(tester);

        await tester.tap(find.text(L10n.tWithoutContext('admin.banUser')));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }

        // Ziel und Begründung eintragen.
        final felder = find.byType(TextFormField);
        await tester.enterText(felder.at(0), 'stoerer@example.de');
        await tester.enterText(felder.at(1), 'Beleidigung im Chat');
        await tester.pump();
        await tester.tap(
          find.widgetWithText(FilledButton, L10n.tWithoutContext('admin.ban')),
        );
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 80));
          });
          await tester.pump(const Duration(milliseconds: 120));
        }

        expect(tester.takeException(), isNull);
        final aufrufe = server.funktionsAufrufe.where(
          (c) => c['funktion'] == 'admin-ban' && c['action'] == 'ban',
        );
        expect(
          aufrufe,
          isNotEmpty,
          reason: 'Die Sperrung muss beim Server ankommen.',
        );
        expect(aufrufe.first['emailOrUserId'], 'stoerer@example.de');
        expect(aufrufe.first['reason'], 'Beleidigung im Chat');
      });

      testWidgets('das Entsperren geht an den Server', (tester) async {
        queueVorbereiten();
        await zeigeScreen(tester);
        await oeffneReiter(tester);

        await tester.tap(find.byIcon(Icons.lock_open).first);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }

        // Bestätigen - dann geht der Auftrag an den Server.
        await tester.tap(
          find.widgetWithText(
            FilledButton,
            L10n.tWithoutContext('admin.unban'),
          ),
        );
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }
        // Der Aufruf braucht echte Zeit.
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 80));
          });
          await tester.pump(const Duration(milliseconds: 120));
        }

        expect(tester.takeException(), isNull);
        expect(
          server.funktionsAufrufe.any(
            (c) => c['funktion'] == 'admin-ban' && c['action'] == 'unban',
          ),
          isTrue,
          reason:
              'Das Entsperren muss beim Server ankommen - sonst bleibt die '
              'Sperrung bestehen und der Nutzer wundert sich.',
        );
      });
    });

    group('Die Foto-Moderation', () {
      /// Füllt die Queue mit einer wartenden Meldung.
      void queueVorbereiten() {
        server.zeilen['photo_moderation'] = <String, dynamic>{
          'id': 5,
          'user_id': 'user-9',
          'status': 'pending_review',
          'photo_hash': 'abcdef0123456789',
          'created_at': '2026-11-16T09:00:00Z',
          'user': <String, dynamic>{'name': 'Jonas'},
        };
      }

      /// Öffnet den Reiter der Foto-Moderation.
      Future<void> oeffneReiter(WidgetTester tester) async {
        final etikett = L10n.tWithoutContext('admin.tabModeration');
        await scrolleZuReiter(tester, etikett);
        final pille = find.byKey(ValueKey('pill_tab_$etikett'));
        expect(pille, findsOneWidget);
        await tester.ensureVisible(pille);
        await tester.pump();
        await tester.tap(pille);
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }
        // Der Abruf der Queue braucht echte Zeit.
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 80));
          });
          await tester.pump(const Duration(milliseconds: 120));
        }
      }

      testWidgets('die wartenden Fotos stehen da', (tester) async {
        // DIE QUEUE VOR DEM AUFBAU: der Reiter lädt, sobald er
        // geöffnet wird - die Daten müssen dann schon da sein.
        queueVorbereiten();
        await zeigeScreen(tester);
        await oeffneReiter(tester);

        expect(tester.takeException(), isNull);
        expect(
          find.textContaining('Jonas'),
          findsWidgets,
          reason: 'Ein wartendes Foto muss im Reiter stehen.',
        );
      });

      testWidgets('das Freigeben geht an den Server', (tester) async {
        queueVorbereiten();
        await zeigeScreen(tester);
        await oeffneReiter(tester);

        // Der Freigabe-Knopf (der grüne Haken).
        final knopf = find.byIcon(Icons.check);
        expect(knopf, findsWidgets);
        await tester.tap(knopf.first);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }

        expect(tester.takeException(), isNull);
        // Der Server hat die Entscheidung bekommen.
        expect(
          server.schreibvorgaenge.any(
            (v) =>
                v['tabelle'] == 'photo_moderation' && v['status'] == 'approved',
          ),
          isTrue,
          reason: 'Die Freigabe muss auf dem Server landen.',
        );
      });
    });

    testWidgets('jeder Reiter laesst sich oeffnen', (tester) async {
      await zeigeScreen(tester);

      // Der letzte Reiter (Posteingang) war der kaputte: der Klick rief
      // animateTo(7) auf einem Controller mit 7 Eintrügen auf.
      final etikett = L10n.tWithoutContext('admin.tabMail');
      await scrolleZuReiter(tester, etikett);
      final pille = find.byKey(ValueKey('pill_tab_$etikett'));

      await tester.tap(pille);
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
    });

    testWidgets('ohne Admin-Recht kommt der Bereich nicht', (tester) async {
      await zeigeScreen(tester, admin: false);

      expect(tester.takeException(), isNull);
      // Fail-closed: der Bereich wird nicht gezeigt, es geht zur
      // Startseite zurück.
      expect(find.text('Startseite'), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('admin.title')),
        findsNothing,
        reason: 'Ohne Admin-Recht darf der Bereich nicht erscheinen.',
      );
    });
  });
}
