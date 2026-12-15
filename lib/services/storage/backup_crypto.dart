import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' hide SecureRandom;
import 'package:pointycastle/export.dart';

/// Reine Kryptographie-Schicht für verschlüsselte Backups.
///
/// Kapselt die kryptographische Logik (Schlüsselableitung,
/// AES-256-GCM Ver-/Entschlüsselung) ohne jede Abhängigkeit zu Hive,
/// Supabase oder anderen Storage-Schichten.
///
/// Wird sowohl vom [EncryptionService.createEncryptedBackup] /
/// [restoreFromBackup] (Produktion) als auch von Unit-Tests direkt
/// verwendet — es gibt genau EINE Implementierung der Krypto-Logik.
///
/// Sicherheits-Parameter (Stand 15.12.2026):
/// - KDF: **Argon2id** (RFC 9106, OWASP-Empfehlung m=19456 KiB,
///   t=2, p=1), 16-Byte-Salt
/// - Verschlüsselung: AES-256-GCM, 12-Byte-IV, 16-Byte-Auth-Tag
/// - Backup-Format V2 (Base64-kodiert):
///   `TBK2 || salt (16) || iv (12) || ciphertext || gcm-tag (16)`
///
/// RÜCKWÄRTSKOMPATIBILITÄT: Alte Backups (V1, PBKDF2-HMAC-SHA256 mit
/// 600.000 Iterationen, OHNE Kopf) lassen sich weiter ENTSCHLÜSSELN -
/// ein Backup, das jemand gemacht hat, darf niemals unlesbar werden.
/// Neu erzeugt wird immer V2.
class BackupCrypto {
  BackupCrypto._();

  /// Der Kopf des V2-Formats ("TBK2" = Thestia Backup 2).
  static final Uint8List v2Kopf = Uint8List.fromList(<int>[
    0x54,
    0x42,
    0x4B,
    0x32,
  ]);

  /// PBKDF2-Iterationen (nur noch für das Lesen ALTER Backups, V1).
  /// 600.000 entsprach den OWASP-Empfehlungen für PBKDF2-HMAC-SHA256.
  static const int pbkdf2Iterations = 600000;

  /// Salt-Länge in Bytes (16 = 128 Bit, NIST-empfohlen).
  static const int saltLength = 16;

  /// AES-GCM-IV-Länge in Bytes (12 = 96 Bit, NIST-empfohlen).
  static const int ivLength = 12;

  /// Ziel-Schlüssellänge in Bytes (32 = 256 Bit für AES-256).
  static const int keyLength = 32;

  /// GCM-Tag-Länge in Bit (128 = 16 Bytes, Standard).
  static const int tagLengthBits = 128;

  /// Argon2id-Parameter (OWASP-Empfehlung 2023+ für Passwort-KDF:
  /// m=19456 KiB, t=2, p=1). Die Werte werden NICHT mit dem Backup
  /// gespeichert - sie sind Teil des Formats V2 und damit stabil.
  static const int argon2Memory = 19456;
  static const int argon2Iterations = 2;
  static const int argon2Parallelism = 1;

  /// Verschlüsselt [plaintext] (UTF-8) mit einem aus [password]
  /// abgeleiteten AES-256-GCM-Schlüssel (Argon2id).
  ///
  /// Liefert `TBK2 || salt || iv || ciphertext || tag` als
  /// Base64-String. Wirft [FormatException], wenn die Eingabe leer ist.
  static Future<String> encrypt(String plaintext, String password) async {
    if (plaintext.isEmpty) {
      throw const FormatException('Klartext darf nicht leer sein.');
    }
    final salt = _randomBytes(saltLength);
    final iv = _randomBytes(ivLength);
    final key = await _deriveKeyArgon2(password, salt);

    final gcm = GCMBlockCipher(AESEngine())
      ..init(
        true,
        AEADParameters(KeyParameter(key), tagLengthBits, iv, Uint8List(0)),
      );
    final ciphertext = gcm.process(Uint8List.fromList(utf8.encode(plaintext)));

    final combined =
        Uint8List(v2Kopf.length + salt.length + iv.length + ciphertext.length)
          ..setAll(0, v2Kopf)
          ..setAll(v2Kopf.length, salt)
          ..setAll(v2Kopf.length + salt.length, iv)
          ..setAll(v2Kopf.length + salt.length + iv.length, ciphertext);

    return base64Encode(combined);
  }

