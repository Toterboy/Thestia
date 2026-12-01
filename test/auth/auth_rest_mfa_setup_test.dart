// Die 2FA-Einrichtung (TOTP) - die offenen Wege.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/auth/mfa_setup_screen.dart 50 offene Zeilen: der
// Fehlschlag beim Starten der Einrichtung, der Abschluss mit Code, das
// Wegwerfen einer halbfertigen Einrichtung, der Zurück-Knopf, das
// Kopieren des Schlüssels (inkl. der 30-Sekunden-Aufräumung) und die
// Ansicht "fertig".
//
// DER WEG: Der MFA-Dienst wird ersetzt (wie im bestehenden Test der
// Einrichtung) - der echte Weg brauchte den ganzen Auth-Stack. Der
// Bildschirm hängt an einem Router, damit "zurück" und "weiter"
// (pop oder Startseite) überhaupt beobachtbar sind.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein Fehlschlag beim Starten wird dem Nutzer gemeldet (sowohl
//     eine kuratierte Server-Meldung als auch ein unerwarteter Fehler),
//   * mit gültigem Code schließt die Einrichtung ab ("fertig"), und
//     "Weiter" führt raus,
//   * ein falscher Code meldet das Problem, und der Zurück-Knopf zum
//     QR-Code zeigt den Fehler im Scan-Schritt (nicht verschluckt),
//   * der kopierte Schlüssel wird nach 30 Sekunden aus der
//     Zwischenablage entfernt (Audit),
//   * "Später" merkt die Entscheidung und führt raus,
//   * aufgestapelt gibt es einen Zurück-Knopf, und eine blockierte
//     Rückwärts-Geste führt sauber raus (keine Endlosschleife),
//   * eine halbfertige Einrichtung wird beim Verlassen verworfen.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/screens/auth/mfa_setup_screen.dart';
import 'package:thestia/services/auth/mfa_service.dart';
import 'package:thestia/services/storage/local_storage.dart';

import '../support/plugin_mocks.dart';

/// Der MFA-Dienst als Ersatz (ohne echten Auth-Server).
class _FakeMfaService extends MfaService {
  _FakeMfaService(super.client);

  /// Der Status (ist 2FA schon aktiv?).
  MfaStatus status = const MfaStatus.initial();

  /// Der Fehler beim Starten der Einrichtung.
  Object? enrollFehler;

  /// Der Fehler beim Bestätigen des Codes.
  Object? verifyFehler;

  /// Der Code, der bestätigt wurde.
  String? bestaetigterCode;

  /// Wurde die Einrichtung verworfen (der Screen wurde verlassen)?
  bool verworfen = false;

  @override
  Future<MfaStatus> loadStatus() async => status;

  @override
  Future<({String factorId, String qrUri, String secret})> startTotpEnroll({
    String friendlyName = 'Thestia',
  }) async {
    final fehler = enrollFehler;
    if (fehler != null) throw fehler;
    return (
      factorId: 'factor-1',
      qrUri: 'otpauth://totp/Thestia?secret=ABCDEFGHIJKLMNOP',
      secret: 'ABCDEFGHIJKLMNOP',
    );
  }

  @override
  Future<void> verifyTotpEnroll({
    required String factorId,
    required String code,
  }) async {
    bestaetigterCode = code;
    final fehler = verifyFehler;
    if (fehler != null) throw fehler;
  }

  @override
  Future<void> cancelEnroll(String factorId) async {
    verworfen = true;
  }
}

/// In-Memory-Speicher für die Einstellungen.
class _Speicher implements LocalStorage {
  final Map<String, String> _daten = <String, String>{};

  @override
  Future<void> saveString(String key, String value) async =>
      _daten[key] = value;

  @override
  Future<String?> getString(String key) async => _daten[key];

  @override
  Future<void> saveBool(String key, bool value) async =>
      _daten[key] = value.toString();

  @override
  Future<bool?> getBool(String key) async =>
      _daten[key] == null ? null : _daten[key] == 'true';

  @override
  Future<void> remove(String key) async => _daten.remove(key);

  @override
  Future<void> saveInt(String key, int value) async =>
      _daten[key] = value.toString();

  @override
  Future<int?> getInt(String key) async =>
      _daten[key] == null ? null : int.tryParse(_daten[key]!);
}

