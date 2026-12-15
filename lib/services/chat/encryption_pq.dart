// Der Teil 'PQ-Signatur' des EncryptionService.
//
// DER WEG: encryption_service.dart war über der Grenze von 1000
// Zeilen (test/code_datei_groessen_test.dart). Die Bindung des
// ML-KEM-Schlüssels an die Identität (PQXDH-Prinzip, 15.12.2026) ist
// ein eigenes Thema - die Logik liegt hier als Funktionen, die Klasse
// hält dünne Aufrufe, die darauf delegieren.
//
// WARUM FUNKTIONEN UND KEINE EXTENSION (wie im Backup-Teil):
// Extensions dispatchen statisch - Instanz-Methoden bleiben virtuell
// und die Attrappen der Tests wirken wieder.
//
// Imports hat diese Datei bewusst keine (part-Dateien erben sie von
// der Hauptbibliothek).

part of 'encryption_service.dart';

/// Signiert den ML-KEM-Öffentlichen mit dem privaten Identity-Key.
///
/// Das Ergebnis reist als `pqKemSig` mit dem PreKey-Bundle; die
/// Gegenseite prüft es mit [pqSignaturStatus], bevor die PQ-Ebene
/// startet. Die Nachricht dazu definiert PqSchicht.signaturNachricht
/// (mit Domänen-Trennzeichen, damit die Signatur nie mit der des
/// klassischen Signed-PreKey verwechselt werden kann).
Uint8List pqSignaturErzeugen(
  ECPrivateKey identitaetGeheim,
  Uint8List kemOeffentlich,
) {
  return Curve.calculateSignature(
    identitaetGeheim,
    PqSchicht.signaturNachricht(kemOeffentlich),
  );
}

/// Prüft die Signatur des Identity-Keys über den ML-KEM-Öffentlichen.
///
/// Liefert den Status: gültig (die PQ-Ebene darf starten), fehlt
/// (alter Client ohne Signatur) oder ungültig (die Signatur passt
/// nicht - entweder getauschter Schlüssel oder kaputte Daten).
/// Beide letzteren Fälle sind fail-closed: die PQ-Ebene startet
/// nicht. Die Werte selbst stehen als Maschinen-Strings im Code.
String pqSignaturStatus(
  IdentityKey identitaet,
  String kemOeffentlichB64,
  String? signaturB64,
) {
  if (signaturB64 == null || signaturB64.isEmpty) return 'fehlt';
  try {
    final kemOeffentlich = base64Decode(kemOeffentlichB64);
    if (kemOeffentlich.length != PqSchicht.kemOeffentlichBytes) {
      return 'ungueltig';
    }
    final signatur = base64Decode(signaturB64);
    final gueltig = Curve.verifySignature(
      identitaet.publicKey,
      PqSchicht.signaturNachricht(kemOeffentlich),
      signatur,
    );
    return gueltig ? 'gueltig' : 'ungueltig';
  } catch (fehler) {
    debugPrint(
      '[EncryptionService] PQ-Signaturprüfung fehlgeschlagen: $fehler',
    );
    return 'ungueltig';
  }
}
