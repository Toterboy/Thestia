import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:pointycastle/export.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Verschlüsselte Audio-Dateien: schreiben, öffnen, löschen.
///
/// DER WEG (BEFUND der Sicherheits-Liste, 15.12.2026): Sprachnachrichten
/// lagen als KLARTEXT im Temp-Ordner - von der Ankunft bis zur ersten
/// Wiedergabe (M-17 löscht sie danach). Wer das Dateisystem ausliest
/// (Forensik, Backup-Extrakt, Malware mit Dateizugriff), bekam die
/// Nachricht.
///
/// Jetzt: Die Datei liegt VERSCHLÜSSELT (AES-256-GCM) auf der Platte.
/// Der Schlüssel dazu lebt nur im Speicher der App (pro Datei zufällig,
/// [Random.secure()]) - ein ausgeliesenes Dateisystem zeigt Chiffre
/// ohne Schlüssel. Der Klartext entsteht NUR kurz zur Wiedergabe in
/// einer eigenen Temp-Datei und wird danach gelöscht (M-17 bleibt).
///
/// DIE GRENZE (ehrlich): Dateien, die gerade ABGESPIELT werden, sind
/// Klartext - ein Player braucht eine lesbare Datei. Und wer den
/// Speicher der App auslesen kann, hat auch die Schlüssel. Das ist
/// Schutz für den RUHEZUSTAND auf der Platte, nicht gegen eine
/// kompromittierte App selbst.
///
/// WARUM EIN SITZUNGS-SCHLÜSSEL: Die Dateien überleben keinen
/// Neustart (der Aufräum-Lauf löscht sie, siehe temp_cleanup.dart) -
/// ein Schlüssel im Speicher reicht damit genau so lange wie die
/// Datei. Kein Schlüsselmaterial auf der Platte, kein Schlüssel-
/// Management für den Nutzer.
///
/// WARUM SYNCHRONE DATEI-ARBEIT: Die Dateien sind klein (wenige MB),
/// und nur so läuft die Entschlüsselung auch in den Widget-Tests
/// (dort ist die echte Ereignisschleife angehalten - asynchrone
/// Datei-IO würde dort hängenbleiben, live gesehen).
class SichereAudiodatei {
  SichereAudiodatei._();

  /// Die Datei-Schlüssel dieser Sitzung (Dateiname -> 32 Byte).
  static final Map<String, Uint8List> _schluessel = <String, Uint8List>{};

  /// AES-GCM-IV-Länge (12 = 96 Bit, NIST-empfohlen).
  static const int _ivLength = 12;

  /// GCM-Tag-Länge in Bit (128 = 16 Bytes, Standard).
  static const int _tagLengthBits = 128;

  /// Schreibt [daten] VERSCHLÜSSELT nach [pfad] (Endung `.enc`).
  ///
  /// Der Schlüssel bleibt im Speicher - ohne ihn ist die Datei
  /// unlesbar (genau das ist der Schutz).
  static Future<void> schreiben(String pfad, Uint8List daten) async {
    final schluessel = _zufallsSchluessel();
    final iv = _zufallsBytes(_ivLength);
    final gcm = GCMBlockCipher(AESEngine())
      ..init(
        true,
        AEADParameters(
          KeyParameter(schluessel),
          _tagLengthBits,
          iv,
          Uint8List(0),
        ),
      );
    final chiffre = gcm.process(daten);
    final combined = Uint8List(iv.length + chiffre.length)
      ..setAll(0, iv)
      ..setAll(iv.length, chiffre);
    File(pfad).writeAsBytesSync(combined, flush: true);
    _schluessel[_name(pfad)] = schluessel;
  }

  /// Entschlüsselt [pfad] in eine KLARTEXT-Temp-Datei für den Player.
  ///
  /// Die Klartext-Datei muss nach der Wiedergabe gelöscht werden (M-17)
  /// - das übernimmt der Aufrufer, der Aufräum-Lauf fängt Reste ab.
  /// Liefert `null`, wenn die Datei unlesbar ist (kein Schlüssel,
  /// Manipulation) - dann zeigt der Aufrufer seinen verständlichen
  /// Hinweis statt eines Roh-Fehlers.
  static Future<String?> entpacken(String pfad) async {
    try {
      final name = _name(pfad);
      final schluessel = _schluessel[name];
      if (schluessel == null) return null;
      final combined = File(pfad).readAsBytesSync();
      if (combined.length <= _ivLength + _tagLengthBits ~/ 8) return null;
      final iv = Uint8List.sublistView(combined, 0, _ivLength);
      final chiffre = Uint8List.sublistView(combined, _ivLength);
      final gcm = GCMBlockCipher(AESEngine())
        ..init(
          false,
          AEADParameters(
            KeyParameter(schluessel),
            _tagLengthBits,
            iv,
            Uint8List(0),
          ),
        );
      final klartext = gcm.process(chiffre);
      // Die Klartext-Datei trägt ein eigenes Präfix: der Aufräum-Lauf
      // (temp_cleanup.dart) findet sie auch nach einem Absturz.
      final ziel = File(
        '${Directory.systemTemp.path}/thestia_play_'
        '${DateTime.now().microsecondsSinceEpoch}.m4a',
      );
      ziel.writeAsBytesSync(klartext, flush: true);
      return ziel.path;
    } catch (e) {
      appLog('[SichereAudiodatei] Entschlüsseln fehlgeschlagen: $e');
      return null;
    }
  }

  /// Löscht die verschlüsselte Datei und ihren Schlüssel.
  static Future<void> loeschen(String pfad) async {
    _schluessel.remove(_name(pfad));
    await bestEffortDelete(pfad);
  }

  /// Löscht eine KLARTEXT-Wiedergabe-Datei (nach dem Abspielen).
  static Future<void> loescheKlartext(String? pfad) async {
    if (pfad == null) return;
    await bestEffortDelete(pfad);
  }

  /// Löscht eine Datei, Fehler schlucken (Aufräumen darf nie werfen).
  static Future<void> bestEffortDelete(String pfad) async {
    try {
      final datei = File(pfad);
      if (datei.existsSync()) datei.deleteSync();
    } catch (e) {
      appLog('[SichereAudiodatei] Löschen fehlgeschlagen: $e');
    }
  }

  /// Der Dateiname ohne Pfad (der Schlüssel hängt an ihm).
  static String _name(String pfad) =>
      pfad.replaceAll('\\', '/').split('/').last;

  static Uint8List _zufallsSchluessel() => _zufallsBytes(32);

  static Uint8List _zufallsBytes(int laenge) {
    final zufall = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(laenge, (_) => zufall.nextInt(256)),
    );
  }
}
