// Die Verschlüsselung der Profilbilder und die reinen Pin-Logiken.
//
// ANLASS (30.11.2026): Die Coverage-Messung zeigte für
// lib/services/profile/avatar_crypto.dart 11 offene Zeilen (59,3 %)
// und für lib/utils/security/cert_pinning.dart 18 offene Zeilen
// (56,1 %). Beides ist sicherheitsrelevant: das Bild wird vor dem
// Upload verschlüsselt, das Pinning hält Fremde vom Server fern.
//
// WAS HIER GEPRÜFT WIRD:
//   * das Bild wird verschlüsselt und wieder lesbar (Roundtrip),
//   * eine Manipulation wird erkannt (GCM-Auth-Tag),
//   * der photos-Eintrag hat die Struktur `pfad|schluessel|iv`,
//   * ein kaputter Eintrag wird abgewiesen (kein Absturz),
//   * die Pin-Logik: bekannte Hosts, Rotationsfenster, Pin-Listen.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/services/profile/avatar_crypto.dart';
import 'package:thestia/utils/security/cert_pinning.dart';

void main() {
  group('Die Bildverschluesselung', () {
    test('Roundtrip: verschluesseln und wieder lesen', () {
      final bild = Uint8List.fromList(List<int>.generate(1024, (i) => i % 256));

      final ergebnis = AvatarCrypto.encrypt(bild);
      final wieder = AvatarCrypto.decrypt(
        ergebnis.cipher,
        base64Decode(ergebnis.keyB64),
        base64Decode(ergebnis.ivB64),
      );

      expect(wieder, equals(bild));
    });

    test('verschiedene Bilder ergeben verschiedene Chiffrate', () {
      final a = Uint8List.fromList(List<int>.filled(100, 1));
      final b = Uint8List.fromList(List<int>.filled(100, 2));

      final ea = AvatarCrypto.encrypt(a);
      final eb = AvatarCrypto.encrypt(b);

      expect(ea.cipher, isNot(equals(eb.cipher)));
      expect(ea.keyB64, isNot(equals(eb.keyB64)));
    });

    test('eine Manipulation wird erkannt', () {
      final bild = Uint8List.fromList(List<int>.filled(64, 42));
      final ergebnis = AvatarCrypto.encrypt(bild);
      final cipher = Uint8List.fromList(ergebnis.cipher);
      cipher[0] = cipher[0] ^ 0xFF;

      expect(
        () => AvatarCrypto.decrypt(
          cipher,
          base64Decode(ergebnis.keyB64),
          base64Decode(ergebnis.ivB64),
        ),
        throwsA(anything),
        reason:
            'AES-GCM muss eine Manipulation werfen - sonst könnte '
            'jemand ein fremdes Bild einschleusen.',
      );
    });

    test('decryptArgs ist die Isolate-Huelle fuer decrypt', () {
      final bild = Uint8List.fromList(List<int>.filled(32, 7));
      final ergebnis = AvatarCrypto.encrypt(bild);

      final wieder = AvatarCrypto.decryptArgs((
        ergebnis.cipher,
        base64Decode(ergebnis.keyB64),
        base64Decode(ergebnis.ivB64),
      ));

      expect(wieder, equals(bild));
    });

    test('ein leeres Bild wird verschluesselt und gelesen', () {
      final leer = Uint8List(0);
      final ergebnis = AvatarCrypto.encrypt(leer);
      final wieder = AvatarCrypto.decrypt(
        ergebnis.cipher,
        base64Decode(ergebnis.keyB64),
        base64Decode(ergebnis.ivB64),
      );
      expect(wieder, isEmpty);
    });
  });

  group('Der photos-Eintrag', () {
    test('hat die Struktur pfad|schluessel|iv', () {
      final eintrag = AvatarCrypto.encodeRef(
        'bilder/a.jpg',
        'aGVsbG8=',
        'aGVsbG8=',
      );
      expect(eintrag, 'bilder/a.jpg|aGVsbG8=|aGVsbG8=');
      expect(AvatarCrypto.isEncryptedRef(eintrag), isTrue);
    });

    test('wird sauber zerlegt', () {
      final key = base64Encode(List<int>.filled(32, 1));
      final iv = base64Encode(List<int>.filled(12, 2));
      final eintrag = AvatarCrypto.encodeRef('bilder/a.jpg', key, iv);

      final teile = AvatarCrypto.parseRef(eintrag);
      expect(teile, isNotNull);
      expect(teile!.path, 'bilder/a.jpg');
      expect(teile.key, hasLength(32));
      expect(teile.iv, hasLength(12));
    });

    test('ein Klartext-Eintrag ist nicht verschluesselt', () {
      expect(AvatarCrypto.isEncryptedRef('bilder/a.jpg'), isFalse);
    });

    test('ein kaputter Eintrag wird abgewiesen', () {
      expect(AvatarCrypto.parseRef('nur-zwei|teile'), isNull);
      expect(AvatarCrypto.parseRef(''), isNull);
      expect(AvatarCrypto.parseRef('a|b|c|d'), isNull);
    });

    test('falsches base64 wird abgewiesen', () {
      expect(AvatarCrypto.parseRef('pfad|###|aGVsbG8='), isNull);
    });

    test('pathOf liefert den Pfad ohne Schluessel', () {
      expect(
        AvatarCrypto.pathOf('bilder/a.jpg|aGVsbG8=|aGVsbG8='),
        'bilder/a.jpg',
      );
      expect(AvatarCrypto.pathOf('bilder/b.jpg'), 'bilder/b.jpg');
    });
  });

  group('Die Pin-Logik', () {
    test('pinnedCertHashesFor liefert die Pins eines Hosts', () {
      final pins = CertPinning.pinnedCertHashesFor(
        'jftuigjbmmuvrckbchqo.supabase.co',
      );
      expect(pins, isNotEmpty);
      for (final pin in pins) {
        expect(base64Decode(pin), hasLength(32));
      }
    });

    test('ein unbekannter Host hat keine Pins', () {
      expect(CertPinning.pinnedCertHashesFor('evil.example.com'), isEmpty);
    });

    test('das Rotationsfenster liegt um das Ablaufdatum', () {
      final fenster = CertPinning.rotationWindowFor(
        'jftuigjbmmuvrckbchqo.supabase.co',
      );
      expect(fenster, isNotNull);
      expect(fenster!.from.isBefore(fenster.to), isTrue);
    });

    test('fuer einen unbekannten Host gibt es kein Fenster', () {
      expect(CertPinning.rotationWindowFor('evil.example.com'), isNull);
    });
  });
}
