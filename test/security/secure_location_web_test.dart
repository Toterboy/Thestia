// Standortdaten auf Web (Sicherheits-Check Punkt 7).
//
// WAS HIER GEPRÜFT WIRD:
//   * im Web-Modus werden Standortkoordinaten NICHT dauerhaft
//     geschrieben (WebStorage des Browsers ist für alle lesbar, die an
//     den Browser kommen),
//   * innerhalb der Sitzung bleibt der Standort verfügbar (die
//     Funktion bleibt nutzbar),
//   * auf Plattformen mit Keystore ändert sich nichts: dort liegen die
//     Werte weiter im Keystore.
//
// Der Web-Modus ist einschaltbar, damit das Verhalten ohne Web-Build
// prüfbar ist ([SecureLocationStorage.webOderTest]).
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/services/profile/secure_location_storage.dart';

import '../support/secure_storage_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    mockKeystore();
  });

  tearDown(() {
    unmockKeystore();
    SecureLocationStorage.webOderTest = null;
    SecureLocationStorage.ersatzSpeicher = null;
  });

  Future<void> speichern() {
    return SecureLocationStorage.instance.save(
      latitude: '48.1374',
      longitude: '11.5755',
      timestamp: '1766000000',
      accuracy: '5',
    );
  }

  group('auf Web', () {
    test('wird nichts dauerhaft geschrieben', () async {
      SecureLocationStorage.webOderTest = true;

      await speichern();

      expect(
        keystoreInhalt,
        isEmpty,
        reason:
            'Der WebStorage des Browsers ist kein sicherer Ort - '
            'Standortkoordinaten dürfen dort nicht liegenbleiben.',
      );
    });

    test('bleibt der Standort für die Sitzung verfügbar', () async {
      SecureLocationStorage.webOderTest = true;

      await speichern();
      final daten = await SecureLocationStorage.instance.readAll();

      expect(daten?['latitude'], '48.1374');
      expect(daten?['longitude'], '11.5755');
      expect(
        await SecureLocationStorage.instance.hasLocation(),
        isTrue,
        reason: 'Die Funktion muss weiter nutzbar bleiben.',
      );
    });

    test('löscht clear auch den Sitzungsspeicher', () async {
      SecureLocationStorage.webOderTest = true;

      await speichern();
      await SecureLocationStorage.instance.clear();

      expect(await SecureLocationStorage.instance.readAll(), isNull);
      expect(await SecureLocationStorage.instance.hasLocation(), isFalse);
    });
  });

  group('mit Keystore (mobil)', () {
    test('bleibt der Speicherweg wie er ist', () async {
      SecureLocationStorage.webOderTest = false;

      await speichern();

      expect(
        keystoreInhalt,
        isNotEmpty,
        reason:
            'Auf Android und iOS liegen die Werte weiter im Keystore - '
            'die Härtung betrifft nur Plattformen ohne Keystore.',
      );
      final daten = await SecureLocationStorage.instance.readAll();
      expect(daten?['latitude'], '48.1374');
    });
  });
}