  /// Entschlüsselt einen mit [encrypt] erzeugten Base64-Backup-String.
  ///
  /// Erkennt automatisch das Format: mit `TBK2`-Kopf wird Argon2id
  /// genutzt (V2), ohne Kopf PBKDF2 (V1, alte Backups bleiben lesbar).
  ///
  /// Wirft:
  /// - [FormatException] bei strukturell ungültigen Eingaben
  ///   (zu kurz, kein gültiges Base64)
  /// - [InvalidBackupException] bei Auth-Tag-Mismatch (falsches Passwort
  ///   oder manipulierte Daten). GCM garantiert, dass dies kontrolliert
  ///   fehlschlägt — kein stiller Datenverlust.
  static Future<String> decrypt(String backupBase64, String password) async {
    final Uint8List combined;
    try {
      combined = base64Decode(backupBase64);
    } on FormatException catch (e) {
      throw FormatException('Backup ist kein gültiges Base64: ${e.message}');
    }

    if (combined.length < saltLength + ivLength + tagLengthBits ~/ 8) {
      throw const FormatException('Backup Daten sind beschädigt oder zu kurz.');
    }

    // Das Format: V2 trägt den Kopf, V1 nicht.
    final istV2 =
        combined.length > v2Kopf.length && _beginntMit(combined, v2Kopf);
    final kopfLaenge = istV2 ? v2Kopf.length : 0;
    final rest = combined.sublist(kopfLaenge);

    if (rest.length < saltLength + ivLength + tagLengthBits ~/ 8) {
      throw const FormatException('Backup Daten sind beschädigt oder zu kurz.');
    }

    final salt = rest.sublist(0, saltLength);
    final iv = rest.sublist(saltLength, saltLength + ivLength);
    final ciphertext = rest.sublist(saltLength + ivLength);
    final key = istV2
        ? await _deriveKeyArgon2(password, salt)
        : await _deriveKeyPbkdf2(password, salt);

    final gcm = GCMBlockCipher(AESEngine())
      ..init(
        false,
        AEADParameters(KeyParameter(key), tagLengthBits, iv, Uint8List(0)),
      );

    final Uint8List decrypted;
    try {
      decrypted = gcm.process(ciphertext);
    } catch (e) {
      throw InvalidBackupException(
        'Backup konnte nicht entschlüsselt werden. '
        'Falsches Passwort oder manipulierte Daten.',
      );
    }

    return utf8.decode(decrypted);
  }

  /// Beginnen die Bytes mit [kopf]?
  static bool _beginntMit(Uint8List bytes, Uint8List kopf) {
    if (bytes.length < kopf.length) return false;
    for (var i = 0; i < kopf.length; i++) {
      if (bytes[i] != kopf[i]) return false;
    }
    return true;
  }

  /// Leitet einen 256-Bit-AES-Key via Argon2id ab (Format V2).
  static Future<Uint8List> _deriveKeyArgon2(
    String password,
    List<int> salt,
  ) async {
    final argon2 = Argon2id(
      parallelism: argon2Parallelism,
      memory: argon2Memory,
      iterations: argon2Iterations,
      hashLength: keyLength,
    );
    final schlussel = await argon2.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    return Uint8List.fromList(await schlussel.extractBytes());
  }

  /// Leitet einen 256-Bit-AES-Key via PBKDF2-HMAC-SHA256 ab
  /// (nur noch zum Lesen ALTER Backups, Format V1).
  static Future<Uint8List> _deriveKeyPbkdf2(
    String password,
    List<int> salt,
  ) async {
    final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64));
    derivator.init(
      Pbkdf2Parameters(Uint8List.fromList(salt), pbkdf2Iterations, keyLength),
    );
    return Uint8List.fromList(
      derivator.process(Uint8List.fromList(utf8.encode(password))),
    );
  }

  /// Erzeugt kryptographisch sichere Zufallsbytes via Fortuna (PRNG aus
  /// PointyCastle), geseedet mit `Random.secure()` (kryptographisch starker
  /// Zufallsgenerator der Plattform, z. B. /dev/urandom).
  static Uint8List _randomBytes(int length) {
    final rng = SecureRandom('Fortuna')
      ..seed(
        KeyParameter(
          Uint8List.fromList(
            List<int>.generate(32, (_) => Random.secure().nextInt(256)),
          ),
        ),
      );
    return Uint8List.fromList(rng.nextBytes(length));
  }
}

/// Wird geworfen, wenn das Backup strukturell korrekt ist, aber die
/// Authentizitätsprüfung (GCM-Tag) fehlschlägt. Mögliche Ursachen:
/// - Falsches Passwort
/// - Manipulierte Backup-Daten
/// - Korrupte Backup-Datei
class InvalidBackupException implements Exception {
  InvalidBackupException(this.message);
  final String message;
  @override
  String toString() => 'InvalidBackupException: $message';
}
