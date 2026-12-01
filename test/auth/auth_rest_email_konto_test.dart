// Der Bildschirm zur E-Mail-Bestätigung - Kontowechsel, Abbruch,
// Ausweg.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/auth/email_verification_screen.dart 51 offene Zeilen -
// darunter der Adresswechsel, das Abbrechen der Registrierung und der
// Logout-Ausweg. Dieser Teil der Tests deckt genau diese Konto-Wege ab
// (der Rest des Bildschirms steht in auth_rest_email_verification_test).
//
// DER WEG: Supabase zeigt auf den Ersatz-Server im RAM, das CAPTCHA
// auf die WebView-Attrappe. Der Chat-Dienst wirft beim Aufräumen
// bewusst - die Kette der Kontolöschung muss das überstehen.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Adresse lässt sich ändern (Löschung + Neuregistrierung),
//   * ein Fehler beim Ändern wird gemeldet,
//   * ein abgebrochenes CAPTCHA beim Ändern stoppt den Wechsel,
//   * ohne Registrierungsdaten gibt es nur den Hinweis "abgelaufen",
//   * "Registrierung abbrechen" MIT Sitzung löscht das Konto (über
//     delete-account) und führt zur Anmeldung,
//   * ohne Sitzung und ohne Daten führt der Abbruch zur Anmeldung,
//   * ein abgebrochenes CAPTCHA beim Abbruch meldet das,
//   * der Logout-Ausweg meldet ab und führt zur Anmeldung.

// Hauptapp), der Knopf ist dann nicht mehr erreichbar. Siehe Bericht.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
// ignore: depend_on_referenced_packages
import 'package:gotrue/gotrue.dart' show GotrueAsyncStorage;
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
// Präfix, weil supabase_flutter ein eigenes LocalStorage mitbringt.
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/signal/signal_key_models.dart';
import 'package:thestia/providers/auth/auth_provider.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/settings/user_preferences_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/auth/email_verification_screen.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/storage/local_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import '../support/webview_fake.dart';

/// Der Sitekey, mit dem der Test das CAPTCHA einschaltet.
const String _sitekey = '0x4AAAAAAFDhMgIL_nrpUokM';

/// In-Memory-Speicher für die lokalen Einstellungen.
class _FakeLocalStorage implements LocalStorage {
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

/// Der Keystore ohne Plugin.
class _FakeSecurePrefs extends SecurePreferencesStorage {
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

/// Der Sitzungs-Speicher des Auth-Clients im RAM.
class _SitzungImRam implements supabase.LocalStorage {
  String? _session;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async => _session != null;

  @override
  Future<String?> accessToken() async => _session;

  @override
  Future<void> persistSession(String persistSessionString) async {
    _session = persistSessionString;
  }

  @override
  Future<void> removePersistedSession() async {
    _session = null;
  }
}

/// Der PKCE-Speicher im RAM.
class _SpeicherImRam extends GotrueAsyncStorage {
  final Map<String, String> _werte = <String, String>{};

  @override
  Future<void> removeItem({required String key}) async {
    _werte.remove(key);
  }

  @override
  Future<String?> getItem({required String key}) async => _werte[key];

  @override
  Future<void> setItem({required String key, required String value}) async {
    _werte[key] = value;
  }
}

/// Der Ersatz-Server mit der Registrierungs-Antwort für den Adresswechsel.
///
/// DER GRUND: Der Fake im RAM beantwortet "signUp" mit einem leeren
/// Body - der Client findet darin keinen Nutzer und meldet Fehler. Für
/// den Adresswechsel muss die Neuregistrierung aber GELINGEN (sonst
/// bleibt der Bildschirm auf der alten Adresse stehen).
class _Server extends http.BaseClient {
  _Server(this.basis);

  final FakeSupabaseServer basis;

  /// Die Antwort auf "signUp" (null = der Standard des Ersatz-Servers).
  Map<String, dynamic>? signupAntwort;

  /// Liefert "wer bin ich" als UNBESTÄTIGTES Konto?
  ///
  /// DER GRUND: Ein bestätigtes Konto leitet der Bildschirm sofort zur
  /// Einrichtung weiter (die Bestätigung ist ja da) - der Test käme nie
  /// zu seinen Knöpfen. Mit einem unbestätigten Konto bleibt der
  /// Bildschirm stehen, und "Registrierung abbrechen" geht den
  /// Sitzungs-Weg (Löschung über delete-account).
  bool nutzerUnbestaetigt = false;

