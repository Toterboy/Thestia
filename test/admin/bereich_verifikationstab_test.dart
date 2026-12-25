// Der Verifizierungs-Reiter des Admin-Bereichs: Prüfen, Ansehen und
// Ablehnen einer offenen Verifizierung und die Stichproben der
// Auto-Freigaben.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/admin/parts/verificationtabstate.dart 43 offene Zeilen.
// Getestet war bisher nur das Anzeigen der Listen - die AKTIONEN
// (Freigeben, Ablehnen, Video ansehen), die Stichproben-Liste und die
// Fehlerwege waren unbedeckt. Genau dort sitzt aber die Entscheidung,
// ob jemand auf der Plattform bleiben darf.
//
// DER WEG: Der Bildschirm läuft gegen den Ersatz-Server aus
// test/support/fake_supabase_server.dart. Die Edge Functions
// ("verify-account", "verification-media") beantwortet dieser Fake -
// so ist sichtbar, WAS an den Server geschickt wurde. Der URL-Öffner
// (Video ansehen) wird durch eine Attrappe ersetzt: im Test gibt es
// keinen Browser.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Auto-Freigaben stehen als Stichproben unter der Queue,
//   * die Stichproben-RPC darf fehlen, ohne die Queue zu brechen,
//   * ein Ladefehler wird mit Wiederholen gezeigt,
//   * Freigeben und Ablehnen schicken genau diese Entscheidung,
//   * ein Fehler beim Prüfen wird dem Admin gemeldet,
//   * "Video ansehen" ohne URL, mit Browserfehler und mit Erfolg.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;
// Die Schnittstellen-Pakete kommen nur transitiv mit - der Test ersetzt
// den URL-Öffner des Browsers (im Test gibt es keinen).
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/admin/admin_screen.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der URL-Öffner des Browsers als Attrappe.
///
/// DER GRUND: `launchUrl` spricht das url_launcher-Plugin an. Ohne
/// Ersatz kommt im Test keine Antwort zurück - der Bildschirm würde an
/// einer Stelle hängen, an der er nichts falsch macht.
class _ErsatzUrlLauncher extends UrlLauncherPlatform {
  /// Was soll der Browser melden? false = "konnte nicht öffnen".
  bool oeffnet = true;

  /// Die übergebenen URLs (zum Nachprüfen).
  final List<String> geoeffnet = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    geoeffnet.add(url);
    return oeffnet;
  }
}

