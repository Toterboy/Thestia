// Der Supabase-Anmelde-Dienst - die offenen Wege der Sitzungsprüfung,
// des Passkey-Logins und der Kontolöschung.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/auth/supabase_auth_service.dart 41 offene Zeilen: die
// Hintergrund-Prüfung der Sitzung (alle vier Fehlerarten), der
// Passkey-Login (ohne und mit Sitzung), die Bestätigungs-Mail, der
// Offline-Fall beim Abmelden und die fünf Fehlerarten der
// Kontolöschung.
//
// DER WEG: Der Dienst nutzt den echten Supabase-Client - der Test hängt
// einen eigenen Ersatz-Server daran (wie in supabase_auth_service_test,
// aber mit den Antworten, die diese Wege brauchen). Die native
// Passkey-Zeremonie läuft gegen eine Plattform-Attrappe.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Hintergrund-Prüfung verwirft die Sitzung, wenn der Server
//     den Nutzer nicht (mehr) bestätigt kennt - bei Timeout und
//     Netzwerkfehlern bleibt sie dagegen erhalten,
//   * ein unbekannter Fehler beim Prüfen lässt die Sitzung ebenfalls
//     bestehen (offline-tolerant),
//   * eine bestätigte E-Mail wird erkannt,
//   * ein Serverfehler bei der Registrierung geht als Auth-Fehler
//     raus, eine gesperrte E-Mail als Entsperrungs-Hinweis,
//   * der Passkey-Login ohne Sitzung danach meldet das klar,
//   * mit Sitzung landen die Tokens im Keystore,
//   * die Bestätigungs-Mail wird verschickt,
//   * offline wird lokal abgemeldet,
//   * die Kontolöschung meldet: abgelaufene Sitzung, nicht
//     abgeschlossen, MFA nötig, abgelehnt, übertragbar, unbekannt.
//
// HINWEIS: Die Zeilen des 5-Sekunden-Timeouts der Sitzungsprüfung
// (108) brauchen einen 5-Sekunden-Hänger - der Test dafür ist
// entsprechend langsam (markiert).
import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
import 'package:passkeys_platform_interface/passkeys_platform_interface.dart';
import 'package:passkeys_platform_interface/types/types.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:thestia/services/auth/auth_exception.dart';
import 'package:thestia/services/auth/supabase_auth_service.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/services/server/supabase_database_service.dart';

import '../support/plugin_mocks.dart';

/// Baut ein JWT mit gewünschter Laufzeit.
String _jwt({int laufzeitSekunden = 3600, String sub = 'nutzer-1'}) {
  String teil(Map<String, dynamic> inhalt) =>
      base64Url.encode(utf8.encode(jsonEncode(inhalt))).replaceAll('=', '');
  final jetzt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return '${teil({'alg': 'HS256', 'typ': 'JWT'})}.'
      '${teil({'sub': sub, 'exp': jetzt + laufzeitSekunden, 'iat': jetzt})}'
      '.c2ln';
}

/// In-Memory-Keystore für die Tokens.
class _FakeSecureStorage extends FlutterSecureStorage {
  _FakeSecureStorage(this.store);

  final Map<String, String> store;

  @override
  Future<String?> read({
    required String key,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
    WebOptions? webOptions,
  }) async => store[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
    WebOptions? webOptions,
  }) async {
    store[key] = value ?? '';
  }

  @override
  Future<void> delete({
    required String key,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
    WebOptions? webOptions,
  }) async {
    store.remove(key);
  }
}

/// Der Verschlüsselungs-Dienst ohne echte Schlüssel.
class _FakeEncryptionService extends EncryptionService {
  @override
  Future<void> get initialized => Future<void>.value();
}

/// Der Ersatz-Server: die Antworten dieser Wege.
class _Server extends http.BaseClient {
  /// Wie antwortet "wer bin ich"?
  /// `bestaetigt` | `unbestaetigt` | `fehler` | `unbekannt` | `haengt`
  String getUserModus = 'bestaetigt';

  /// Wie antwortet die Registrierung?
  /// 'erfolg' | 'authfehler' | 'gesperrt'
  String signupModus = 'erfolg';

  /// Fehlschlag beim Abmelden (500)?
  bool logoutScheitert = false;

  /// Fehlschlag beim Token-Auffrischen (für die Löschung)?
  bool refreshScheitert = false;

  /// Die Lösch-Antwort der Edge Function.
  ({int status, String body}) loeschAntwort = (
    status: 200,
    body: '{"deleted": true}',
  );

  /// Die Lösch-Anfrage wirft einen unbekannten Fehler?
  bool loeschWirft = false;

