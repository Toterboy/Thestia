// Die Post-Quanten-Ebene über dem Signal-Protokoll (15.12.2026,
// Nutzerwunsch: "Post Quanten MLKEM oder so wäre glaube ich eine
// Option, die noch als sicher gilt. Checken, ob es update für signal
// Protokoll gibt und updaten wenn ja.")
//
// DER WEG (PQXDH-Prinzip, hybride Absicherung):
//   * Beim Session-Aufbau kapselt der Initiator zusätzlich einen
//     ML-KEM-768-Schlüssel (FIPS 203, NIST-standardisiert) ein.
//     Beide Seiten leiten daraus eine Sitzungswurzel ab.
//   * Jede Nachricht bekommt dann eine ZWEITE Verschlüsselungsschicht
//     (AES-256-GCM) unter einem pro Nachricht abgeleiteten Schlüssel.
//     Wer die Nachrichten lesen will, muss ALSO BEIDES brechen: das
//     Signal-Protokoll (X3DH/Double Ratchet) UND ML-KEM. Das ist genau
//     die Eigenschaft, die PQXDH auszeichnet - ein "Jetzt speichern,
//     später mit Quantencomputer entschlüsseln"-Angreifer scheitert an
//     ML-KEM (ein Quantencomputer bricht X25519, aber nicht ML-Wesir-
//     Probleme).
//
// WARUM EINE EIGENE HÜLLE UND KEIN FORK VON libsignal: Der
// Signal-Stack (libsignal_protocol_dart) rechnet seinen Sitzungs-
// schlüssel intern aus - dort hineinzureichen würde ein Fork mit
// Format-Änderungen erzwingen. Die Hülle liegt stattdessen AUSSERHALB:
// sie verpackt das Ergebnis des Signal-Stacks. Gleiche Sicherheits-
// Aussage (hybride Verschlüsselung, beide Schichten müssen fallen),
// und der bewährte Signal-Stack bleibt unangetastet.
//
// DAS DRAHTFORMAT (in EINEM Feld überall - P2P-Kanal UND Relay):
//
//   "TPQ1" || Version(1) || Flags(1) || Nonce(12)
//          || [KEM-Länge(2, big-endian) || KEM-Chiffre]  (nur bei Flags bit 0)
//          || AES-256-GCM(Nachrichtenschlüssel, Nonce, Signal-Chiffre)
//
// Das ganze Blob wird base64-kodiert und steht da, wo sonst die
// Signal-Chiffre steht. Für alte Clients ist es eine unlesbare Chiffre
// (sie bekommen es aber gar nicht: die Ebene wird nur aufgebaut, wenn
// das PreKey-Bundle des Gegenübers einen ML-KEM-Schlüssel trägt).
//
// DIE SCHLÜSSELLEITUNG:
//   Sitzungswurzel = HKDF-SHA256(KEM-Shared-Secret, info="thestia-pq-v1")
//   Nachrichtenschlüssel = HKDF-SHA256(Wurzel, salt=Nonce,
//                        info="thestia-pq-msg-v1")
// Pro Nachricht ein eigener Schlüssel. Die Seite merkt sich MEHRERE
// Wurzeln pro Peer (bis drei): eröffnen beide Seiten gleichzeitig eine
// Sitzung, haben beide recht - und die GCM-Authentifizierung sagt beim
// Öffnen, welche Wurzel die passende ist.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

/// Ein Fehler der PQ-Hülle (Manipulation, kaputte Struktur).
class PqSchichtFehler implements Exception {
  const PqSchichtFehler(this.grund);

  final String grund;

  @override
  String toString() => 'PqSchichtFehler: $grund';
}

/// Die Post-Quanten-Hülle (reine Logik, überall testbar).
class PqSchicht {
  PqSchicht._();

  /// "TPQ1" - die Magie, an der eine Hülle erkannt wird.
  static final Uint8List magie = Uint8List.fromList(<int>[
    0x54,
    0x50,
    0x51,
    0x31,
  ]);

  /// Die Version des Hüllenformats.
  static const int version = 1;

  /// Das Flag: diese Nachricht trägt eine KEM-Chiffre (die ERSTE einer
  /// Sitzung - damit kann die Gegenseite die Wurzel mit ableiten).
  static const int flagMitKem = 0x01;

  /// Die Länge des Nonce (Byte).
  static const int nonceLaenge = 12;

  /// ML-KEM-768 (FIPS 203): die Standard-Größen.
  static const int kemOeffentlichBytes = 1184;
  static const int kemGeheimBytes = 2400;
  static const int kemChiffreBytes = 1088;

