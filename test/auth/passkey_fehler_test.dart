// Die Fehler-Zuordnung der Passkeys (nachgezogen am 29.11.2026).
//
// ANLASS (29.11.2026): Die Coverage-Messung zeigte für
// lib/services/auth/passkey_auth.dart 67 Prozent - und die Zuordnung
// der Fehler ist das, was der Nutzer zu Gesicht bekommt.
//
// DER WEG: Die Zuordnung ist eine Whitelist: jeder bekannte Fehlertyp
// bekommt einen eigenen Text und einen eigenen Übersetzungsschlüssel.
// Was nicht passt, landet in der generischen Meldung - und die nennt
// die Ursache nicht.
//
// WAS HIER GEPRÜFT WIRD:
//   * jeder bekannte Fehler landet in seiner eigenen Meldung (nicht in
//     der generischen),
//   * die Meldung nennt die Ursache (Sperrbildschirm, Domain, Server,
//     Speicher, Build) - das war der Wunsch des Betreibers: "Es gibt
//     beim Fehler auch keine genauerere Beschreibung des Problems",
//   * ein unbekannter Fehler wird NICHT im Klartext durchgereicht (der
//     Text könnte ein Geheimnis enthalten),
//   * alle Meldungsschlüssel existieren in beiden Sprachen.
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/auth/auth_exception.dart';
import 'package:thestia/services/auth/passkey_auth.dart';

void main() {
  /// Die Zuordnung: (Fehlertext, erwarteter Schlüssel).
  const zuordnung = <(String, String)>[
    ('android-unhandled: NotAllowedError', 'passkey.err.notAllowedLogin'),
    ('InvalidStateError: already exists', 'passkey.err.invalidState'),
    ('SecurityError: domain mismatch', 'passkey.err.securityError'),
    ('android-sync-account-not-available', 'passkey.err.syncAccount'),
    ('android-timeout', 'passkey.err.timeoutLogin'),
    ('no_credential found', 'passkey.err.noCredentialLogin'),
    ('captcha_verification_failed', 'passkey.err.captcha'),
    ('credential verification failed', 'passkey.err.verificationFailed'),
    ('MissingPluginException', 'passkey.err.pluginMissing'),
    ('rp id mismatch', 'passkey.err.rpIdMismatch'),
    ('AuthApiException: HTTP 400', 'passkey.err.serverRejected'),
    ('status: 400', 'passkey.err.serverRejected'),
    ('Digital Asset Links verification failed', 'passkey.err.assetLinks'),
    ('AssetLinkError', 'passkey.err.assetLinks'),
    ('GetCredentialProviderConfigurationException', 'passkey.err.assetLinks'),
    ('cancelled by the user', 'passkey.err.cancelledLogin'),
    ('CancellationException', 'passkey.err.cancelledLogin'),
  ];

  group('Die Fehler-Zuordnung', () {
    test('jeder bekannte Fehler hat seine eigene Meldung', () {
      for (final (text, key) in zuordnung) {
        final fehler = PasskeyAuth.explainError(text, login: true);
        expect(
          fehler.messageKey,
          key,
          reason: 'Der Fehler "$text" muss auf "$key" landen.',
        );
        expect(
          fehler.message,
          isNot(contains('Passkey-Einrichtung fehlgeschlagen')),
          reason:
              'Der Fehler "$text" darf nicht in der generischen Meldung '
              'landen - sie nennt die Ursache nicht.',
        );
      }
    });

    test('die Meldung nennt die Ursache', () {
      // DER WEG: Jede Meldung muss sagen, WORAN es liegt - der
      // Betreiber: "Es gibt beim Fehler auch keine genauerere
      // Beschreibung des Problems".
      expect(
        PasskeyAuth.explainError('NotAllowedError', login: true).message,
        contains('Sperrbildschirm'),
      );
      expect(
        PasskeyAuth.explainError('SecurityError', login: true).message,
        contains('Domain'),
      );
      expect(
        PasskeyAuth.explainError('MissingPluginException', login: true).message,
        contains('Build'),
      );
      expect(
        PasskeyAuth.explainError(
          'AuthApiException: HTTP 400',
          login: true,
        ).message,
        contains('Supabase'),
      );
    });

    test('die Anmeldung und die Einrichtung werden unterschieden', () {
      expect(
        PasskeyAuth.explainError('NotAllowedError', login: true).messageKey,
        'passkey.err.notAllowedLogin',
      );
      expect(
        PasskeyAuth.explainError('NotAllowedError', login: false).messageKey,
        'passkey.err.notAllowedRegister',
      );
      expect(
        PasskeyAuth.explainError('android-timeout', login: true).messageKey,
        'passkey.err.timeoutLogin',
      );
      expect(
        PasskeyAuth.explainError('android-timeout', login: false).messageKey,
        'passkey.err.timeoutRegister',
      );
    });

    test('ein unbekannter Fehler wird nicht durchgereicht', () {
      final fehler = PasskeyAuth.explainError(
        'Exception: supersecret-token-abc123',
        login: true,
      );

      expect(fehler.messageKey, 'passkey.err.unknownLogin');
      expect(
        fehler.message,
        isNot(contains('supersecret')),
        reason:
            'Ein unbekannter Fehler darf seinen Text nicht in die '
            'Oberfläche bringen - er könnte ein Geheimnis enthalten.',
      );
    });

    test('ein Serverfehler nennt den Grund (ohne Geheimnisse)', () {
      final fehler = PasskeyAuth.explainError(
        'AuthApiException: HTTP 400 {"message":"aal2 required"}',
        login: true,
      );

      expect(fehler.messageKey, 'passkey.err.serverRejected');
      expect(fehler.message, contains('aal2 required'));
      expect(fehler.params['reason'], contains('aal2 required'));
    });
  });

  group('Die Meldungen', () {
    test('jeder benutzte Schlüssel existiert in beiden Sprachen', () {
      final schluessel = <String>{
        for (final (_, key) in zuordnung) key,
        'passkey.err.notAllowedRegister',
        'passkey.err.cancelledRegister',
        'passkey.err.timeoutRegister',
        'passkey.err.noCredentialRegister',
        'passkey.err.unknownLogin',
        'passkey.err.unknownRegister',
      };

      for (final key in schluessel) {
        expect(
          L10n.tWithoutContext(key),
          isNot(key),
          reason: 'Der Text $key fehlt (deutsch oder englisch).',
        );
      }
    });

    test('der Fehler braucht ein CAPTCHA nur bei der CAPTCHA-Meldung', () {
      expect(
        PasskeyAuth.requiresCaptcha(
          PasskeyAuth.explainError('captcha_verification_failed', login: true),
        ),
        isTrue,
      );
      expect(
        PasskeyAuth.requiresCaptcha(
          PasskeyAuth.explainError('NotAllowedError', login: true),
        ),
        isFalse,
      );
    });

    test('explainForUi lässt eine eigene AppException stehen', () {
      final eigene = AppException('Meine eigene Meldung');
      expect(
        PasskeyAuth.explainForUi(eigene, login: true).message,
        'Meine eigene Meldung',
      );
    });
  });
}