  /// Die Lösch-Anfrage hängt (für das Zeitlimit von 60 Sekunden)?
  bool loeschHaengt = false;

  /// Die Antwort der Passkey-Verifikation (mit Sitzung?).
  bool passkeyMitSitzung = true;

  /// Die aufgezeichneten Pfade.
  final List<String> pfade = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final pfad = request.url.path;
    pfade.add('${request.method} $pfad');

    if (pfad.endsWith('/auth/v1/user')) {
      switch (getUserModus) {
        case 'unbestaetigt':
          return _antwort(request, 200, jsonEncode(_userJson(false)));
        case 'fehler':
          return _antwort(request, 401, '{"code":401,"msg":"Session expired"}');
        case 'netzwerk':
          throw AuthRetryableFetchException(message: 'Netzwerk weg');
        case 'unbekannt':
          throw StateError('Netzwerk-Sonderfall');
        case 'kaputt':
          // KEIN JSON: der Parser wirft einen Format-Fehler - der ist
          // weder Auth- noch Netzwerkfehler.
          return _antwort(request, 200, 'kaputt');
        case 'haengt':
          await Future<void>.delayed(const Duration(seconds: 6));
          return _antwort(request, 200, jsonEncode(_userJson(true)));
      }
      return _antwort(request, 200, jsonEncode(_userJson(true)));
    }

    if (pfad.endsWith('/auth/v1/signup')) {
      if (signupModus == 'authfehler') {
        return _antwort(
          request,
          400,
          '{"code":400,"msg":"Email address is invalid"}',
        );
      }
      if (signupModus == 'gesperrt') {
        return _antwort(
          request,
          400,
          '{"code":400,"msg":"email_banned: gesperrt"}',
        );
      }
      return _antwort(request, 200, jsonEncode(_userJson(true)));
    }

    if (pfad.endsWith('/auth/v1/logout')) {
      if (logoutScheitert) {
        return _antwort(request, 500, '{"msg":"Server kaputt"}');
      }
      return http.StreamedResponse(Stream<List<int>>.value(const []), 204);
    }

    if (pfad.endsWith('/auth/v1/resend')) {
      return _antwort(request, 200, '{"message_id":"mail-1"}');
    }

    if (pfad.endsWith('/auth/v1/token')) {
      if (pfad.contains('token') && refreshScheitert) {
        return _antwort(
          request,
          400,
          '{"code":400,"msg":"Invalid Refresh Token"}',
        );
      }
      return _antwort(request, 200, jsonEncode(_sitzungJson()));
    }

    if (pfad.endsWith('/auth/v1/passkeys/authentication/options')) {
      return _antwort(request, 200, jsonEncode(_passkeyOptionen()));
    }
    if (pfad.endsWith('/auth/v1/passkeys/authentication/verify')) {
      return _antwort(
        request,
        200,
        jsonEncode(
          passkeyMitSitzung
              ? _sitzungJson()
              : <String, dynamic>{'user': _userJson(true)},
        ),
      );
    }

    if (pfad.contains('/functions/v1/delete-account')) {
      if (loeschHaengt) await Completer<void>().future;
      if (loeschWirft) throw TimeoutException('Verbindung unterbrochen');
      return _antwort(request, loeschAntwort.status, loeschAntwort.body);
    }

    return _antwort(request, 200, '{}');
  }

  Map<String, dynamic> _userJson(bool bestaetigt) => <String, dynamic>{
    'id': 'nutzer-1',
    'aud': 'authenticated',
    'role': 'authenticated',
    'email': 'lena@thestia.de',
    'created_at': '2026-01-01T00:00:00Z',
    'email_confirmed_at': bestaetigt ? '2026-01-01T00:00:00Z' : null,
  };

  Map<String, dynamic> _sitzungJson() => <String, dynamic>{
    'access_token': _jwt(),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-token',
    'user': _userJson(true),
  };

  Map<String, dynamic> _passkeyOptionen() => <String, dynamic>{
    'challenge_id': 'challenge-1',
    'expires_at': 4102444800,
    'options': <String, dynamic>{
      'challenge': 'Y2hhbGxlbmdl',
      'rp': <String, dynamic>{'name': 'Thestia', 'id': 'auth.thestia.de'},
      'user': <String, dynamic>{
        'id': 'dXNlci1pZA',
        'name': 'lena@thestia.de',
        'displayName': 'Lena',
      },
      'pubKeyCredParams': <dynamic>[
        <String, dynamic>{'type': 'public-key', 'alg': -7},
      ],
      'timeout': 60000,
      'attestation': 'none',
    },
  };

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