  static final Random _zufall = Random.secure();

  /// Ein zufälliger Nonce (12 Byte).
  static Uint8List neuerNonce() {
    final nonce = Uint8List(nonceLaenge);
    for (var i = 0; i < nonceLaenge; i++) {
      nonce[i] = _zufall.nextInt(256);
    }
    return nonce;
  }

  /// HKDF-SHA256 (RFC 5869).
  ///
  /// [ikm] ist das Ausgangsgeheimnis, [salt] der Salz (optional),
  /// [info] trennt die Zwecke ab, [ausgabeBytes] ist die gewünschte Größe.
  static Uint8List hkdf({
    required Uint8List ikm,
    Uint8List? salt,
    required List<int> info,
    required int ausgabeBytes,
  }) {
    // Extract: PRK = HMAC-SHA256(salt, ikm).
    final extrakt = Hmac(sha256, salt ?? Uint8List(32));
    final prk = Uint8List.fromList(extrakt.convert(ikm).bytes);
    // Expand: T(i) = HMAC(PRK, T(i-1) || info || i).
    final expand = Hmac(sha256, prk);
    final ausgabe = BytesBuilder();
    var t = <int>[];
    var zaehler = 1;
    while (ausgabe.length < ausgabeBytes) {
      t = expand.convert(<int>[...t, ...info, zaehler]).bytes;
      ausgabe.add(t);
      zaehler++;
    }
    return Uint8List.fromList(ausgabe.takeBytes().sublist(0, ausgabeBytes));
  }

  /// Die Sitzungswurzel aus dem ML-KEM-Shared-Secret.
  static Uint8List wurzelAus(Uint8List sharedSecret) => hkdf(
    ikm: sharedSecret,
    info: utf8.encode('thestia-pq-v1'),
    ausgabeBytes: 32,
  );

  /// Die Nachricht, die der Identity-Key über den ML-KEM-Öffentlichen
  /// signiert (PQXDH-Prinzip, 15.12.2026).
  ///
  /// DER BEFUND: Der KEM-Schlüssel reiste bisher UNVERÄNDERT durch den
  /// Server - weder deckte ihn die Signatur des Signed-PreKey ab noch
  /// sonst etwas. Ein kompromittierter Server konnte ihn still
  /// austauschen (die innere Signal-Schicht blieb sicher, die PQ-Ebene
  /// nicht). Jetzt signiert der Identity-Key genau diesen Schlüssel:
  /// ohne den privaten Identity-Key kann niemand einen anderen
  /// unterschieben.
  ///
  /// WARUM EIN PRÄFIX: Die Signatur des klassischen Signed-PreKey deckt
  /// reine Schlüsselbytes ab. Damit die beiden Signaturen nie
  /// verwechselt werden können (und eine Signatur der einen Art nicht
  /// als Beweis für die andere herhält), steht ein festes
  /// Domänen-Trennzeichen davor.
  static Uint8List signaturNachricht(Uint8List kemOeffentlich) =>
      Uint8List.fromList(<int>[
        ...utf8.encode('thesta-pq-kem-v1:'),
        ...kemOeffentlich,
      ]);

  /// Der Nachrichtenschlüssel (pro Nachricht eigener).
  ///
  /// Ohne Richtungs-Bindung (bewusst): eröffnen BEIDE Seiten
  /// gleichzeitig eine Sitzung (im Signal-Stack möglich), hätten beide
  /// Richtungen verschiedene Wurzeln - eine Bindung würde dann brechen.
  /// Stattdessen merkt sich die Seite MEHRERE Wurzeln und die
  /// GCM-Authentifizierung sagt, welche passt (siehe
  /// EncryptionService). Der Nonce ist zufällig 96 Bit - eine
  /// Kollision bei Chat-Mengen ist praktisch ausgeschlossen.
  static Uint8List nachrichtenschluessel({
    required Uint8List wurzel,
    required Uint8List nonce,
  }) {
    if (nonce.length != nonceLaenge) {
      throw const PqSchichtFehler('Nonce hat die falsche Länge');
    }
    return hkdf(
      ikm: wurzel,
      salt: nonce,
      info: utf8.encode('thestia-pq-msg-v1'),
      ausgabeBytes: 32,
    );
  }

