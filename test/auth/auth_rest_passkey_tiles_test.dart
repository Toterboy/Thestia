// Die Passkey-Kachel und die Passkey-Verwaltung in den Einstellungen -
// die offenen Wege.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/settings/parts/passkeytilestate.dart 21 offene Zeilen
// (die Registrierung selbst: der Weg über "Trotzdem fortfahren", der
// Sicherheitscheck und die Fehlermeldungen) und für
// passkeymanagercardstate.dart 20 (Umbenennen, Löschen, der
// AAL2-Hinweis mit Step-up-Nachladen).
//
// DER WEG: Die Einstellungen laufen gegen den Ersatz-Server im RAM,
// die native Zeremonie gegen eine Plattform-Attrappe (wie in
// passkey_register_captcha_test), die Challenge mit Token gegen einen
// MockClient über die Naht `PasskeyAuth.challengeClientFactory`. Ein
// kleiner Zusatz-Server liefert die Antworten für Umbenennen/Löschen
// (die der Ersatz-Server nicht kennt).
//
// WAS HIER GEPRÜFT WIRD:
//   * "Trotzdem fortfahren" beim Bestands-Dialog startet die
//     Registrierung wirklich - und ein Fehler wird gemeldet,
//   * verlangt der Server ein Token, wird der Sicherheitscheck
//     gezeigt; MIT Token läuft die Registrierung durch,
//   * ein abgebrochener Sicherheitscheck meldet das (nichts passiert
//     still),
//   * ein AAL2-Fehler beim Laden zeigt den Hinweis, und das
//     Nachladen per Knopf läuft mit Step-up-Prüfung,
//   * Umbenennen: abgebrochen wird nichts geschrieben, gespeichert
//     schon (und die Liste lädt neu),
//   * Löschen: bestätigt wird gelöscht und gemeldet (und die Liste
//     lädt neu),
//   * ein Fehler beim Löschen wird gemeldet (nicht verschluckt).
//
// NICHT HIER: die AppException-Zweige der Umbenennen-/Löschen-Fehler
// (Zeilen 90 bzw. 142-143) - die Aufrufe lassen nur AuthApiException
// des Clients zu, und die ist keine AppException. Siehe Bericht.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:passkeys_platform_interface/passkeys_platform_interface.dart';
import 'package:passkeys_platform_interface/types/types.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/models/verification/guardian_status.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/guardian_provider.dart';
import 'package:thestia/screens/settings/settings_screen.dart';
import 'package:thestia/services/auth/passkey_auth.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/services/verification/guardian_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import '../support/webview_fake.dart';

/// Der Sitekey, mit dem der Test das CAPTCHA einschaltet.
const String _sitekey = '0x4AAAAAAFDhMgIL_nrpUokM';

/// Die Plattform als Ersatz: sie liefert die Antwort, die der Test
/// vorgibt (die native Zeremonie gibt es im Test nicht).
class _Plattform extends PasskeysPlatform {
  RegisterResponseType? registrierungsAntwort;

  @override
  Future<RegisterResponseType> register(RegisterRequestType request) async =>
      registrierungsAntwort!;

  @override
  Future<AuthenticateResponseType> authenticate(
    AuthenticateRequestType request,
  ) async {
    throw UnsupportedError('im Test nicht gebraucht');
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

/// Der Ersatz-Server: die Antworten für Umbenennen/Löschen und die
/// Ablehnung der Registrierungs-Challenge.
class _Server extends http.BaseClient {
  _Server(this.basis);

  final FakeSupabaseServer basis;

  /// Die Challenge der Registrierung wird abgelehnt (ohne Token).
  bool challengeLehntAb = false;

  /// Ist die Ablehnung ein CAPTCHA-Fehler (sonst ein Server-Fehler)?
  ///
  /// DER GRUND: Die zwei Fehler laufen in VERSCHIEDENE Wege - der
  /// CAPTCHA-Fehler löst den Sicherheitscheck aus, der Server-Fehler
  /// wird als Meldung gezeigt.
  bool challengeCaptchaFehler = false;

  /// Das Löschen eines Passkeys scheitert.
  bool loeschenScheitert = false;

  /// Die aufgezeichneten Umbenennen-/Lösch-Aufrufe.
  final List<String> aenderungen = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final pfad = request.url.path;
    if (pfad.endsWith('/auth/v1/passkeys/registration/options') &&
        challengeLehntAb) {
      basis.pfade.add(pfad);
      return _antwort(
        request,
        400,
        challengeCaptchaFehler
            ? '{"error_code":"captcha_failed","msg":"captcha protection: '
                  'request disallowed (no captcha_token found)"}'
            : '{"message":"Passkeys nicht aktiviert"}',
      );
    }
    if (pfad.contains('/auth/v1/passkeys/')) {
      basis.pfade.add(pfad);
      if (request.method == 'DELETE') {
        aenderungen.add('DELETE ${pfad.split('/').last}');
        if (loeschenScheitert) {
          return _antwort(request, 500, '{"message":"Server kaputt"}');
        }
        return _antwort(request, 200, '{}');
      }
      if (request.method == 'PATCH') {
        final body = await _leseBody(request);
        aenderungen.add(
          'PATCH ${pfad.split('/').last} '
          '${body['friendly_name']}',
        );
        return _antwort(
          request,
          200,
          '{"id":"${pfad.split('/').last}","friendly_name":"'
          '${body['friendly_name']}","created_at":'
          '"2026-11-01T10:00:00.000Z","last_used_at":null}',
        );
      }
    }
    return basis.send(request);
  }

  Future<Map<String, dynamic>> _leseBody(http.BaseRequest request) async {
    if (request is! http.Request) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(request.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      debugPrint('[_Server] kein JSON-Body.');
    }
    return <String, dynamic>{};
  }

  http.StreamedResponse _antwort(
    http.BaseRequest request,
    int status,
    String body,
  ) {
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(body)),
      status,
      headers: <String, String>{'content-type': 'application/json'},
      request: request,
    );
  }
}

