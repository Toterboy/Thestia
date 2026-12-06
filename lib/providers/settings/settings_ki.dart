// Die KI-Zusatzfunktionen (0.11.0).
//
// DER WEG: Der Regler in den Einstellungen schaltet nur die Extras ab
// (Reflexions-Chat, Import eigener lokaler Modelle). Die Sicherheits-KI
// - Video-Verifikation und die lokale Bild-Vorprüfung - ist kein Extra
// und lässt sich hier NICHT abschalten.
//
// Die Datei ist ein eigener Teil, weil die Hauptdatei sonst über der
// Grenze von 1000 Zeilen läge (test/code_datei_groessen_test.dart).
part of 'settings_provider.dart';

/// Die KI-Zusatzfunktionen (Sanctuary, eigene Modelle).
extension KiSettings on SettingsNotifier {
  /// Schaltet die KI-Zusatzfunktionen an oder aus.
  ///
  /// true = Extras an (Standard), false = nur die Sicherheits-KI.
  Future<void> setKiExtrasEnabled(bool an) async {
    // `state` ist geschützt - wie in den anderen Teilen geht es über
    // die zwei Zugänge `stand` und `setzeStand`.
    setzeStand(stand.copyWith(kiExtrasEnabled: an));
    await _persist();
  }
}
