// Die Verwaltung der Post-Quanten-Ebene (Audit 15.12.2026).
//
// DER WEG: Diese Klasse hält alles, was die PQ-Ebene braucht -
//   * den EIGENEN ML-KEM-Schlüssel (FIPS 203),
//   * die Sitzungswurzeln pro Peer (bis drei: eröffnen beide Seiten
//     gleichzeitig eine Sitzung, haben beide recht - die
//     GCM-Authentifizigung sagt beim Öffnen, welche passt),
//   * das Verpacken und Öffnen der Hülle (pq_schicht.dart).
//
// Der [EncryptionService] bleibt für das Signal-Protokoll zuständig -
// diese Ebene liegt DARÜBER und ist austauschbar. Beide Schichten
// müssen fallen, damit eine Nachricht lesbar wird.
//
// FAIL-CLOSED, ABER RÜCKWÄRTSKOMPATIBEL: ohne PQ-Eintrag für einen
// Peer läuft alles wie vorher (klassische Signal-Chiffre). Eine
// angekommene Hülle ohne zugehörige Sitzung wird VERWORFEN (die
// GCM-Schicht ohne Schlüssel zu umgehen, wäre der Abstieg).
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';
import 'package:pqcrypto/pqcrypto.dart';

import 'package:thestia/services/chat/pq_schicht.dart';
import 'package:thestia/utils/common/json_leser.dart';

/// Eine verpackte Nachricht: die Signal-Chiffre in der PQ-Hülle.
///
/// Implementiert die kleine Oberfläche von [CiphertextMessage] - die
/// Aufrufer (serialize/getType) merken den Unterschied nicht. Das
/// `messageType` bleibt das der INNEREN Chiffre: der Empfänger öffnet
/// die Hülle zuerst und deserialisiert dann wie gewohnt.
class PqNachricht extends CiphertextMessage {
  PqNachricht(this._roh, this._huelle, this._typ);

  /// Die rohe Signal-Chiffre (nur für die Hülle).
  final Uint8List _roh;

  /// Das fertige Hüllen-Blob (base64 kommt vom Aufrufer).
  final Uint8List _huelle;

  /// Der innere Signal-Typ.
  final int _typ;

  /// Die innere Chiffre (für Wiederherstellungszwecke im Test).
  Uint8List get innen => _roh;

  @override
  Uint8List serialize() => _huelle;

  @override
  int getType() => _typ;
}

/// Die Verwaltung der PQ-Ebene (eigener Schlüssel, Wurzeln, Hülle).
class PqSitzung {
  PqSitzung(this._box);

  /// Die verschlüsselte Hive-Box (JSON-Strings).
  final Box<String> _box;

  /// Der Schlüssel des eigenen ML-KEM-Schlüsselpaars.
  static const String _eigenerKemKey = '__eigener_kem__';

  /// Wie viele Sitzungswurzeln pro Peer behalten werden.
  ///
  /// Der Grund: eröffnen beide Seiten gleichzeitig eine Sitzung (im
  /// Signal-Stack möglich), entstehen ZWEI gültige Wurzeln. Wer die
  /// zu früh verwirft, kann die Nachrichten des anderen nicht mehr
  /// öffnen. Drei reichen für alle Fälle (Eröffnung, Gegen-Eröffnung,
  /// Re-Key).
  static const int _maxWurzeln = 3;

  /// Das eigene ML-KEM-Schlüsselpaar (beim ersten Mal erzeugt).
  Future<({Uint8List oeffentlich, Uint8List geheim})> eigenerKem() async {
    final gespeichert = _box.get(_eigenerKemKey);
    if (gespeichert != null) {
      final daten = jsonDecode(gespeichert);
      if (daten is Map) {
        final map = Map<String, dynamic>.from(daten);
        final p = textOf(map, ['p']);
        final s = textOf(map, ['s']);
        if (p != null && s != null) {
          try {
            return (oeffentlich: base64Decode(p), geheim: base64Decode(s));
          } catch (fehler) {
            // Kaputt - unten wird neu erzeugt. GEMELDET wird es
            // trotzdem: kein stilles Verschlucken.
            debugPrint('[PqSitzung] ML-KEM-Schlüssel unlesbar: $fehler');
          }
        }
      }
    }
    final (oeffentlich, geheim) = PqcKem.kyber768.generateKeyPair();
    await _box.put(
      _eigenerKemKey,
      jsonEncode({'p': base64Encode(oeffentlich), 's': base64Encode(geheim)}),
    );
    return (oeffentlich: oeffentlich, geheim: geheim);
  }

