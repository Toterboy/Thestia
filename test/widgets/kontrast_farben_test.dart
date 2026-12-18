// KONTRAST: die Schriftfarbe auf farbigen Flächen (BEFUND 18.12.2026).
//
// DER BEFUND: "Bei Dating Hour kann man die Schrift bei dem Button
// 'Ich bin dabei' schlecht lesen."
//
// URSACHE: die Schriftfarbe wurde aus der Helligkeit der Fläche
// geraten und fiel dabei auf "onSurface" aus - im Dark-Theme ist das
// eine helle Farbe auf dem hellen Theme-Primary. Das hier ist die
// Farb-Prüfung dazu: gemessen wird der KONTRAST (WCAG) zwischen
// Schrift und Fläche, nicht "sieht gut aus".
//
// WIE ROT GEGEN DIE ALTE AUSFÜHRUNG: der erste Test prüft die
// Voraussetzung des Befunds - dass "onSurface" auf dem dunklen
// Theme-Primary WIRKLICH unlesbar ist (unter 3:1). Genau das war die
// alte Rezeptur. Die neue ([kontrastTextFarbe]) muss denselben Fall
// auf mindestens 4,5:1 bringen - und für die anderen Knopf-Farben
// (grün, rot, grau) ebenfalls.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/utils/common/kontrast.dart';

void main() {
  group('Die Messung', () {
    test('weiß auf schwarz ist das Maximum (21:1)', () {
      expect(
        kontrastVerhaeltnis(const Color(0xFFFFFFFF), const Color(0xFF000000)),
        closeTo(21, 0.2),
      );
    });

    test('die Helligkeit einer Farbe liegt zwischen 0 und 1', () {
      expect(kontrastHelligkeit(const Color(0xFF000000)), closeTo(0, 0.01));
      expect(kontrastHelligkeit(const Color(0xFFFFFFFF)), closeTo(1, 0.01));
    });

    test('die Textfarbe folgt der Helligkeit der Fläche', () {
      expect(
        kontrastTextFarbe(const Color(0xFF101010)),
        const Color(0xFFFFFFFF),
        reason: 'Auf dunklen Flächen trägt die Schrift Weiß.',
      );
      expect(
        kontrastTextFarbe(const Color(0xFFF5F5F5)),
        const Color(0xFF000000),
        reason: 'Auf hellen Flächen trägt die Schrift Schwarz.',
      );
    });
  });

  group('Der Befund "Ich bin dabei" (18.12.2026)', () {
    test('im Dark-Theme passt onSurface NICHT zum Theme-Primary', () {
      // Das ist die alte Rezeptur (die dann fiel) - gemessen, damit
      // die Prüfung unten eine echte Aussage hat.
      final scheme = ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
      ).colorScheme;
      expect(
        kontrastVerhaeltnis(scheme.onSurface, scheme.primary),
        lessThan(3),
        reason:
            'Voraussetzung des Befunds: die alte Schriftfarbe '
            '(onSurface) war auf dem hellen Theme-Primary des '
            'Dark-Themes unlesbar. Trifft das nicht mehr zu, ist '
            'dieser Zweig hier gegenstandslos.',
      );
    });

    test('auf dem Theme-Primary ist die Schrift in BEIDEN Themen lesbar', () {
      for (final brightness in Brightness.values) {
        final scheme = ThemeData(
          brightness: brightness,
          useMaterial3: true,
        ).colorScheme;
        final grund = scheme.primary;
        final schrift = kontrastTextFarbe(grund);
        expect(
          kontrastVerhaeltnis(schrift, grund),
          greaterThanOrEqualTo(4.5),
          reason:
              'Auf dem Theme-Primary ($brightness) muss die Schrift '
              'mindestens 4,5:1 Kontrast haben - sonst ist sie '
              '"schlecht zu lesen" (Befund 18.12.2026).',
        );
      }
    });

    test('die Knopf-Farben der Dating Hour sind lesbar beschriftet', () {
      // Die farbigen Aktions-Buttons des Event-Screens: grün (dabei),
      // rot (verlassen), grau (gesperrt) und die Theme-Farbe.
      const flaechen = <String, Color>{
        'grün': Color(0xFF4CAF50),
        'rot': Color(0xFFF44336),
        'grau': Color(0xFF9E9E9E),
        'theme-primary hell': Color(0xFFE9457B),
        'theme-primary dunkel': Color(0xFFFFB1C8),
      };
      for (final eintrag in flaechen.entries) {
        final schrift = kontrastTextFarbe(eintrag.value);
        expect(
          kontrastVerhaeltnis(schrift, eintrag.value),
          greaterThanOrEqualTo(4.5),
          reason:
              'Auf der Fläche "${eintrag.key}" ($schrift) muss die '
              'Schrift lesbar sein - gemessen nach WCAG.',
        );
      }
    });
  });
}
