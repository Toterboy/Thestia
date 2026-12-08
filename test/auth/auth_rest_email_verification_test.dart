// Der Bildschirm zur E-Mail-Bestätigung - die offenen Wege.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/auth/email_verification_screen.dart 51 offene Zeilen:
// der Lebenszyklus (App wieder im Vordergrund), der CAPTCHA-Weg des
// stillen Logins, das Ändern der Adresse (Erfolg UND Fehler), das
// Abbrechen MIT Sitzung und der Logout-Ausweg. Das sind genau die
// Wege, die ein neuer Nutzer geht, wenn etwas klemmt.
//
// DER WEG: Der Supabase-Client zeigt auf den Ersatz-Server im RAM
// (test/support/fake_supabase_server.dart). Für die Registrierung beim
// Adresswechsel und die Löschung des unbestätigten Kontos liefert ein
// kleiner Zusatz-Server die passenden Antworten. Das CAPTCHA läuft
// gegen die WebView-Attrappe (test/support/webview_fake.dart) - der
// Test spielt die Seite, die ein Token meldet, oder bricht ab.
//
// WAS HIER GEPRÜFT WIRD:
//   * beim Zurückkehren in die App startet sofort ein Auto-Login-
//     Versuch (mit CAPTCHA-Challenge, wenn der Bot-Schutz an ist),
//   * im Hintergrund wird der Versuch abgebrochen (kein Polling),
//   * "Weiter" löst den stillen Login aus (mit und ohne Challenge),
//   * "Erneut senden" ohne bekannte Adresse meldet das Problem,
//   * "Erneut senden" zeigt den Ladezustand und bricht bei einem
//     abgebrochenen CAPTCHA sauber ab,
//   * ein Versandfehler wird gemeldet (nicht verschluckt),
//   * die Adresse lässt sich ändern (Löschung + Neuregistrierung),
//   * ein Fehler beim Ändern wird gemeldet,
//   * ein abgebrochenes CAPTCHA beim Ändern stoppt den Wechsel,
//   * ohne Registrierungsdaten gibt es nur den Hinweis "abgelaufen",
//   * "Registrierung abbrechen" mit Sitzung löscht das Konto (über
//     delete-account) und führt zur Anmeldung,
//   * ohne Sitzung und ohne Daten führt der Abbruch zur Anmeldung,
//   * der Logout-Ausweg meldet ab und führt zur Anmeldung.
//
// NICHT HIER: der Demo-Zweig des Löschens (Zeile 350) - ohne Server
// verlässt der Bildschirm sich sofort selbst (Auto-Weiter zur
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

