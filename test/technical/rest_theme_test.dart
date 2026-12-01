// Die übrigen Bausteine des Farbschemas (ThestiaTheme, BlindModeTheme).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/theme/app_theme.dart noch offene Zeilen - und zwar genau die
// Stellen, an denen die App Werte umsetzt, statt sie nur zu bauen:
// die Kurznamen des Farbwählers, die Rückwärts-Suche beim Namen und
// die Farb-Extension des Blind-Modus.
//
// DER GRUND: Der Kurzname steht in jeder Kachel des Farbwählers. Fällt
// dort ein Schema durch (z. B. beim Umschreiben des Switch), sieht der
// Nutzer eine leere Kachel - und niemand merkt es, weil die App
// weiterläuft. Das Gleiche gilt für `fromName`: er liest einen
// GESPEICHERTEN Schema-Namen aus den Einstellungen. Ein umbenannter
// Enum-Wert würde stillschweigend auf "Classic" zurückfallen - die
// Farbwahl des Nutzers wäre verloren, ohne Fehlermeldung.
//
// WAS HIER GEPRÜFT WIRD:
//   * jedes der sechs Farbschemata hat seinen Kurznamen,
//   * ein gespeicherter Name wird wiedererkannt, ein fremder Name
//     fällt auf Classic zurück (nie null, nie Absturz),
//   * die Extension des Blind-Modus ersetzt nur, was übergeben wurde,
//   * das Weichzeichnen der Farben bleibt bei Null und Eins stabil.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/theme/app_theme.dart';

void main() {
  group('Die Kurznamen der Farbschemata', () {
    test('jedes Schema hat seinen Namen für die Kachel', () {
      // DER WEG: Der Switch in `shortLabel` hat einen Zweig je Schema.
      // Ein Vergleich über die gesamte Liste sorgt dafür, dass ein
      // neues Schema auch seinen Namen mitbringt - und dass keiner der
      // Zweige aus Versehen denselben Namen liefert.
      expect(ThestiaTheme.classic.shortLabel, 'Classic');
      expect(ThestiaTheme.ocean.shortLabel, 'Ozean');
      expect(ThestiaTheme.forest.shortLabel, 'Wald');
      expect(ThestiaTheme.sunset.shortLabel, 'Sonnenuntergang');
      expect(ThestiaTheme.lila.shortLabel, 'Lavendel');
      expect(ThestiaTheme.mono.shortLabel, 'Schiefer');

      final namen = ThestiaTheme.values.map((t) => t.shortLabel).toList();
      expect(
        namen.toSet(),
        hasLength(namen.length),
        reason:
            'Zwei Kacheln mit demselben Namen könnte niemand unterscheiden.',
      );
    });
  });

  group('Der gespeicherte Schema-Name', () {
    test('ein bekannter Name wird wiedererkannt', () {
      for (final schema in ThestiaTheme.values) {
        expect(
          ThestiaTheme.fromName(schema.name),
          schema,
          reason:
              'Das gespeicherte Schema ${schema.name} muss erhalten bleiben.',
        );
      }
    });

    test('ein fremder Name fällt auf Classic zurück', () {
      expect(ThestiaTheme.fromName('quatsch'), ThestiaTheme.classic);
      expect(ThestiaTheme.fromName(null), ThestiaTheme.classic);
      expect(ThestiaTheme.fromName(''), ThestiaTheme.classic);
    });
  });

  group('Die Farben des Blind-Modus', () {
    const hell = BlindModeTheme(placeholderColor: Color(0xFFE1E1EC));
    const dunkel = BlindModeTheme(placeholderColor: Color(0xFF2C2C2C));

    test('copyWith ersetzt nur die Platzhalterfarbe', () {
      expect(hell.copyWith().placeholderColor, const Color(0xFFE1E1EC));
      expect(
        hell.copyWith(placeholderColor: Colors.black).placeholderColor,
        Colors.black,
      );
    });

    test('lerp wandert von der einen zur anderen Farbe', () {
      // Am Anfang steht die Farbe des Einen, am Ende die des Anderen -
      // sonst würde der Übergang beim Hell-Dunkel-Wechsel springen.
      expect(hell.lerp(dunkel, 0).placeholderColor, hell.placeholderColor);
      expect(hell.lerp(dunkel, 1).placeholderColor, dunkel.placeholderColor);

      final mitte = hell.lerp(dunkel, 0.5);
      expect(mitte.placeholderColor, isNot(hell.placeholderColor));
      expect(mitte.placeholderColor, isNot(dunkel.placeholderColor));
    });

    test('ohne Gegenstück bleibt die Farbe dieselbe', () {
      // Der Framework-Übergang ruft lerp auch mit null auf - dann darf
      // nichts verschwinden.
      expect(identical(hell.lerp(null, 0.5), hell), isTrue);
    });
  });
}
