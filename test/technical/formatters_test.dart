import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/utils/common/formatters.dart';
import 'package:thestia/utils/location/distance_bucket.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Formatters - distance', () {
    // AUDIT 4 (L-3): Niemals exakte Kilometer - die Anzeige geht IMMER
    // über DistanceBucket (10-km-Stufen, Zusage der Datenschutzerklärung).
    test('Unter 5 km zeigt die Funktion nichts an', () {
      expect(Formatters.distance(0.0), '');
      expect(Formatters.distance(0.9), '');
      expect(Formatters.distance(4.9), '');
    });

    test('Werte in derselben Stufe zeigen denselben Text', () {
      expect(Formatters.distance(5.0), Formatters.distance(9.9));
      expect(Formatters.distance(10.0), Formatters.distance(19.5));
    });

    test('Es wird an DistanceBucket delegiert', () {
      expect(
        Formatters.distance(23),
        DistanceBucket.labelForKm(23, L10n.tWithoutContext),
      );
      expect(
        Formatters.distance(120),
        DistanceBucket.labelForKm(120, L10n.tWithoutContext),
      );
    });
  });

  group('Formatters - time', () {
    test('Formatiert Stunden und Minuten mit fuehrenden Nullen', () {
      final morning = DateTime(2024, 1, 1, 9, 5);
      expect(Formatters.time(morning), '09:05');

      final afternoon = DateTime(2024, 1, 1, 14, 30);
      expect(Formatters.time(afternoon), '14:30');

      final midnight = DateTime(2024, 1, 1, 0, 0);
      expect(Formatters.time(midnight), '00:00');

      final noon = DateTime(2024, 1, 1, 12, 0);
      expect(Formatters.time(noon), '12:00');

      final lateNight = DateTime(2024, 1, 1, 23, 59);
      expect(Formatters.time(lateNight), '23:59');
    });
  });

  group('Formatters - relative', () {
    test('Gerade eben fuer weniger als 1 Minute', () {
      final now = DateTime.now();
      expect(Formatters.relative(now), 'gerade eben');
    });

    test('vor X Min. fuer 1-59 Minuten', () {
      final fiveMinAgo = DateTime.now().subtract(const Duration(minutes: 5));
      expect(Formatters.relative(fiveMinAgo), 'vor 5 Min.');

      final fiftyNineMinAgo = DateTime.now().subtract(
        const Duration(minutes: 59),
      );
      expect(Formatters.relative(fiftyNineMinAgo), 'vor 59 Min.');
    });

    test('vor X Std. fuer 1-23 Stunden', () {
      final twoHoursAgo = DateTime.now().subtract(const Duration(hours: 2));
      expect(Formatters.relative(twoHoursAgo), 'vor 2 Std.');

      final twentyThreeHoursAgo = DateTime.now().subtract(
        const Duration(hours: 23),
      );
      expect(Formatters.relative(twentyThreeHoursAgo), 'vor 23 Std.');
    });

    test('gestern fuer genau 1 Tag', () {
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      expect(Formatters.relative(yesterday), 'gestern');
    });

    test('vor X Tagen fuer mehr als 1 Tag', () {
      final twoDaysAgo = DateTime.now().subtract(const Duration(days: 2));
      expect(Formatters.relative(twoDaysAgo), 'vor 2 Tagen');

      final tenDaysAgo = DateTime.now().subtract(const Duration(days: 10));
      expect(Formatters.relative(tenDaysAgo), 'vor 10 Tagen');
    });
  });

  group('Formatters - ageFromBirthDate', () {
    test('null liefert null', () {
      expect(Formatters.ageFromBirthDate(null), isNull);
    });

    test('Datum in der Zukunft liefert null', () {
      final future = DateTime.now().add(const Duration(days: 1));
      expect(Formatters.ageFromBirthDate(future), isNull);
    });

    test('Berechnet Alter korrekt', () {
      final birthDate = DateTime.now().subtract(const Duration(days: 25 * 365));
      final age = Formatters.ageFromBirthDate(birthDate);
      expect(age, isNotNull);
      expect(age, inInclusiveRange(24, 26));
    });
  });
}