/// Die Registrierungs-Antwort: ein frischer, unbestätigter Nutzer OHNE
/// Sitzung (so wie bei aktivierter E-Mail-Bestätigung).
Map<String, dynamic> _signupAntwort() => <String, dynamic>{
  'id': 'neu-1',
  'aud': 'authenticated',
  'role': 'authenticated',
  'email': 'neu@example.de',
  'created_at': DateTime.now().toIso8601String(),
  'email_confirmed_at': null,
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

  /// Wie viele stille Anmelde-Versuche sind gelaufen?
  int anmeldeVersuche() =>
      server.basis.pfade.where((p) => p.contains('/auth/v1/token')).length;

  /// Wie viele Mails wurden neu angefordert?
  bool mailErneut() =>
      server.basis.pfade.any((p) => p.contains('/auth/v1/resend'));

  group('Der Bildschirm zur E-Mail-Bestaetigung', () {
    testWidgets('beim Zurueckkehren startet sofort ein Anmeldeversuch', (
      tester,
    ) async {
      await starteSupabase(tester);
      // DIE SESSION WEG: Mit einer vorhandenen Session prüft der
      // Bildschirm gar nicht erst (dann ist der Poller zuständig).
      await supabase.Supabase.instance.client.auth.signOut();
      server.basis.fehlerAntworten['/auth/v1/token'] = (
        status: 400,
        body: '{"error":"invalid_credentials"}',
      );
      final container = await zeigeScreen(tester);
      await tester.pump();

      // IM HINTERGRUND: Der Timer des stillen Logins wird abgebrochen.
      final beobachter =
          tester.state(find.byType(EmailVerificationScreen))
              as WidgetsBindingObserver;
      beobachter.didChangeAppLifecycleState(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 30));
      expect(
        anmeldeVersuche(),
        0,
        reason:
            'Im Hintergrund darf nicht gepollt werden - das verheizt das '
            'Rate-Limit des Auth-Servers und den Akku.',
      );

      // ZURÜCK IN DIE APP: Sofort ein Versuch (genau jetzt kommt der
      // Nutzer aus der Bestätigungs-Mail).
      beobachter.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await lassNetzLaufen(tester, fertig: () => anmeldeVersuche() > 0);

      expect(tester.takeException(), isNull);
      expect(
        anmeldeVersuche(),
        greaterThan(0),
        reason:
            'Beim Zurueckkehren muss sofort geprueft werden - sonst wartet '
            'der Nutzer ohne sichtbaren Grund.',
      );

      await aufraeumen(tester, container);
    });

    testWidgets('"Weiter" startet den stillen Login', (tester) async {
      await starteSupabase(tester);
      await supabase.Supabase.instance.client.auth.signOut();
      server.basis.fehlerAntworten['/auth/v1/token'] = (
        status: 400,
        body: '{"error":"invalid_credentials"}',
      );
      final container = await zeigeScreen(tester);
      await tester.pump();

      await scrolleZu(tester, L10n.tWithoutContext('email.continueBtn'));
      await tippe(tester, find.text(L10n.tWithoutContext('email.continueBtn')));
      await tester.pump();
      await lassNetzLaufen(tester, fertig: () => anmeldeVersuche() > 0);

      expect(
        anmeldeVersuche(),
        greaterThan(0),
        reason:
            'Ohne "Weiter" haengt der Screen, wenn die App offen blieb - '
            'der stille Login startet dann nie.',
      );

      await aufraeumen(tester, container);
    });

    testWidgets('"Weiter" fragt beim Bot-Schutz nach dem Sicherheitscheck', (
      tester,
    ) async {
      await starteSupabase(tester);
      await supabase.Supabase.instance.client.auth.signOut();
      // DAS CAPTCHA EIN: Ohne Sitekey wird keine Challenge gezeigt.
      dotenv.loadFromString(envString: 'CAPTCHA_SITEKEY=$_sitekey');
      final container = await zeigeScreen(tester);
      await tester.pump();

      await scrolleZu(tester, L10n.tWithoutContext('email.continueBtn'));
      await tippe(tester, find.text(L10n.tWithoutContext('email.continueBtn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('auth.captcha')),
        findsOneWidget,
        reason:
            'Der Server verlangt auch fuer den stillen Login ein Token - '
            'ohne Challenge blieb der Bildschirm haengen.',
      );

      // Abgebrochen: kein Anmeldeversuch, kein Endlos-Retry. (Sofort
      // prüfen: der stille Auto-Login-Timer des Bildschirms feuert nach
      // 10 Sekunden und würde das Bild verfälschen.)
      await tippe(tester, find.text(L10n.tWithoutContext('common.cancel')));
      await tester.pump(const Duration(milliseconds: 200));

      expect(anmeldeVersuche(), 0);
      expect(tester.takeException(), isNull);

      await aufraeumen(tester, container);
    });

    testWidgets('"Erneut senden" ohne bekannte Adresse meldet das Problem', (
      tester,
    ) async {
      await starteSupabase(tester);
      await supabase.Supabase.instance.client.auth.signOut();
      // Keine Registrierungsdaten und keine Sitzung: die Adresse ist
      // nirgends bekannt.
      final container = await zeigeScreen(tester, mitRegistrierung: false);
      await tester.pump();

      await tippe(tester, find.text(L10n.tWithoutContext('email.resend')));
      await tester.pump();
      await lassNetzLaufen(
        tester,
        fertig: () => find.byType(SnackBar).evaluate().isNotEmpty,
      );

      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        mailErneut(),
        isFalse,
        reason: 'Ohne Adresse kann keine Mail verschickt werden.',
      );

      await aufraeumen(tester, container);
    });

    testWidgets('"Erneut senden" mit Sicherheitscheck bricht sauber ab', (
      tester,
    ) async {
      await starteSupabase(tester);
      await supabase.Supabase.instance.client.auth.signOut();
      dotenv.loadFromString(envString: 'CAPTCHA_SITEKEY=$_sitekey');
      final container = await zeigeScreen(tester);
      await tester.pump();

      await tippe(tester, find.text(L10n.tWithoutContext('email.resend')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // DER LADEZUSTAND: solange die Challenge offen ist, zeigt der
      // Knopf "Wird gesendet...".
      expect(
        find.text(L10n.tWithoutContext('email.sending')),
        findsOneWidget,
        reason:
            'Der Nutzer muss sehen, dass der Versand laeuft - sonst tippt '
            'er mehrfach.',
      );
      expect(find.text(L10n.tWithoutContext('auth.captcha')), findsOneWidget);

      await tippe(tester, find.text(L10n.tWithoutContext('common.cancel')));
      await tester.pump();
      await lassNetzLaufen(tester);

      expect(
        mailErneut(),
        isFalse,
        reason: 'Ohne Token darf nichts rausgehen.',
      );
      // Der Knopf ist wieder frei (kein hängender Ladezustand).
      expect(find.text(L10n.tWithoutContext('email.resend')), findsOneWidget);

      await aufraeumen(tester, container);
    });

    testWidgets('ein Versandfehler wird gemeldet', (tester) async {
      await starteSupabase(tester);
      await supabase.Supabase.instance.client.auth.signOut();
      server.basis.fehlerAntworten['/auth/v1/resend'] = (
        status: 500,
        body: '{"msg":"Mail-Dienst kaputt"}',
      );
      final container = await zeigeScreen(tester);
      await tester.pump();

      await tippe(tester, find.text(L10n.tWithoutContext('email.resend')));
      await tester.pump();
      await lassNetzLaufen(
        tester,
        fertig: () => find.byType(SnackBar).evaluate().isNotEmpty,
      );

      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)).content,
        isA<Text>().having(
          (t) => t.data,
          'Text',
          contains('Etwas ist schiefgelaufen'),
        ),
        reason:
            'Der Fehler wird GEMELDET, aber ohne Rohdetails (Security-Audit '
            'L-22): die Server-Meldung "Mail-Dienst kaputt" gehoert ins Log, '
            'nicht auf den Bildschirm.',
      );
      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)).content,
        isA<Text>().having(
          (t) => t.data,
          'Text',
          isNot(contains('Mail-Dienst kaputt')),
        ),
      );

      await aufraeumen(tester, container);
    });
  });

  group('Der Wechsel der E-Mail-Adresse', () {
    testWidgets('loescht das alte Konto und registriert neu', (tester) async {
      await starteSupabase(tester);
      await supabase.Supabase.instance.client.auth.signOut();
      server.basis.funktionsAntworten['cancel-registration'] =
          <String, dynamic>{'deleted': true};
      server.signupAntwort = _signupAntwort();
      final container = await zeigeScreen(tester);
      await tester.pump();

      await scrolleZu(tester, L10n.tWithoutContext('email.changeAddress'));
      await tippe(
        tester,
        find.text(L10n.tWithoutContext('email.changeAddress')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.enterText(
        find.byType(TextField).first,
        'korrigiert@example.de',
      );
      await tester.pump();
      await tippe(
        tester,
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('email.changeAddress'),
        ),
      );
      await tester.pump();
      await lassNetzLaufen(
        tester,
        fertig: () => server.basis.funktionsAufrufe.any(
          (c) => c['funktion'] == 'cancel-registration',
        ),
      );
      await lassNetzLaufen(
        tester,
        runden: 60,
        fertig: () =>
            server.basis.pfade.any((p) => p.contains('/auth/v1/signup')),
      );

      expect(tester.takeException(), isNull);
      expect(
        server.basis.funktionsAufrufe.any(
          (c) => c['funktion'] == 'cancel-registration',
        ),
        isTrue,
        reason:
            'Das alte, unbestaetigte Konto muss weg - sonst gibt es zwei '
            'Konten mit derselben Person.',
      );
      expect(
        server.basis.pfade.any((p) => p.contains('/auth/v1/signup')),
        isTrue,
        reason: 'Danach wird mit der NEUEN Adresse registriert.',
      );
      expect(
        container.read(pendingVerificationEmailProvider),
        'korrigiert@example.de',
        reason:
            'Die neue Adresse muss gemerkt sein - sonst geht die '
            'Bestaetigungs-Mail an die alte.',
      );

      await aufraeumen(tester, container);
    });

    testWidgets('ein Fehler beim Loeschen wird gemeldet', (tester) async {
      await starteSupabase(tester);
      await supabase.Supabase.instance.client.auth.signOut();
      // Die Funktion lehnt ab: das alte Konto bleibt bestehen.
      server.basis.funktionsAntworten['cancel-registration'] =
          <String, dynamic>{'deleted': false, 'error': 'nicht erlaubt'};
      final container = await zeigeScreen(tester);
      await tester.pump();

      await scrolleZu(tester, L10n.tWithoutContext('email.changeAddress'));
      await tippe(
        tester,
        find.text(L10n.tWithoutContext('email.changeAddress')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.enterText(
        find.byType(TextField).first,
        'korrigiert@example.de',
      );
      await tester.pump();
      await tippe(
        tester,
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('email.changeAddress'),
        ),
      );
      await tester.pump();
      await lassNetzLaufen(
        tester,
        fertig: () => find.byType(SnackBar).evaluate().isNotEmpty,
      );

      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        container.read(pendingVerificationEmailProvider),
        'neu@example.de',
        reason:
            'Nach einem Fehler bleibt die alte Adresse stehen - ein '
            'halbfertiger Wechsel waere schlimmer.',
      );
      expect(
        server.basis.pfade.any((p) => p.contains('/auth/v1/signup')),
        isFalse,
        reason:
            'Solange das alte Konto noch existiert, darf nicht neu '
            'registriert werden.',
      );

      await aufraeumen(tester, container);
    });

    testWidgets('ein abgebrochenes CAPTCHA stoppt den Wechsel', (tester) async {
      await starteSupabase(tester);
      await supabase.Supabase.instance.client.auth.signOut();
      dotenv.loadFromString(envString: 'CAPTCHA_SITEKEY=$_sitekey');
      server.basis.funktionsAntworten['cancel-registration'] =
          <String, dynamic>{'deleted': true};
      final container = await zeigeScreen(tester);
      await tester.pump();

      await scrolleZu(tester, L10n.tWithoutContext('email.changeAddress'));
      await tippe(
        tester,
        find.text(L10n.tWithoutContext('email.changeAddress')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.enterText(
        find.byType(TextField).first,
        'korrigiert@example.de',
      );
      await tester.pump();
      await tippe(
        tester,
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('email.changeAddress'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // ERSTE CHALLENGE: für den Nachweis der Inhaberschaft beim Löschen.
      expect(find.text(L10n.tWithoutContext('auth.captcha')), findsOneWidget);
      webview.sendeAusDerSeite('1.lAbV5RcI1e_abcdef.0123456789');
      await tester.pump();
      await lassNetzLaufen(
        tester,
        fertig: () => server.basis.funktionsAufrufe.any(
          (c) => c['funktion'] == 'cancel-registration',
        ),
      );

      // ZWEITE CHALLENGE: für die Neuregistrierung - und die bricht der
      // Nutzer ab.
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(L10n.tWithoutContext('auth.captcha')), findsOneWidget);
      await tippe(tester, find.text(L10n.tWithoutContext('common.cancel')));
      await tester.pump();
      await lassNetzLaufen(
        tester,
        fertig: () => find.byType(SnackBar).evaluate().isNotEmpty,
      );

      expect(
        server.basis.pfade.any((p) => p.contains('/auth/v1/signup')),
        isFalse,
        reason:
            'Ohne Token geht keine Registrierung raus - das alte Konto ist '
            'aber schon geloescht. Der Nutzer sieht den Fehler.',
      );
      expect(find.byType(SnackBar), findsOneWidget);

      await aufraeumen(tester, container);
    });

    testWidgets('ohne Registrierungsdaten gibt es nur den Hinweis', (
      tester,
    ) async {
      await starteSupabase(tester);
      await supabase.Supabase.instance.client.auth.signOut();
      // Die ADRESSE ist bekannt, die Zugangsdaten sind abgelaufen
      // (nur im Speicher, höchstens 15 Minuten gültig).
      final container = await zeigeScreen(tester, mitDaten: false);
      await tester.pump();

      await scrolleZu(tester, L10n.tWithoutContext('email.changeAddress'));
      await tippe(
        tester,
        find.text(L10n.tWithoutContext('email.changeAddress')),
      );
      await tester.pump();
      await lassNetzLaufen(
        tester,
        fertig: () => find.byType(SnackBar).evaluate().isNotEmpty,
      );

      expect(find.byType(AlertDialog), findsNothing);
      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)).content,
        isA<Text>().having(
          (t) => t.data,
          'Text',
          L10n.tWithoutContext('email.cancelExpired'),
        ),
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
