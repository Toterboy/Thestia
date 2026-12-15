import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Hardware-gebundener Schlüssel (AndroidKeyStore) für die
/// App-Entsperren-Bindung (Sicherheits-Checkliste, Punkt 3).
///
/// DER BEFUND (15.12.2026): Der Hive-Master-Schlüssel lag im
/// Keystore, aber ohne HARDWARE-Bindung und ohne Biometrie-Zwang -
/// ein Auslesen des Keystore-Schlüssels (Root, Forensik) öffnete
/// alle lokalen Boxen. Die Checkliste nannte das als offene Grenze
/// ("bräuchte native Arbeit").
///
/// DER WEG: Die App legt in AndroidKeyStore einen AES-256-Schlüssel
/// an (StrongBox wenn vorhanden, sonst TEE). Er ist an die
/// NUTZER-AUTHENTIFIZIERUNG gebunden (Biometrie oder Geräte-Code,
/// pro Nutzung): ohne den physischen Nutzer lässt sich der
/// Master-Schlüssel NICHT entpacken - auch nicht mit Root. Das
/// Ein-/Auswickeln übernimmt die native Seite
/// (HardwareKeystore.kt, BiometricPrompt mit CryptoObject).
///
/// DIE GRENZEN (ehrlich):
///   * iOS kennt diesen Mechanismus nicht (die Keychain ist am
///     Geräte-Passcode geschützt, eine Secure-Enclave-Bindung gibt
///     es für beliebige Daten dort nicht) - dort bleibt alles wie es
///     ist.
///   * Der Schutz gilt für den RUHEZUSTAND. Solange die App LÄUFT
///     und entsperrt ist, liegt der Master-Schlüssel im RAM.
///   * Wird der Geräte-Code entfernt oder die Biometrie ungültig
///     (nicht: neu eingerichtet - das fängt
///     setInvalidatedByBiometricEnrollment(false) ab), ist der
///     Schlüssel verloren. VOR dem Einschalten gehört ein
///     Identitäts-Backup dazu (Einstellungen -> Backup).
///
/// WARUM PRO NUTZUNG UND NICHT MIT GÜLTIGKEIT: Eine
/// Gültigkeitsdauer würde die Abfrage zwar angenehmer machen, aber
/// genau das Tor wieder öffnen (im Fenster danach reicht das Auslesen
/// ohne Nutzer). Pro Nutzung heißt: jeder Entpackvorgang braucht den
/// Nutzer - der Schutz ist damit genau so groß wie die Anzeige der
/// App-Entsperren-Einstellung vermuten lässt.
abstract class HardwareKeystore {
  /// Ist die Plattform fähig (Android mit KeyStore)?
  Future<bool> istVerfuegbar();

  /// Ist der Schlüssel wirklich hardware-gebunden (StrongBox/TEE)?
  ///
  /// False, wenn die Plattform ausweichen musste (z. B. Emulator) -
  /// dann gilt der Schutz NICHT und das wird dem Nutzer/Protokoll
  /// nicht verschwiegen.
  Future<bool> istHardwareGebunden();

  /// Wickelt [klartext] in den hardware-gebundenen Schlüssel ein.
  ///
  /// Liefert den Blob (base64) oder null, wenn das nicht klappt
  /// (Nutzer abgebrochen, keine Fähigkeit). Der Schlüssel wird beim
  /// ersten Mal angelegt (fragt dabei den Nutzer).
  Future<String?> einwickeln(Uint8List klartext);

  /// Entpackt einen Blob aus [einwickeln] zurück zum Klartext.
  ///
  /// Liefert null, wenn der Nutzer die Abfrage abbricht oder der
  /// Schlüssel verloren ist - der Aufrufer entscheidet dann
  /// FAIL-CLOSED (nie still weitermachen).
  Future<Uint8List?> auswickeln(String blob);

  /// Löscht den hardware-gebundenen Schlüssel endgültig.
  Future<void> schluesselLoeschen();
}

/// Die Plattform-Implementierung über einen Methoden-Kanal
/// (android/app/.../HardwareKeystore.kt).
class MethodChannelHardwareKeystore implements HardwareKeystore {
  MethodChannelHardwareKeystore([MethodChannel? kanal])
    : _kanal = kanal ?? const MethodChannel('thestia/hardware_keystore');

  final MethodChannel _kanal;

  @override
  Future<bool> istVerfuegbar() async {
    try {
      return await _kanal.invokeMethod<bool>('verfuegbar') ?? false;
    } on PlatformException catch (fehler) {
      debugPrint('[HardwareKeystore] Verfügbarkeit ungeklärt: $fehler');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> istHardwareGebunden() async {
    try {
      return await _kanal.invokeMethod<bool>('hardwareGebunden') ?? false;
    } on PlatformException catch (fehler) {
      debugPrint('[HardwareKeystore] Bindung ungeklärt: $fehler');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<String?> einwickeln(Uint8List klartext) async {
    try {
      return await _kanal.invokeMethod<String>('einwickeln', <String, dynamic>{
        'daten': base64Encode(klartext),
      });
    } on PlatformException catch (fehler) {
      // Abbruch des Nutzers und echte Fehler kommen beide hier an -
      // beide sind "kein Eintrag" (fail-closed beim Aufrufer).
      debugPrint('[HardwareKeystore] Einwickeln fehlgeschlagen: $fehler');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<Uint8List?> auswickeln(String blob) async {
    try {
      final b64 = await _kanal.invokeMethod<String>(
        'auswickeln',
        <String, dynamic>{'blob': blob},
      );
      return b64 == null ? null : base64Decode(b64);
    } on PlatformException catch (fehler) {
      debugPrint('[HardwareKeystore] Auswickeln fehlgeschlagen: $fehler');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> schluesselLoeschen() async {
    try {
      await _kanal.invokeMethod<void>('loeschen');
    } on PlatformException catch (fehler) {
      debugPrint('[HardwareKeystore] Löschen fehlgeschlagen: $fehler');
    } on MissingPluginException {
      // Nichts zu tun - ohne Plugin gibt es auch keinen Schlüssel.
    }
  }
}
