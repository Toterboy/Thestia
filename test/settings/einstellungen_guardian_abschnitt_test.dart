// Der Kinderschutz-Abschnitt: die Wege rund um Freigabe, PIN und Beenden.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/widgets/settings/guardian_section.dart 47 offene Zeilen - die
// Zustände "Nachfrist", "Übergang mit 18", "wartende Freigabe" und
// "beendete Freigabe" sowie das Beenden selbst.
//
// DER WEG: Der Abschnitt wird in einem Router gebaut (die Knöpfe zur
// Anfrage und zum Übergang navigieren), der Stand kommt wie in der App
// vom Server - die PIN wird dort verglichen, nie im Gerät.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Nachfrist zeigt das Enddatum, unbefristet zeigt "unbefristet",
//   * der Übergang mit 18 wird angezeigt und führt zum Übergangs-Screen,
//   * der PIN-Dialog lässt sich abbrechen,
//   * mit der PIN lässt sich der Rhythmus umstellen und speichern,
//   * das Beenden fragt nach, beendet die Freigabe - und ein Scheitern
//     wird gemeldet,
//   * nach dem Ende und ohne Freigabe kann neu angefragt werden.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/widgets/settings/guardian_section.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Der Ersatz muss schon vor Supabase bereitstehen - der Client
    // legt seine Sitzung dort ab.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockZeitzone();
    // HIVE: der Signal-Dienst liest im Hintergrund seine verschlüsselten
    // Boxen - ohne initialisiertes Hive scheitert der Aufbau.
    await mockHive();

    server = FakeSupabaseServer(userId: 'ich');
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
    SharedPreferences.setMockInitialValues(<String, Object>{});
    server.rpcAntworten.clear();
    server.rpcFehler.clear();
    server.fehlerAntworten.clear();
    server.rpcAufrufe.clear();
    // DER GRUNDSTAND: das Konto steht unter Aufsicht, die Freigabe ist
    // aktiv und es gibt eine PIN. Einzelne Tests stellen das um.
    server.rpcAntworten['get_my_guardian_status'] = <String, dynamic>{
      'consentState': 'granted',
      'supervised': true,
      'status': 'active',
      'age': 17,
      'guardianEmail': 'eltern@example.de',
      'notifyFrequency': 'daily',
      'usageLimitEnabled': true,
      'usageStartMin': 540,
      'usageEndMin': 1200,
      'hasPin': true,
      'accessPolicy': 'until_18',
      'loaded': true,
    };
  });

  /// Baut den Abschnitt in einem Router und wartet auf den Serverstand.
  Future<void> zeigeAbschnitt(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(
            body: SingleChildScrollView(child: GuardianSection()),
          ),
        ),
        GoRoute(
          path: AppRoutes.guardianConsent,
          builder: (context, state) => const Scaffold(
            body: Center(child: Text('Einwilligung anfragen')),
          ),
        ),
        GoRoute(
          path: AppRoutes.guardianTransition,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Übergang mit 18'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(child: MaterialApp.router(routerConfig: router)),
    );
    // Der Stand kommt vom Server - das braucht echte Zeit.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Öffnet den PIN-Dialog und schreibt die PIN hinein.
  Future<void> entsperreMit(WidgetTester tester, String pin) async {
    final knopf = find.text(L10n.tWithoutContext('guardian.pinLocked'));
    expect(knopf, findsOneWidget, reason: 'Der Sperr-Knopf muss da sein.');
    await tester.tap(knopf);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.enterText(find.byType(TextField).first, pin);
    await tester.pump();
    await tester.tap(find.text(L10n.tWithoutContext('common.ok')));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Räumt sichtbare Meldungen weg (sonst bleibt ein Timer übrig).
  Future<void> meldungWeg(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 500));
  }

  group('Der Zugriff der Eltern', () {
    testWidgets('die Nachfrist zeigt das Enddatum', (tester) async {
      server.rpcAntworten['get_my_guardian_status'] = <String, dynamic>{
        'consentState': 'granted',
        'status': 'active',
        'age': 17,
        'accessPolicy': 'grace',
        'accessUntil': '2027-03-15T12:00:00.000Z',
        'loaded': true,
      };
      await zeigeAbschnitt(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('15.03.2027'),
        findsOneWidget,
        reason:
            'Bei der Nachfrist muss das Ende sichtbar sein - sonst weiß '
            'der Nutzer nicht, wie lange der Zugriff noch gilt.',
      );
    });

    testWidgets('unbefristet wird als unbefristet angezeigt', (tester) async {
      server.rpcAntworten['get_my_guardian_status'] = <String, dynamic>{
        'consentState': 'granted',
        'status': 'active',
        'age': 17,
        'accessPolicy': 'indefinite',
        'loaded': true,
      };
      await zeigeAbschnitt(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('guardian.accessIndefinite')),
        findsOneWidget,
        reason: 'Unbefristet ist eine eigene Aussage - sie muss da stehen.',
      );
    });

    testWidgets('der Übergang mit 18 wird angezeigt und ist erreichbar', (
      tester,
    ) async {
      server.rpcAntworten['get_my_guardian_status'] = <String, dynamic>{
        'consentState': 'granted',
        'status': 'active',
        'age': 18,
        'transitionPending': true,
        'loaded': true,
      };
      await zeigeAbschnitt(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('guardian.transitionTitle')),
        findsOneWidget,
        reason:
            'Wer gerade 18 geworden ist, muss den Übergang sehen - sonst '
            'bleibt die alte Freigabe unsichtbar bestehen.',
      );

      await tester.tap(
        find.text(L10n.tWithoutContext('guardian.transitionBtn')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Übergang mit 18'),
        findsOneWidget,
        reason: 'Der Knopf muss zum Übergangs-Screen führen.',
      );
    });
  });

  group('Die PIN', () {
    testWidgets('der Dialog lässt sich abbrechen', (tester) async {
      await zeigeAbschnitt(tester);

      await tester.tap(find.text(L10n.tWithoutContext('guardian.pinLocked')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.text(L10n.tWithoutContext('guardian.pinLocked')),
        findsOneWidget,
        reason: 'Nach dem Abbruch muss der Bereich gesperrt bleiben.',
      );
    });

    testWidgets('mit der PIN lässt sich der Rhythmus umstellen', (
      tester,
    ) async {
      server.rpcAntworten['verify_guardian_pin'] = true;
      await zeigeAbschnitt(tester);
      await entsperreMit(tester, '1234');

      // DER RHYTHMUS: das Aufklappmenü zeigt die vier Abstände.
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.text(L10n.tWithoutContext('guardian.notifyFrequency.weekly')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text(L10n.tWithoutContext('guardian.saveBtn')));
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(tester.takeException(), isNull);
      expect(
        server.rpcAufrufe.any(
          (a) =>
              a['funktion'] == 'set_guardian_settings_with_pin' &&
              a['p_notify_frequency'] == 'weekly',
        ),
        isTrue,
        reason:
            'Die Änderung muss an den Server gehen - die Einstellungen '
            'der Aufsicht gehören dem Elternteil und gelten für alle '
            'Geräte.',
      );
      await meldungWeg(tester);
    });
  });

  group('Das Beenden', () {
    testWidgets('das Beenden fragt nach und beendet die Freigabe', (
      tester,
    ) async {
      await zeigeAbschnitt(tester);

      await tester.tap(
        find.text(L10n.tWithoutContext('guardian.endAccessBtn')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(L10n.tWithoutContext('guardian.confirmEndTitle')),
        findsOneWidget,
        reason: 'Das Beenden ist endgültig - der Nutzer muss es bestätigen.',
      );

      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('guardian.endAccessBtn'),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(tester.takeException(), isNull);
      expect(
        server.rpcAufrufe.any(
          (a) =>
              a['funktion'] == 'revoke_guardian_consent' &&
              a['p_actor'] == 'youth',
        ),
        isTrue,
        reason: 'Der Widerruf muss an den Server gehen.',
      );
    });

    testWidgets('ein Scheitern beim Beenden wird gemeldet', (tester) async {
      // DER GRUND: Erst ein Code aus den Ausnahmen der Datenbank macht
      // das Ergebnis zum Fehler - ein namenloser Serverfehler gilt als
      // "in Ordnung". 'rate_limited' ist so ein Code (Migration 165).
      server.fehlerAntworten['revoke_guardian_consent'] = (
        status: 400,
        body: jsonEncode(<String, dynamic>{'message': 'rate_limited'}),
      );
      await zeigeAbschnitt(tester);

      await tester.tap(
        find.text(L10n.tWithoutContext('guardian.endAccessBtn')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('guardian.endAccessBtn'),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(
        find.text(L10n.tWithoutContext('guardian.errorGeneric')),
        findsOneWidget,
        reason:
            'Ein Scheitern darf nicht still bleiben - sonst glaubt der '
            'Nutzer, die Freigabe sei beendet, und sie gilt weiter.',
      );
      await meldungWeg(tester);
    });

    testWidgets('das Beenden lässt sich abbrechen', (tester) async {
      await zeigeAbschnitt(tester);

      await tester.tap(
        find.text(L10n.tWithoutContext('guardian.endAccessBtn')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(AlertDialog), findsNothing);
      expect(
        server.rpcAufrufe.any(
          (a) => a['funktion'] == 'revoke_guardian_consent',
        ),
        isFalse,
        reason:
            'Beim Abbruch darf die Freigabe NICHT beendet werden - sie '
            'ließe sich nicht zurückholen.',
      );
    });

    testWidgets('die Rueckfrage zeigt das Loeschprotokoll', (tester) async {
      // DSGVO-NACHRÜSTUNG 20.12.2026: "Bei Kontolöschung oder Widerruf
      // der Elternfreigabe genau anzeigen, was SOFORT gelöscht wird,
      // was bei Dritten/Gegenseite bleibt, und welche Nachweisdaten
      // (inkl. Frist/Rechtsgrundlage) vorübergehend liegen bleiben."
      await zeigeAbschnitt(tester);

      await tester.tap(
        find.text(L10n.tWithoutContext('guardian.endAccessBtn')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(AlertDialog), findsOneWidget);
      // Der alte Erklärtext bleibt als Vorspann erhalten.
      expect(
        find.text(L10n.tWithoutContext('guardian.confirmEndText')),
        findsOneWidget,
      );
      // Die drei Gruppen.
      for (final kopf in [
        'prot.sofortTitle',
        'prot.woandersTitle',
        'prot.befristetTitle',
      ]) {
        expect(
          find.text(L10n.tWithoutContext(kopf)),
          findsWidgets,
          reason: 'Die Gruppe "$kopf" muss im Widerruf-Protokoll stehen.',
        );
      }
      // Sofort: die E-Mail der Eltern, aber das Konto bleibt nutzbar
      // (NUTZERENTSCHEIDUNG 20.12.2026).
      expect(find.textContaining('E-Mail-Adresse wird gelöscht'), findsWidgets);
      expect(
        find.textContaining('Konto bleibt weiter nutzbar'),
        findsWidgets,
        reason:
            'Der Widerruf beendet NUR die Aufsicht - keine Sperre '
            'suggerieren.',
      );
      // Befristet: die Ereignisse als Nachweis (180 Tage) und der
      // Link (24 Stunden).
      expect(find.textContaining('180 Tage'), findsWidgets);
      expect(find.textContaining('24 Stunden'), findsWidgets);

      // Aufräumen: der Dialog wird abgebrochen.
      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('im Wartezustand kann die Anfrage erneut geöffnet werden', (
      tester,
    ) async {
      server.rpcAntworten['get_my_guardian_status'] = <String, dynamic>{
        'consentState': 'pending',
        'status': 'pending',
        'age': 17,
        'guardianEmail': 'eltern@example.de',
        'loaded': true,
      };
      await zeigeAbschnitt(tester);

      await tester.tap(find.text(L10n.tWithoutContext('guardian.requestBtn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Einwilligung anfragen'),
        findsOneWidget,
        reason:
            'Solange die Antwort aussteht, muss die Anfrage einsehbar '
            'bleiben - Adressen lassen sich dort korrigieren.',
      );
    });

    testWidgets('im Wartezustand kann die Anfrage beendet werden', (
      tester,
    ) async {
      server.rpcAntworten['get_my_guardian_status'] = <String, dynamic>{
        'consentState': 'pending',
        'status': 'pending',
        'age': 17,
        'guardianEmail': 'eltern@example.de',
        'loaded': true,
      };
      await zeigeAbschnitt(tester);

      expect(
        find.text(L10n.tWithoutContext('guardian.pendingTitle')),
        findsOneWidget,
      );
      await tester.tap(
        find.text(L10n.tWithoutContext('guardian.endAccessBtn')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('guardian.confirmEndTitle')),
        findsOneWidget,
        reason:
            'Auch eine wartende Anfrage lässt sich zurückziehen - aber '
            'nach einer Rückfrage.',
      );
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('guardian.endAccessBtn'),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(
        server.rpcAufrufe.any(
          (a) => a['funktion'] == 'revoke_guardian_consent',
        ),
        isTrue,
      );
    });
  });

  group('Die Anfrage', () {
    testWidgets('nach dem Ende kann neu angefragt werden', (tester) async {
      server.rpcAntworten['get_my_guardian_status'] = <String, dynamic>{
        'consentState': 'revoked',
        'status': 'revoked',
        'age': 17,
        'emailDeletedAt': '2026-11-01T10:00:00.000Z',
        'loaded': true,
      };
      await zeigeAbschnitt(tester);

      expect(
        find.text(L10n.tWithoutContext('guardian.endedTitle')),
        findsOneWidget,
      );
      await tester.tap(find.text(L10n.tWithoutContext('guardian.requestBtn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Einwilligung anfragen'),
        findsOneWidget,
        reason:
            'Nach dem Ende muss der Weg zur neuen Anfrage offen stehen - '
            'sonst ist die Aufsicht ohne Ausweg beendet.',
      );
    });

    testWidgets('ohne Freigabe kann angefragt werden', (tester) async {
      server.rpcAntworten['get_my_guardian_status'] = <String, dynamic>{
        'consentState': 'none',
        'status': 'none',
        'age': 17,
        'loaded': true,
      };
      await zeigeAbschnitt(tester);

      expect(
        find.text(L10n.tWithoutContext('guardian.noConsentTitle')),
        findsOneWidget,
      );
      await tester.tap(find.text(L10n.tWithoutContext('guardian.requestBtn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Einwilligung anfragen'),
        findsOneWidget,
        reason: 'Ohne Freigabe muss die Anfrage erreichbar sein.',
      );
    });
  });
}
