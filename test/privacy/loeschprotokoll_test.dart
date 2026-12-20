// Das Löschprotokoll in allen Lösch-Wegen (DSGVO-Nachrüstung
// 20.12.2026).
//
// DER AUFTRAG: "Bei Kontolöschung oder Widerruf der Elternfreigabe
// genau anzeigen, was SOFORT gelöscht wird, was bei Dritten/Gegenseite
// bleibt, und welche Nachweisdaten (inkl. Frist/Rechtsgrundlage)
// vorübergehend liegen bleiben."
//
// WAS HIER GEPRÜFT WIRD (Inhalts-Test auf Schlüsselwörter):
//   * der Bildschirm "Daten löschen" zeigt die drei Gruppen als ruhige
//     Übersicht - und sie folgt der Auswahl,
//   * der Bestätigungsdialog zeigt dasselbe Protokoll,
//   * nach dem Löschen heißt es "So war es" - mit Protokoll, das sich
//     jederzeit wiederholen lässt,
//   * der Kontolösch-Dialog zeigt die drei Gruppen inklusive der
//     Nachweisdaten (Sperr-Nachweis, gemeldete Bilder, IP-Ereignisse).
// Der Widerruf der Elternfreigabe wird in
// test/settings/einstellungen_guardian_abschnitt_test.dart geprüft.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/auth/auth_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/privacy/delete_data_screen.dart';
import 'package:thestia/services/auth/mfa_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/widgets/common/buttons.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import '../support/router_harness.dart';

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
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
    server.funktionsAufrufe.clear();
    server.funktionsAntworten.clear();
    server.rpcAntworten.clear();
    server.zeilen.clear();
    server.funktionsAntworten['delete-user-data'] = <String, dynamic>{
      'ok': true,
      'geloescht': <String, dynamic>{},
      'warnungen': <dynamic>[],
    };
  });

  /// Baut den Lösch-Bildschirm.
  Future<void> zeigeLoeschScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/delete-data',
      routes: [
        GoRoute(
          path: '/delete-data',
          builder: (context, state) => const DeleteDataScreen(),
        ),
        GoRoute(
          path: AppRoutes.privacy,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Datenschutz'))),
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
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Scrollt, bis [finder] sichtbar ist.
  Future<void> scrollZu(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Wartet, bis der Server geantwortet hat.
  Future<void> warteAufServer(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Prüft, dass die drei Gruppen-Köpfe im Baum stehen.
  void erwarteDreiGruppen() {
    for (final kopf in [
      'prot.sofortTitle',
      'prot.woandersTitle',
      'prot.befristetTitle',
    ]) {
      expect(
        find.text(L10n.tWithoutContext(kopf)),
        findsWidgets,
        reason: 'Die Gruppe "$kopf" muss im Protokoll stehen.',
      );
    }
  }

  group('Das Löschprotokoll im Bildschirm "Daten löschen"', () {
    testWidgets('die Seite zeigt die drei Gruppen als Übersicht', (
      tester,
    ) async {
      await zeigeLoeschScreen(tester);

      expect(tester.takeException(), isNull);
      // Die Übersicht steht unter den Kategorien - dorthin scrollen.
      await scrollZu(
        tester,
        find.text(L10n.tWithoutContext('prot.ueberblick')),
      );
      expect(
        find.text(L10n.tWithoutContext('prot.ueberblick')),
        findsOneWidget,
        reason: 'Die Übersicht braucht ihren ruhigen Kopf.',
      );
      erwarteDreiGruppen();
    });

    testWidgets('die Übersicht sagt zur Auswahl, was woanders bleibt', (
      tester,
    ) async {
      await zeigeLoeschScreen(tester);

      // "Nachrichten" auswählen - dann muss die Gegenseite genannt
      // sein: deren Kopie liegt auf ihrem Gerät.
      await tester.tap(find.byType(CheckboxListTile).at(5));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('anderen Person'),
        findsWidgets,
        reason:
            'Bei gelöschten Nachrichten muss stehen, dass die Kopie auf '
            'dem Gerät der Gegenseite bleibt.',
      );
      expect(
        find.textContaining('180 Tage'),
        findsNothing,
        reason:
            'Ohne Meldungen in der Auswahl gibt es keinen '
            'Meldungs-Nachweis zu nennen.',
      );
    });

    testWidgets('der Bestätigungsdialog zeigt das Protokoll', (tester) async {
      await zeigeLoeschScreen(tester);

      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final knopf = find.byType(PrimaryButton);
      await scrollZu(tester, knopf);
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('del.confirmText')),
        findsOneWidget,
      );
      erwarteDreiGruppen();
      expect(
        find.text(L10n.tWithoutContext('del.irreversible')),
        findsOneWidget,
      );
    });

    testWidgets('nach dem Löschen heißt es "So war es" - mit Protokoll', (
      tester,
    ) async {
      await zeigeLoeschScreen(tester);

      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final knopf = find.byType(PrimaryButton);
      await scrollZu(tester, knopf);
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(
            FilledButton,
            L10n.tWithoutContext('del.deleteBtn'),
          ),
        ),
      );
      await tester.pump();
      await warteAufServer(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('prot.doneTitle')),
        findsOneWidget,
        reason: 'Die Bestätigung sagt "So war es" - mit dem Protokoll.',
      );
      erwarteDreiGruppen();
      expect(
        find.textContaining('Sicherungen des Hosting-Anbieters'),
        findsWidgets,
        reason:
            'Auch die befristeten Nachweisdaten gehören in das '
            'Protokoll - hier die Sicherungen des Hostings.',
      );
    });

    testWidgets('das Protokoll lässt sich jederzeit wiederholen', (
      tester,
    ) async {
      await zeigeLoeschScreen(tester);

      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final knopf = find.byType(PrimaryButton);
      await scrollZu(tester, knopf);
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(
            FilledButton,
            L10n.tWithoutContext('del.deleteBtn'),
          ),
        ),
      );
      await tester.pump();
      await warteAufServer(tester);
      await tester.tap(
        find.widgetWithText(FilledButton, L10n.tWithoutContext('common.ok')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Der Wiederholungs-Eintrag ist da - und zeigt dasselbe nochmal.
      final wiederholen = find.text(L10n.tWithoutContext('prot.showProtocol'));
      await scrollZu(tester, wiederholen);
      await tester.tap(wiederholen);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('prot.doneTitle')),
        findsOneWidget,
        reason: 'Die Zusammenfassung "So war es" ist wiederholbar.',
      );
      erwarteDreiGruppen();
    });
  });

  group('Das Löschprotokoll bei der Kontolöschung', () {
    /// Baut den Datenschutz-Screen mit dem Lösch-Ablauf.
    Future<TestAuth> zeigeDatenschutz(
      WidgetTester tester, {
      MfaStatus mfa = const MfaStatus.initial(),
    }) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final auth = TestAuth();
      final container = ProviderContainer(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(TestSpeicher()),
          secureProfileStoreProvider.overrideWithValue(TestKeystore()),
          profileProvider.overrideWith((ref) => TestProfil()),
          authProvider.overrideWith(
            (ref) =>
                AuthNotifier(auth, ref.read(profileProvider.notifier), ref),
          ),
          mfaStatusProvider.overrideWith((ref) => mfa),
        ],
      );
      addTearDown(container.dispose);

      final router = GoRouter(
        initialLocation: AppRoutes.privacy,
        routes: appRoutes(),
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      return auth;
    }

    testWidgets('der Dialog zeigt die drei Gruppen mit den Nachweisen', (
      tester,
    ) async {
      await zeigeDatenschutz(tester);

      final knopf = find.text(L10n.tWithoutContext('privacy.deleteAccount'));
      if (knopf.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          knopf,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
      }
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsOneWidget);
      erwarteDreiGruppen();

      // SCHLÜSSELWÖRTER der drei Gruppen.
      expect(
        find.textContaining('Kopie auf dem Gerät der anderen Person'),
        findsWidgets,
        reason: '"Bleibt woanders" nennt die Kopie bei der Gegenseite.',
      );
      expect(
        find.textContaining('Sperrliste'),
        findsWidgets,
        reason: 'Der Sperr-Nachweis ist ein befristeter Nachweis.',
      );
      expect(
        find.textContaining('30 Tage'),
        findsWidgets,
        reason: 'Die Frist der Sicherheits-Ereignisse muss genannt sein.',
      );
      expect(
        find.textContaining('90 Tage'),
        findsWidgets,
        reason: 'Die Frist für gemeldete Bilder/Ausweis-Zugriffe.',
      );
      expect(
        find.textContaining('365 Tage'),
        findsWidgets,
        reason: 'Die harte Grenze für gemeldete Bilder.',
      );
    });
  });
}
