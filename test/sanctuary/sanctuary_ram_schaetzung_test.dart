// Die RAM-Schätzungen des Modell-Katalogs (BEFUND 20.12.2026).
//
// DER FEHLER: Die Katalog-Schätzung 'RAM 1500 MB' für Gemma 4 E2B war
// nachgemessen DEUTLICH zu niedrig - eine PC-Messung (b13501) zeigte
// 2,7-3,4 GB Peak beim Laden mit -c 2048 -b 512. Die alte Faustregel
// ("noch ein GB obendrauf") vergaß KV-Cache, Rechenpuffer und den
// Lade-Überhang. Die App soll Geräte NICHT zu optimistisch einschätzen.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Schätzung ist nie kleiner als Dateigröße + Reserve,
//   * die Spanne ist plausibel (untere <= obere Grenze),
//   * die Gemma-4-E2B-Spanne deckt die Nachmessung ab,
//   * die Text-Ausgabe formuliert ehrlich ("2,7 bis 3,4 GB"/"ca. X GB").
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/models/sanctuary/sanctuary_empfehlung.dart';

void main() {
  group('Die RAM-Schätzungen', () {
    test('die Schätzung ist nie kleiner als Dateigröße plus Reserve', () {
      for (final e in SanctuaryKatalog.alle) {
        expect(
          e.ramMb,
          greaterThanOrEqualTo(e.groesseMb + 1000),
          reason:
              '${e.name}: Die Datei allein belegt ${e.groesseMb} MB - '
              'KV-Cache, Rechenpuffer und Lade-Überhang kommen dazu. '
              'Eine Schätzung darunter macht Geräte zu optimistisch.',
        );
      }
    });

    test('die obere Grenze liegt über der unteren', () {
      for (final e in SanctuaryKatalog.alle) {
        final bis = e.ramMbBis;
        if (bis != null) {
          expect(
            bis,
            greaterThanOrEqualTo(e.ramMb),
            reason: '${e.name}: Die Spanne muss nach oben offen sein.',
          );
        }
      }
    });

    test('Gemma 4 E2B deckt die Nachmessung ab', () {
      final e = SanctuaryKatalog.nachId('gemma4e2b');
      expect(e, isNotNull);
      // PC-Messung b13501: 2,7-3,4 GB Peak beim Laden (-c 2048 -b 512).
      expect(
        e!.ramMb,
        lessThanOrEqualTo(2700),
        reason:
            'Die untere Schätzung darf die gemessene Untergrenze (2,7 GB) '
            'nicht überschreiten - sonst ist die Spanne zu eng.',
      );
      expect(
        e.ramMbBis,
        greaterThanOrEqualTo(3400),
        reason:
            'Die obere Schätzung muss den gemessenen Peak (3,4 GB) '
            'abdecken.',
      );
    });

    test('die Text-Ausgabe formuliert ehrlich', () {
      final e2b = SanctuaryKatalog.nachId('gemma4e2b')!;
      expect(
        e2b.ramSpanne,
        '2,7 bis 3,4 GB',
        reason: 'Gemessene Spanne wird als Spanne benannt.',
      );

      for (final e in SanctuaryKatalog.alle) {
        expect(e.ramSpanne, contains('GB'));
        if (e.ramMbBis == null) {
          expect(
            e.ramSpanne,
            startsWith('ca.'),
            reason: 'Ohne bekannte Spanne wird "ca." gesagt.',
          );
        }
      }
    });

    test('die Schätzung bleibt in einer ehrlichen Größenordnung', () {
      for (final e in SanctuaryKatalog.alle) {
        expect(
          e.ramMb,
          lessThanOrEqualTo(e.groesseMb * 5),
          reason:
              '${e.name}: Nach oben darf die Schätzung auch nicht '
              'ausarten - Fünffaches der Datei ist die Obergrenze.',
        );
      }
    });
  });
}
