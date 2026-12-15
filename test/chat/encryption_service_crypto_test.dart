// Unit-Tests für die BackupCrypto-Schicht (Schlüsselableitung +
// AES-256-GCM-Ver-/Entschlüsselung).
//
// [BackupCrypto] ist die saubere Test-Schicht der Backup-Verschlüsselung:
// - Genau EINE Implementierung der Krypto-Logik (in lib/services/storage/backup_crypto.dart)
// - Wird vom [EncryptionService.createEncryptedBackup] / [restoreFromBackup]
//   in Produktion genutzt — es gibt keine parallele Test-API mehr.
// - Hat KEINE Abhängigkeit zu Hive, Supabase oder Flutter-Platform-Channels
//   und läuft damit komplett isoliert als reines Unit-Test.
//
// Es werden ausschließlich synthetische Test-Fixtures verwendet, keine
// Produktionsschlüssel oder echten User-Daten.
//
// STAND 15.12.2026: Neu erzeugt wird mit ARGON2ID (Format V2) - und
// ein Test beweist, dass ein ALTES Backup (V1, PBKDF2) lesbar bleibt.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:thestia/services/storage/backup_crypto.dart';

void main() {
  // Klartext-Fixture: identifizierbar als Test-Daten.
  const testPlaintext =
      'TEST_FIXTURE_identityKeyPair_base64_encoded_string_for_encryption_test';

  // Passwort-Fixture: NICHT aus der Produktion, offensichtlich als Test.
  const testPassword = 'TEST_ONLY_p4ssw0rd-not-used-anywhere-else!';

  // DIE ZEIT: Jede Verschlüsselung leitet den Schlüssel mit einem
  // langsamen KDF ab (das ist Absicht - ein schneller KDF wäre eine
  // Einladung zum Brute-Force). Ein Test mit sechs Passwörtern
  // braucht darum unter Last (viele Testdateien parallel) mehr als die
  // 30 Sekunden des Standard-Zeitlimits.
  group('AES-256-GCM Backup-Krypto', () {
    test('Encrypt → Decrypt Roundtrip liefert Original-Wert zurück', () async {
      final encrypted = await BackupCrypto.encrypt(testPlaintext, testPassword);
      final decrypted = await BackupCrypto.decrypt(encrypted, testPassword);
      expect(decrypted, equals(testPlaintext));
    });

    test('Leerer Klartext wird mit FormatException abgelehnt', () async {
      // Leere Klartexte sind semantisch nicht sinnvoll (ein leeres Backup
      // enthält keine identifizierbaren Daten) und werden daher abgelehnt,
      // um stille Fehlbedienungen zu vermeiden.
      expect(
        BackupCrypto.encrypt('', testPassword),
        throwsA(isA<FormatException>()),
      );
    });

    test('Roundtrip funktioniert für langen Klartext (> 1 KB)', () async {
      final longText = 'X' * 2048;
      final encrypted = await BackupCrypto.encrypt(longText, testPassword);
      final decrypted = await BackupCrypto.decrypt(encrypted, testPassword);
      expect(decrypted, equals(longText));
    });

    test('Roundtrip funktioniert für Unicode-Klartext', () async {
      const unicode = 'äöüß💛🔐 Test mit Umlauten und Emojis';
      final encrypted = await BackupCrypto.encrypt(unicode, testPassword);
      final decrypted = await BackupCrypto.decrypt(encrypted, testPassword);
      expect(decrypted, equals(unicode));
    });

    test('Unterschiedliche Klartexte mit gleichem Passwort ergeben '
        'unterschiedliche Chiffrate', () async {
      const text1 = 'TEST_FIXTURE_message_alpha';
      const text2 = 'TEST_FIXTURE_message_beta';
      final c1 = await BackupCrypto.encrypt(text1, testPassword);
      final c2 = await BackupCrypto.encrypt(text2, testPassword);
      expect(c1, isNot(equals(c2)));
    });

    test('Gleicher Klartext mit gleichem Passwort erzeugt durch zufälligen IV '
        'unterschiedliche Chiffrate', () async {
      // AES-GCM erfordert einen eindeutigen IV pro Verschlüsselung.
      // Selbst bei identischem Input + Passwort MUSS das Chiffrat
      // unterschiedlich sein.
      final c1 = await BackupCrypto.encrypt(testPlaintext, testPassword);
      final c2 = await BackupCrypto.encrypt(testPlaintext, testPassword);
      final c3 = await BackupCrypto.encrypt(testPlaintext, testPassword);
      expect(c1, isNot(equals(c2)));
      expect(c2, isNot(equals(c3)));
      expect(c1, isNot(equals(c3)));
    });

    test('Chiffrat ist gültiges Base64', () async {
      final encrypted = await BackupCrypto.encrypt(testPlaintext, testPassword);
      // Muss fehlerfrei dekodierbar sein.
      expect(() => base64Decode(encrypted), returnsNormally);
    });

    test(
      'Chiffrat enthält Salt + IV + mindestens 16-Byte-Tag (AES-GCM)',
      () async {
        final encrypted = await BackupCrypto.encrypt(
          testPlaintext,
          testPassword,
        );
        final decoded = base64Decode(encrypted);
        // salt (16) + iv (12) + ciphertext + tag (16).
        // Minimum für Klartext mit 0 Bytes wäre 16+12+16 = 44 Bytes.
        expect(
          decoded.length,
          greaterThanOrEqualTo(44),
          reason: 'AES-GCM-Output muss Salt+IV+Tag enthalten.',
        );
      },
    );

    test('Falsches Passwort führt zu kontrolliertem Fehler', () async {
      final encrypted = await BackupCrypto.encrypt(testPlaintext, testPassword);
      expect(
        BackupCrypto.decrypt(encrypted, 'TEST_ONLY_wrong_password'),
        throwsA(isA<Exception>()),
        reason:
            'AES-GCM Auth-Tag-Mismatch muss Exception werfen, '
            'nicht still fehlschlagen.',
      );
    });

    test('Manipulierter Ciphertext wirft kontrollierte Exception', () async {
      final encrypted = await BackupCrypto.encrypt(testPlaintext, testPassword);
      // Mittendrin ein Byte flippen → Auth-Tag-Mismatch.
      final bytes = base64Decode(encrypted);
      // Salt (16) + IV (12) sind unkritisch; ab Byte 28 beginnt Ciphertext+Tag.
      bytes[30] = bytes[30] ^ 0xFF;
      final manipulated = base64Encode(bytes);
      expect(
        BackupCrypto.decrypt(manipulated, testPassword),
        throwsA(isA<Exception>()),
        reason:
            'Manipulierter Ciphertext darf nicht still entschlüsselt '
            'werden — GCM-Auth-Tag-Mismatch muss werfen.',
      );
    });

    test('Verkürzter Backup-String wirft FormatException', () async {
      // Zu kurz, um Salt + IV + Tag zu enthalten.
      const tooShort = 'VEVTVA=='; // "TEST" base64-kodiert
      expect(
        BackupCrypto.decrypt(tooShort, testPassword),
        throwsA(isA<FormatException>()),
        reason: 'Strukturell ungültige Backups müssen FormatException werfen.',
      );
    });

    test('Inkorrektes Base64 wirft FormatException', () async {
      const notBase64 = '###NICHT-BASE64###';
      expect(
        BackupCrypto.decrypt(notBase64, testPassword),
        throwsA(isA<FormatException>()),
      );
    });

    test('Roundtrip mit verschiedenen Passwörtern bleibt stabil', () async {
      const passwords = ['TEST_pw_a', 'TEST_pw_b', 'TEST_pw_c'];
      for (final pw in passwords) {
        final enc = await BackupCrypto.encrypt(testPlaintext, pw);
        final dec = await BackupCrypto.decrypt(enc, pw);
        expect(dec, equals(testPlaintext), reason: 'Passwort: $pw');
      }
    });

    test('Zwei Verschlüsselungen mit gleichem Input ergeben '
        'unterschiedliche Chiffrate (IV + Salt Frische)', () async {
      final c1 = await BackupCrypto.encrypt('A', testPassword);
      final c2 = await BackupCrypto.encrypt('A', testPassword);
      expect(c1, isNot(equals(c2)));
    });

    // DIE ZEIT: Jede Verschlüsselung leitet den Schlüssel mit einem
    // langsamen KDF ab (das ist Absicht - ein schneller KDF wäre eine
    // Einladung zum Brute-Force). Der Test mit sechs Passwörtern
    // braucht darum unter Last (viele Testdateien parallel) mehr als
    // die 30 Sekunden des Standard-Zeitlimits.
    test('Roundtrip mit Sonderzeichen im Passwort (Emoji, Umlaute, '
        'Steuerzeichen, >100 Zeichen)', () async {
      // Sonderzeichen-Passwörter: Emoji, Umlaute, Steuerzeichen, Leerzeichen.
      final specialPasswords = [
        'TEST_pässwörd_mit_Ümläutén',
        'TEST_pw_with_emoji_🔥_and_💛_and_🔐',
        'TEST_pw_with_newline_\n_and_tab_\t',
        r'TEST_pw with spaces and \$pecial ch@rs!',
        'TEST_${'A' * 150}', // 155 Zeichen (>100)
        'TEST_日本語パスワード',
      ];
      for (final pw in specialPasswords) {
        final enc = await BackupCrypto.encrypt(testPlaintext, pw);
        final dec = await BackupCrypto.decrypt(enc, pw);
        expect(
          dec,
          equals(testPlaintext),
          reason: 'Roundtrip mit Passwort: ${pw.length} Zeichen',
        );
      }
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('ein ALTES Backup (V1, PBKDF2) bleibt lesbar', () async {
      // RÜCKWÄRTSKOMPATIBILITÄT (Audit 15.12.2026): Das Format V2
      // leitet den Schlüssel mit Argon2id ab - aber ein Backup, das
      // jemand mit der ALTEN App gemacht hat, darf niemals unlesbar
      // werden. Hier wird ein V1-Backup NACHGEBAUT (salt || iv ||
      // ciphertext || tag, PBKDF2-HMAC-SHA256 mit 600.000 Iterationen -
      // genau das alte Format) und muss sich entschlüsseln lassen.
      final salt = Uint8List.fromList(List<int>.generate(16, (i) => i + 1));
      final iv = Uint8List.fromList(List<int>.generate(12, (i) => i + 40));
      final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64));
      derivator.init(Pbkdf2Parameters(salt, 600000, 32));
      final key = Uint8List.fromList(
        derivator.process(Uint8List.fromList(utf8.encode(testPassword))),
      );
      final gcm = GCMBlockCipher(AESEngine())
        ..init(true, AEADParameters(KeyParameter(key), 128, iv, Uint8List(0)));
      final chiffre = gcm.process(
        Uint8List.fromList(utf8.encode(testPlaintext)),
      );
      final v1 = Uint8List(salt.length + iv.length + chiffre.length)
        ..setAll(0, salt)
        ..setAll(salt.length, iv)
        ..setAll(salt.length + iv.length, chiffre);

      final entschluesselt = await BackupCrypto.decrypt(
        base64Encode(v1),
        testPassword,
      );
      expect(
        entschluesselt,
        equals(testPlaintext),
        reason:
            'Ein Backup aus der alten App-Version muss weiter lesbar '
            'sein - sonst wäre der Umstieg ein Datenverlust.',
      );
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
