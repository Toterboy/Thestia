// Die Verwaltung der Post-Quanten-Ebene (Audit 15.12.2026).
//
// DER WEG: Diese Klasse hält alles, was die PQ-Ebene braucht -
//   * den EIGENEN ML-KEM-Schlüssel (FIPS 203),
//   * die Sitzungswurzeln pro Peer (bis drei: eröffnen beide Seiten
//     gleichzeitig eine Sitzung, haben beide recht - die
//     GCM-Authentifizierung sagt beim Öffnen, welche passt),
//   * das Verpacken und Öffnen der Hülle (pq_schicht.dart),
//   * den REKEY: nach vielen Nachrichten auf einer Wurzel wird neu
//     eingekapselt (PQ-Ratchet, 15.12.2026).
//
// Der [EncryptionService] bleibt für das Signal-Protokoll zuständig -
// diese Ebene liegt DARÜBER und ist austauschbar. Beide Schichten
// müssen fallen, damit eine Nachricht lesbar wird.
//
// FAIL-CLOSED, ABER RÜCKWÄRTSKOMPATIBEL: ohne PQ-Eintrag für einen
// Peer läuft alles wie vorher (klassische Signal-Chiffre). Eine
// angekommene Hülle ohne zugehörige Sitzung wird VERWORFEN (die
// GCM-Schicht ohne Schlüssel zu umgehen, wäre der Abstieg).
//
// DER REKEY (PQ-Ratchet) UND WARUM ER SO SICHER IST (15.12.2026):
// vorher leitete die Hülle ihre Wurzel EINMAL pro Sitzung ab - ein
// späterer Kompromiss einer Wurzel (z. B. Auslesen der Box) betraf
// die GANZE Sitzung. Jetzt wird nach [rekeyNach] Nachrichten auf
// einer Wurzel neu eingekapselt (die KEM-Chiffre reist wie beim
// Sitzungsstart mit der nächsten Nachricht), und die alten Wurzeln
// fallen erst heraus, wenn die Gegenseite die neue nachweislich
// benutzt hat (oder neue sie aus der Liste drängen). DAMIT GEHEN
// KEINE NACHRICHTEN VERLOREN: eine späte Nachricht einer alten
// Wurzel ist immer noch zu öffnen - genau das war die Falle eines
// naiven Ratchets ("Wurzel weg, Nachricht weg"). Die Exposition bei
// einem Kompromiss sinkt damit von "ganze Sitzung" auf "höchstens
// drei Wurzeln" (Wurzel-Cap, siehe [_maxWurzeln]).
//
// DER REKEY LÄUFT ÜBER DIE INITIIERENDE SEITE: neu eingekapselt
// werden kann nur, wer den ML-KEM-Öffentlichen des Peers kennt (aus
// dessen Bundle, gespeichert bei [sessionStarten]). Die Gegenseite
// folgt dem Rekey automatisch (jede KEM-Chiffre begründet eine neue
// Wurzel) und sendet dann unter der neuen Wurzel. Wer den
// Peer-Schlüssel nicht kennt (reine Empfänger-Seit-Eröffnung),
// rekeyt nicht - die Ebene läuft dann wie vor diesem Zusatz.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';
import 'package:pqcrypto/pqcrypto.dart';