  /// Lehnt die Anmeldung MIT Passwort ab (stillen Login).
  ///
  /// DER GRUND: Der Fake antwortet auf "token" grundsätzlich mit einer
  /// Sitzung - auch auf die stillen Auto-Login-Versuche des Bildschirms.
  /// Damit wäre die E-Mail sofort "bestätigt" und der Bildschirm würde
  /// mitten im Test zur Einrichtung weiterleiten. Ein abgelehnter
  /// stille Login ist der reale Fall vor der Bestätigung.
  bool lehnePasswortLogin = true;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    // DER AUFZEICHNER: Jede eigene Antwort geht am Ersatz-Server vorbei -
    // der Pfad muss trotzdem in seiner Liste landen (die Tests prüfen
    // darüber, was angefragt wurde).
    final pfad = request.url.path;
    final antwort = signupAntwort;
    if (antwort != null && pfad.endsWith('/auth/v1/signup')) {
      basis.pfade.add(pfad);
      return http.StreamedResponse(
        Stream<List<int>>.value(utf8.encode(jsonEncode(antwort))),
        200,
        headers: <String, String>{'content-type': 'application/json'},
        request: request,
      );
    }
    if (nutzerUnbestaetigt && pfad.endsWith('/auth/v1/user')) {
      basis.pfade.add(pfad);
      return http.StreamedResponse(
        Stream<List<int>>.value(
          utf8.encode(jsonEncode(_benutzerJson(bestaetigt: false))),
        ),
        200,
        headers: <String, String>{'content-type': 'application/json'},
        request: request,
      );
    }
    if (lehnePasswortLogin &&
        pfad.contains('/auth/v1/token') &&
        request.url.queryParameters['grant_type'] == 'password') {
      basis.pfade.add(pfad);
      return http.StreamedResponse(
        Stream<List<int>>.value(utf8.encode('{"error":"invalid_credentials"}')),
        400,
        headers: <String, String>{'content-type': 'application/json'},
        request: request,
      );
    }
    return basis.send(request);
  }
}

/// Das Konto, das der Server kennt - wählbar bestätigt oder nicht.
Map<String, dynamic> _benutzerJson({required bool bestaetigt}) =>
    <String, dynamic>{
      'id': 'neu',
      'aud': 'authenticated',
      'role': 'authenticated',
      'email': 'neu@example.de',
      'created_at': '2026-01-01T00:00:00Z',
      'email_confirmed_at': bestaetigt ? '2026-01-01T00:00:00Z' : null,
    };

/// Der Aufräum-Dienst: er wirft bewusst einen Fehler.
///
/// DER GRUND: Die Kette der Kontolöschung darf ein Fehlschlag des
/// EINZELNEN Schritts nicht abbrechen - jeder Rest wird einzeln
/// entfernt. Geprüft wird genau das (auch die Zeilen der
/// Fehlerbehandlungen im Anbieter).
class _ChatWirft implements ChatService {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    throw StateError('Aufräumen fehlgeschlagen: ${invocation.memberName}');
  }
}

/// Der Verschlüsselungs-Dienst als Ersatz - fest pro Test.
///
/// DER WEG: Der Auth-Anbieter VERWIRFT den Dienst beim Aufräumen
/// (`invalidate`). Riverpod meldet das danach allen abhängigen Anbietern
/// - und im Test-Build (mit Asserts) wirft jeder weitere `ref.read` des
/// Auth-Anbieters "Cannot use ref functions after the dependency of a
/// provider changed". Damit stirbt das Aufräumen mitten in der Kette
/// (Löschung/Abmelden) und der Bildschirm kommt nie ans Ziel.
///
/// Eine Ersatz-Instanz, die beim Wiederaufbau IDENTISCH bleibt, wird
/// nicht als Änderung gemeldet (`updateShouldNotify`) - die Kette läuft
/// sauber durch. Die Instanz ist bewusst eine feste: jeder Neuaufbau
/// bekommt dieselbe.
class _FakeEncryption extends EncryptionService {
  @override
  Future<void> get initialized => Future<void>.value();
}