  /// Startet die PQ-Ebene zu einem Peer (als INITIIATOR).
  ///
  /// [kemOeffentlichB64] ist der ML-KEM-Öffentliche aus dem
  /// PreKey-Bundle des Peers. Es wird eine KEM-Chiffre erzeugt, die mit
  /// der ERSTEN Nachricht mitreist - dann haben beide dieselbe Wurzel.
  Future<void> sessionStarten(String peerId, String kemOeffentlichB64) async {
    try {
      final oeffentlich = base64Decode(kemOeffentlichB64);
      if (oeffentlich.length != PqSchicht.kemOeffentlichBytes) return;
      final (ct, ss) = PqcKem.kyber768.encapsulate(oeffentlich);
      await _wurzelVorneMerken(
        peerId,
        _Wurzel(wurzel: PqSchicht.wurzelAus(ss), kemCt: ct),
      );
    } catch (fehler) {
      // FAIL-CLOSED auf den Klassik-Fall: schlägt die Kapselung fehl
      // (kaputter Schlüssel), läuft die Sitzung ohne PQ-Ebene weiter.
      // GEMELDET wird es trotzdem: kein stilles Verschlucken.
      debugPrint('[PqSitzung] Kapselung fehlgeschlagen: $fehler');
    }
  }

  /// Merkt eine Wurzel, die aus einer EMPFANGENEN KEM-Chiffre entstand.
  Future<void> wurzelAusKemCtMerken(String peerId, Uint8List kemCt) async {
    final kem = await eigenerKem();
    final ss = PqcKem.kyber768.decapsulate(kem.geheim, kemCt);
    await _wurzelVorneMerken(
      peerId,
      _Wurzel(wurzel: PqSchicht.wurzelAus(ss), kemCt: null),
    );
  }

  /// Verpackt eine Signal-Chiffre in die PQ-Hülle - oder gibt sie
  /// unverändert zurück, wenn es keine PQ-Ebene zu diesem Peer gibt.
  Future<CiphertextMessage?> verpacken(
    String peerId,
    CiphertextMessage roh,
  ) async {
    final wurzeln = _wurzeln(peerId);
    if (wurzeln.isEmpty) return null;
    final erste = wurzeln.first;
    final nonce = PqSchicht.neuerNonce();
    final schluessel = PqSchicht.nachrichtenschluessel(
      wurzel: erste.wurzel,
      nonce: nonce,
    );
    final huelle = PqSchicht.huelle(
      innen: roh.serialize(),
      schluessel: schluessel,
      nonce: nonce,
      kemCt: erste.kemCt,
    );
    // Die KEM-Chiffre reist nur mit der ERSTEN Nachricht einer Wurzel.
    if (erste.kemCt != null) {
      await _wurzelnSetzen(peerId, <_Wurzel>[
        _Wurzel(wurzel: erste.wurzel, kemCt: null),
        ...wurzeln.skip(1),
      ]);
    }
    return PqNachricht(roh.serialize(), huelle, roh.getType());
  }

