// Die Ersteinrichtung: der Passkey-Schritt.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/onboarding/parts/einrichtungspeichern.dart offene
// Zeilen - der ganze Passkey-Schritt: die Prüfung auf einen
// vorhandenen Passkey, die Registrierung mit und ohne
// Sicherheitscheck (CAPTCHA), der Abbruch und die Fehlermeldungen.
//
// DER GRUND: Der Schritt ist freiwillig, aber er ist der einzige Weg
// zu einem gerätegebundenen Login. Ein "bereits vorhandener" Passkey
// (Gerätewechsel, zweiter Durchlauf) darf nicht als Fehler enden -
// der native Dialog käme ein zweites Mal und würde mit einer
// verwirrenden Meldung abbrechen. Und ein abgebrochener
// Sicherheitscheck muss klar sagen, dass KEIN Passkey angelegt wurde.
//
// DER WEG: Der Server ist der Ersatz-Server (Challenge, Verifikation),
// die native Zeremonie läuft gegen eine Plattform-Attrappe. Der
// Sicherheitscheck läuft gegen eine WebView-Attrappe - sein Token geht
// an den Challenge-Aufruf, und dessen Inhalt entscheidet über Erfolg.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein vorhandener Passkey schließt den Schritt ab (ohne Fehler),
//   * ein Fehler beim Einrichten wird gemeldet (und der Schritt ist
//     NICHT erledigt),
//   * der Sicherheitscheck lässt sich abbrechen (ohne Passkey),
//   * mit Sicherheitscheck wird der Passkey eingerichtet.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
// Die Plattform-Schnittstelle wird von passkeys exportiert, aber nicht
// weitergereicht - der Test setzt die Attrappe darüber.
// ignore: depend_on_referenced_packages
import 'package:passkeys_platform_interface/passkeys_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:passkeys_platform_interface/types/types.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/screens/onboarding/settings_privacy_once_screen.dart';
import 'package:thestia/services/auth/passkey_auth.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import '../support/webview_fake.dart';

/// Die Plattform als Ersatz: sie merkt sich die letzte Anfrage und
/// liefert die Antwort, die der Test vorgibt.
class _Plattform extends PasskeysPlatform {
  /// Die Antwort auf eine Registrierung.
  RegisterResponseType? registrierungsAntwort;

  /// Die letzte Registrierungs-Anfrage an die Zeremonie.
  RegisterRequestType? letzteAnfrage;

  @override
  Future<RegisterResponseType> register(RegisterRequestType request) async {
    letzteAnfrage = request;
    return registrierungsAntwort!;
  }

  @override
  Future<AuthenticateResponseType> authenticate(
    AuthenticateRequestType request,
  ) async {
    throw UnsupportedError('Im Test nicht gebraucht');
  }

  @override
  Future<void> cancelCurrentAuthenticatorOperation() async {}

  @override
  Future<AvailabilityType> getAvailability() async => AvailabilityTypeAndroid(
    hasPasskeySupport: true,
    isNative: true,
    isUserVerifyingPlatformAuthenticatorAvailable: true,
  );

  @override
  Future<void> signalUnknownCredential(
    SignalUnknownCredentialRequestType request,
  ) async {}

  @override
  Future<void> signalAllAcceptedCredentials(
    SignalAllAcceptedCredentialsRequestType request,
  ) async {}
}

/// Die clientDataJSON der Zeremonie (base64url).
String _clientData() => base64Url.encode(
  utf8.encode('{"type":"webauthn.create","origin":"https://auth.thestia.de"}'),
);

/// Die Antwort der Plattform auf eine Registrierung.
RegisterResponseType _registrierungsAntwort() => RegisterResponseType(
  id: 'cred-1',
  rawId: 'cred-1',
  clientDataJSON: _clientData(),
  attestationObject: 'YXR0ZXN0YXRpb24',
  transports: <String>['internal'],
);