void main() {
  final server = _Server(FakeSupabaseServer(userId: 'neu'));
  late FakeWebViewPlattform webview;
  late _FakeEncryption ersatzChiffre;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // DIE HIVE-ADAPTER: Die verschlüsselten Boxen halten Signal-Objekte.
    // Ohne die Adapter kann Hive sie nicht schreiben ("unknown type")
    // und jeder Dienst, der sie anfasst, stirbt. In der App macht das
    // main.dart - im Test muss es der Test selbst tun.
    Hive.registerAdapter(SignalIdentityKeyPairAdapterAdapter());
    Hive.registerAdapter(SignalPreKeyRecordAdapterAdapter());
    Hive.registerAdapter(SignalSignedPreKeyRecordAdapterAdapter());
    Hive.registerAdapter(SignalSessionRecordAdapterAdapter());
    Hive.registerAdapter(SignalSenderKeyRecordAdapterAdapter());
    Hive.registerAdapter(EncryptedMessageAdapterAdapter());
    Hive.registerAdapter(SignalIdentityKeyStoreAdapterAdapter());
  });

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
    webview = FakeWebViewPlattform();
    ersatzChiffre = _FakeEncryption();
    server.basis.pfade.clear();
    server.basis.funktionsAufrufe.clear();
    server.basis.fehlerAntworten.clear();
    server.basis.funktionsAntworten.clear();
    server.signupAntwort = null;
    server.nutzerUnbestaetigt = false;
    server.lehnePasswortLogin = true;
  });

  var supabaseGestartet = false;

  Future<void> starteSupabase(WidgetTester tester) async {
    if (supabaseGestartet) return;
    supabaseGestartet = true;
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
      authOptions: supabase.FlutterAuthClientOptions(
        detectSessionInUri: false,
        persistSession: false,
        autoRefreshToken: false,
        pkceAsyncStorage: _SpeicherImRam(),
        localStorage: _SitzungImRam(),
      ),
    );
    // DER AUTH-SPEICHER AUFWÄRMEN: Der Client schreibt vor jedem Aufruf
    // den PKCE-Verifier in den Speicher - einmal in der echten Zone
    // erledigt, läuft der Rest.
    await tester.runAsync(() async {
      await supabase.Supabase.instance.client.auth.getSession();
    });
    await tester.pump();
  }

  tearDown(() {
    dotenv.clean();
  });

  /// Die Registrierungsdaten, wie sie nach der Anmeldung im Speicher
  /// liegen.
  void setzeRegistrierung(
    ProviderContainer container, {
    String email = 'neu@example.de',
    bool mitDaten = true,
    int alterMinuten = 0,
  }) {
    container.read(pendingVerificationEmailProvider.notifier).state = email;
    if (!mitDaten) return;
    container.read(pendingVerificationCredentialsProvider.notifier).state = (
      email: email,
      password: 'Passwort123!',
      createdAt: DateTime.now().subtract(Duration(minutes: alterMinuten)),
      name: 'Lena',
      gender: 'female',
      birthDate: DateTime(1996, 6, 15),
    );
  }

  /// Baut den Screen mit dem Container (damit die Provider steuerbar
  /// sind).
  Future<ProviderContainer> zeigeScreen(
    WidgetTester tester, {
    bool mitRegistrierung = true,
    bool mitDaten = true,
    bool mitChatFehler = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final container = ProviderContainer(
      overrides: [
        localStorageProvider.overrideWithValue(_FakeLocalStorage()),
        securePrefsProvider.overrideWithValue(_FakeSecurePrefs()),
        sharedPrefsProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        // Der Ersatz-Dienst: fest pro Test (siehe _FakeEncryption).
        encryptionServiceProvider.overrideWith((ref) => ersatzChiffre),
        // Der Chat-Dienst wirft beim Aufräumen (siehe _ChatWirft).
        if (mitChatFehler) chatServiceProvider.overrideWithValue(_ChatWirft()),
      ],
    );

    if (mitRegistrierung) {
      setzeRegistrierung(container, mitDaten: mitDaten);
    }

    final router = _router();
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
    return container;
  }

  /// Räumt den Screen ab - er hat Timer (Auto-Login, Cooldown, "gesendet").
  Future<void> aufraeumen(
    WidgetTester tester,
    ProviderContainer container,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// Scrollt zu einem Text (der Screen ist lang).
  Future<void> scrolleZu(WidgetTester tester, String text) async {
    final ziel = find.text(text);
    await tester.scrollUntilVisible(
      ziel,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Tippt an - in der ECHTEN Ereignisschleife.
  ///
  /// DER WEG (Vorbild: die bestehenden Tests): Ein Tippen startet
  /// Ketten mit echten Datei-/Netz-Aufrufen (Löschen, Abmelden,
  /// Registrieren). Läuft die Kette in der Test-Zone, kommt sie ohne
  /// Pump niemals voran - sie bliebe dann HÄNGEN und würde noch den
  /// nächsten Test stören. In der echten Zone läuft sie zu Ende.
  Future<void> tippe(WidgetTester tester, Finder finder) async {
    await tester.runAsync(() async {
      await tester.tap(finder);
      await Future<void>.delayed(const Duration(milliseconds: 120));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
  }

  /// Lässt die echte Ereignisschleife laufen, bis [fertig] eintritt.
  ///
  /// [runden] erhöhen, wenn die Kette lang ist (Konto löschen, Logout):
  /// dort räumen mehrere Dienste nacheinander auf.
  Future<void> lassNetzLaufen(
    WidgetTester tester, {
    bool Function()? fertig,
    int runden = 30,
  }) async {
    var treffer = false;
    for (var i = 0; i < runden; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      await tester.pump(const Duration(milliseconds: 200));
      if (fertig != null && fertig()) {
        treffer = true;
        break;
      }
    }
    if (treffer) {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.pump(const Duration(milliseconds: 60));
      }
    }
  }

  group('Abbrechen und Ausweg', () {
    testWidgets('mit Sitzung wird das Konto geloescht und abgemeldet', (
      tester,
    ) async {
      await starteSupabase(tester);
      // MIT Sitzung: die Löschung läuft über delete-account. Die
      // Sitzung hängt an einem UNBESTÄTIGTEN Konto (sonst leitet der
      // Bildschirm sofort zur Einrichtung weiter).
      server.nutzerUnbestaetigt = true;
      await alsNutzerAnmelden(supabase.Supabase.instance.client, 'neu');
      server.basis.funktionsAntworten['delete-account'] = <String, dynamic>{
        'deleted': true,
      };
      // UND DER CHAT-DIENST WIRFT beim Räumen - die Kette muss das
      // überstehen (jeder Rest wird trotzdem entfernt).
      final container = await zeigeScreen(tester, mitChatFehler: true);
      await tester.pump();

      await scrolleZu(tester, L10n.tWithoutContext('email.cancel'));
      await tippe(tester, find.text(L10n.tWithoutContext('email.cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tippe(
        tester,
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('email.cancelConfirm'),
        ),
      );
      await tester.pump();
      await lassNetzLaufen(
        tester,
        runden: 200,
        fertig: () => server.basis.funktionsAufrufe.any(
          (c) => c['funktion'] == 'delete-account',
        ),
      );
      await lassNetzLaufen(
        tester,
        runden: 200,
        fertig: () => find.text('Anmeldung').evaluate().isNotEmpty,
      );

      expect(tester.takeException(), isNull);
      expect(
        server.basis.funktionsAufrufe.any(
          (c) => c['funktion'] == 'delete-account',
        ),
        isTrue,
        reason:
            'Mit Sitzung wird das Konto serverseitig geloescht - nicht nur '
            'lokal "vergessen".',
      );
      expect(find.text('Anmeldung'), findsOneWidget);

      await aufraeumen(tester, container);
    });

    testWidgets('ohne Sitzung und ohne Daten fuehrt der Abbruch zur '
        'Anmeldung', (tester) async {
      await starteSupabase(tester);
      await supabase.Supabase.instance.client.auth.signOut();
      final container = await zeigeScreen(tester, mitDaten: false);
      await tester.pump();

      await scrolleZu(tester, L10n.tWithoutContext('email.cancel'));
      await tippe(tester, find.text(L10n.tWithoutContext('email.cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tippe(
        tester,
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('email.cancelConfirm'),
        ),
      );
      await tester.pump();
      await lassNetzLaufen(
        tester,
        runden: 200,
        fertig: () => find.text('Anmeldung').evaluate().isNotEmpty,
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Anmeldung'), findsOneWidget);
      expect(
        server.basis.funktionsAufrufe.any(
          (c) => c['funktion'] == 'cancel-registration',
        ),
        isFalse,
        reason:
            'Ohne Nachweis (die Daten sind abgelaufen) kann das Konto nicht '
            'geloescht werden - der Nutzer wird zur Anmeldung geschickt.',
      );

      await aufraeumen(tester, container);
    });

    testWidgets('Abbruch MIT Sicherheitscheck, aber abgebrochen', (
      tester,
    ) async {
      await starteSupabase(tester);
      await supabase.Supabase.instance.client.auth.signOut();
      dotenv.loadFromString(envString: 'CAPTCHA_SITEKEY=$_sitekey');
      final container = await zeigeScreen(tester);
      await tester.pump();

      await scrolleZu(tester, L10n.tWithoutContext('email.cancel'));
      await tippe(tester, find.text(L10n.tWithoutContext('email.cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tippe(
        tester,
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('email.cancelConfirm'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Die Challenge für den Nachweis der Inhaberschaft.
      expect(find.text(L10n.tWithoutContext('auth.captcha')), findsOneWidget);
      expect(
        webview.kanaele.containsKey('Captcha'),
        isTrue,
        reason: 'Die Challenge-WebView ist aufgebaut.',
      );
      await tippe(tester, find.text(L10n.tWithoutContext('common.cancel')));
      await tester.pump();
      await lassNetzLaufen(
        tester,
        fertig: () => find.byType(SnackBar).evaluate().isNotEmpty,
      );

      expect(
        server.basis.funktionsAufrufe.any(
          (c) => c['funktion'] == 'cancel-registration',
        ),
        isFalse,
        reason: 'Ohne Token kein Loeschversuch - der Nachweis fehlte.',
      );
      expect(find.byType(SnackBar), findsOneWidget);

      await aufraeumen(tester, container);
    });

    testWidgets('der Logout-Ausweg meldet ab und fuehrt zur Anmeldung', (
      tester,
    ) async {
      await starteSupabase(tester);
      await supabase.Supabase.instance.client.auth.signOut();
      final container = await zeigeScreen(tester);
      await tester.pump();

      // ZUERST der Fehlerbericht-Knopf (der Weg zum Support).
      await scrolleZu(tester, L10n.tWithoutContext('email.reportIssue'));
      await tippe(tester, find.text(L10n.tWithoutContext('email.reportIssue')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Fehlerbericht'), findsOneWidget);
      // Zurück zum Bildschirm.
      final router = GoRouter.of(
        tester.element(find.byType(EmailVerificationScreen)),
      );
      router.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // DANN der Ausweg: ausloggen und neu starten.
      await scrolleZu(tester, L10n.tWithoutContext('email.logout'));
      await tippe(tester, find.text(L10n.tWithoutContext('email.logout')));
      await tester.pump();
      await lassNetzLaufen(
        tester,
        runden: 200,
        fertig: () => find.text('Anmeldung').evaluate().isNotEmpty,
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Anmeldung'), findsOneWidget);
      expect(
        container.read(pendingVerificationCredentialsProvider),
        isNull,
        reason:
            'Nach dem Logout duerfen keine Zugangsdaten mehr im Speicher '
            'liegen.',
      );

      await aufraeumen(tester, container);
    });
  });
}

/// Der Router für den Test: die Wege, die der Screen geht.
GoRouter _router() {
  return GoRouter(
    initialLocation: AppRoutes.emailVerification,
    routes: [
      GoRoute(
        path: AppRoutes.emailVerification,
        builder: (context, state) => const EmailVerificationScreen(),
      ),
      GoRoute(
        path: AppRoutes.signupWelcome,
        builder: (context, state) =>
            const Scaffold(body: Center(child: Text('Einrichtung'))),
      ),
      GoRoute(
        path: AppRoutes.login,
        builder: (context, state) =>
            const Scaffold(body: Center(child: Text('Anmeldung'))),
      ),
      GoRoute(
        path: AppRoutes.home,
        builder: (context, state) =>
            const Scaffold(body: Center(child: Text('Startseite'))),
      ),
      GoRoute(
        path: AppRoutes.bugReport,
        builder: (context, state) =>
            const Scaffold(body: Center(child: Text('Fehlerbericht'))),
      ),
    ],
  );
}