/// Die Plattform als Ersatz für die native Zeremonie.
class _Plattform extends PasskeysPlatform {
  @override
  Future<RegisterResponseType> register(RegisterRequestType request) async {
    throw UnsupportedError('im Test nicht gebraucht');
  }

  @override
  Future<AuthenticateResponseType> authenticate(
    AuthenticateRequestType request,
  ) async => AuthenticateResponseType(
    id: 'cred-1',
    rawId: 'cred-1',
    clientDataJSON: base64Url.encode(
      utf8.encode('{"type":"webauthn.get","origin":"https://auth.thestia.de"}'),
    ),
    authenticatorData: 'YXV0aA',
    signature: 'c2ln',
    userHandle: 'dXNlcg',
  );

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Server server;
  late Map<String, String> keystore;
  late _FakeEncryptionService encryption;
  late SecureTokenStore tokens;
  late PasskeysPlatform urspruenglich;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    urspruenglich = PasskeysPlatform.instance;
    PasskeysPlatform.instance = _Plattform();
    server = _Server();
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
  });

  tearDownAll(() {
    PasskeysPlatform.instance = urspruenglich;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    keystore = <String, String>{};
    encryption = _FakeEncryptionService();
    tokens = SecureTokenStore(_FakeSecureStorage(keystore));
    server.pfade.clear();
    server.getUserModus = 'bestaetigt';
    server.signupModus = 'erfolg';
    server.logoutScheitert = false;
    server.refreshScheitert = false;
    server.loeschAntwort = (status: 200, body: '{"deleted": true}');
    server.loeschWirft = false;
    server.loeschHaengt = false;
    server.passkeyMitSitzung = true;
  });

  SupabaseAuthService neuerService() {
    final client = Supabase.instance.client;
    return SupabaseAuthService(
      client,
      tokens,
      encryption,
      SupabaseDatabaseService(client),
    );
  }

  /// Meldet den Nutzer an (lokale Sitzung) und startet die
  /// Hintergrund-Prüfung der Sitzung.
  ///
  /// WICHTIG: Der Server muss beim Setzen der Sitzung einen
  /// BESTÄTIGTEN Nutzer liefern - sonst steigt der Dienst schon vor
  /// der Prüfung aus. Wer das Verhalten "Nutzer weg" prüfen will,
  /// schaltet [server.getUserModus] erst NACH diesem Aufruf um.
  Future<void> setzeSitzung({
    SupabaseAuthService? service,
    int laufzeit = 3600,
  }) async {
    await Supabase.instance.client.auth.setSession(
      'refresh-token',
      accessToken: _jwt(laufzeitSekunden: laufzeit),
    );
    if (service != null) {
      await service.restoreSession();
    }
    // Die Hintergrund-Prüfung braucht echte Zeit.
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }

  group('Die Sitzungs-Pruefung im Hintergrund', () {
    test('ein unbestaetigter Nutzer verwirft die Sitzung', () async {
      // DER WEG: Der Server kennt den Nutzer, aber ohne bestätigte
      // E-Mail - die lokale Sitzung muss weg, sonst bleibt der Nutzer
      // im Bestätigungs-Screen hängen.
      final service = neuerService();
      await setzeSitzung(service: service);
      await tokens.saveTokens(
        accessToken: 'a',
        refreshToken: 'r',
        userId: 'nutzer-1',
      );
      server.getUserModus = 'unbestaetigt';
      await service.restoreSession();
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(
        await tokens.accessToken,
        isNull,
        reason:
            'Die lokale Sitzung wird verworfen - der Nutzer soll sauber '
            'auf Login/Registrierung landen.',
      );
    });

    test('ein fast abgelaufener Token wird aufgefrischt', () async {
      // DER WEG: Der Token läuft gleich ab - der Dienst frischt ihn
      // auf, bevor er "angemeldet" meldet (Auto-Logout-Härtung).
      final service = neuerService();
      await setzeSitzung(service: service, laufzeit: 60);
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(
        server.pfade.where((p) => p.contains('/auth/v1/token')).length,
        greaterThanOrEqualTo(1),
        reason:
            'Der Token wird aufgefrischt, bevor "angemeldet" gemeldet '
            'wird.',
      );
    });

    test('eine abgelaufene Sitzung wird verworfen', () async {
      // DER WEG: Die Sitzung ist serverseitig invalidiert (401) - sie
      // wird verworfen, damit der Nutzer sauber auf Login landet.
      final service = neuerService();
      await setzeSitzung(service: service);
      await tokens.saveTokens(
        accessToken: 'a',
        refreshToken: 'r',
        userId: 'nutzer-1',
      );
      server.getUserModus = 'fehler';
      await service.restoreSession();
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(
        await tokens.accessToken,
        isNull,
        reason: 'Eine invalidierte Sitzung darf nicht liegen bleiben.',
      );
    });

    test('ein Netzwerkfehler laesst die Sitzung bestehen', () async {
      // DER WEG: Offline-tolerant - ein Netzwerkfehler darf die
      // Sitzung NICHT zerstören (sonst wäre der Nutzer nach jedem
      // Funkloch ausgeloggt).
      final service = neuerService();
      await setzeSitzung(service: service);
      await tokens.saveTokens(
        accessToken: 'a',
        refreshToken: 'r',
        userId: 'nutzer-1',
      );
      server.getUserModus = 'netzwerk';
      await service.restoreSession();
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(await tokens.accessToken, isNotNull);
    });

    test('ein Timeout laesst die Sitzung bestehen', () async {
      // DER WEG: Die Prüfung hat ein Zeitlimit von 5 Sekunden - ein
      // hängender Server darf die Sitzung nicht verwerfen.
      final service = neuerService();
      await setzeSitzung(service: service);
      await tokens.saveTokens(
        accessToken: 'a',
        refreshToken: 'r',
        userId: 'nutzer-1',
      );
      server.getUserModus = 'haengt';
      await service.restoreSession();
      await Future<void>.delayed(const Duration(seconds: 6));

      expect(
        await tokens.accessToken,
        isNotNull,
        reason: 'Ein Timeout ist kein "Nutzer existiert nicht".',
      );
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('ein unbekannter Fehler laesst die Sitzung bestehen', () async {
      // DER WEG: Was nicht eindeutig ein "Nutzer weg" ist, darf die
      // Sitzung nicht anfassen.
      final service = neuerService();
      await setzeSitzung(service: service);
      await tokens.saveTokens(
        accessToken: 'a',
        refreshToken: 'r',
        userId: 'nutzer-1',
      );
      server.getUserModus = 'unbekannt';
      await service.restoreSession();
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(await tokens.accessToken, isNotNull);
    });

    test('eine kaputte Antwort laesst die Sitzung bestehen', () async {
      // DER WEG: Der Server antwortet mit etwas, das kein JSON ist -
      // ein Parser-Fehler ist kein "Nutzer existiert nicht".
      final service = neuerService();
      await setzeSitzung(service: service);
      await tokens.saveTokens(
        accessToken: 'a',
        refreshToken: 'r',
        userId: 'nutzer-1',
      );
      server.getUserModus = 'kaputt';
      await service.restoreSession();
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(await tokens.accessToken, isNotNull);
    });
  });

  group('Die E-Mail-Bestaetigung', () {
    test('eine bestaetigte E-Mail wird erkannt', () async {
      final service = neuerService();
      await setzeSitzung();

      expect(service.isEmailConfirmed(), isTrue);
    });
  });

  group('Die Registrierung', () {
    test('ein Serverfehler geht als Auth-Fehler raus', () async {
      server.signupModus = 'authfehler';
      final service = neuerService();

      await expectLater(
        service.register(
          name: 'Lena',
          email: 'lena@thestia.de',
          password: 'geheim123',
          birthDate: DateTime(1998, 3, 7),
        ),
        throwsA(isA<AuthException>()),
      );
    });

    test('eine gesperrte E-Mail geht als Entsperrungs-Hinweis raus', () async {
      // DER WEG: Auch wenn der Vorab-Check nicht griff (alter Build),
      // meldet der Server die Sperre - der Nutzer soll den
      // Entsperrungs-Flow sehen, nicht "Registrierung fehlgeschlagen".
      server.signupModus = 'gesperrt';
      final service = neuerService();

      await expectLater(
        service.register(
          name: 'Lena',
          email: 'gesperrt@thestia.de',
          password: 'geheim123',
          birthDate: DateTime(1998, 3, 7),
        ),
        throwsA(isA<EmailBannedException>()),
      );
    });
  });

  group('Der Passkey-Login', () {
    test('ohne Sitzung danach meldet der Dienst das klar', () async {
      // DER WEG: Die Zeremonie klappt, aber der Server liefert KEINE
      // Sitzung (z. B. abgebrochene Verifikation). Der Dienst meldet
      // das als klaren Fehler statt "erfolgreich" zu berichten.
      // DIE VORHERIGEN TESTE haben Sitzungen hinterlassen - erst
      // sauber ausloggen, sonst zählt der alte Zustand.
      await Supabase.instance.client.auth.signOut();
      server.passkeyMitSitzung = false;
      final service = neuerService();

      await expectLater(
        service.loginWithPasskey(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'message',
            contains('Passkey-Anmeldung fehlgeschlagen'),
          ),
        ),
      );
    });

    test('mit Sitzung landen die Tokens im Keystore', () async {
      await Supabase.instance.client.auth.signOut();
      final service = neuerService();

      await service.loginWithPasskey();

      expect(await tokens.accessToken, isNotNull);
      expect(await tokens.refreshToken, 'refresh-token');
      expect(
        encryption.localUserId,
        'nutzer-1',
        reason:
            'Ohne die eigene User-ID kann der Signal-Fingerprint nicht '
            'berechnet werden.',
      );
    });
  });

  group('Die Bestaetigungs-Mail', () {
    test('wird verschickt', () async {
      final service = neuerService();
      await setzeSitzung();

      await service.sendEmailConfirmation();

      expect(
        server.pfade.any((p) => p.contains('/auth/v1/resend')),
        isTrue,
        reason: 'Die Mail muss wirklich rausgehen.',
      );
    });
  });

  group('Das Abmelden', () {
    test('offline wird lokal abgemeldet', () async {
      // DER WEG: Der serverseitige Logout schlägt fehl (kein Netz) -
      // lokal wird trotzdem aufgeräumt.
      server.logoutScheitert = true;
      final service = neuerService();
      await setzeSitzung();
      await tokens.saveTokens(
        accessToken: 'a',
        refreshToken: 'r',
        userId: 'nutzer-1',
      );

      await service.logout();

      expect(await tokens.accessToken, isNull);
    });
  });

  group('Die Kontoloeschung', () {
    test('eine abgelaufene Sitzung meldet "bitte erneut anmelden"', () async {
      server.refreshScheitert = true;
      final service = neuerService();
      await setzeSitzung();

      await expectLater(
        service.deleteAccount(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'message',
            contains('Sitzung ist abgelaufen'),
          ),
        ),
      );
    });

    test('eine nicht abgeschlossene Loeschung wird gemeldet', () async {
      server.loeschAntwort = (status: 200, body: '{"deleted": false}');
      final service = neuerService();
      await setzeSitzung();

      await expectLater(
        service.deleteAccount(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'message',
            contains('nicht abgeschlossen'),
          ),
        ),
      );
    });

    test('MFA-Pflicht wird als solche gemeldet', () async {
      // DER WEG: Die Function verlangt einen aktuellen MFA-Code - der
      // Nutzer soll wissen, WARUM die Löschung nicht ging.
      server.loeschAntwort = (status: 400, body: '{"error":"mfa_required"}');
      final service = neuerService();
      await setzeSitzung();

      await expectLater(
        service.deleteAccount(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'message',
            contains('MFA-Code'),
          ),
        ),
      );
    });

    test('eine Ablehnung des Servers wird mit Grund gemeldet', () async {
      server.loeschAntwort = (status: 403, body: '{"error":"nicht erlaubt"}');
      final service = neuerService();
      await setzeSitzung();

      await expectLater(
        service.deleteAccount(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'message',
            contains('Löschung abgelehnt (nicht erlaubt)'),
          ),
        ),
      );
    });

    test('eine Function-Antwort ohne Fehler wird trotzdem gemeldet', () async {
      server.loeschAntwort = (status: 500, body: '{}');
      final service = neuerService();
      await setzeSitzung();

      await expectLater(
        service.deleteAccount(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'message',
            contains('nicht an den Server übermittelt'),
          ),
        ),
      );
    });

    test('ein unbekannter Fehler wird trotzdem gemeldet', () async {
      server.loeschWirft = true;
      final service = neuerService();
      await setzeSitzung();

      await expectLater(
        service.deleteAccount(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'message',
            contains('nicht an den Server übermittelt'),
          ),
        ),
      );
    });

    test('eine haengende Loeschung wird nach 60 Sekunden gemeldet', () async {
      // DER WEG: Die Function antwortet nie - nach ihrem Zeitlimit (60
      // Sekunden) meldet der Dienst "nicht übermittelt", statt dass der
      // Bildschirm ewig auf einer Antwort wartet.
      //
      // LANGSAMER TEST: Das Zeitlimit der Function ist fest auf 60
      // Sekunden gesetzt - der Test muss sie aushalten.
      server.loeschHaengt = true;
      final service = neuerService();
      await setzeSitzung();

      await expectLater(
        service.deleteAccount(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'message',
            contains('nicht an den Server übermittelt'),
          ),
        ),
      );
    }, timeout: const Timeout(Duration(seconds: 150)));
  });
}
