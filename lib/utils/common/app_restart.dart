// Der App-Neustart (Nutzerwunsch 15.12.2026: "und dann die App wenn
// nötig neugestartet werden").
//
// DER WEG: Manche Sicherheits-Updates ändern Dinge, die erst beim
// Neuaufbau der App greifen (z. B. die Protokoll-Generation). Die App
// startet dann SELBST neu - über einen kleinen Plattform-Kanal
// ("thestia/app"), der die Activity mit dem Launcher-Intent neu
// aufsetzt. Auf allen anderen Plattformen ist das ein No-Op (dort
// genügt das Anwenden im laufenden Betrieb).
import 'package:flutter/services.dart';

/// Der Neustart der App.
class AppRestart {
  AppRestart._();

  static const MethodChannel _kanal = MethodChannel('thestia/app');

  /// Startet die App neu. Kehrt zurück, wenn der Neustart eingeleitet
  /// ist (auf Plattformen ohne Kanal passiert nichts).
  static Future<void> neuStarten() async {
    try {
      await _kanal.invokeMethod<void>('restart');
    } on MissingPluginException {
      // Desktop/Web im Test: dort gibt es den Kanal nicht - das
      // Anwenden der Konfiguration allein genügt.
    } on PlatformException {
      // Der Fehlerkanal darf selbst nichts auslösen: der Nutzer kann
      // die App auch selbst neu starten.
    }
  }
}