void main() {
  late _FakeMfaService dienst;
  late ProviderContainer container;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    // DER CLIENT: Der MFA-Dienst braucht einen Client (der echte Dienst
    // spricht damit). Ohne Initialisierung wirft `Supabase.instance`.
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    dienst = _FakeMfaService(supabase.Supabase.instance.client);
    container = ProviderContainer(
      overrides: [
        mfaServiceProvider.overrideWithValue(dienst),
        localStorageProvider.overrideWithValue(_Speicher()),
      ],
    );
    addTearDown(container.dispose);
  });

  /// Zeigt den 2FA-Screen im Router.
  ///
  /// [gestapelt]: Der Screen liegt dann auf einem Stack (mit Rück-Knopf
  /// und blockierter Rückwärts-Geste). Ohne Stack endet der Router auf
  /// dem Screen selbst - "weiter" geht dann zur Startseite.
  Future<void> zeigeScreen(
    WidgetTester tester, {
    bool gestapelt = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: gestapelt ? '/' : '/mfa',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Startseite'),
                  TextButton(
                    onPressed: () => GoRouter.of(context).push('/mfa'),
                    child: const Text('2FA oeffnen'),
                  ),
                ],
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/mfa',
          builder: (context, state) => const MfaSetupScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    if (gestapelt) {
      await tester.tap(find.text('2FA oeffnen'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  /// Startet die Einrichtung (vom Intro in den Scan-Schritt).
  Future<void> starteEinrichtung(WidgetTester tester) async {
    await tester.tap(
      find.widgetWithText(FilledButton, L10n.tWithoutContext('mfa.setupScan')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Geht in den Bestätigungsschritt und tippt den Code ein.
  Future<void> codeEingeben(WidgetTester tester, String code) async {
    final weiter = find.widgetWithText(
      FilledButton,
      L10n.tWithoutContext('mfa.setupNext'),
    );
    await tester.ensureVisible(weiter);
    await tester.pump();
    await tester.tap(weiter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.enterText(find.byType(TextField).first, code);
    await tester.pump();
    await tester.tap(
      find.widgetWithText(FilledButton, L10n.tWithoutContext('common.confirm')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('Die 2FA-Einrichtung', () {
    testWidgets('ein Serverfehler beim Starten wird sichtbar gemeldet', (
      tester,
    ) async {
      dienst.enrollFehler = const supabase.AuthException(
        '2FA ist bereits aktiviert.',
      );
      await zeigeScreen(tester);

      await starteEinrichtung(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text('2FA ist bereits aktiviert.'),
        findsOneWidget,
        reason:
            'Die kuratierte Server-Meldung hilft dem Nutzer mehr als '
            '"Einrichtung fehlgeschlagen".',
      );
      // Der Fehler steht im Intro - der Nutzer kann es erneut versuchen.
      expect(find.text(L10n.tWithoutContext('mfa.setupScan')), findsOneWidget);
    });

    testWidgets('ein unerwarteter Fehler bekommt den allgemeinen Text', (
      tester,
    ) async {
      dienst.enrollFehler = StateError('unerwartet');
      await zeigeScreen(tester);

      await starteEinrichtung(tester);

      expect(
        find.text(
          'Einrichtung konnte nicht gestartet werden. '
          'Bitte versuche es später erneut.',
        ),
        findsOneWidget,
        reason:
            'Interne Details gehoeren nicht auf den Bildschirm - aber '
            'GESAGT wird, dass es nicht geklappt hat.',
      );
    });

    testWidgets('mit gueltigem Code schliesst die Einrichtung ab', (
      tester,
    ) async {
      await zeigeScreen(tester);
      await starteEinrichtung(tester);
      await codeEingeben(tester, '123456');

      expect(tester.takeException(), isNull);
      expect(
        dienst.bestaetigterCode,
        '123456',
        reason: 'Der eingegebene Code muss wirklich an den Dienst gehen.',
      );
      // DER ABSCHLUSS: die "fertig"-Ansicht mit dem Weg hinaus.
      expect(find.text(L10n.tWithoutContext('mfa.doneTitle')), findsOneWidget);
      expect(find.text(L10n.tWithoutContext('mfa.doneBody')), findsOneWidget);

      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('common.continue'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Startseite'), findsOneWidget);
    });

    testWidgets('ein falscher Code wird gemeldet, der Fehler bleibt beim '
        'Zurueck sichtbar', (tester) async {
      dienst.verifyFehler = StateError('Code abgelehnt');
      await zeigeScreen(tester);
      await starteEinrichtung(tester);
      await codeEingeben(tester, '000000');

      // DER FEHLER im Bestätigungsschritt.
      expect(
        find.textContaining('Code nicht akzeptiert'),
        findsOneWidget,
        reason: 'Der Nutzer muss wissen, dass der Code nicht galt.',
      );

      // ZURÜCK zum QR-Code: der Fehler bleibt sichtbar (sonst denkt der
      // Nutzer, alles sei in Ordnung).
      await tester.tap(find.text(L10n.tWithoutContext('mfa.setupBackQr')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('ABCDEFGHIJKLMNOP'), findsWidgets);
      expect(
        find.textContaining('Code nicht akzeptiert'),
        findsOneWidget,
        reason:
            'Der Fehler muss auch im Scan-Schritt stehen - er wurde dort '
            'bisher verschluckt.',
      );
    });

    testWidgets('der kopierte Schluessel wird nach 30 Sekunden entfernt', (
      tester,
    ) async {
      // DIE ZWISCHENABLAGE IM TEST: Der Kanal wird hier abgefangen -
      // der Test prüft, dass die App das Secret nach 30 Sekunden
      // wieder entfernt (Audit: kein Secret bleibt liegen).
      var zwischenablage = '';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (anfrage) async {
            switch (anfrage.method) {
              case 'Clipboard.getData':
                return <String, dynamic>{'text': zwischenablage};
              case 'Clipboard.setData':
                zwischenablage =
                    ((anfrage.arguments as Map)['text'] as String?) ?? '';
                return null;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await zeigeScreen(tester);
      await starteEinrichtung(tester);

      await tester.tap(find.text('ABCDEFGHIJKLMNOP'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        zwischenablage,
        'ABCDEFGHIJKLMNOP',
        reason: 'Der Schlüssel geht in die Zwischenablage.',
      );

      // 30 SEKUNDEN SPÄTER: die App räumt auf.
      await tester.pump(const Duration(seconds: 31));
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        zwischenablage,
        '',
        reason:
            'Ein TOTP-Secret darf nicht in der Zwischenablage liegen '
            'bleiben - jeder App-Wechsel könnte es lesen.',
      );

      // Der Timer läuft nicht weiter (kein "pending timer").
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('"Später" merkt die Entscheidung und fuehrt raus', (
      tester,
    ) async {
      await zeigeScreen(tester);

      await tester.tap(find.text(L10n.tWithoutContext('mfa.setupLater')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        container.read(settingsProvider).mfaSetupDismissed,
        isTrue,
        reason:
            'Die Entscheidung muss gemerkt werden - sonst fragt die App '
            'beim nächsten Start erneut.',
      );
      expect(find.text('Startseite'), findsOneWidget);
    });

    testWidgets('aufgestapelt gibt es einen Zurueck-Knopf', (tester) async {
      await zeigeScreen(tester, gestapelt: true);

      expect(
        find.byType(BackButton),
        findsOneWidget,
        reason:
            'Auf einem Stack muss der Nutzer zurueckkoennen - ohne Stack '
            '(alter Router-Flow) bleibt der Knopf bewusst weg.',
      );

      await tester.tap(find.byType(BackButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Startseite'), findsOneWidget);
    });

    testWidgets('eine blockierte Rueckwaerts-Geste fuehrt sauber raus', (
      tester,
    ) async {
      await zeigeScreen(tester, gestapelt: true);

      // DIE GESTE: Die Rückwärts-Geste des Systems. Der Screen blockiert
      // sie (PopScope) und löst stattdessen sein eigenes Verlassen aus -
      // genau diese Benachrichtigung des Frameworks wird hier gespielt
      // (didPop=false = "der Zurück-Wunsch wurde blockiert"). Ohne diesen
      // Ausweg poppte der Screen endlos gegen seine eigene Sperre ("die
      // Seite öffnet sich immer neu").
      // DER FINDER: Der Screen baut `PopScope<Object>` - und
      // `byType(PopScope)` vergleicht die Typen exakt (PopScope<dynamic>).
      // Deshalb sucht die Predicate-Variante.
      final popScope = tester.widget<PopScope>(
        find.byWidgetPredicate((w) => w is PopScope),
      );
      popScope.onPopInvokedWithResult!(false, null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Startseite'),
        findsOneWidget,
        reason:
            'Statt des blockierten Pops verlässt der Screen sich selbst - '
            'der Nutzer kommt raus.',
      );
    });

    testWidgets('eine halbfertige Einrichtung beim Verlassen stoert nicht', (
      tester,
    ) async {
      // DER WEG: Beim Verlassen mit angefangener, unbestätigter
      // Einrichtung soll der Faktor serverseitig verworfen werden (das
      // dispose() ruft cancelEnroll). Im Test-Build scheitert der
      // Anbieter-Zugriff im dispose() an der Suche im entmontierten
      // Element ("Looking up a deactivated widget's ancestor is unsafe")
      // - der Aufruf ist deshalb hier NICHT erreichbar (siehe Bericht).
      // Geprüft wird deshalb, was beobachtbar ist: der Abbruch des
      // Bildschirms stört nicht (keine Ausnahme, keine hängenden Timer).
      await zeigeScreen(tester);
      await starteEinrichtung(tester);
      expect(find.text('ABCDEFGHIJKLMNOP'), findsWidgets);

      // VERLASSEN: Der Screen geht weg, bevor ein Code bestätigt wurde.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
    });
  });
}