  /// Öffnet eine empfangene Chiffre (Hülle oder klassisch).
  ///
  /// Ohne Hülle kommt unverändert zurück, was reinkam. Eine Hülle ohne
  /// zugehörige Wurzel wird VERWORFEN (wirft [PqSchichtFehler]).
  Future<Uint8List> oeffnen(String senderId, Uint8List roh) async {
    if (!PqSchicht.istHuelle(roh)) return roh;
    final teile = PqSchicht.zerlege(roh);

    // Die ERSTE Nachricht einer Wurzel trägt die KEM-Chiffre - daraus
    // entsteht die Wurzel hier beim Empfänger.
    if (teile.kemCt != null) {
      await wurzelAusKemCtMerken(senderId, teile.kemCt!);
    }
    final wurzeln = _wurzeln(senderId);
    for (final wurzel in wurzeln) {
      try {
        final schluessel = PqSchicht.nachrichtenschluessel(
          wurzel: wurzel.wurzel,
          nonce: teile.nonce,
        );
        return PqSchicht.oeffneVerpackt(
          verpackt: teile.verpackt,
          schluessel: schluessel,
          nonce: teile.nonce,
        );
      } on PqSchichtFehler {
        // Diese Wurzel passt nicht - die nächste versuchen.
      }
    }
    throw const PqSchichtFehler('keine passende Sitzungswurzel');
  }

  /// Löscht die Daten eines Peers (oder alles).
  Future<void> loeschen([String? peerId]) async {
    if (peerId == null) {
      await _box.clear();
      return;
    }
    await _box.delete(peerId);
  }

  /// Läuft zu diesem Peer die Post-Quanten-Ebene?
  ///
  /// True heißt: die Nachrichten laufen über ZWEI Verschlüsselungen
  /// (Signal UND ML-KEM) - die Anzeige im Chat sagt das dem Nutzer.
  bool hatWurzeln(String peerId) => _wurzeln(peerId).isNotEmpty;

  // ------------------------------------------------------------------ Lager

  /// Speichert eine Wurzel vorne an (die Liste bleibt auf
  /// [_maxWurzeln] begrenzt).
  Future<void> _wurzelVorneMerken(String peerId, _Wurzel neu) async {
    final alt = _wurzeln(peerId);
    await _wurzelnSetzen(peerId, <_Wurzel>[neu, ...alt].take(_maxWurzeln));
  }

  /// Schreibt die Wurzeln eines Peers.
  Future<void> _wurzelnSetzen(String peerId, Iterable<_Wurzel> wurzeln) async {
    final daten = jsonEncode(<String, dynamic>{
      'wurzeln': <Map<String, String?>>[
        for (final w in wurzeln)
          {
            'w': base64Encode(w.wurzel),
            'k': w.kemCt == null ? null : base64Encode(w.kemCt!),
          },
      ],
    });
    await _box.put(peerId, daten);
  }

  /// Die gespeicherten Wurzeln eines Peers (neueste zuerst).
  List<_Wurzel> _wurzeln(String peerId) {
    final gespeichert = _box.get(peerId);
    if (gespeichert == null) return const <_Wurzel>[];
    try {
      final daten = jsonDecode(gespeichert);
      if (daten is! Map) return const <_Wurzel>[];
      final liste = daten['wurzeln'];
      if (liste is! List) return const <_Wurzel>[];
      final ergebnis = <_Wurzel>[];
      for (final eintrag in liste) {
        if (eintrag is! Map) continue;
        final map = Map<String, dynamic>.from(eintrag);
        final w = textOf(map, ['w']);
        if (w == null) continue;
        final k = textOf(map, ['k']);
        ergebnis.add(
          _Wurzel(
            wurzel: base64Decode(w),
            kemCt: k == null ? null : base64Decode(k),
          ),
        );
        if (ergebnis.length >= _maxWurzeln) break;
      }
      return ergebnis;
    } catch (_) {
      // Kaputte Einträge werden ignoriert - die Ebene fällt auf
      // klassisch zurück, der Signal-Stack bleibt unberührt.
      return const <_Wurzel>[];
    }
  }
}

/// Eine Sitzungswurzel (32 Byte) mit der ggf. mitzusendenden KEM-Chiffre.
class _Wurzel {
  const _Wurzel({required this.wurzel, required this.kemCt});

  final Uint8List wurzel;
  final Uint8List? kemCt;
}
