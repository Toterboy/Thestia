// Das Biometrie-Entsperren (Nutzerwunsch 15.12.2026): "Beim Anmelden
// direkt Fingerabdruck möglich?"
//
// DER WEG: Die App zeigt beim Öffnen den System-Dialog des Geräts
// (Fingerabdruck, Face ID - und wo beides fehlt, den Geräte-Code).
// Das ist ein APP-ENTSPERREN, kein zweites Login: die Session bleibt
// wie sie ist, nur der Zugriff auf die Oberfläche wird bis zur
// Bestätigung zurückgehalten.
//
// DIE GRENZE (ehrlich benannt): Der Schutz ist ein Tor in der App,
// kein Hardware-Schloss. Die Schlüssel im Keystore sind NICHT an eine
// Nutzer-Bestätigung gebunden (flutter_secure_storage kann das nicht) -
// wer Code auf dem Gerät ausführt, kommt auch ohne Fingerabdruck an
// sie. Der Schutz gilt gegen "jemand hat dein entsperrtes Handy in der
// Hand", nicht gegen Malware.
import 'package:local_auth/local_auth.dart';

/// Die Biometrie des Geräts (Fingerabdruck, Face ID, Geräte-Code).
class Biometrie {
  Biometrie._();

  /// Die Anbindung an das System (im Test ersetzt).
  static LocalAuthentication anbindung = LocalAuthentication();

  /// Kann dieses Gerät überhaupt entsperren (Biometrie ODER
  /// Geräte-Code)?
  ///
  /// DER WEG: `isDeviceSupported` deckt beides ab - ein Gerät ohne
  /// Fingerabdruck, aber mit PIN, soll die App trotzdem entsperren
  /// können. Wer nichts davon hat, bekommt den Schalter gar nicht
  /// erst angeboten.
  static Future<bool> verfuegbar() async {
    try {
      return await anbindung.isDeviceSupported();
    } on Exception {
      // Der Fehlerkanal darf selbst nichts auslösen: ohne klare
      // Antwort gilt "nicht verfügbar" (der Schalter bleibt aus).
      return false;
    }
  }

  /// Zeigt den System-Dialog und gibt zurück, ob entsperrt wurde.
  ///
  /// [grund] ist der Text im System-Dialog (vom Aufrufer lokalisiert).
  static Future<bool> entsperren(String grund) async {
    try {
      return await anbindung.authenticate(
        localizedReason: grund,
        // Auch den Geräte-Code zulassen: nicht jedes Gerät hat
        // Biometrie, und eine Sperre ohne Ausweg wäre eine Falle.
        biometricOnly: false,
        // Der Dialog soll beim Hintergrundwechsel nicht verschwinden.
        persistAcrossBackgrounding: true,
      );
    } on Exception {
      return false;
    }
  }
}
