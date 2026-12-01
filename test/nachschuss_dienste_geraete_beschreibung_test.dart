// Die lesbare Gerätebeschreibung ("Android (SDK 34)", "Windows").
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/server/device_session_service.dart die Rückgabe der
// Beschreibung offen (Zeile 121) - der Text stand in der Liste
// "Angemeldete Geräte", war aber selbst nie durchlaufen.
//
// DER GRUND: Diese Zeile ist das, was der Nutzer in der Geräteliste
// liest. Ein Text wie "Gerät" (der Fallback des catch-Blocks) würde
// bedeuten, dass das Auslesen gescheitert ist - auf einem normalen
// Rechner darf das nie passieren.
//
// DER WEG: Der Text hängt am Betriebssystem des HOSTS - der Test prüft
// deshalb gegen `dart:io Platform` und nicht gegen einen festen String
// (dann läuft er auf Windows, Linux und macOS gleich).
//
// WAS HIER GEPRÜFT WIRD:
//   * die Beschreibung nennt das Betriebssystem dieses Rechners,
//   * sie ist kein Fallback-Text und bleibt bei zwei Aufrufen gleich.
//
// NICHT ABDECKBAR HIER: die Zweige für 'linux' im Auswahl-Switch und
// für Android/iOS (`Platform.isAndroid`/`isIOS`) - sie laufen nur auf
// dem entsprechenden Betriebssystem bzw. auf dem echten Gerät.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/services/server/device_session_service.dart';

void main() {
  /// Die lesbare Form des Betriebssystems - dieselbe Zuordnung, die der
  /// Dienst benutzt (hier bewusst selbst aufgeschrieben, damit der Test
  /// die Erwartung unabhängig formuliert).
  const osLabels = <String, String>{
    'windows': 'Windows',
    'linux': 'Linux',
    'macos': 'macOS',
    'android': 'Android',
    'ios': 'iOS',
  };

  group('Die Beschreibung des Geräts', () {
    test('nennt das Betriebssystem dieses Rechners', () {
      final beschreibung = DeviceSessionService.describeDevice();
      final erwartet =
          osLabels[Platform.operatingSystem] ?? Platform.operatingSystem;

      expect(
        beschreibung.toLowerCase(),
        contains(erwartet.toLowerCase()),
        reason:
            'Der Nutzer soll in der Geräteliste lesen können, WO er '
            'eingeloggt ist - "$beschreibung" nennt das Betriebssystem '
            'dieses Rechners nicht.',
      );
      expect(
        beschreibung,
        isNot('Gerät'),
        reason:
            'Der Fallback "Gerät" steht nur, wenn das Auslesen scheitert - '
            'ein normaler Aufruf muss eine konkrete Beschreibung liefern.',
      );
    });

    test('zwei Aufrufe liefern denselben Text', () {
      final erste = DeviceSessionService.describeDevice();
      final zweite = DeviceSessionService.describeDevice();

      expect(
        zweite,
        erste,
        reason:
            'Die Beschreibung wird beim Registrieren und beim Neuladen der '
            'Liste abgefragt - ein wackelnder Text würde zwei Zeilen des '
            'selben Geräts als verschiedene ausweisen.',
      );
    });

    test('die Beschreibung enthält keine leeren Bestandteile', () {
      final beschreibung = DeviceSessionService.describeDevice();

      expect(beschreibung.trim(), isNotEmpty);
      expect(
        beschreibung.contains('  '),
        isFalse,
        reason:
            'Ein doppelter Leerraum entsteht, wenn eine Versionnummer '
            'fehlt - der Text steht so wie er ist in der Liste.',
      );
    });
  });
}
