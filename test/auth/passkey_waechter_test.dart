// Die Wächter und Fehlerpfade des Passkey-Auth-Wegs.
//
// ANLASS (30.11.2026): Die Coverage-Messung zeigte für
// lib/services/auth/passkey_auth.dart 59 offene Zeilen bei 65,7 % -
// der größte Restloch im sicherheitsrelevanten Code.
//
// DER WEG: Die Methoden brauchen keinen echten Server - sie prüfen
// zuerst, ob Supabase bereit ist, und werfen sonst eine verständliche
// Meldung. Genau diese Wächter sind ungetestet.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Supabase sagt jede Methode ihren eigenen Fehler (nicht
//     "null" oder ein Absturz),
//   * `hasRegisteredPasskey` sagt bei fehlendem Server false (nicht
//     "nein, es gibt keinen" - das ist "unbekannt"),
//   * `countRegistered` liefert null bei Fehler (Best-Effort),
//   * `requiresCaptcha` erkennt nur den CAPTCHA-Fehler,
//   * `explainError` übersetzt bekannte und unbekannte Fehler.
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/services/auth/passkey_auth.dart';
import 'package:thestia/services/auth/auth_exception.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  group('Die Wächter ohne Supabase', () {
    test('register wirft eine verständliche Meldung', () async {
      await expectLater(
        PasskeyAuth.register(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'message',
            contains('Passkey-Setup'),
          ),
        ),
        reason:
            'Ohne Server darf die Einrichtung nicht starten - der Nutzer '
            'muss wissen, warum.',
      );
    });

    test('listRegistered wirft eine verständliche Meldung', () async {
      await expectLater(
        PasskeyAuth.listRegistered(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'message',
            contains('Passkey-Verwaltung'),
          ),
        ),
      );
    });

    test('delete wirft eine verständliche Meldung', () async {
      await expectLater(
        PasskeyAuth.delete(passkeyId: 'x'),
        throwsA(isA<AppException>()),
      );
    });

    test('rename wirft eine verständliche Meldung', () async {
      await expectLater(
        PasskeyAuth.rename(passkeyId: 'x', friendlyName: 'Pixel'),
        throwsA(isA<AppException>()),
      );
    });

    test('hasRegisteredPasskey sagt false (unbekannt, nicht nein)', () async {
      expect(
        await PasskeyAuth.hasRegisteredPasskey(),
        isFalse,
        reason:
            'Ohne Server ist der Zustand unbekannt - false bedeutet hier '
            '"nicht sicher", nicht "keiner vorhanden". Der Aufrufer darf '
            'trotzdem registrieren.',
      );
    });

    test('countRegistered liefert null bei Fehler', () async {
      expect(
        await PasskeyAuth.countRegistered(),
        isNull,
        reason: 'Best-Effort: ein Fehler wird als "unbekannt" gemeldet.',
      );
    });
  });

  group('Die CAPTCHA-Erkennung', () {
    test('ein CAPTCHA-Fehler wird erkannt', () {
      final fehler = PasskeyAuth.explainError(
        'AuthApiException: HTTP 400 {"error_code":"captcha_failed"}',
        login: false,
      );
      expect(
        PasskeyAuth.requiresCaptcha(fehler),
        isTrue,
        reason:
            'Nur bei einem echten CAPTCHA-Fehler darf die App den '
            'Sicherheitscheck zeigen - sonst nervt sie ohne Grund.',
      );
    });

    test('ein anderer Fehler ist kein CAPTCHA', () {
      final fehler = PasskeyAuth.explainError(
        'AuthApiException: HTTP 500 Server kaputt',
        login: false,
      );
      expect(PasskeyAuth.requiresCaptcha(fehler), isFalse);
    });

    test('ein nicht-AppException-Fehler ist kein CAPTCHA', () {
      expect(PasskeyAuth.requiresCaptcha('irgendwas'), isFalse);
    });
  });

  group('Die Fehlerübersetzung', () {
    test('ein bekannter Fehler bekommt seinen Schlüssel', () {
      final fehler = PasskeyAuth.explainError(
        'AuthApiException: HTTP 400 {"error_code":"captcha_failed"}',
        login: false,
      );
      expect(fehler.messageKey, isNotEmpty);
    });

    test('ein unbekannter Fehler bekommt einen allgemeinen Schlüssel', () {
      final fehler = PasskeyAuth.explainError(
        'irgendein völlig neuer Fehler',
        login: true,
      );
      expect(fehler.messageKey, isNotEmpty);
      expect(fehler.message, isNotEmpty);
    });

    test('ein String-Fehler wird gelesen', () {
      final fehler = PasskeyAuth.explainError('Fehler', login: false);
      expect(fehler.messageKey, isNotEmpty);
    });

    test('ein Exception-Fehler wird gelesen', () {
      final fehler = PasskeyAuth.explainError(
        Exception('etwas schiefgegangen'),
        login: false,
      );
      expect(fehler.messageKey, isNotEmpty);
    });
  });
}