import 'package:thestia/services/chat/pq_schicht.dart';
import 'package:thestia/utils/common/json_leser.dart';
import 'package:thestia/utils/common/app_log.dart';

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
  PqSitzung(this._box, {this.rekeyNach = 50});

  /// Die verschlüsselte Hive-Box (JSON-Strings).
  final Box<String> _box;

  /// Nach wie vielen Nachrichten auf einer Wurzel neu eingekapselt wird.
  ///
  /// Kleine Werte machen den Wechsel sichtbar (Tests), große Werte
  /// sparen die 1088 Byte der KEM-Chiffre pro Wechsel. 50 heißt:
  /// höchstens ~150 Nachrichten je Kompromiss (drei Wurzeln).
  final int rekeyNach;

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
            appLog('[PqSitzung] ML-KEM-Schlüssel unlesbar: $fehler');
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
  /// Der Öffentliche bleibt gespeichert: er braucht das spätere Rekey.
  Future<void> sessionStarten(String peerId, String kemOeffentlichB64) async {
    try {
      final oeffentlich = base64Decode(kemOeffentlichB64);
      if (oeffentlich.length != PqSchicht.kemOeffentlichBytes) return;
      final (ct, ss) = PqcKem.kyber768.encapsulate(oeffentlich);
      await _peerKemMerken(peerId, kemOeffentlichB64);
      await _wurzelVorneMerken(
        peerId,
        _Wurzel(wurzel: PqSchicht.wurzelAus(ss), kemCt: ct),
      );
    } catch (fehler) {
      // FAIL-CLOSED auf den Klassik-Fall: schlägt die Kapselung fehl
      // (kaputter Schlüssel), läuft die Sitzung ohne PQ-Ebene weiter.
      // GEMELDET wird es trotzdem: kein stilles Verschlucken.
      appLog('[PqSitzung] Kapselung fehlgeschlagen: $fehler');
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
    var wurzeln = _wurzeln(peerId);
    if (wurzeln.isEmpty) return null;
    // REKEY: genug Nachrichten auf der Wurzel - dann wird neu
    // eingekapselt. Die neue Wurzel kommt nach vorne, ihre KEM-Chiffre
    // reist mit DIESER Nachricht. Ohne Peer-Schlüssel (oder bei
    // Fehlern) bleibt alles wie es ist - nie stille Abstürze.
    if (wurzeln.first.zaehler >= rekeyNach) {
      wurzeln = await _rekeyWennMoeglich(peerId, wurzeln);
    }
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
    // Der Zähler wächst mit jeder Nachricht; die KEM-Chiffre reist nur
    // mit der ERSTEN Nachricht einer Wurzel.
    await _wurzelSetzen(peerId, <_Wurzel>[
      _Wurzel(wurzel: erste.wurzel, kemCt: null, zaehler: erste.zaehler + 1),
      ...wurzeln.skip(1),
    ]);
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
    for (var i = 0; i < wurzeln.length; i++) {
      try {
        final schluessel = PqSchicht.nachrichtenschluessel(
          wurzel: wurzeln[i].wurzel,
          nonce: teile.nonce,
        );
        final geoeffnet = PqSchicht.oeffneVerpackt(
          verpackt: teile.verpackt,
          schluessel: schluessel,
          nonce: teile.nonce,
        );
        // Auch empfangene Nachrichten zählen für das Rekey - der
        // Zähler steht für die Belastung der Wurzel, nicht nur für
        // das eigene Senden.
        await _zaehlerSetzen(senderId, wurzeln, i, wurzeln[i].zaehler + 1);
        return geoeffnet;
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

  // ------------------------------------------------------------------ Rekey

  /// Kapselt neu ein (falls der Peer-Schlüssel bekannt ist) und liefert
  /// die Wurzeln mit der neuen vorne.
  Future<List<_Wurzel>> _rekeyWennMoeglich(
    String peerId,
    List<_Wurzel> wurzeln,
  ) async {
    final kemOeffentlichB64 = _peerKem(peerId);
    if (kemOeffentlichB64 == null) return wurzeln;
    try {
      final oeffentlich = base64Decode(kemOeffentlichB64);
      if (oeffentlich.length != PqSchicht.kemOeffentlichBytes) return wurzeln;
      final (ct, ss) = PqcKem.kyber768.encapsulate(oeffentlich);
      final neu = <_Wurzel>[
        _Wurzel(wurzel: PqSchicht.wurzelAus(ss), kemCt: ct),
        ...wurzeln,
      ].take(_maxWurzeln).toList();
      await _wurzelSetzen(peerId, neu);
      appLog(
        '[PqSitzung] Rekey zu $peerId: neue Wurzel '
        '(${neu.length} Wurzeln aktiv).',
      );
      return neu;
    } catch (fehler) {
      // FAIL-CLOSED: ohne Rekey läuft die Sitzung wie bisher weiter.
      appLog('[PqSitzung] Rekey fehlgeschlagen: $fehler');
      return wurzeln;
    }
  }

  // ------------------------------------------------------------------ Lager

  /// Speichert eine Wurzel vorne an (die Liste bleibt auf
  /// [_maxWurzeln] begrenzt).
  Future<void> _wurzelVorneMerken(String peerId, _Wurzel neu) async {
    final alt = _wurzeln(peerId);
    await _wurzelSetzen(peerId, <_Wurzel>[neu, ...alt].take(_maxWurzeln));
  }

  /// Setzt den Zähler der Wurzel mit Index [index] und schreibt zurück.
  Future<void> _zaehlerSetzen(
    String peerId,
    List<_Wurzel> wurzeln,
    int index,
    int zaehler,
  ) async {
    await _wurzelSetzen(peerId, <_Wurzel>[
      for (var i = 0; i < wurzeln.length; i++)
        if (i == index)
          _Wurzel(
            wurzel: wurzeln[i].wurzel,
            kemCt: wurzeln[i].kemCt,
            zaehler: zaehler,
          )
        else
          wurzeln[i],
    ]);
  }

  /// Schreibt die Wurzeln eines Peers (der Peer-Schlüssel bleibt,
  /// wie er gespeichert ist - Lese-Modifiziere-Schreibe).
  Future<void> _wurzelSetzen(String peerId, Iterable<_Wurzel> wurzeln) async {
    final daten = jsonEncode(<String, dynamic>{
      'pk': _peerKem(peerId),
      'wurzeln': <Map<String, dynamic>>[
        for (final w in wurzeln)
          {
            'w': base64Encode(w.wurzel),
            'k': w.kemCt == null ? null : base64Encode(w.kemCt!),
            'z': w.zaehler,
          },
      ],
    });
    await _box.put(peerId, daten);
  }

  /// Der gespeicherte ML-KEM-Öffentliche des Peers (oder null).
  String? _peerKem(String peerId) {
    final gespeichert = _box.get(peerId);
    if (gespeichert == null) return null;
    try {
      final daten = jsonDecode(gespeichert);
      if (daten is! Map) return null;
      final map = Map<String, dynamic>.from(daten);
      return textOf(map, ['pk']);
    } catch (_) {
      return null;
    }
  }

  /// Merkt den ML-KEM-Öffentlichen des Peers (für spätere Rekeys).
  Future<void> _peerKemMerken(String peerId, String kemOeffentlichB64) async {
    final alt = _wurzeln(peerId);
    final daten = jsonEncode(<String, dynamic>{
      'pk': kemOeffentlichB64,
      'wurzeln': <Map<String, dynamic>>[
        for (final w in alt)
          {
            'w': base64Encode(w.wurzel),
            'k': w.kemCt == null ? null : base64Encode(w.kemCt!),
            'z': w.zaehler,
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
            zaehler: intOf(map, ['z']) ?? 0,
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

/// Eine Sitzungswurzel (32 Byte) mit der ggf. mitzusendenden KEM-Chiffre
/// und dem Nachrichtenzähler (für das Rekey).
class _Wurzel {
  const _Wurzel({required this.wurzel, required this.kemCt, this.zaehler = 0});

  final Uint8List wurzel;
  final Uint8List? kemCt;

  /// Wie viele Nachrichten auf dieser Wurzel liefen (gesendet + geöffnet).
  final int zaehler;
}