  /// Verpackt [innen] (die Signal-Chiffre) - AES-256-GCM, Ergebnis ist
  /// Chiffre || Tag.
  static Uint8List verpacke({
    required Uint8List innen,
    required Uint8List schluessel,
    required Uint8List nonce,
  }) {
    final gcm = GCMBlockCipher(AESEngine())
      ..init(
        true,
        AEADParameters(KeyParameter(schluessel), 128, nonce, Uint8List(0)),
      );
    return gcm.process(innen);
  }

  /// Öffnet das Verpackte. Wirft [PqSchichtFehler] bei Manipulation
  /// (GCM-Auth-Tag passt nicht).
  static Uint8List oeffneVerpackt({
    required Uint8List verpackt,
    required Uint8List schluessel,
    required Uint8List nonce,
  }) {
    try {
      final gcm = GCMBlockCipher(AESEngine())
        ..init(
          false,
          AEADParameters(KeyParameter(schluessel), 128, nonce, Uint8List(0)),
        );
      return gcm.process(verpackt);
    } catch (e) {
      throw PqSchichtFehler('Entschlüsseln fehlgeschlagen: $e');
    }
  }

  /// Baut die Hülle.
  ///
  /// [kemCt] steht NUR in der ersten Nachricht einer Sitzung (dann
  /// kann die Gegenseite die Wurzel mit ableiten).
  static Uint8List huelle({
    required Uint8List innen,
    required Uint8List schluessel,
    required Uint8List nonce,
    Uint8List? kemCt,
  }) {
    if (nonce.length != nonceLaenge) {
      throw const PqSchichtFehler('Nonce hat die falsche Länge');
    }
    if (kemCt != null && kemCt.length != kemChiffreBytes) {
      throw const PqSchichtFehler('KEM-Chiffre hat die falsche Länge');
    }
    final verpackt = verpacke(
      innen: innen,
      schluessel: schluessel,
      nonce: nonce,
    );
    final ausgabe = BytesBuilder()
      ..add(magie)
      ..addByte(version)
      ..addByte(kemCt == null ? 0 : flagMitKem)
      ..add(nonce);
    if (kemCt != null) {
      ausgabe
        ..addByte((kemCt.length >> 8) & 0xff)
        ..addByte(kemCt.length & 0xff)
        ..add(kemCt);
    }
    ausgabe.add(verpackt);
    return ausgabe.takeBytes();
  }

  /// Ist [roh] eine PQ-Hülle?
  ///
  /// Ganz bewusst nur die Magie: was nicht nach TPQ1 aussieht, ist die
  /// klassische Signal-Chiffre (alte Clients, alte Nachrichten).
  static bool istHuelle(Uint8List roh) {
    if (roh.length < magie.length + 2 + nonceLaenge) return false;
    for (var i = 0; i < magie.length; i++) {
      if (roh[i] != magie[i]) return false;
    }
    return true;
  }

  /// Zerlegt die Hülle (ohne zu entschlüsseln).
  ///
  /// Wirft [PqSchichtFehler] bei kaputter Struktur - NIE etwas anderes.
  static ({Uint8List nonce, Uint8List? kemCt, Uint8List verpackt}) zerlege(
    Uint8List roh,
  ) {
    if (!istHuelle(roh)) throw const PqSchichtFehler('keine PQ-Hülle');
    var offset = magie.length;
    if (roh[offset] != version) {
      throw PqSchichtFehler('unbekannte Hüllen-Version ${roh[offset]}');
    }
    offset++;
    final flags = roh[offset];
    offset++;
    if (flags & ~flagMitKem != 0) {
      throw PqSchichtFehler('unbekannte Flags $flags');
    }
    final nonce = Uint8List.fromList(roh.sublist(offset, offset + nonceLaenge));
    offset += nonceLaenge;
    Uint8List? kemCt;
    if (flags & flagMitKem != 0) {
      if (roh.length < offset + 2) {
        throw const PqSchichtFehler('KEM-Länge fehlt');
      }
      final ausgabeBytes = (roh[offset] << 8) | roh[offset + 1];
      offset += 2;
      if (ausgabeBytes != kemChiffreBytes ||
          roh.length < offset + ausgabeBytes) {
        throw const PqSchichtFehler('KEM-Chiffre hat die falsche Länge');
      }
      kemCt = Uint8List.fromList(roh.sublist(offset, offset + ausgabeBytes));
      offset += ausgabeBytes;
    }
    if (roh.length <= offset) {
      throw const PqSchichtFehler('kein Inhalt');
    }
    return (
      nonce: nonce,
      kemCt: kemCt,
      verpackt: Uint8List.fromList(roh.sublist(offset)),
    );
  }
}
