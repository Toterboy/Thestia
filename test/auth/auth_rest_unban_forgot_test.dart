// Die Entsperrungsanfrage und "Passwort vergessen?" - die zwei
// einfachen Auth-Bildschirme.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/auth/unban_request_screen.dart 29 offene Zeilen und für
// lib/screens/auth/forgot_password_screen.dart 28 - beide Bildschirme
// waren komplett ungetestet. Genau hier entscheidet ein gesperrter
// Nutzer, ob er wieder hereinkommt, und ein vergessliches Mitglied, ob
// es sein Passwort zurückbekommt.
//
// DER WEG: Die Anfrage geht an die Edge Function "request-unban" (der
// Ersatz-Server im RAM beantwortet sie), das Passwort-Zurücksetzen an
// den Auth-Endpunkt "recover". Ein Test stellt zusätzlich einen Server,
// der die Antwort ZURÜCKHÄLT (eine Warteschleife ohne Zeit) - so ist
// der Ladezustand im Button sichtbar, ohne gegen die Uhr zu wetteifern.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Antrag geht mit getrimmter Adresse und Grund an den Server,
//     und danach steht die Bestätigung da,
//   * eine kaputte Adresse wird vor dem Absenden abgewiesen,
//   * ein Fehler des Dienstes wird als SnackBar gemeldet (eigene
//     Meldung des Dienstes), ein unerwarteter Fehler als allgemeiner
//     Text,
//   * der Weg zurück zum Login funktioniert (auf beiden Bildschirmen),
//   * "Passwort vergessen?" zeigt den Ladezustand, danach die
//     Bestätigung mit dem Weg zurück zum Login,
//   * ein fehlschlagender Versand wird gemeldet (nicht verschluckt),
//   * eine ungültige Adresse wird vor dem Versand abgewiesen.
//
// WARUM DIE WARTESCHLEIFE OHNE ZEIT: Ein verzögerter Server (echte
// Sekunden) macht den Test langsam und auf langsamen Rechnern instabil.
// Ein abgeschlossenes Signal ("der Test gibt die Antwort frei") ist
// deterministisch - der Ladezustand bleibt sichtbar, solange der Test
// es will.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/auth/forgot_password_screen.dart';
import 'package:thestia/screens/auth/unban_request_screen.dart';
import 'package:thestia/services/auth/auth_exception.dart';
import 'package:thestia/services/verification/unban_request_service.dart';
import 'package:thestia/widgets/common/buttons.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Ersatz-Server, der eine Antwort zurückhalten kann.
///
/// DER GRUND: Der Ladezustand ("Wird gesendet...") entsteht zwischen
/// Klick und Antwort. Reagiert der Server sofort, ist dieser Zustand
/// im Test nicht zu sehen - und genau er ist die Rückmeldung, dass die
/// Anfrage rausgegangen ist. [halteAn] hält die Antwort fest, bis der
/// Test sie freigibt.
class _Server extends http.BaseClient {
  _Server(this.basis);

  final FakeSupabaseServer basis;

  /// Hält die Antwort der "recover"-Anfrage fest (null = freigeben).
  Completer<void>? halteAn;

  /// Die Edge-Function "request-unban" antwortet mit diesem Fehler.
  ({int status, String body})? unbanFehler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final pfad = request.url.path;
    final warte = halteAn;
    if (warte != null && pfad.contains('/auth/v1/recover')) {
      await warte.future;
    }
    if (unbanFehler != null && pfad.contains('/functions/v1/request-unban')) {
      return http.StreamedResponse(
        Stream<List<int>>.value(utf8.encode(unbanFehler!.body)),
        unbanFehler!.status,
        headers: <String, String>{'content-type': 'application/json'},
        request: request,
      );
    }
    return basis.send(request);
  }
}