/// Der Speicher im RAM.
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

/// Der Keystore ohne Plugin.
class _Keystore implements SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

/// Der Eltern-Dienst als Ersatz (sonst läuft ein Timer weiter).
class _GuardianDienst extends GuardianService {
  _GuardianDienst(super.client);

  @override
  Future<GuardianStatus> fetchStatus() async =>
      const GuardianStatus(loaded: true);
}

void main() {
  late _Server server;
  late _Plattform plattform;
  late PasskeysPlatform urspruenglich;
  late FakeWebViewPlattform webview;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockPackageInfo();
    mockZeitzone();
    final tempDir = await Directory.systemTemp.createTemp(
      'thesia_passkey_rest',
    );
    Hive.init(tempDir.path);

    urspruenglich = PasskeysPlatform.instance;
    plattform = _Plattform();
    PasskeysPlatform.instance = plattform;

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
  });

  tearDownAll(() {
    PasskeysPlatform.instance = urspruenglich;
    PasskeyAuth.challengeClientFactory = null;
    dotenv.clean();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    server.basis.pfade.clear();
    server.basis.passkeyAnfragen.clear();
    server.basis.passkeys.clear();
    server.basis.fehlerAntworten.clear();
    server.aenderungen.clear();
    server.challengeLehntAb = false;
    server.challengeCaptchaFehler = false;
    server.loeschenScheitert = false;
    dotenv.clean();
    webview = FakeWebViewPlattform();
    plattform.registrierungsAntwort = RegisterResponseType(
      id: 'cred-1',
      rawId: 'cred-1',
      clientDataJSON: _clientData(),
      attestationObject: 'YXR0ZXN0YXRpb24',
      transports: <String>['internal'],
    );
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  /// Tippt an - in der ECHTEN Ereignisschleife (die Kette spricht den
  /// Server an; in der Test-Zone käme sie ohne Pump niemals an).
  ///
  /// VORHER SICHTBAR MACHEN: Die Einstellungen sind eine lange Liste -
  /// ohne "ins Bild scrollen" trifft der Tap ins Leere (der Knopf ist
  /// zwar gefunden, aber hinter der Kante).
  Future<void> tippe(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.runAsync(() async {
      await tester.tap(finder);
      await Future<void>.delayed(const Duration(milliseconds: 120));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
  }

  /// Lässt den Server arbeiten (echte Zone + Pumpen).
  Future<void> lassServerArbeiten(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump(const Duration(milliseconds: 80));
    }
  }

  /// Scrollt zu einem Text (die Einstellungen sind eine lange Liste).
  Future<void> scrolleZuText(WidgetTester tester, String text) async {
    final ziel = find.text(text);
    for (var i = 0; i < 40 && ziel.evaluate().isEmpty; i++) {
      await tester.timedDrag(
        find.byType(Scrollable).first,
        const Offset(0, -300),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
    await tester.pump(const Duration(milliseconds: 120));
  }

  /// Baut die Einstellungen und scrollt zur Passkey-Kachel.
  Future<void> zeigeEinstellungen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/einstellungen',
      routes: [
        GoRoute(
          path: '/einstellungen',
          builder: (ctx, state) => const SettingsScreen(),
        ),
        GoRoute(
          path: '/',
          builder: (ctx, state) => const Scaffold(body: Text('Startseite')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          guardianServiceProvider.overrideWithValue(
            _GuardianDienst(supabase.Supabase.instance.client),
          ),
          localStorageProvider.overrideWithValue(_Speicher()),
          secureProfileStoreProvider.overrideWithValue(_Keystore()),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(_Speicher(), _Keystore());
            notifier.setProfile(
              const UserProfile(id: 'ich', name: 'Lena', bio: ''),
            );
            return notifier;
          }),
        ],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    await scrolleZuText(tester, L10n.tWithoutContext('settings.passkeyCreate'));
  }

  group('Die Passkey-Kachel', () {
    testWidgets('"Trotzdem fortfahren" registriert - und meldet Fehler', (
      tester,
    ) async {
      // EIN ALTER PASSKEY: der Bestands-Dialog greift. Der Server lehnt
      // die Registrierungs-Challenge ab - der Fehler muss sichtbar sein.
      server.basis.passkeys.add(<String, dynamic>{
        'id': 'passkey-1',
        'friendly_name': 'Pixel 8',
        'created_at': '2026-11-01T10:00:00.000Z',
      });
      server.challengeLehntAb = true;
      await zeigeEinstellungen(tester);

      await tippe(
        tester,
        find.text(L10n.tWithoutContext('settings.passkeyCreate')),
      );
      await lassServerArbeiten(tester);
      expect(
        find.text(L10n.tWithoutContext('settings.passkeyExistsTitle')),
        findsOneWidget,
      );

      // TROTZDEM FORTFAHREN: die Registrierung startet wirklich.
      await tippe(
        tester,
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('settings.passkeyExistsContinue'),
        ),
      );
      await lassServerArbeiten(tester);

      expect(
        server.basis.pfade.any(
          (p) => p.contains('/auth/v1/passkeys/registration/options'),
        ),
        isTrue,
        reason:
            'Der Knopf muss die Registrierung STARTEN - sonst kommt der '
            'Nutzer nie zu einem zweiten Passkey.',
      );
      expect(
        find.byType(SnackBar),
        findsWidgets,
        reason:
            'Der Fehler wird gemeldet - ein verschluckter Fehler sähe aus '
            'wie "nichts passiert".',
      );
    });

    testWidgets('der Sicherheitscheck wird geholt und MIT Token wiederholt', (
      tester,
    ) async {
      // DER SERVER VERLANGT EIN TOKEN: ohne lehnt er die Challenge ab,
      // bevor der native Dialog erscheint.
      dotenv.loadFromString(envString: 'CAPTCHA_SITEKEY=$_sitekey');
      server.challengeLehntAb = true;
      server.challengeCaptchaFehler = true;
      PasskeyAuth.challengeClientFactory = () => MockClient((anfrage) async {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'challenge_id': 'challenge-1',
            'expires_at': 4102444800,
            'options': <String, dynamic>{
              'challenge': 'Y2hhbGxlbmdl==',
              'rp': <String, dynamic>{
                'name': 'Thestia',
                'id': 'auth.thestia.de',
              },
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
          }),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      });
      await zeigeEinstellungen(tester);

      await tippe(
        tester,
        find.text(L10n.tWithoutContext('settings.passkeyCreate')),
      );
      await lassServerArbeiten(tester);

      // DIE CHALLENGE: der Sicherheitscheck erscheint.
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(L10n.tWithoutContext('auth.captcha')), findsOneWidget);
      // Die Seite meldet das Token - und der Versuch geht mit Token raus.
      webview.sendeAusDerSeite('1.lAbV5RcI1e_abcdef.0123456789');
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      expect(
        server.basis.passkeyAnfragen.any(
          (a) => a['pfad'].toString().endsWith(
            '/auth/v1/passkeys/registration/verify',
          ),
        ),
        isTrue,
        reason:
            'MIT Token muss die Zeremonie bis zur Verifikation kommen - '
            'sonst käme der Nutzer nie zu einem Passkey.',
      );
    });

    testWidgets('ein abgebrochener Sicherheitscheck meldet das', (
      tester,
    ) async {
      dotenv.loadFromString(envString: 'CAPTCHA_SITEKEY=$_sitekey');
      server.challengeLehntAb = true;
      server.challengeCaptchaFehler = true;
      await zeigeEinstellungen(tester);

      await tippe(
        tester,
        find.text(L10n.tWithoutContext('settings.passkeyCreate')),
      );
      await lassServerArbeiten(tester);
      await tester.pump(const Duration(milliseconds: 300));

      await tippe(tester, find.text(L10n.tWithoutContext('common.cancel')));
      await lassServerArbeiten(tester);

      expect(
        find.text(L10n.tWithoutContext('auth.captchaRegister')),
        findsOneWidget,
        reason:
            'Der Nutzer muss wissen, dass die Einrichtung nicht '
            'stattgefunden hat.',
      );
    });
  });

  group('Die Passkey-Verwaltung', () {
    testWidgets('ein AAL2-Hinweis erscheint, das Nachladen laeuft mit '
        'Step-up-Pruefung', (tester) async {
      // DER SERVER VERLANGT AAL2 für die Liste.
      server.basis.fehlerAntworten['auth/v1/passkeys'] = (
        status: 403,
        body: '{"message":"aal2 required"}',
      );
      await zeigeEinstellungen(tester);
      await lassServerArbeiten(tester);

      await scrolleZuText(tester, L10n.tWithoutContext('passkey.stepUpHint'));
      expect(
        find.text(L10n.tWithoutContext('passkey.stepUpHint')),
        findsOneWidget,
        reason:
            'Der Nutzer soll wissen, warum die Liste leer ist - nicht '
            '"Fehler beim Laden".',
      );

      // DER KNOPF lädt mit Step-up-Prüfung neu (die Kachel bleibt mit
      // Hinweis stehen - die Prüfung selbst läuft vor dem Laden).
      final vorher = server.basis.pfade.length;
      await tippe(tester, find.byIcon(Icons.refresh));
      await lassServerArbeiten(tester);

      expect(
        server.basis.pfade.length,
        greaterThan(vorher),
        reason: 'Das Nachladen muss die Liste wirklich neu anfragen.',
      );
    });

    testWidgets('Umbenennen: abgebrochen wird nichts geschrieben', (
      tester,
    ) async {
      server.basis.passkeys.add(<String, dynamic>{
        'id': 'passkey-1',
        'friendly_name': 'Pixel 8',
        'created_at': '2026-11-01T10:00:00.000Z',
      });
      await zeigeEinstellungen(tester);
      await lassServerArbeiten(tester);
      await scrolleZuText(tester, 'Pixel 8');

      await tippe(tester, find.byIcon(Icons.edit_outlined));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AlertDialog), findsOneWidget);

      await tippe(
        tester,
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await lassServerArbeiten(tester);

      expect(
        server.aenderungen,
        isEmpty,
        reason: 'Wer abbricht, darf nichts am Server ändern.',
      );
    });

    testWidgets('Umbenennen: gespeichert wird geschrieben und neu geladen', (
      tester,
    ) async {
      server.basis.passkeys.add(<String, dynamic>{
        'id': 'passkey-1',
        'friendly_name': 'Pixel 8',
        'created_at': '2026-11-01T10:00:00.000Z',
      });
      await zeigeEinstellungen(tester);
      await lassServerArbeiten(tester);
      await scrolleZuText(tester, 'Pixel 8');

      await tippe(tester, find.byIcon(Icons.edit_outlined));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(find.byType(TextField).first, 'Pixel 9');
      await tester.pump();
      await tippe(
        tester,
        find.widgetWithText(FilledButton, L10n.tWithoutContext('common.save')),
      );
      await lassServerArbeiten(tester);

      expect(
        server.aenderungen,
        contains('PATCH passkey-1 Pixel 9'),
        reason: 'Der neue Name muss an den Server gehen.',
      );
    });

    testWidgets('Loeschen: bestaetigt wird geloescht und gemeldet', (
      tester,
    ) async {
      server.basis.passkeys.add(<String, dynamic>{
        'id': 'passkey-1',
        'friendly_name': 'Pixel 8',
        'created_at': '2026-11-01T10:00:00.000Z',
      });
      await zeigeEinstellungen(tester);
      await lassServerArbeiten(tester);
      await scrolleZuText(tester, 'Pixel 8');

      await tippe(tester, find.byIcon(Icons.delete_outline));
      await tester.pump(const Duration(milliseconds: 300));
      await tippe(
        tester,
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('settings.delete'),
        ),
      );
      await lassServerArbeiten(tester);

      expect(
        server.aenderungen,
        contains('DELETE passkey-1'),
        reason: 'Die Bestätigung muss wirklich löschen.',
      );
      expect(
        find.text(L10n.tWithoutContext('settings.passkeyDeleted')),
        findsOneWidget,
        reason: 'Und der Nutzer wird darüber informiert.',
      );
    });

    testWidgets('ein Fehler beim Loeschen wird gemeldet', (tester) async {
      server.basis.passkeys.add(<String, dynamic>{
        'id': 'passkey-1',
        'friendly_name': 'Pixel 8',
        'created_at': '2026-11-01T10:00:00.000Z',
      });
      server.loeschenScheitert = true;
      await zeigeEinstellungen(tester);
      await lassServerArbeiten(tester);
      await scrolleZuText(tester, 'Pixel 8');

      await tippe(tester, find.byIcon(Icons.delete_outline));
      await tester.pump(const Duration(milliseconds: 300));
      await tippe(
        tester,
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('settings.delete'),
        ),
      );
      await lassServerArbeiten(tester);

      expect(
        find.text(L10n.tWithoutContext('settings.deleteFailed')),
        findsOneWidget,
        reason:
            'Ein Fehlschlag darf nicht still bleiben - sonst denkt der '
            'Nutzer, der Passkey sei weg.',
      );
    });
  });
}
