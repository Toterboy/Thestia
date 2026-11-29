// Die Orts- und Bundesland-Auflösung (v0.10.0, nachgezogen am 29.11.2026).
//
// ANLASS (29.11.2026): Die Coverage-Messung zeigte für
// lib/utils/location/geo_names.dart 42 Prozent - und die Datei ist
// sicherheitsrelevant: Sie entscheidet, welcher Ort in einem öffentlich
// sichtbaren Profil steht.
//
// WAS HIER GEPRÜFT WIRD:
//   * es steht das BUNDESLAND im Profil, nicht der Ort (der Grund der
//     ganzen Funktion),
//   * der erste Treffer gewinnt,
//   * leeres Ergebnis -> null (die Einrichtung fragt nach, statt zu raten),
//   * kein Bundesland -> das Land als Rückfall,
//   * ein Fehler des Geocoders -> null (kein Absturz),
//   * describePlace (die alte, nicht mehr genutzte Funktion) bleibt als
//     Dokumentation stehen und liefert im Notfall eine grobe Angabe.
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geocoding_platform_interface/geocoding_platform_interface.dart';

import 'package:thestia/utils/location/geo_names.dart';

/// Der nachgebaute Geocoder.
class _FakeGeocoding extends GeocodingPlatform {
  _FakeGeocoding(this.antwort);

  /// Die Liste der Placemarks (oder der Fehler, der geworfen wird).
  final Object antwort;

  @override
  Future<List<Placemark>> placemarkFromCoordinates(
    double latitude,
    double longitude,
  ) async {
    if (antwort is Exception) throw antwort;
    return antwort as List<Placemark>;
  }

  @override
  Future<List<Location>> locationFromAddress(String address) async =>
      const <Location>[];

  @override
  Future<bool> isPresent() async => true;

  @override
  Future<void> setLocaleIdentifier(String localeIdentifier) async {}
}

void main() {
  /// Setzt den Geocoder (und nimmt ihn danach wieder weg).
  void setzeGeocoder(Object antwort) {
    GeocodingPlatform.instance = _FakeGeocoding(antwort);
  }

  tearDown(() {
    // DER WEG: Der Platform-Ersatz lässt sich nicht auf null zurücksetzen
    // (der Setter prüft das) - deshalb steht am Ende ein leerer Ersatz.
    GeocodingPlatform.instance = _FakeGeocoding(<Placemark>[]);
  });

  group('describeStateFor', () {
    test('nimmt das Bundesland, nicht den Ort', () async {
      setzeGeocoder(<Placemark>[
        const Placemark(
          locality: 'Bremen',
          administrativeArea: 'Bremen',
          country: 'Deutschland',
        ),
      ]);

      final bundesland = await describeStateFor(53.07, 8.8);

      expect(bundesland, 'Bremen');
      expect(
        bundesland,
        isNot(contains('53')),
        reason: 'Es darf kein Koordinatenpaar im Profil stehen.',
      );
    });

    test('der erste Treffer gewinnt', () async {
      setzeGeocoder(<Placemark>[
        const Placemark(administrativeArea: 'Niedersachsen'),
        const Placemark(administrativeArea: 'Hamburg'),
      ]);

      expect(await describeStateFor(53.07, 8.8), 'Niedersachsen');
    });

    test('ohne Treffer kommt null (die Einrichtung fragt nach)', () async {
      setzeGeocoder(<Placemark>[]);

      expect(await describeStateFor(53.07, 8.8), isNull);
    });

    test('ohne Bundesland kommt das Land als Rückfall', () async {
      setzeGeocoder(<Placemark>[
        const Placemark(locality: 'Wien', country: 'Österreich'),
      ]);

      expect(await describeStateFor(48.2, 16.4), 'Österreich');
    });

    test('auch ohne Land kommt null', () async {
      setzeGeocoder(<Placemark>[const Placemark(locality: 'Irgendwo')]);

      expect(await describeStateFor(53.07, 8.8), isNull);
    });

    test('ein Fehler des Geocoders kommt als null zurück', () async {
      setzeGeocoder(Exception('kein Netz'));

      expect(await describeStateFor(53.07, 8.8), isNull);
    });

    test('leere Bundesland-Felder werden übersprungen', () async {
      setzeGeocoder(<Placemark>[
        const Placemark(administrativeArea: '   '),
        const Placemark(administrativeArea: 'Tirol'),
      ]);

      expect(await describeStateFor(47.2, 11.6), 'Tirol');
    });
  });

  group('describePlace (die alte, nicht mehr genutzte Funktion)', () {
    test('liefert Ort und Region', () async {
      setzeGeocoder(<Placemark>[
        const Placemark(
          locality: 'Bremen',
          administrativeArea: 'Bremen',
          country: 'Deutschland',
        ),
      ]);

      expect(await describePlace(53.07, 8.8), 'Bremen, Bremen');
    });

    test('liefert im Notfall eine grobe Region', () async {
      setzeGeocoder(<Placemark>[]);

      expect(await describePlace(53.07, 8.8), contains('53.1 / 8.8'));
    });
  });
}
