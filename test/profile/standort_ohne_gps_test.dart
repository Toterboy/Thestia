// Standort speichern OHNE dauerhaftes GPS (07.12.2026).
//
// BETREIBERBEFUND: "Standort kann nicht richtig gespeichert werden.
// Speicherung sinnvoll, wenn GPS nicht dauerhaft aktiv."
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne frischen Fix zählt die zuletzt bekannte Position,
//   * der frische Fix hat Vorrang,
//   * ohne beides kommt null (und der Aufrufer meldet das),
//   * auch die Rückfallebene landet auf dem 5-km-Raster.
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

import 'package:thestia/services/profile/location_verification_service.dart';

/// Der Dienst im Test: die Plugin-Abgänge sind ersetzt.
class _Dienst extends LocationVerificationService {
  _Dienst({this.frisch, this.bekannt});

  final Position? frisch;
  final Position? bekannt;

  @override
  Future<bool> hasLocationPermission() async => true;

  @override
  Future<Position?> frischerFix() async => frisch;

  @override
  Future<Position?> letzterStand() async => bekannt;
}

/// Eine Position zum Testen.
Position _position() => Position(
  latitude: 53.5511,
  longitude: 9.9937,
  timestamp: DateTime(2026, 12, 7),
  accuracy: 5,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

void main() {
  test('ohne frischen Fix zählt der letzte bekannte Stand', () async {
    final dienst = _Dienst(bekannt: _position());

    final stand = await dienst.getCurrentLocation();

    expect(
      stand,
      isNotNull,
      reason:
          'Ohne Dauer-GPS muss das Speichern '
          'trotzdem möglich sein.',
    );
    // Auch die Rückfallebene landet auf dem 5-km-Raster.
    final erwartet = LocationVerificationService.aufRaster(_position());
    expect(stand!.latitude, erwartet.latitude);
    expect(stand.longitude, erwartet.longitude);
  });

  test('der frische Fix hat Vorrang', () async {
    final frisch = Position(
      latitude: 48.1374,
      longitude: 11.5755,
      timestamp: DateTime(2026, 12, 7),
      accuracy: 8,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
    final dienst = _Dienst(frisch: frisch, bekannt: _position());

    final stand = await dienst.getCurrentLocation();

    final erwartet = LocationVerificationService.aufRaster(frisch);
    expect(stand!.latitude, erwartet.latitude);
    expect(stand.longitude, erwartet.longitude);
  });

  test('ohne beides kommt null zurück', () async {
    final dienst = _Dienst();

    expect(await dienst.getCurrentLocation(), isNull);
  });
}