/// Der Dienst als Ersatz, der mit einem beliebigen Fehler wirft.
///
/// DER GRUND: Der echte Dienst übersetzt jeden Fehler in eine
/// [AppException] - der Zweig "unerwarteter Fehler" im Bildschirm ist
/// damit über den echten Dienst nie zu erreichen. Die Ersatz-Klasse
/// implementiert die Schnittstelle und wirft bewusst etwas anderes.
class _WerfenderUnban implements UnbanRequestService {
  _WerfenderUnban(this.fehler);

  final Object fehler;

  /// Die aufgezeichneten Anträge (Adresse + Grund).
  final List<Map<String, String>> antraege = <Map<String, String>>[];

  @override
  Future<void> submitUnbanRequest({
    required String email,
    required String reason,
  }) async {
    antraege.add(<String, String>{'email': email, 'reason': reason});
    throw fehler;
  }
}

void main() {
  late _Server server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();

    server = _Server(FakeSupabaseServer(userId: 'ich'));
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
    // Die Edge-Functions des Clients brauchen ein Zugriffs-Token -
    // ohne Sitzung wartet der Aufruf auf eine Aktualisierung, die nie
    // kommt. Für den Test ist die Sitzung egal (die Funktion ist
    // öffentlich), aber der Aufrufweg muss durchgehen.
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    server.basis.pfade.clear();
    server.basis.funktionsAufrufe.clear();
    server.unbanFehler = null;
    server.halteAn = null;
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// Baut einen Router mit den drei Wegen der beiden Bildschirme.
  GoRouter baueRouter(String start, Widget screen) {
    final router = GoRouter(
      initialLocation: start,
      routes: [
        GoRoute(path: start, builder: (context, state) => screen),
        GoRoute(
          path: AppRoutes.login,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Anmeldung'))),
        ),
      ],
    );
    addTearDown(router.dispose);
    return router;
  }

  /// Zeigt den Bildschirm im Router.
  Future<void> zeigeScreen(
    WidgetTester tester, {
    required String start,
    required Widget screen,
    UnbanRequestService? unbanDienst,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (unbanDienst != null)
            unbanRequestServiceProvider.overrideWithValue(unbanDienst),
        ],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: baueRouter(start, screen),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Lässt die echte Ereignisschleife laufen, bis [fertig] eintritt.
  ///
  /// WICHTIG: HTTP-Anfragen laufen im Widget-Test nur in
  /// `tester.runAsync(...)` - mit blossem Pump bleibt die Anfrage
  /// stehen und der Server sieht nichts.
  Future<void> lassNetzLaufen(
    WidgetTester tester, {
    bool Function()? fertig,
  }) async {
    var treffer = false;
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      await tester.pump(const Duration(milliseconds: 60));
      if (fertig != null && fertig()) {
        treffer = true;
        break;
      }
    }
    // NACH dem Treffer noch ein paar Runden: Der Server hat die Anfrage
    // gesehen, aber die ANTWORT muss noch verarbeitet werden.
    if (treffer) {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.pump(const Duration(milliseconds: 60));
      }
    }
  }

  /// Die Begründung, die lang genug ist (mindestens 20 Zeichen).
  const String grund =
      'Ich habe den Zugang aus Versehen gesperrt - bitte prüft das.';

  group('Der Entsperrungsantrag', () {
    testWidgets('geht an den Server und zeigt danach die Bestaetigung', (
      tester,
    ) async {
      await zeigeScreen(
        tester,
        start: AppRoutes.unbanRequest,
        screen: const UnbanRequestScreen(initialEmail: ' lena@example.de '),
      );

      await tester.enterText(find.byType(TextFormField).at(1), '  $grund  ');
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('unban.send')));
      await tester.pump();
      await lassNetzLaufen(
        tester,
        fertig: () => server.basis.funktionsAufrufe.isNotEmpty,
      );

      expect(tester.takeException(), isNull);
      final aufruf = server.basis.funktionsAufrufe.single;
      expect(aufruf['funktion'], 'request-unban');
      expect(
        aufruf['email'],
        'lena@example.de',
        reason:
            'Die Adresse wird getrimmt geschickt - ein Leerzeichen am Rand '
            'wuerde die Sperre nie finden.',
      );
      expect(aufruf['reason'], grund, reason: 'Auch der Grund wird getrimmt.');

      // Der Bildschirm wechselt auf die Bestätigung.
      expect(
        find.text(L10n.tWithoutContext('unban.doneTitle')),
        findsOneWidget,
        reason:
            'Nach dem Absenden muss der Nutzer sehen, dass sein Antrag '
            'angekommen ist.',
      );
      expect(find.text(L10n.tWithoutContext('unban.doneBody')), findsOneWidget);

      // Und der Weg zurück zum Login funktioniert.
      await tester.tap(find.text(L10n.tWithoutContext('unban.backToLogin')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Anmeldung'), findsOneWidget);
    });

    testWidgets('eine kaputte Adresse wird vor dem Absenden abgewiesen', (
      tester,
    ) async {
      await zeigeScreen(
        tester,
        start: AppRoutes.unbanRequest,
        screen: const UnbanRequestScreen(),
      );

      await tester.enterText(find.byType(TextFormField).at(0), 'keine-mail');
      await tester.enterText(find.byType(TextFormField).at(1), grund);
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('unban.send')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.text(L10n.tWithoutContext('unban.emailInvalid')),
        findsOneWidget,
        reason: 'Ohne gültige Adresse findet der Server die Sperre nicht.',
      );
      expect(
        server.basis.funktionsAufrufe,
        isEmpty,
        reason: 'Bei einer kaputten Adresse geht nichts an den Server.',
      );
    });

    testWidgets('ein Fehler des Dienstes wird als eigene Meldung gezeigt', (
      tester,
    ) async {
      server.unbanFehler = (status: 500, body: '{"error":"zu oft gesendet"}');
      await zeigeScreen(
        tester,
        start: AppRoutes.unbanRequest,
        screen: const UnbanRequestScreen(initialEmail: 'lena@example.de'),
      );

      await tester.enterText(find.byType(TextFormField).at(1), grund);
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('unban.send')));
      await tester.pump();
      await lassNetzLaufen(
        tester,
        fertig: () => find.byType(SnackBar).evaluate().isNotEmpty,
      );

      expect(
        find.text(L10n.tWithoutContext('unban.doneTitle')),
        findsNothing,
        reason: 'Nach einem Fehler gibt es keine Bestätigung.',
      );
      expect(find.byType(SnackBar), findsOneWidget);
    });

    testWidgets('ein unerwarteter Fehler bekommt den allgemeinen Text', (
      tester,
    ) async {
      final dienst = _WerfenderUnban(StateError('unerwartet'));
      await zeigeScreen(
        tester,
        start: AppRoutes.unbanRequest,
        screen: const UnbanRequestScreen(initialEmail: 'lena@example.de'),
        unbanDienst: dienst,
      );

      await tester.enterText(find.byType(TextFormField).at(1), grund);
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('unban.send')));
      await tester.pump();
      await lassNetzLaufen(
        tester,
        fertig: () => find.byType(SnackBar).evaluate().isNotEmpty,
      );

      expect(dienst.antraege, hasLength(1));
      expect(
        find.text(
          'Der Antrag konnte nicht gesendet werden. '
          'Bitte versuche es später erneut.',
        ),
        findsOneWidget,
        reason:
            'Nur die Meldung des DIENTES darf durchgereicht werden - ein '
            'unerwarteter Fehler bekommt den allgemeinen Text (keine '
            'internen Details in der Oberflaeche).',
      );
    });

    testWidgets('eine eigene Meldung des Dienstes wird durchgereicht', (
      tester,
    ) async {
      final dienst = _WerfenderUnban(AppException('Rate-Limit erreicht.'));
      await zeigeScreen(
        tester,
        start: AppRoutes.unbanRequest,
        screen: const UnbanRequestScreen(initialEmail: 'lena@example.de'),
        unbanDienst: dienst,
      );

      await tester.enterText(find.byType(TextFormField).at(1), grund);
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('unban.send')));
      await tester.pump();
      await lassNetzLaufen(
        tester,
        fertig: () => find.byType(SnackBar).evaluate().isNotEmpty,
      );

      expect(
        find.text('Rate-Limit erreicht.'),
        findsOneWidget,
        reason:
            'Eine kuratierte Meldung des Dienstes hilft dem Nutzer mehr als '
            'ein allgemeiner Text.',
      );
    });

    testWidgets('der Rueckweg zum Login geht auch ohne Antrag', (tester) async {
      await zeigeScreen(
        tester,
        start: AppRoutes.unbanRequest,
        screen: const UnbanRequestScreen(),
      );

      await tester.tap(find.text(L10n.tWithoutContext('unban.backToLogin')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Anmeldung'), findsOneWidget);
    });
  });

  group('Passwort vergessen', () {
    testWidgets('der Ladezustand steht im Button, danach die Bestaetigung', (
      tester,
    ) async {
      server.halteAn = Completer<void>();
      await zeigeScreen(
        tester,
        start: AppRoutes.forgotPassword,
        screen: const ForgotPasswordScreen(),
      );

      await tester.enterText(
        find.byType(TextFormField).first,
        'lena@example.de',
      );
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('forgot.sendLink')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // DER LADEZUSTAND: Die Anfrage ist raus, die Antwort noch nicht da.
      // (Der Knopf ersetzt seinen Text dabei durch einen Ladekreis.)
      final knopf = tester.widget<PrimaryButton>(find.byType(PrimaryButton));
      expect(
        knopf.loading,
        isTrue,
        reason:
            'Der Nutzer muss sehen, dass gerade gesendet wird - sonst klickt '
            'er mehrfach.',
      );

      // Die Antwort freigeben - erst jetzt kommt die Bestätigung.
      server.halteAn!.complete();
      server.halteAn = null;
      await lassNetzLaufen(
        tester,
        fertig: () => find
            .text(L10n.tWithoutContext('forgot.sentBody'))
            .evaluate()
            .isNotEmpty,
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('forgot.sentBody')),
        findsOneWidget,
        reason: 'Nach dem Versand sagt die App, dass die Mail raus ist.',
      );
      expect(find.text(L10n.tWithoutContext('forgot.sentBox')), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('forgot.toLogin')),
        findsOneWidget,
        reason: 'Der Knopf führt danach zurück zur Anmeldung.',
      );

      await tester.tap(find.text(L10n.tWithoutContext('forgot.toLogin')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Anmeldung'), findsOneWidget);
    });

    testWidgets('ein fehlgeschlagener Versand wird gemeldet', (tester) async {
      server.basis.fehlerAntworten['/auth/v1/recover'] = (
        status: 500,
        body: '{"msg":"Server kaputt"}',
      );
      await zeigeScreen(
        tester,
        start: AppRoutes.forgotPassword,
        screen: const ForgotPasswordScreen(),
      );

      await tester.enterText(
        find.byType(TextFormField).first,
        'lena@example.de',
      );
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('forgot.sendLink')));
      await tester.pump();
      await lassNetzLaufen(
        tester,
        fertig: () => find.byType(SnackBar).evaluate().isNotEmpty,
      );

      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('forgot.sentBody')),
        findsNothing,
        reason:
            'Ohne Bestaetigung glaubt der Nutzer, die Mail sei unterwegs - '
            'und wartet vergeblich.',
      );
    });

    testWidgets('eine kaputte Adresse wird vor dem Versand abgewiesen', (
      tester,
    ) async {
      await zeigeScreen(
        tester,
        start: AppRoutes.forgotPassword,
        screen: const ForgotPasswordScreen(),
      );

      await tester.enterText(find.byType(TextFormField).first, 'kaputt@');
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('forgot.sendLink')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text(L10n.tWithoutContext('forgot.sentBody')), findsNothing);
      expect(
        server.basis.pfade.where((p) => p.contains('/auth/v1/recover')),
        isEmpty,
        reason: 'Ohne gültige Adresse geht keine Mail raus.',
      );
    });
  });
}
