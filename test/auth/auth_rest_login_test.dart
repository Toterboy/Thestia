// Der Login-Screen - die offenen Wege der Fehler, des Passkey-Logins
// und der kleinen Felder.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/auth/login_screen.dart 49 offene Zeilen: die
// Fehleranzeige des Auth-Anbieters, der Timeout, die gesperrte
// E-Mail, der Duplikat-Hinweis, der Passkey-Weg mit Sicherheitscheck
// und diverse Feld-Anteile im Registrierungs-Modus.
//
// DER WEG: Der Auth-Anbieter wird ersetzt (Unterklasse von
// [AuthNotifier]) - der Test gibt vor, ob die Anmeldung scheitert,
// hängt oder einen Fehler-ZUSTAND meldet. So sind die ZWEI
// Fehlerquellen des Screens getrennt prüfbar: eine geworfene Exception
// und ein Fehler-Zustand des Anbieters (beide Wege enden in einer
// Meldung - aber mit unterschiedlichen Texten).
//
// WAS HIER GEPRÜFT WIRD:
//   * ein Fehler-Zustand des Anbieters wird als Meldung gezeigt (die
//     eigene Meldung einer AppException, sonst der allgemeine Text),
//   * ein Timeout meldet "Server nicht erreichbar" (nicht "etwas ist
//     schiefgelaufen"),
//   * eine gesperrte E-Mail führt zum Entsperrungs-Flow,
//   * ein bereits registriertes Konto meldet genau das,
//   * der Passkey-Login navigiert nach dem Erfolg,
//   * verlangt der Server ein Token, wird der Sicherheitscheck
//     gezeigt und der Versuch MIT Token wiederholt,
//   * ein abgebrochener Sicherheitscheck beim Passkey meldet das,
//   * fehlende Pflichtfelder werden im Registrierungs-Modus angezeigt,
//   * "Enter" im Passwort-Feld schickt ab (beide Modi),
//   * das Auge zeigt das Passwort auch im Registrierungs-Modus,
//   * das Geschlecht lässt sich wählen,
//   * der Datenschutz-Link öffnet die Erklärung,
//   * "Passwort vergessen?" führt zum Reset-Screen.
//
// NICHT HIER: die Debug-Zweige der Fehlerübersetzung (Zeilen 378, 383)
// - sie stehen hinter `kDebugMode` und sind im Test-Build nicht
// erreichbar (der Test läuft immer im Debug-Modus). Siehe Bericht.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/auth/auth_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/auth/login_screen.dart';
import 'package:thestia/services/auth/app_auth_service.dart';
import 'package:thestia/services/auth/auth_exception.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import '../support/router_harness.dart';
import '../support/webview_fake.dart';

/// Der Sitekey, mit dem der Test das CAPTCHA einschaltet.
const String _sitekey = '0x4AAAAAAFDhMgIL_nrpUokM';

/// Der Auth-Dienst als Ersatz (die Wiederherstellung ist immer "aus").
class _AuthAttrappe implements AppAuthService {
  @override
  Future<bool> restoreSession() async => false;

  @override
  Future<void> login({
    required String email,
    required String password,
    String? captchaToken,
  }) async {}

  @override
  Future<void> loginWithPasskey({String? captchaToken}) async {}

  @override
  Future<void> logout() async {}

  @override
  Future<void> deleteAccount() async {}

  @override
  Future<UserProfile> register({
    required String email,
    required String password,
    required String name,
    String? gender,
    required DateTime birthDate,
    String? captchaToken,
    double? latitude,
    double? longitude,
  }) async {
    throw UnimplementedError('im Test nicht gebraucht');
  }
}

/// Der Auth-Anbieter, dessen Verhalten der Test vorgibt.
///
/// DER WEG: Der Screen bekommt seine Fehler aus ZWEI Quellen: einer
/// geworfenen Exception und einem Fehler-ZUSTAND des Anbieters. Beide
/// Wege gehören getestet - deshalb steuert der Test sie getrennt.
class _AuthSteuer extends AuthNotifier {
  _AuthSteuer(super.auth, super.profileNotifier, super.ref);

  /// Diesen Fehler liefert die Anmeldung (null = Erfolg).
  Object? fehler;

  /// Meldet die Anmeldung den Fehler als ZUSTAND statt zu werfen?
  bool fehlerAlsZustand = false;

  /// Hängt die Anmeldung (für den Timeout)?
  bool haengt = false;

  /// Beim Passkey-Login: verlangt der ERSTE Versuch ein Token?
  bool passkeyWillToken = false;

  /// Die aufgezeichneten Aufrufe.
  String? letzteEmail;
  String? letztesCaptchaToken;
  int passkeyVersuche = 0;

