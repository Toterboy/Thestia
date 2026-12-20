// Der Begegnungs-Cache von Transit Spark (Tokens + Zeitfenster).
//
// ANLASS (20.12.2026, Funktions-Inventar): freshTokens() - die Liste,
// die beim Funken ("Blicke getauscht") an den Server geht - lieferte
// das FALSCHE Zeitfenster: alle noch sichtbaren Einträge (2 Stunden)
// statt der frischen (45 Minuten). Die Anzeige zählte 45 Minuten, der
// Signal-Versand schickte bis zu zwei Stunden alte Begegnungen mit.
// Und die Persistenz war komplett ungetestet - ein kaputter Eintrag
// verwarf dabei die GANZE gespeicherte Liste.
//
// WAS HIER GEPRÜFT WIRD:
//   * freshTokens liefert nur frische Tokens (45-Minuten-Fenster),
//   * die Sichtbarkeit (2 Stunden) bleibt davon unberührt,
//   * persist/load ist ein sauberer Roundtrip,
//   * kaputte Einträge werden einzeln übersprungen, nicht alle,
//   * clear räumt Cache UND Speicher ab.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/models/transit/transit_models.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/transit/transit_encounter_service.dart';

/// Der Speicher im RAM.
class _Speicher implements LocalStorage {
  final Map<String, String> _daten = <String, String>{};

  @override
  Future<void> saveString(String key, String value) async =>
      _daten[key] = value;

  @override
  Future<String?> getString(String key) async => _daten[key];

  @override
  Future<void> saveBool(String key, bool value) async =>
      _daten[key] = value.toString();

  @override
  Future<bool?> getBool(String key) async =>
      _daten[key] == null ? null : _daten[key] == 'true';

  @override
  Future<void> remove(String key) async => _daten.remove(key);

  @override
  Future<void> saveInt(String key, int value) async =>
      _daten[key] = value.toString();

  @override
  Future<int?> getInt(String key) async =>
      _daten[key] == null ? null : int.tryParse(_daten[key]!);
}

