// Tests für die Pendler-Dämpfung (Punkt 2 der Härtung "Transit-Schutz").
//
// DER BEFUND: Wer jeden Tag denselben Zug nimmt, wurde jeden Tag
// erneut gefunden und gematcht. Nach einer Begegnung, einem Funken
// oder einer Kühlung mit Person X soll X bis Mitternacht nicht mehr
// AUTOMATISCH wiedergefunden werden - bewusstes erneutes Liken bleibt
// möglich.
//
// WAS HIER GEMESSEN WIRD:
//   * Merken und Prüfen am selben Tag,
//   * die MITTERNACHT-GRENZE: kurz vor 00:00 gemerkt, kurz nach 00:00
//     ist alles frei (sauberer Neustart am nächsten Tag),
//   * die Beständigkeit über einen Neustart der Instanz (Speicher),
//   * Robustheit gegen kaputte Einträge.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/transit/transit_pendler_daempfung.dart';

class _Speicher implements LocalStorage {
  final Map<String, String> inhalt = <String, String>{};

  @override
  Future<String?> getString(String key) async => inhalt[key];

  @override
  Future<bool?> getBool(String key) async => null;

  @override
  Future<int?> getInt(String key) async => null;

  @override
  Future<void> saveString(String key, String value) async {
    inhalt[key] = value;
  }

  @override
  Future<void> saveBool(String key, bool value) async {}

  @override
  Future<void> saveInt(String key, int value) async {}

  @override
  Future<void> remove(String key) async {
    inhalt.remove(key);
  }
}

void main() {
  late _Speicher speicher;
  late DateTime jetzt;

  TransitPendlerDaempfung daempfung() {
    return TransitPendlerDaempfung(storage: speicher, uhr: () => jetzt);
  }

  setUp(() {
    speicher = _Speicher();
    jetzt = DateTime(2026, 5, 1, 8);
  });

  group('Die Tages-Merker-Liste', () {
    test('heute gemerkt wird heute gedämpft', () {
      final d = daempfung();
      expect(d.istGedaempft('person-x'), isFalse);

      d.merkeHeute('person-x');

      expect(d.istGedaempft('person-x'), isTrue);
      expect(d.istGedaempft('person-y'), isFalse);
      expect(d.gedaempfteIds(), {'person-x'});
    });

    test('nochmal merken ändert nichts', () {
      final d = daempfung();
      d.merkeHeute('person-x');
      d.merkeHeute('person-x');
      d.merkeHeute('');
      expect(d.gedaempfteIds(), {'person-x'});
    });

    test('MITTERNACHT: am nächsten Tag ist alles frei', () {
      final d = daempfung();
      // Kurz vor Mitternacht gemerkt ...
      jetzt = DateTime(2026, 5, 1, 23, 59);
      d.merkeHeute('person-x');
      expect(d.istGedaempft('person-x'), isTrue);

      // ... eine Minute nach Mitternacht gilt: kein automatisches
      // Aussperren mehr - der Pendler-Zug fährt neu.
      jetzt = DateTime(2026, 5, 2, 0, 1);
      expect(d.istGedaempft('person-x'), isFalse);
      expect(d.gedaempfteIds(), isEmpty);

      // Und gemerkt werden kann sofort wieder.
      d.merkeHeute('person-x');
      expect(d.istGedaempft('person-x'), isTrue);
    });

    test('die Liste verfällt auch ohne Zugriff über Nacht', () {
      final d = daempfung();
      d.merkeHeute('person-x');
      // Der Tag wechselt, ohne dass jemand prüft ...
      jetzt = DateTime(2026, 5, 3, 9);
      // ... der erste Zugriff räumt auf.
      expect(d.gedaempfteIds(), isEmpty);
    });

    test('überlebt einen Neustart der Instanz (Speicher)', () async {
      final d = daempfung();
      d.merkeHeute('person-x');
      // Die Speicherung läuft im Hintergrund (best-effort) - abwarten.
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final neu = daempfung();
      await neu.laden();
      expect(neu.istGedaempft('person-x'), isTrue);
    });

    test('ein Wechsel des Tages bleibt auch nach dem Laden korrekt', () async {
      final d = daempfung();
      d.merkeHeute('person-x');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      jetzt = DateTime(2026, 5, 2, 9);
      final neu = daempfung();
      await neu.laden();
      expect(neu.istGedaempft('person-x'), isFalse);
    });

    test('kaputte Einträge werden übersprungen, der Rest lädt', () async {
      speicher.inhalt['transit_pendler_daempfung'] = 'gar kein JSON';
      var d = daempfung();
      await d.laden();
      expect(d.gedaempfteIds(), isEmpty);

      speicher.inhalt['transit_pendler_daempfung'] = jsonEncode(
        <String, dynamic>{
          'person-x': '2026-05-01',
          'person-y': 42,
          'person-z': '2026-05-01',
        },
      );
      d = daempfung();
      await d.laden();
      expect(d.gedaempfteIds(), {'person-x', 'person-z'});
    });

    test('zuruecksetzen leert alles', () async {
      final d = daempfung();
      d.merkeHeute('person-x');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await d.zuruecksetzen();
      expect(d.gedaempfteIds(), isEmpty);
      expect(speicher.inhalt.containsKey('transit_pendler_daempfung'), isFalse);
    });
  });
}
