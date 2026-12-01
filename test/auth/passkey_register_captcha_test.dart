// Die Passkey-Registrierung MIT CAPTCHA-Token (_registerMitCaptcha).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/auth/passkey_auth.dart die Zeilen des CAPTCHA-Wegs
// offen. Er war ungetestet, weil seine Challenge-Anfrage NICHT über den
// Supabase-Client geht, sondern über einen eigenen, strikt gepinnten
// Client - ohne HTTP-Mocking kommt dort kein Test durch.
//
// DER WEG: Die Naht `PasskeyAuth.challengeClientFactory` liefert im
// Test einen MockClient (die App lässt den Wert auf null und bekommt
// den gepinnten Client). Die native Zeremonie läuft gegen eine
// Plattform-Attrappe, die Verifikation gegen den Fake-Server.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Challenge-Anfrage trägt das Token VERSCHACHTELT
//     (gotrue_meta_security.captcha_token) - ein flaches Feld lehnt
//     GoTrue ab (live geprüft am 28.10.2026),
//   * die Anfrage trägt den öffentlichen Schlüssel und das
//     Sitzungs-Token,
//   * die Options kommen in die native Zeremonie, die Challenge ist
//     OHNE Füllzeichen (das Plugin lehnt gefüllte Werte ab),
//   * excludeCredentials bekommen eine (leere) Transport-Liste,
//   * die Verifikation schickt die Challenge-ID der Challenge-Antwort,
//   * ohne Sitzung wird abgelehnt ("ein Passkey gehört zu einem Konto"),
//   * eine abgelehnte Challenge wird als Sicherheitscheck übersetzt
//     (und bleibt es auch nach der Fehlerbehandlung des Aufrufers),
//   * eine kaputte Antwort meldet einen Fehler statt abzustürzen,
//   * der Weg OHNE Token nutzt weiter die Paket-API.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:passkeys_platform_interface/passkeys_platform_interface.dart';
import 'package:passkeys_platform_interface/types/types.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/auth/auth_exception.dart';
import 'package:thestia/services/auth/passkey_auth.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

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
///
/// Die Challenge und die ID des alten Passkeys tragen Füllzeichen - die
/// App MUSS sie entfernen, sonst lehnt das Plugin die Werte ab.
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
    'authenticatorSelection': <String, dynamic>{
      'residentKey': 'preferred',
      'userVerification': 'preferred',
    },
    'timeout': 60000,
    'attestation': 'none',
    'excludeCredentials': <dynamic>[
      <String, dynamic>{
        'type': 'public-key',
        'id': 'YWx0ZXItcGFzc2tleQ==',
        'transports': <dynamic>['internal'],
      },
      <String, dynamic>{'type': 'public-key', 'id': 'emVpdGVy'},
    ],
  },
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSupabaseServer server;
  late _Plattform plattform;
  late PasskeysPlatform urspruenglich;

  /// Die Anfragen an den Challenge-Server (MockClient).
  late List<http.Request> challengeAnfragen;

  /// HTTP-Status der Challenge-Antwort.
  late int challengeStatus;

  /// Body der Challenge-Antwort.
  late String challengeBody;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    urspruenglich = PasskeysPlatform.instance;
    plattform = _Plattform();
    // WICHTIG: Der Authenticator des Dienstes merkt sich die Plattform
    // beim ERSTEN Aufruf - deshalb wird sie hier ein für alle Mal
    // gesetzt und nur zwischen den Tests zurückgesetzt.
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
  });

  tearDownAll(() {
    PasskeysPlatform.instance = urspruenglich;
    PasskeyAuth.challengeClientFactory = null;
  });

  setUp(() async {
    server.passkeyAnfragen.clear();
    challengeAnfragen = <http.Request>[];
    challengeStatus = 200;
    challengeBody = _challengeAntwort();
    plattform.letzteAnfrage = null;
    plattform.registrierungsAntwort = _registrierungsAntwort();
    PasskeyAuth.challengeClientFactory = () => MockClient((anfrage) async {
      challengeAnfragen.add(anfrage);
      return http.Response(
        challengeBody,
        challengeStatus,
        headers: <String, String>{'content-type': 'application/json'},
      );
    });
    // Jeder Test startet mit einer Sitzung - der Ohne-Sitzung-Fall
    // meldet sich bewusst ab.
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  group('Die Challenge-Anfrage mit CAPTCHA-Token', () {
    test('das Token wird verschachtelt mitgeschickt', () async {
      await PasskeyAuth.register(captchaToken: 'tok-1');

      expect(challengeAnfragen, hasLength(1), reason: 'genau EINE Anfrage');
      final anfrage = challengeAnfragen.single;
      expect(anfrage.method, 'POST');
      expect(
        anfrage.url.path,
        endsWith('/auth/v1/passkeys/registration/options'),
        reason: 'die Challenge kommt von diesem Endpunkt',
      );

      final koerper = jsonDecode(anfrage.body) as Map<String, dynamic>;
      // DER KERN: Das Feld ist VERSCHACHTELT. Ein flaches
      // `captcha_token` lehnt GoTrue weiterhin ab.
      final meta = koerper['gotrue_meta_security'];
      expect(meta, isA<Map>(), reason: 'das Token ist verschachtelt');
      expect((meta as Map)['captcha_token'], 'tok-1');

      // Die Anfrage ist als Konto-Anfrage gekennzeichnet: öffentlicher
      // Schlüssel UND das Token der Sitzung.
      expect(anfrage.headers.containsKey('apikey'), isTrue);
      expect(anfrage.headers['Authorization'], startsWith('Bearer '));
    });

    test('die Challenge kommt ohne Füllzeichen zur Zeremonie', () async {
      await PasskeyAuth.register(captchaToken: 'tok-1');

      final anfrage = plattform.letzteAnfrage;
      expect(anfrage, isNotNull, reason: 'die Zeremonie hat stattgefunden');
      expect(anfrage!.challenge, 'Y2hhbGxlbmdl');
      // Die ID des Nutzers DARF ihre Füllzeichen behalten (das Plugin
      // erwartet sie dort ausdrücklich mit).
      expect(anfrage.user.id, 'dXNlci1pZA==');
    });

    test('excludeCredentials bekommen eine Transport-Liste', () async {
      await PasskeyAuth.register(captchaToken: 'tok-1');

      final alt = plattform.letzteAnfrage!.excludeCredentials;
      expect(alt, hasLength(2));
      // Die ID ist bereinigt (kein Füllzeichen), die Transport-Liste
      // bleibt wie sie war.
      expect(alt.first.id, 'YWx0ZXItcGFzc2tleQ');
      expect(alt.first.transports, <String>['internal']);
      // Ohne Transport-Liste in der Antwort bekommt das Plugin eine
      // LEERE Liste (sonst wirft der Serialisierer).
      expect(alt.last.id, 'emVpdGVy');
      expect(alt.last.transports, isEmpty);
    });

    test('die Verifikation schickt die Challenge-ID der Antwort', () async {
      await PasskeyAuth.register(captchaToken: 'tok-1');

      final verifikationen = server.passkeyAnfragen
          .where((e) => '${e['pfad']}'.endsWith('/registration/verify'))
          .toList();
      expect(verifikationen, hasLength(1));
      expect(verifikationen.single['challenge_id'], 'challenge-1');
      // Das Credential der Zeremonie geht vollständig an den Server.
      final credential = verifikationen.single['credential'] as Map;
      expect(credential['id'], 'cred-1');
      expect(credential['response'], isA<Map>());
    });
  });

  group('Die Fehlerpfade', () {
    test('ohne Sitzung wird abgelehnt', () async {
      await supabase.Supabase.instance.client.auth.signOut();

      await expectLater(
        PasskeyAuth.register(captchaToken: 'tok-1'),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'message',
            contains('Bitte zuerst anmelden'),
          ),
        ),
        reason: 'ein Passkey gehört zu einem Konto - ohne Konto geht nichts',
      );
      expect(challengeAnfragen, isEmpty, reason: 'es ging keine Anfrage raus');
    });

    test('eine abgelehnte Challenge bleibt ein Sicherheitscheck', () async {
      challengeStatus = 400;
      challengeBody = jsonEncode(<String, dynamic>{
        'error_code': 'captcha_failed',
        'msg':
            'captcha protection: request disallowed (no captcha_token '
            'found)',
      });

      // DER BEFUND (01.12.2026, dieser Test): Die Übersetzung lief
      // ZWEIMAL (in _registerMitCaptcha und im Catch von register). Der
      // zweite Durchlauf erkannte die Meldung "Der Sicherheitscheck
      // fehlte ..." nicht mehr und ersetzte sie durch die allgemeine
      // Meldung "Einrichtung fehlgeschlagen". Jetzt wird eine fertig
      // übersetzte Meldung nicht ein zweites Mal übersetzt.
      await expectLater(
        PasskeyAuth.register(captchaToken: 'tok-1'),
        throwsA(
          isA<AppException>()
              .having((e) => e.message, 'message', contains('Sicherheitscheck'))
              .having((e) => e.messageKey, 'messageKey', 'passkey.err.captcha'),
        ),
      );
    });

    test('eine kaputte Antwort meldet einen Fehler', () async {
      challengeBody = '{"challenge_id": 42}'; // Zahl statt Text.

      await expectLater(
        PasskeyAuth.register(captchaToken: 'tok-1'),
        throwsA(isA<AppException>()),
        reason: 'eine kaputte Antwort darf nicht unübersetzt durchrutschen',
      );
    });

    test('eine nicht lesbare Antwort meldet einen Fehler', () async {
      challengeBody = 'kaputt';

      await expectLater(
        PasskeyAuth.register(captchaToken: 'tok-1'),
        throwsA(isA<AppException>()),
      );
      expect(
        plattform.letzteAnfrage,
        isNull,
        reason: 'ohne gültige Options startet keine Zeremonie',
      );
    });
  });

  group('Der Weg ohne Token', () {
    test('er nutzt die Paket-API bis zur Verifikation', () async {
      await PasskeyAuth.register();

      expect(
        challengeAnfragen,
        isEmpty,
        reason: 'ohne Token geht die Challenge über den Supabase-Client',
      );
      // Die Challenge kam vom Server, die Zeremonie fand statt, die
      // Verifikation ist angekommen.
      final pfade = server.passkeyAnfragen.map((e) => '${e['pfad']}').toList();
      expect(pfade, hasLength(2));
      expect(pfade.first, endsWith('/registration/options'));
      expect(pfade.last, endsWith('/registration/verify'));
      expect(plattform.letzteAnfrage, isNotNull);
    });
  });
}