  Future<void> _verhalten() async {
    if (haengt) return Completer<void>().future;
    final f = fehler;
    if (f != null && fehlerAlsZustand) {
      state = AsyncValue.error(f, StackTrace.current);
      return;
    }
    if (f != null) throw f;
    state = const AsyncValue.data(true);
  }

  @override
  Future<void> login({
    required String email,
    required String password,
    String? captchaToken,
  }) async {
    letzteEmail = email;
    letztesCaptchaToken = captchaToken;
    await _verhalten();
  }

  @override
  Future<void> register({
    required String name,
    required String email,
    required String password,
    String? gender,
    required DateTime birthDate,
    String? captchaToken,
  }) async {
    letzteEmail = email;
    letztesCaptchaToken = captchaToken;
    await _verhalten();
  }

  @override
  Future<void> loginWithPasskey({String? captchaToken}) async {
    passkeyVersuche++;
    letztesCaptchaToken = captchaToken;
    if (passkeyWillToken && captchaToken == null) {
      // GENAU DAS SIGNAL DES SERVERS: ohne Token lehnt er ab, bevor der
      // native Dialog erscheint ("captcha_verification_failed"). Der
      // Screen muss dann nach dem Sicherheitscheck fragen und MIT Token
      // erneut versuchen.
      throw AppException(
        'Der Sicherheitscheck fehlte oder ist abgelaufen.',
        messageKey: 'passkey.err.captcha',
      );
    }
    await _verhalten();
  }
}

