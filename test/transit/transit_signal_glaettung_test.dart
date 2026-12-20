// Mess-Tests für die Signal-Glättung (Punkt 3 der Härtung
// "Transit-Schutz").
//
// DER BEFUND: Eine einzige BLE-Messung galt als "Nähe". Ein
// Reflexions-Peak oder ein kurzes Vorbeilaufen erzeugte eine Begegnung.
//
// WAS HIER GEMESSEN WIRD (Fake-Signalverläufe, deterministische
// Fake-Zeit):
//   * ein Ausreißer = keine Begegnung (ein Messpunkt zählt nicht),
//   * kurzes Vorbeilaufen = keine Begegnung (Verweildauer nicht
//     erreicht),
//   * stetige Nähe = Begegnung (genau einmal),
//   * die Glättung ist rechnerisch prüfbar (bewegter Mittelwert,
//     Ausreißer-Schnitt, Fenster der letzten N Messungen).
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/services/transit/transit_signal_glaettung.dart';

void main() {
  /// Eine Fake-Uhr, die in Schritten vorrückt.
  late DateTime jetzt;
  DateTime uhr() => jetzt;

  /// Die Messung mit kurzen Test-Werten (damit die Verläufe kurz sind).
  TransitSignalGlaettung messung({
    int fenster = 5,
    int minMesspunkte = 3,
    Duration minVerweildauer = const Duration(seconds: 20),
    int sprungSchwelle = 25,
  }) {
    jetzt = DateTime(2026, 5, 1, 8);
    return TransitSignalGlaettung(
      fenster: fenster,
      minMesspunkte: minMesspunkte,
      minVerweildauer: minVerweildauer,
      sprungSchwelle: sprungSchwelle,
      uhr: uhr,
    );
  }

  /// Ein Messpunkt [rssi], danach rückt die Zeit um [schritt] vor.
  TransitMessUrteil? punkt(
    TransitSignalGlaettung m,
    int rssi, {
    Duration schritt = const Duration(seconds: 10),
  }) {
    final urteil = m.messen('a' * 20, rssi);
    jetzt = jetzt.add(schritt);
    return urteil;
  }

  group('Die Fake-Signalverläufe', () {
    test('ein Ausreißer ergibt keine Begegnung', () {
      final m = messung();

      // GENAU EIN starker Messpunkt - so sieht ein Reflexions-Peak
      // oder ein vorbeifliegendes Paket aus. Ohne Zweiten und Dritten
      // ist das keine Nähe.
      expect(punkt(m, -40), isNull);
      expect(
        m.geglaettet('a' * 20),
        -40,
        reason: 'Der Wert wird gespeichert - gewertet wird er nicht.',
      );
    });

    test('ein Ausreißer in ruhiger Nähe wird abgeschnitten', () {
      // Erst ab vier Messpunkten wird bestätigt - so sieht man das
      // geglättete Ergebnis der GENAUEN Messreihe.
      final m = messung(minMesspunkte: 4, sprungSchwelle: 25);

      // Ruhige Nähe bei -70, dazwischen ein plötzlicher Sprung auf
      // -30 (Reflexion). Der Sprung darf die Glättung nicht verzerren.
      expect(punkt(m, -70), isNull);
      expect(punkt(m, -71), isNull);
      expect(punkt(m, -30), isNull, reason: 'Der Sprung ist ein Ausreißer.');
      expect(punkt(m, -69), isNull);
      final urteil = punkt(m, -72);
      expect(urteil, isNotNull);
      // GLÄTTUNG RECHNERISCH PRÜFBAR: Mittelwert der vier akzeptierten
      // Werte (-70, -71, -69, -72), der Ausreißer (-30) fehlt.
      expect(
        urteil!.geglaettet,
        -71,
        reason:
            '(-70 -71 -69 -72) / 4 = -70.5, gerundet -71 - ohne den '
            'Ausreißer. Mit ihm wären es -58.',
      );
    });

    test('kurzes Vorbeilaufen ergibt keine Begegnung', () {
      final m = messung(minVerweildauer: const Duration(seconds: 20));

      // Starke Signale, aber nur 16 Sekunden lang - der Bahnsteig ist
      // schneller. Drei Messpunkte reichen nicht über die
      // Verweildauer hinaus.
      expect(punkt(m, -55, schritt: const Duration(seconds: 8)), isNull);
      expect(punkt(m, -56, schritt: const Duration(seconds: 8)), isNull);
      expect(punkt(m, -54, schritt: const Duration(seconds: 8)), isNull);
      // Und danach ist die Person weg (keine weiteren Messpunkte).
      expect(m.geglaettet('a' * 20), isNotNull);
    });

    test('zu wenige Messpunkte ergeben keine Begegnung', () {
      final m = messung(minMesspunkte: 3);

      // Zwei starke Punkte mit viel Abstand dazwischen: die Zeit
      // reicht, die Bestätigung braucht aber drei Messpunkte.
      expect(punkt(m, -50, schritt: const Duration(seconds: 30)), isNull);
      expect(punkt(m, -50, schritt: const Duration(seconds: 30)), isNull);
    });

    test('stetige Nähe ergibt GENAU EINE Begegnung', () {
      final m = messung();

      expect(punkt(m, -60), isNull);
      expect(punkt(m, -62), isNull);
      final urteil = punkt(m, -61);
      expect(urteil, isNotNull);
      expect(urteil!.bestaetigt, isTrue);
      // GLÄTTUNG RECHNERISCH PRÜFBAR: (-60 -62 -61) / 3 = -61.
      expect(urteil.geglaettet, -61);

      // Weiter messen ändert nichts mehr: die Begegnung gibt es einmal.
      expect(punkt(m, -61), isNull);
      expect(punkt(m, -63), isNull);
    });

    test('der bewegte Mittelwert nimmt nur die letzten N Messungen', () {
      // Fenster 3: die ältesten Werte fallen heraus. Die
      // Sprung-Schwelle ist bewusst weit - hier wird die FENSTER-Regel
      // gemessen, nicht die Ausreißer-Regel.
      final m = messung(fenster: 3, minMesspunkte: 3, sprungSchwelle: 100);

      punkt(m, -80, schritt: Duration.zero);
      punkt(m, -80, schritt: Duration.zero);
      punkt(m, -50, schritt: Duration.zero);
      punkt(m, -50, schritt: Duration.zero);
      // Fenster füllt sich: (-80, -50, -50) -> -60.
      expect(m.geglaettet('a' * 20), -60);
      punkt(m, -50, schritt: Duration.zero);
      // Jetzt zählen nur noch (-50, -50, -50).
      expect(m.geglaettet('a' * 20), -50);
    });

    test('ein anhaltender Sprung beginnt neu statt ewig zu verwerfen', () {
      final m = messung(sprungSchwelle: 25);

      // Weit weg gemessen ...
      expect(punkt(m, -95), isNull);
      expect(punkt(m, -94), isNull);
      // ... dann kommt die Person NÄHER (echte Änderung, kein
      // Flackern): die ersten Sprünge werden verworfen, beim dritten
      // beginnt das Fenster mit der neuen Lage neu.
      expect(punkt(m, -50), isNull);
      expect(punkt(m, -50), isNull);
      expect(
        punkt(m, -50),
        isNull,
        reason: 'Der dritte Sprung beginnt das Fenster neu.',
      );
      // Nach dem Neubeginn zählt die neue Nähe wieder normal -
      // Bestätigung nach drei Punkten und Verweildauer.
      expect(punkt(m, -50), isNull);
      final urteil = punkt(m, -50);
      expect(urteil, isNotNull, reason: 'Die neue Nähe muss ankommen.');
      expect(urteil!.geglaettet, -50);
    });

    test('die Verwerfung zählt nicht als Messpunkt', () {
      final m = messung(minMesspunkte: 3, sprungSchwelle: 25);

      punkt(m, -70);
      punkt(m, -71);
      // Der Ausreißer zählt nicht mit - erst der dritte ECHTE Punkt
      // bestätigt.
      expect(punkt(m, -20), isNull, reason: 'Ausreißer zählt nicht.');
      expect(punkt(m, -72), isNotNull);
    });

    test('zuruecksetzen vergisst alle Verläufe', () {
      final m = messung();
      punkt(m, -60);
      punkt(m, -60);
      expect(m.geglaettet('a' * 20), isNotNull);

      m.zuruecksetzen();
      expect(m.geglaettet('a' * 20), isNull);
    });

    test('verschiedene Tokens werden getrennt gemessen', () {
      final m = messung();
      expect(m.messen('a' * 20, -60), isNull);
      expect(m.messen('b' * 20, -60), isNull);
      jetzt = jetzt.add(const Duration(seconds: 10));
      expect(m.messen('a' * 20, -60), isNull);
      expect(m.messen('b' * 20, -60), isNull);
      jetzt = jetzt.add(const Duration(seconds: 10));
      expect(m.messen('a' * 20, -60), isNotNull);
      expect(m.messen('b' * 20, -60), isNotNull);
    });
  });
}