/// Die Challenge-Antwort des Servers (200).
String _challengeAntwort() => jsonEncode(<String, dynamic>{
  'challenge_id': 'challenge-1',
  'expires_at': 4102444800,
  'options': <String, dynamic>{
    'challenge': 'Y2hhbGxlbmdl==',
    'rp': <String, dynamic>{'name': 'Thestia', 'id': 'auth.thestia.de'},
    'user': <String, dynamic>{
      'id': 'dXNlci1pZA==',
      'name': 'ich@example.com',
      'displayName': 'Ich',
    },
    'pubKeyCredParams': <dynamic>[
      <String, dynamic>{'type': 'public-key', 'alg': -7},
    ],
    'timeout': 60000,
    'attestation': 'none',
  },
});

/// Der Speicher im RAM.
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
class _FakeSecureProfileStore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

void main() {
  late FakeSupabaseServer server;
  late _Plattform plattform;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockAufnahme();
    mockZeitzone();

    // WICHTIG: Der Authenticator des Dienstes merkt sich die Plattform
    // beim ERSTEN Aufruf - deshalb wird sie hier ein für alle Mal
    // gesetzt und nur zwischen den Tests zurückgesetzt.
    plattform = _Plattform();
    PasskeysPlatform.instance = plattform;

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

    final tempDir = await Directory.systemTemp.createTemp('thesia_rest_key');
    Hive.init(tempDir.path);
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  tearDownAll(() async {
    await Hive.close();
    PasskeyAuth.challengeClientFactory = null;
  });

  setUp(() {
    server.fehlerAntworten.clear();
    server.passkeyAnfragen.clear();
    server.passkeys.clear();
    plattform.letzteAnfrage = null;
    plattform.registrierungsAntwort = _registrierungsAntwort();
    PasskeyAuth.challengeClientFactory = null;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    mockKeystore();
    dotenv.clean();
  });

  /// Baut die Ersteinrichtung und blättert zum Passkey-Schritt.
  Future<void> zeigePasskeySchritt(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(_FakeLocalStorage()),
          secureProfileStoreProvider.overrideWithValue(
            _FakeSecureProfileStore(),
          ),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(
              ref.watch(localStorageProvider),
              ref.watch(secureProfileStoreProvider),
            );
            notifier.setProfile(
              const UserProfile(id: 'ich', name: 'Lena', bio: ''),
            );
            return notifier;
          }),
        ],
        child: const MaterialApp(home: SettingsPrivacyOnceScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // BIS SCHRITT 8: Filter, Profil (Pflicht), Vorstellung, Geburtstag,
    // Musik, Gewohnheiten, Sichtbarkeit, Passkey.
    await tester.tap(find.text(L10n.tWithoutContext('onb.next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.enterText(
      find.byType(TextFormField).first,
      'Ich mag lange Spaziergänge.',
    );
    await tester.pump();
    final chip = find.widgetWithText(FilterChip, 'Sport');
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await tester.pump();
    for (var i = 2; i < 8; i++) {
      await tester.tap(find.text(L10n.tWithoutContext('onb.next')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
    }
  }

  /// Tippt den Knopf zur Passkey-Einrichtung.
  Future<void> einrichtenTippen(WidgetTester tester) async {
    final knopf = find.text(L10n.tWithoutContext('setupp.passkeyStart'));
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  group('Der Passkey-Schritt', () {
    testWidgets('ein vorhandener Passkey schließt den Schritt ab', (
      tester,
    ) async {
      // EIN PASSKEY LIEGT SCHON AUF DEM KONTO (Gerätewechsel).
      server.passkeys.add(<String, dynamic>{
        'id': 'passkey-1',
        'friendly_name': 'Pixel 8',
        'created_at': '2026-01-01T00:00:00Z',
      });
      await zeigePasskeySchritt(tester);
      await einrichtenTippen(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('setup.passkeyAlreadyThere')),
        findsOneWidget,
        reason:
            'Ein vorhandener Passkey ist kein Fehler - der Schritt '
            'ist damit erledigt.',
      );
      expect(
        find.text(L10n.tWithoutContext('setupp.passkeyDone')),
        findsOneWidget,
        reason: 'Der Schritt zeigt sich als abgeschlossen.',
      );
    });

    testWidgets('ein Fehler wird gemeldet', (tester) async {
      // DER SERVER LEHNT DIE CHALLENGE AB (kein CAPTCHA-Hinweis).
      server.fehlerAntworten['/auth/v1/passkeys/registration/options'] = (
        status: 500,
        body: '{"message":"Serverfehler"}',
      );
      await zeigePasskeySchritt(tester);
      await einrichtenTippen(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.byType(SnackBar),
        findsOneWidget,
        reason:
            'Der Fehler wird gemeldet - nicht stillschweigend '
            'verschluckt.',
      );
      expect(
        find.text(L10n.tWithoutContext('setupp.passkeyStart')),
        findsOneWidget,
        reason:
            'Der Schritt ist NICHT erledigt - der Knopf bleibt '
            'ansprechbar.',
      );
    });

    testWidgets('der Sicherheitscheck kann abgebrochen werden', (tester) async {
      // DAS CAPTCHA EIN: Ohne Sitekey ist der Sicherheitscheck
      // abgeschaltet - der Weg wäre nicht zu betreten.
      dotenv.loadFromString(
        envString: 'CAPTCHA_SITEKEY=0x4AAAAAAFDhMgIL_nrpUokM',
      );
      final webview = FakeWebViewPlattform();
      addTearDown(dotenv.clean);

      // OHNE TOKEN LEHNT DER SERVER AB - genau das ist der Hinweis,
      // dass ein Sicherheitscheck nötig ist.
      server.fehlerAntworten['/auth/v1/passkeys/registration/options'] = (
        status: 400,
        body:
            '{"error_code":"captcha_failed",'
            '"msg":"captcha protection: request disallowed '
            '(no captcha_token found)"}',
      );
      await zeigePasskeySchritt(tester);
      await einrichtenTippen(tester);

      // DER SICHERHEITSCHECK: Er kommt, bevor die Zeremonie startet.
      expect(webview.geladeneAdresse.toString(), 'https://auth.thestia.de/');
      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('auth.captchaRegister')),
        findsOneWidget,
        reason: 'Der Abbruch sagt klar: ohne Sicherheitscheck kein Passkey.',
      );
    });

    testWidgets('mit Sicherheitscheck wird der Passkey eingerichtet', (
      tester,
    ) async {
      dotenv.loadFromString(
        envString: 'CAPTCHA_SITEKEY=0x4AAAAAAFDhMgIL_nrpUokM',
      );
      final webview = FakeWebViewPlattform();
      addTearDown(dotenv.clean);

      server.fehlerAntworten['/auth/v1/passkeys/registration/options'] = (
        status: 400,
        body:
            '{"error_code":"captcha_failed",'
            '"msg":"captcha protection: request disallowed '
            '(no captcha_token found)"}',
      );
      // MIT TOKEN fragt der Dienst die Challenge bei einem eigenen
      // Client ab (gepinnt) - dort liefert der Mock Erfolg.
      PasskeyAuth.challengeClientFactory = () => MockClient((anfrage) async {
        server.passkeyAnfragen.add(<String, dynamic>{
          'pfad': anfrage.url.path,
          ...jsonDecode(anfrage.body) as Map<String, dynamic>,
        });
        return http.Response(
          _challengeAntwort(),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      });

      await zeigePasskeySchritt(tester);
      await einrichtenTippen(tester);

      // DER SICHERHEITCHECK: Die Seite meldet ein Token - damit geht
      // der zweite Versuch los.
      webview.sendeAusDerSeite('1.lAbV5RcI1e_abcdef.0123456789');
      await tester.pump();
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump(const Duration(milliseconds: 150));
      }

      expect(tester.takeException(), isNull);
      expect(
        plattform.letzteAnfrage,
        isNotNull,
        reason: 'Die native Zeremonie hat stattgefunden.',
      );
      final anfrage = server.passkeyAnfragen.firstWhere(
        (a) => a.containsKey('gotrue_meta_security'),
        orElse: () => <String, dynamic>{},
      );
      expect(
        anfrage,
        isNotEmpty,
        reason:
            'Die Challenge-Anfrage trägt das Token des '
            'Sicherheitschecks.',
      );
      expect(
        find.text(L10n.tWithoutContext('setup.passkeyDone')),
        findsOneWidget,
        reason: 'Der Schritt meldet den angelegten Passkey.',
      );
    });
  });
}
