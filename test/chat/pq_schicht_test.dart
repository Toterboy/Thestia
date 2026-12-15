// Die Post-Quanten-Hülle (Audit 15.12.2026, Nutzerwunsch "Post Quanten
// MLKEM").
//
// WAS HIER GEPRÜFT WIRD:
//   * HKDF-SHA256 rechnet den RFC-5869-Testvektor korrekt,
//   * die Hülle roundtript (mit und ohne KEM-Chiffre),
//   * Manipulation wird abgelehnt (GCM-Auth-Tag),
//   * kaputte Strukturen werden verworfen (wirft NIE etwas anderes),
//   * die Nachrichtenschlüssel hängen am Nonce (pro Nachricht eigener),
//   * ML-KEM-768 kapselt paarweise konsistent (Größen wie in FIPS 203).
//
// DER WEG: die Primitiven selbst prüft das pqcrypto-Paket mit
// NIST-Vektoren - hier stehen die Verbindungen darüber.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pqcrypto/pqcrypto.dart';

import 'package:thestia/services/chat/pq_schicht.dart';

void main() {
  group('HKDF-SHA256 (RFC 5869)', () {
    test('rechnet den offiziellen Testvektor 1', () {
      // RFC 5869, Appendix A - Test Case 1.
      final ikm = Uint8List.fromList(List<int>.filled(22, 0x0b));
      final salt = Uint8List.fromList(List<int>.generate(13, (i) => i));
      final info = Uint8List.fromList(List<int>.generate(10, (i) => 0xf0 + i));
      final okm = PqSchicht.hkdf(
        ikm: ikm,
        salt: salt,
        info: info,
        ausgabeBytes: 42,
      );

      expect(
        okm.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        '3cb25f25faacd57a90434f64d0362f2a'
        '2d2d0a90cf1a5a4c5db02d56ecc4c5bf'
        '34007208d5b887185865',
        reason: 'Ohne korrektes HKDF stimmt jede Ableitung nicht.',
      );
    });

    test('gleiche Eingaben, gleicher Schlüssel - andere, anderer', () {
      final wurzel = Uint8List.fromList(List<int>.filled(32, 7));
      final nonceA = PqSchicht.neuerNonce();
      final a1 = PqSchicht.nachrichtenschluessel(wurzel: wurzel, nonce: nonceA);
      final a2 = PqSchicht.nachrichtenschluessel(wurzel: wurzel, nonce: nonceA);
      final b = PqSchicht.nachrichtenschluessel(
        wurzel: wurzel,
        nonce: PqSchicht.neuerNonce(),
      );

      expect(a1, a2, reason: 'Deterministisch bei gleichen Eingaben.');
      expect(a1, isNot(b), reason: 'Pro Nonce (also pro Nachricht) eigener.');
      expect(a1.length, 32);
    });
  });

  group('Die Hülle', () {
    final schluessel = Uint8List.fromList(List<int>.filled(32, 1));

    test('roundtript ohne KEM-Chiffre', () {
      final innen = Uint8List.fromList(List<int>.filled(64, 0xab));
      final nonce = PqSchicht.neuerNonce();

      final huelle = PqSchicht.huelle(
        innen: innen,
        schluessel: schluessel,
        nonce: nonce,
      );

      expect(PqSchicht.istHuelle(huelle), isTrue);
      final teile = PqSchicht.zerlege(huelle);
      expect(teile.nonce, nonce);
      expect(teile.kemCt, isNull);
      expect(
        PqSchicht.oeffneVerpackt(
          verpackt: teile.verpackt,
          schluessel: schluessel,
          nonce: teile.nonce,
        ),
        innen,
      );
    });

    test('roundtript MIT KEM-Chiffre (die erste Nachricht)', () {
      final innen = Uint8List.fromList(List<int>.filled(32, 0xcd));
      final nonce = PqSchicht.neuerNonce();
      final kemCt = Uint8List.fromList(
        List<int>.filled(PqSchicht.kemChiffreBytes, 3),
      );

      final huelle = PqSchicht.huelle(
        innen: innen,
        schluessel: schluessel,
        nonce: nonce,
        kemCt: kemCt,
      );

      final teile = PqSchicht.zerlege(huelle);
      expect(teile.kemCt, kemCt);
      expect(
        PqSchicht.oeffneVerpackt(
          verpackt: teile.verpackt,
          schluessel: schluessel,
          nonce: teile.nonce,
        ),
        innen,
      );
    });

    test('Manipulation wird abgelehnt', () {
      final huelle = PqSchicht.huelle(
        innen: Uint8List.fromList(List<int>.filled(16, 9)),
        schluessel: schluessel,
        nonce: PqSchicht.neuerNonce(),
      );
      // Ein Byte im Inhalt kippen.
      final boese = Uint8List.fromList(huelle);
      boese[boese.length - 1] ^= 0xff;
      final teile = PqSchicht.zerlege(boese);

      expect(
        () => PqSchicht.oeffneVerpackt(
          verpackt: teile.verpackt,
          schluessel: schluessel,
          nonce: teile.nonce,
        ),
        throwsA(isA<PqSchichtFehler>()),
        reason: 'Der GCM-Auth-Tag deckt den ganzen Inhalt ab.',
      );
    });

    test('kaputte Strukturen werden verworfen', () {
      // Keine Hülle: kein Problem (klassische Chiffre bleibt klassisch).
      expect(PqSchicht.istHuelle(Uint8List.fromList(<int>[1, 2, 3])), isFalse);

      // Magie passt, aber der Rest ist zu kurz.
      final zuKurz = Uint8List.fromList(<int>[0x54, 0x50, 0x51, 0x31, 1, 0]);
      expect(PqSchicht.istHuelle(zuKurz), isFalse);

      // Unbekannte Version wird verworfen.
      final andereVersion = PqSchicht.huelle(
        innen: Uint8List.fromList(<int>[1]),
        schluessel: schluessel,
        nonce: PqSchicht.neuerNonce(),
      )..[4] = 9;
      expect(
        () => PqSchicht.zerlege(andereVersion),
        throwsA(isA<PqSchichtFehler>()),
      );
    });

    test('eine kaputte KEM-Länge wird verworfen', () {
      final huelle = PqSchicht.huelle(
        innen: Uint8List.fromList(<int>[1]),
        schluessel: schluessel,
        nonce: PqSchicht.neuerNonce(),
        kemCt: Uint8List.fromList(
          List<int>.filled(PqSchicht.kemChiffreBytes, 0),
        ),
      );
      // Die Längenangabe kippen (ab Byte 18, nach Magie/Version/Flags/Nonce).
      final boese = Uint8List.fromList(huelle)
        ..[18] = 0x7f
        ..[19] = 0xff;
      expect(
        () => PqSchicht.zerlege(boese),
        throwsA(isA<PqSchichtFehler>()),
        reason: 'Wer willkürlich Längen schickt, wird abgewiesen.',
      );
    });
  });

  group('ML-KEM-768 (FIPS 203)', () {
    test('kapselt paarweise konsistent', () {
      final kem = PqcKem.kyber768;
      final (oeffentlich, geheim) = kem.generateKeyPair();
      expect(oeffentlich.length, PqSchicht.kemOeffentlichBytes);
      expect(geheim.length, PqSchicht.kemGeheimBytes);

      final (ct, ss) = kem.encapsulate(oeffentlich);
      expect(ct.length, PqSchicht.kemChiffreBytes);
      expect(kem.decapsulate(geheim, ct), ss);
    });

    test('die Wurzel hängt am Shared-Secret', () {
      final kem = PqcKem.kyber768;
      final (oeffentlich, geheim) = kem.generateKeyPair();
      final (ct, ss) = kem.encapsulate(oeffentlich);

      expect(PqSchicht.wurzelAus(ss), PqSchicht.wurzelAus(ss));
      expect(
        PqSchicht.wurzelAus(ss),
        isNot(PqSchicht.wurzelAus(Uint8List.fromList(List<int>.filled(32, 5)))),
      );
      // Und das Paar stimmt überein (der Empfänger leitet dasselbe ab).
      expect(
        PqSchicht.wurzelAus(kem.decapsulate(geheim, ct)),
        PqSchicht.wurzelAus(ss),
      );
    });
  });

  group('Der Text der Hülle', () {
    test('ist base64-tauglich für das Drahtformat', () {
      // Das Blob wandert base64-kodiert in ein bestehendes Feld - auch
      // das Relay (dort als p_ciphertext, begrenzt auf 32 KB).
      final huelle = PqSchicht.huelle(
        innen: Uint8List.fromList(List<int>.filled(1024, 4)),
        schluessel: Uint8List.fromList(List<int>.filled(32, 2)),
        nonce: PqSchicht.neuerNonce(),
        kemCt: Uint8List.fromList(
          List<int>.filled(PqSchicht.kemChiffreBytes, 0),
        ),
      );
      final alsText = base64Encode(huelle);
      expect(base64Decode(alsText), huelle);
      expect(huelle.length, lessThan(32 * 1024));
    });
  });
}
