import 'package:flutter/foundation.dart';

/// Die EINZIGE Stelle für interne Diagnose-Ausgaben der App.
///
/// WARUM ES DAS GIBT (Sicherheits-Check): `debugPrint` und `print`
/// schreiben auch in Release-Builds weiter - sichtbar im Systemprotokoll
/// des Geräts für alle mit Zugriff darauf (Ablage per adb, Debugger,
/// Fehlermeldungen fremder Plugins). Solche Ausgaben enthalten
/// Fehlerdetails, Sitzungs- und manchmal Nutzerdaten.
///
/// DESHALB: Alles, was intern protokolliert werden soll, läuft über
/// [appLog]. Im Debug-Betrieb geht die Meldung wie gewohnt an
/// `debugPrint` - Tests können die Ausgabe weiter aufzeichnen, indem sie
/// `debugPrint` gegen eine Aufzeichnung austauschen. In Release-Builds
/// unterbleibt die Ausgabe ersatzlos.
///
/// Für eine bewusste Betriebsmeldung im Release gibt es genau einen
/// dokumentierten Ausweg (`developer.log` in
/// lib/services/auth/passkey_auth.dart) - alles andere gehört hierher
/// oder ins Crash-Journal (lib/services/server/crash_journal.dart).
void appLog(String? nachricht, {int? wrapWidth}) {
  if (appLogStumm) return;
  if (!kDebugMode) return;
  debugPrint(nachricht, wrapWidth: wrapWidth);
}

/// Schalter für Tests: auf `true` gesetzt gibt [appLog] nichts aus.
///
/// DER GRUND: Der Release-Fall (`kDebugMode` == false) lässt sich im
/// Testbetrieb nicht herstellen - die Tests laufen im Debug-Modus. Dieser
/// Schalter bildet dasselbe Verhalten ab ("keine Ausgabe"), damit die
/// Stummschaltung selbst prüfbar bleibt (siehe
/// test/technical/release_log_stumm_test.dart).
@visibleForTesting
bool appLogStumm = false;
