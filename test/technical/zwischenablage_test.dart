// Die Selbstreinigung der Zwischenablage (Sicherheits-Check Punkt 4).
//
// WAS HIER GEPRÜFT WIRD:
//   * das Kopieren plant das automatische Leeren (kurze Frist),
//   * die Löschung schreibt wirklich einen leeren Text,
//   * eine JÜNGERE Kopie bleibt von der Frist einer ÄLTEREN
//     verschont (sonst würde die alte Frist frische Daten löschen),
//   * das Aufschieben ist austauschbar - damit ist die Löschung ohne
//     echte Wartezeit prüfbar.
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/utils/common/zwischenablage.dart';

void main() {
  late List<String> schreibungen;
  late List<(Duration, void Function())> plaene;

  setUp(() {
    schreibungen = <String>[];
    plaene = <(Duration, void Function())>[];
    Zwischenablage.schreiben = (text) async {
      schreibungen.add(text);
    };
    Zwischenablage.planen = (dauer, aufgabe) {
      plaene.add((dauer, aufgabe));
    };
  });

  tearDown(() {
    Zwischenablage.schreiben = Zwischenablage.standardSchreiben;
    Zwischenablage.planen = Zwischenablage.standardPlanen;
    Zwischenablage.leerungsVerzoegerung = const Duration(seconds: 60);
  });

  /// Lässt die gepfuschten Aufgaben anstehen (die Löschung läuft asynchron).
  Future<void> abarbeiten() async {
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  group('die Zwischenablage', () {
    test('kopieren plant das Leeren', () async {
      await Zwischenablage.kopieren('geheim');

      expect(schreibungen, ['geheim']);
      expect(plaene, hasLength(1), reason: 'Die Frist muss angesetzt werden.');
      expect(
        plaene.single.$1,
        const Duration(seconds: 60),
        reason: 'Die Frist ist kurz genug, dass nichts liegen bleibt.',
      );
    });

    test('die Löschung schreibt einen leeren Text', () async {
      await Zwischenablage.kopieren('geheim');
      plaene.single.$2();
      await abarbeiten();

      expect(
        schreibungen,
        ['geheim', ''],
        reason:
            'Nur ein leerer Text entfernt den Code wirklich - null wird '
            'auf manchen Systemen als "nichts tun" behandelt.',
      );
    });

    test('eine jüngere Kopie bleibt von der alten Frist verschont', () async {
      await Zwischenablage.kopieren('erstes Geheimnis');
      final alteFrist = plaene.single.$2;

      await Zwischenablage.kopieren('zweites Geheimnis');
      expect(plaene, hasLength(2));

      // DIE ALTE FRIST LÄUFT AB - sie darf die jüngere Kopie nicht
      // mitlöschen.
      alteFrist();
      await abarbeiten();
      expect(schreibungen, [
        'erstes Geheimnis',
        'zweites Geheimnis',
      ], reason: 'Die alte Frist hat nichts zu löschen.');

      // Die EIGENE Frist der jüngeren Kopie löscht dann.
      plaene.last.$2();
      await abarbeiten();
      expect(schreibungen.last, '');
    });

    test('leeren arbeitet auch ohne Kopie', () async {
      await Zwischenablage.leeren();
      expect(schreibungen, ['']);
    });
  });
}