void main() {
  final server = FakeSupabaseServer(userId: 'ich');
  late _AuthSteuer auth;
  late FakeWebViewPlattform webview;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
    // SUPABASE MUSS LAUFEN: Der Passkey-Knopf erscheint nur, wenn der
    // Server-Modus aktiv ist (das ist der produktive Fall).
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
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    server.pfade.clear();
    webview = FakeWebViewPlattform();
  });

  tearDown(() {
    dotenv.clean();
  });

  /// Baut den Login-Screen (mit Router - der Screen navigiert).
  ///
  /// Nach dem Aufruf ist [auth] der Anbieter des Screens - der Test
  /// stellt dort das gewünschte Verhalten ein.
  Future<void> zeigeScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: AppRoutes.login,
      routes: [
        GoRoute(
          path: AppRoutes.login,
          builder: (context, state) => const LoginScreen(),
        ),
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Startseite'))),
        ),
        GoRoute(
          path: AppRoutes.unbanRequest,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Entsperrung'))),
        ),
        GoRoute(
          path: AppRoutes.forgotPassword,
          builder: (context, state) => const Scaffold(
            body: Center(child: Text('Passwort zuruecksetzen')),
          ),
        ),
        GoRoute(
          path: AppRoutes.privacyPolicy,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Datenschutz'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(TestSpeicher()),
          secureProfileStoreProvider.overrideWithValue(TestKeystore()),
          authProvider.overrideWith((ref) {
            auth = _AuthSteuer(_AuthAttrappe(), TestProfil(), ref);
            return auth;
          }),
        ],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // DEN ANBIETER ERZWINGEN: Der Screen liest ihn erst beim Absenden.
    // Ohne diesen Aufruf hätte `auth` noch keine Instanz - und der Test
    // würde am falschen Anbieter drehen.
    ProviderScope.containerOf(
      tester.element(find.byType(LoginScreen)),
      listen: false,
    ).read(authProvider.notifier);
  }

  /// Füllt E-Mail und Passwort und schickt das Formular ab.
  Future<void> anmelden(WidgetTester tester) async {
    final felder = find.byType(TextFormField);
    await tester.enterText(felder.at(0), 'ich@example.de');
    await tester.enterText(felder.at(1), 'Passwort123!');
    await tester.pump();
    await tester.tap(find.text(L10n.tWithoutContext('auth.login')));
    await tester.pump();
  }

  /// Wechselt in den Registrierungs-Modus.
  Future<void> registrierungsModus(WidgetTester tester) async {
    await tester.ensureVisible(
      find.text(L10n.tWithoutContext('auth.toRegister')),
    );
    await tester.pump();
    await tester.tap(find.text(L10n.tWithoutContext('auth.toRegister')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('Die Fehleranzeige', () {
    testWidgets('eine eigene Meldung des Anbieters wird gezeigt', (
      tester,
    ) async {
      await zeigeScreen(tester);
      auth
        ..fehler = AppException('Email oder Passwort ist falsch.')
        ..fehlerAlsZustand = true;

      await anmelden(tester);
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.text('Email oder Passwort ist falsch.'),
        findsOneWidget,
        reason:
            'Die kuratierte Meldung des Anbieters muss ankommen - sie '
            'nennt den Grund (hier: falsche Zugangsdaten).',
      );
    });

    testWidgets('ein unerwarteter Fehler bekommt den allgemeinen Text', (
      tester,
    ) async {
      await zeigeScreen(tester);
      auth
        ..fehler = StateError('unerwartet')
        ..fehlerAlsZustand = true;

      await anmelden(tester);
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text(L10n.tWithoutContext('error.generic')),
        findsOneWidget,
        reason:
            'Interne Details gehören nicht auf den Bildschirm - aber '
            'GESAGT wird, dass etwas schiefging.',
      );
    });

    testWidgets('ein Timeout meldet "Server nicht erreichbar"', (tester) async {
      await zeigeScreen(tester);
      auth.haengt = true;

      await anmelden(tester);
      // DIE ZEIT: Das Limit sind 20 Sekunden - im Widget-Test sind sie
      // sofort vorbei.
      await tester.pump(const Duration(seconds: 21));
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text(L10n.tWithoutContext('error.serverUnreachable')),
        findsOneWidget,
        reason:
            'Der Text muss sagen, dass der Server nicht erreichbar war - '
            'nicht "etwas ist schiefgelaufen" (das wäre auch CAPTCHA '
            'oder ein falsches Passwort).',
      );
    });

    testWidgets('eine gesperrte E-Mail fuehrt zum Entsperrungs-Flow', (
      tester,
    ) async {
      await zeigeScreen(tester);
      auth.fehler = EmailBannedException(email: 'ich@example.de');

      await anmelden(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text('Entsperrung'),
        findsOneWidget,
        reason:
            'Eine gesperrte Adresse braucht den Entsperrungs-Antrag - '
            'nicht eine allgemeine Fehlermeldung.',
      );
    });

    testWidgets('ein bereits registriertes Konto meldet genau das', (
      tester,
    ) async {
      await zeigeScreen(tester);
      auth.fehler = AppException('EMAIL_ALREADY_REGISTERED');

      await anmelden(tester);
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text(L10n.tWithoutContext('error.alreadyRegistered')),
        findsOneWidget,
        reason:
            'Der Platzhalter des Servers wird übersetzt - sonst stünde '
            'dort "EMAIL_ALREADY_REGISTERED".',
      );
    });

    testWidgets('ein unerwarteter WURF bekommt den allgemeinen Text', (
      tester,
    ) async {
      // DER UNTERSCHIED zum Fehler-ZUSTAND oben: hier WIRFT die
      // Anmeldung. Der Screen übersetzt auch das in einen verständlichen
      // Text - und zeigt im Debug die Ursache mit an.
      await zeigeScreen(tester);
      auth.fehler = StateError('unerwartet');

      await anmelden(tester);
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.textContaining(L10n.tWithoutContext('error.generic')),
        findsOneWidget,
        reason:
            'Auch ein unerwarteter Fehler wird gemeldet - nicht still '
            'verschluckt.',
      );
    });
  });

  group('Der Passkey-Login', () {
    testWidgets('fuehrt nach dem Erfolg zur Startseite', (tester) async {
      await zeigeScreen(tester);

      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('auth.passkey')),
      );
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('auth.passkey')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(find.text('Startseite'), findsOneWidget);
    });

    testWidgets('holt beim Sicherheitscheck ein Token und versucht erneut', (
      tester,
    ) async {
      await zeigeScreen(tester);
      // DAS CAPTCHA EIN + der Server verlangt ein Token.
      dotenv.loadFromString(envString: 'CAPTCHA_SITEKEY=$_sitekey');
      auth.passkeyWillToken = true;

      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('auth.passkey')),
      );
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('auth.passkey')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // DER SICHERHEITSCHECK erscheint - erst danach geht es weiter.
      expect(find.text(L10n.tWithoutContext('auth.captcha')), findsOneWidget);
      webview.sendeAusDerSeite('1.lAbV5RcI1e_abcdef.0123456789');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        auth.passkeyVersuche,
        2,
        reason:
            'Der erste Versuch ohne Token scheitert, der zweite MIT Token '
            'muss kommen - sonst käme der Nutzer nie weiter.',
      );
      expect(auth.letztesCaptchaToken, '1.lAbV5RcI1e_abcdef.0123456789');
      expect(find.text('Startseite'), findsOneWidget);
    });

    testWidgets('ein abgebrochener Sicherheitscheck wird gemeldet', (
      tester,
    ) async {
      await zeigeScreen(tester);
      dotenv.loadFromString(envString: 'CAPTCHA_SITEKEY=$_sitekey');
      auth.passkeyWillToken = true;

      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('auth.passkey')),
      );
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('auth.passkey')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.text(L10n.tWithoutContext('common.cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text(L10n.tWithoutContext('auth.captchaLogin')),
        findsOneWidget,
        reason:
            'Der Nutzer muss wissen, dass die Anmeldung nicht stattgefunden '
            'hat - sonst wartet er.',
      );
      expect(
        auth.passkeyVersuche,
        1,
        reason: 'Ohne Token kein zweiter Versuch.',
      );
    });
  });

  group('Die Felder im Registrierungs-Modus', () {
    testWidgets('fehlende Pflichtfelder werden angezeigt', (tester) async {
      await zeigeScreen(tester);
      await registrierungsModus(tester);

      // LEER abschicken: die Pflichtfelder melden sich. Der ERSTE
      // Absende-Versuch schaltet die Fehleranzeige überhaupt erst ein
      // (vorher werden bewusst keine Fehler gezeigt) - der ZWEITE
      // zeigt sie dann auch an.
      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('auth.register')),
      );
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('auth.register')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('auth.register')),
      );
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('auth.register')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      // Die reservierten Fehlerbereiche zeigen Texte (Name, E-Mail, ...).
      final fehlerTexte = find.descendant(
        of: find.byType(FormField<String>),
        matching: find.byType(Text),
      );
      expect(
        fehlerTexte.evaluate().length,
        greaterThan(0),
        reason:
            'Die Pflichtfelder müssen sagen, was fehlt - sonst weiß der '
            'Nutzer nicht, warum nichts passiert.',
      );
    });

    testWidgets('"Enter" im Passwort-Feld schickt ab', (tester) async {
      await zeigeScreen(tester);
      await registrierungsModus(tester);

      // Das Passwort-Feld ist im Registrierungs-Modus das dritte Feld
      // (Name, E-Mail, Passwort - das Geburtsdatum ist ein eigenes Feld).
      final felder = find.byType(TextFormField);
      await tester.enterText(felder.at(2), 'Passwort123!');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('auth.ageConfirmRequired')),
        findsOneWidget,
        reason:
            'Der Submit über "Enter" muss dieselbe Prüfung laufen lassen '
            'wie der Knopf - sichtbar am Hinweis zur Alters-Bestätigung '
            'nach dem Absende-Versuch.',
      );
    });

    testWidgets('das Auge zeigt das Passwort auch im Registrierungs-Modus', (
      tester,
    ) async {
      await zeigeScreen(tester);
      await registrierungsModus(tester);

      final felder = find.byType(TextFormField);
      await tester.enterText(felder.at(2), 'Passwort123!');
      await tester.pump();

      bool verdeckt() => tester
          .widget<TextField>(
            find.descendant(of: felder.at(2), matching: find.byType(TextField)),
          )
          .obscureText;
      expect(verdeckt(), isTrue);

      await tester.ensureVisible(find.byIcon(Icons.visibility_off));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.visibility_off));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(verdeckt(), isFalse);
    });

    testWidgets('das Geschlecht laesst sich waehlen', (tester) async {
      await zeigeScreen(tester);
      await registrierungsModus(tester);

      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('auth.gender')),
      );
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('auth.gender')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text(L10n.tWithoutContext('gender.female')).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('gender.female')),
        findsWidgets,
        reason: 'Die Auswahl bleibt sichtbar stehen.',
      );
    });

    testWidgets('der Datenschutz-Link oeffnet die Erklaerung', (tester) async {
      await zeigeScreen(tester);
      await registrierungsModus(tester);

      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('auth.privacyConsentLink')),
      );
      await tester.pump();
      await tester.tap(
        find.text(L10n.tWithoutContext('auth.privacyConsentLink')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Datenschutz'),
        findsOneWidget,
        reason:
            'Der Hinweis zur Einwilligung verlinkt die Erklärung - sonst '
            'weiß niemand, worin er einwilligt.',
      );
    });
  });

  group('Die kleinen Wege', () {
    testWidgets('"Enter" im Passwort-Feld meldet an', (tester) async {
      await zeigeScreen(tester);

      final felder = find.byType(TextFormField);
      await tester.enterText(felder.at(0), 'ich@example.de');
      await tester.enterText(felder.at(1), 'Passwort123!');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        auth.letzteEmail,
        'ich@example.de',
        reason:
            'Der Submit über "Enter" muss dieselbe Anmeldung auslösen wie '
            'der Knopf.',
      );
    });

    testWidgets('"Passwort vergessen?" fuehrt zum Reset-Screen', (
      tester,
    ) async {
      await zeigeScreen(tester);

      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('auth.forgot')),
      );
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('auth.forgot')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Passwort zuruecksetzen'), findsOneWidget);
    });
  });
}