void main() {
  /// Ein Token aus lauter 'a' - gültig, aber vorhersagbar.
  String token(String zeichen) => zeichen * TransitEncounterService.tokenLaenge;

  /// Schreibt Einträge mit frei wählbarem Alter in den Speicher.
  Future<void> seedSpeicher(
    _Speicher speicher,
    List<(String, Duration)> eintraege,
  ) async {
    final liste = [
      for (final (t, alter) in eintraege)
        {'t': t, 'at': DateTime.now().subtract(alter).toIso8601String()},
    ];
    await speicher.saveString('transit_encounters', jsonEncode(liste));
  }

  group('Das Zeitfenster', () {
    test('freshTokens liefert nur die frischen Begegnungen', () async {
      final speicher = _Speicher();
      await seedSpeicher(speicher, [
        (token('a'), const Duration(minutes: 5)), // frisch
        (token('b'), const Duration(minutes: 44)), // noch frisch
        (token('c'), const Duration(minutes: 46)), // zu alt fuer den Versand
        (token('d'), const Duration(hours: 1)), // nur noch sichtbar
      ]);
      final cache = TransitEncounterService(speicher);
      await cache.load();

      final frisch = cache.freshTokens();
      expect(
        frisch,
        containsAll(<String>[token('a'), token('b')]),
        reason: 'Frische Begegnungen gehoeren in die Signal-Liste.',
      );
      expect(
        frisch,
        isNot(contains(token('c'))),
        reason:
            'BEFUND 20.12.2026: 46 Minuten alte Tokens duerfen NICHT mehr '
            'mitgesendet werden - das Fenster ist 45 Minuten.',
      );
      expect(
        frisch,
        isNot(contains(token('d'))),
        reason: 'Die 2-Stunden-Sichtbarkeit ist kein Versand-Fenster.',
      );
      // Die Sichtbarkeit bleibt davon unberührt: c ist mit 46 Minuten
      // nicht mehr funkenfaehig, aber noch sichtbar (2 Stunden).
      expect(
        cache.softList(),
        hasLength(4),
        reason: 'Alle vier bleiben sichtbar.',
      );
      expect(cache.freshCount, 2, reason: 'Gezaehlt werden nur die frischen.');
    });

    test('freshTokens ist auf 100 Eintraege begrenzt', () async {
      final cache = TransitEncounterService(_Speicher());
      for (var i = 0; i < 120; i++) {
        cache.recordEncounter(TransitEncounterService.generateToken());
      }
      expect(cache.freshTokens(), hasLength(100));
    });
  });

  group('Die Persistenz', () {
    test('persist und laden ist ein Roundtrip', () async {
      final speicher = _Speicher();
      final cache = TransitEncounterService(speicher);
      cache.recordEncounter(token('a'));
      cache.recordEncounter(token('b'));
      await cache.persist();

      final neu = TransitEncounterService(speicher);
      await neu.load();
      expect(neu.count, 2, reason: 'Beide Begegnungen muessen wiederkommen.');
      expect(neu.freshTokens(), containsAll(<String>[token('a'), token('b')]));
    });

    test('ein kaputter Eintrag verwirft nicht die ganze Liste', () async {
      final speicher = _Speicher();
      await speicher.saveString(
        'transit_encounters',
        jsonEncode([
          {'t': token('a'), 'at': DateTime.now().toIso8601String()},
          'ganz kaputt',
          {'t': 42, 'at': 'kein Datum'},
          {'t': token('c'), 'at': 12345},
          {'t': token('b'), 'at': DateTime.now().toIso8601String()},
        ]),
      );
      final cache = TransitEncounterService(speicher);
      await cache.load();
      expect(
        cache.count,
        2,
        reason:
            'BEFUND 20.12.2026: ein kaputter Eintrag liess frueher die '
            'GANZE Liste verloren gehen - die gueltigen muessen bleiben.',
      );
    });

    test('fremde Tokens werden beim Laden verworfen', () async {
      final speicher = _Speicher();
      await speicher.saveString(
        'transit_encounters',
        jsonEncode([
          {'t': 'zu kurz', 'at': DateTime.now().toIso8601String()},
          {'t': token('a'), 'at': DateTime.now().toIso8601String()},
        ]),
      );
      final cache = TransitEncounterService(speicher);
      await cache.load();
      expect(cache.count, 1);
      expect(cache.freshTokens(), <String>[token('a')]);
    });

    test('clear raeumt Cache und Speicher ab', () async {
      final speicher = _Speicher();
      final cache = TransitEncounterService(speicher);
      cache.recordEncounter(token('a'));
      await cache.persist();
      expect(await speicher.getString('transit_encounters'), isNotNull);

      await cache.clear();
      expect(cache.count, 0);
      expect(
        await speicher.getString('transit_encounters'),
        isNull,
        reason: 'Die Begegnungsdaten muessen auch aus dem Keystore weg.',
      );
    });

    test('abgelaufene Eintraege verschwinden beim Laden', () async {
      final speicher = _Speicher();
      await seedSpeicher(speicher, [
        (token('a'), const Duration(hours: 3)), // abgelaufen
        (token('b'), const Duration(minutes: 10)), // frisch
      ]);
      final cache = TransitEncounterService(speicher);
      await cache.load();
      expect(cache.count, 1, reason: 'Aelter als 2 Stunden ist weg.');
      expect(cache.softList().map((e) => e.token), <String>[token('b')]);
    });
  });

  group('Die Sichtbarkeit', () {
    test('softList zeigt die Eintraege von zwei Stunden', () async {
      final speicher = _Speicher();
      await seedSpeicher(speicher, [
        (token('a'), const Duration(hours: 1)), // sichtbar
        (token('b'), const Duration(hours: 3)), // weg
      ]);
      final cache = TransitEncounterService(speicher);
      await cache.load();
      final liste = cache.softList();
      expect(liste, hasLength(1));
      expect(liste.single.seenAt, isA<DateTime>());
      expect(
        TransitEncounter(token: token('x'), seenAt: DateTime.now()).isSoftFresh,
        isTrue,
      );
    });
  });
}