void main() {
  late FakeSupabaseServer server;
  late _ErsatzUrlLauncher browser;

  /// Der URL-Öffner, der vor der Attrappe im Spiel war.
  late UrlLauncherPlatform vorherigerOeffner;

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

    browser = _ErsatzUrlLauncher();
    vorherigerOeffner = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = browser;
    addTearDown(() {
      UrlLauncherPlatform.instance = vorherigerOeffner;
    });
  });

  /// Baut den Admin-Bereich und öffnet den Verifizierungs-Reiter.
  ///
  /// Der Bildschirm ist BREIT (wie auf einem Tablet): die Reiter-Leiste
  /// ist horizontal scrollbar - auf einem Telefon liegen die hinteren
  /// Reiter außerhalb des Bildschirms.
  Future<void> zeigeVerifizierungen(WidgetTester tester) async {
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
    // Verifizierungs-Bereich - deshalb zuerst eintreten, wie es der
    // Nutzer über die Übersicht täte. Danach ist die Reiter-Leiste da.
    final eintrag = find.text(L10n.tWithoutContext('admin.tabReports'));
    expect(eintrag, findsOneWidget, reason: 'Die Übersicht muss da sein.');
    await tester.tap(eintrag);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    final pille = find.byKey(
      ValueKey('pill_tab_${L10n.tWithoutContext('admin.tabVerification')}'),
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

  /// Ein Fall der Verifizierung, wie ihn der Server liefert.
  ///
  /// [eingereicht] ist bewusst das Feld `submittedAt` - der Reiter
  /// rechnet es in die lokale Zeit um (ohne gültiges Datum geschieht
  /// das nicht).
  Map<String, dynamic> fall({
    String name = 'Mira',
    String userId = 'user-42',
    String status = 'pending',
    double? angegeben = 30,
    double? ki = 31,
    String? eingereicht = '2026-11-14T10:00:00Z',
  }) => <String, dynamic>{
    'userId': userId,
    'name': name,
    'status': status,
    'statedAge': angegeben,
    'estimatedAge': ki,
    'submittedAt': eingereicht,
  };

  group('Der Verifizierungs-Reiter', () {
    testWidgets('die Auto-Freigaben stehen als Stichproben da', (tester) async {
      server.rpcAntworten['admin_list_pending_verifications'] = [fall()];
      server.rpcAntworten['admin_list_auto_verifications'] = [
        fall(
          name: 'Auto-Freigabe',
          userId: 'user-7',
          status: 'auto_approved',
          eingereicht: '2026-11-13T09:00:00Z',
        ),
      ];
      await zeigeVerifizierungen(tester);

      expect(tester.takeException(), isNull);
      // Die Queue steht oben ...
      expect(find.text('Mira'), findsOneWidget);
      // ... die Stichproben darunter. Sie sind die Kontrolle dafür,
      // dass die automatischen Freigaben nicht missbraucht werden.
      expect(
        find.text(L10n.tWithoutContext('admin.auditTitle')),
        findsOneWidget,
      );
      expect(find.text('Auto-Freigabe'), findsOneWidget);
      expect(find.text('user-7'), findsOneWidget);
    });

    testWidgets('ohne Stichproben-RPC bleibt die Queue stehen', (tester) async {
      // Migration 120 noch nicht deployed: die Stichproben-RPC fehlt.
      // Die Pending-Queue darf davon NICHT mitbrechen.
      server.rpcFehler.add('admin_list_auto_verifications');
      server.rpcAntworten['admin_list_pending_verifications'] = [fall()];
      await zeigeVerifizierungen(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('Mira'), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('admin.auditEmpty')),
        findsOneWidget,
        reason: 'Ohne Stichproben muss der leere Stand sichtbar sein.',
      );
    });

    testWidgets('ein Ladefehler wird mit Wiederholen gezeigt', (tester) async {
      server.rpcFehler.add('admin_list_pending_verifications');
      await zeigeVerifizierungen(tester);

      expect(tester.takeException(), isNull);
      // Der Fehler steht da - nicht die leere Liste ("nichts zu tun").
      // Der Text kommt aus dem Schlüssel 'admin.error': die freundliche
      // Meldung, der Rohfehler geht ins interne appLog (Sicherheits-
      // Runde). Der Prüfgehalt bleibt: DER FEHLER IST SICHTBAR.
      expect(
        find.textContaining(L10n.tWithoutContext('admin.error')),
        findsWidgets,
        reason: 'Der Admin muss sehen, dass das Laden fehlschlug.',
      );
      expect(find.byIcon(Icons.refresh), findsOneWidget);

      // Und beim Wiederholen kommt die Liste.
      server.rpcFehler.clear();
      server.rpcAntworten['admin_list_pending_verifications'] = [fall()];
      await tester.tap(find.byIcon(Icons.refresh));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      await lassServerArbeiten(tester);

      expect(find.text('Mira'), findsOneWidget);
    });

    testWidgets('Freigeben schickt die Freigabe an den Server', (tester) async {
      server.rpcAntworten['admin_list_pending_verifications'] = [fall()];
      await zeigeVerifizierungen(tester);

      await tester.tap(find.byTooltip(L10n.tWithoutContext('admin.approve')));
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      final aufrufe = server.funktionsAufrufe.where(
        (c) => c['funktion'] == 'verify-account',
      );
      expect(
        aufrufe,
        isNotEmpty,
        reason: 'Die Freigabe muss beim Server ankommen.',
      );
      expect(aufrufe.first['action'], 'review');
      expect(aufrufe.first['targetUserId'], 'user-42');
      expect(aufrufe.first['isVerified'], isTrue);
    });

    testWidgets('Ablehnen schickt die Ablehnung an den Server', (tester) async {
      server.rpcAntworten['admin_list_pending_verifications'] = [fall()];
      await zeigeVerifizierungen(tester);

      await tester.tap(
        find.byTooltip(L10n.tWithoutContext('admin.rejectWithVideo')),
      );
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      final aufrufe = server.funktionsAufrufe.where(
        (c) => c['funktion'] == 'verify-account',
      );
      expect(aufrufe, isNotEmpty);
      expect(
        aufrufe.first['isVerified'],
        isFalse,
        reason: 'Ablehnen darf nicht als Freigabe beim Server landen.',
      );
    });

    testWidgets('ein Fehler beim Prüfen wird gemeldet', (tester) async {
      server.rpcAntworten['admin_list_pending_verifications'] = [fall()];
      // Die Function schweigt (500) - der Admin darf das nicht im
      // Dunkeln lassen.
      server.fehlerAntworten['/functions/v1/verify-account'] = (
        status: 500,
        body: '{"message":"Verboten"}',
      );
      await zeigeVerifizierungen(tester);

      await tester.tap(find.byTooltip(L10n.tWithoutContext('admin.approve')));
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining(L10n.tWithoutContext('admin.reviewFailed')),
        findsWidgets,
        reason:
            'Der Admin muss erfahren, dass die Entscheidung nicht '
            'durchging - sonst denkt er, der Fall sei erledigt.',
      );
    });

    testWidgets('Video ansehen ohne URL meldet den Fehler', (tester) async {
      server.rpcAntworten['admin_list_pending_verifications'] = [fall()];
      // Die Function antwortet, aber ohne 'url'.
      server.funktionsAntworten['verification-media'] = <String, dynamic>{};
      await zeigeVerifizierungen(tester);

      await tester.tap(
        find.byTooltip(L10n.tWithoutContext('admin.watchVideo')),
      );
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('Video konnte nicht geladen werden'),
        findsWidgets,
        reason:
            'Ohne Video-URL kann der Admin nicht prüfen - er muss '
            'das erfahren.',
      );
    });

    testWidgets('ein Browserfehler beim Video wird gemeldet', (tester) async {
      server.rpcAntworten['admin_list_pending_verifications'] = [fall()];
      server.funktionsAntworten['verification-media'] = <String, dynamic>{
        'url': 'https://example.com/video.mp4',
      };
      // Der Browser meldet: konnte nicht öffnen.
      browser.oeffnet = false;
      await zeigeVerifizierungen(tester);

      await tester.tap(
        find.byTooltip(L10n.tWithoutContext('admin.watchVideo')),
      );
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      // Die URL kam wirklich beim Browser an ...
      expect(
        browser.geoeffnet,
        contains('https://example.com/video.mp4'),
        reason: 'Die Video-URL muss an den Browser übergeben werden.',
      );
      // ... und der Misserfolg wird gemeldet.
      expect(
        find.textContaining('Video konnte nicht geladen werden'),
        findsWidgets,
      );
    });

    testWidgets('das Video wird im Browser geöffnet', (tester) async {
      server.rpcAntworten['admin_list_pending_verifications'] = [fall()];
      server.funktionsAntworten['verification-media'] = <String, dynamic>{
        'url': 'https://example.com/video.mp4',
      };
      browser.oeffnet = true;
      await zeigeVerifizierungen(tester);

      await tester.tap(
        find.byTooltip(L10n.tWithoutContext('admin.watchVideo')),
      );
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      expect(browser.geoeffnet, contains('https://example.com/video.mp4'));
      // Kein Fehler - das Video war erreichbar.
      expect(
        find.textContaining('Video konnte nicht geladen werden'),
        findsNothing,
      );
    });
  });
}
