/// Signal-Glättung für BLE-Sichtungen (Transit Spark, Punkt 3 der
/// Härtung "Transit-Schutz").
///
/// DER BEFUND: Eine einzige BLE-Messung galt bisher als "Nähe". Ein
/// einziger Messpunkt kann aber ein Reflexions-Peak, ein Paket aus der
/// Nachbarwohnung oder schlicht Rauschen sein - wer am Bahnsteig
/// vorbeiläuft, erzeugt genau solche Ausreißer. Dazu kommt: RSSI ist
/// naturgemäß zappelig (±5-10 dBm bei gleicher Entfernung), ein
/// Einzelwert sagt über die Nähe praktisch nichts aus.
///
/// DER WEG (drei Regeln, alle hier prüfbar):
///
///  1. BEWEGTER MITTELWERT: Gezählt wird der Mittelwert der letzten
///     [fenster] akzeptierten Messungen - nicht der letzte Wert.
///  2. MINDEST-VERWEILDAUER: Erst nach [minVerweildauer] Sekunden in
///     der Nähe UND erst ab [minMesspunkte] Messpunkten wird eine
///     Begegnung gewertet. Kurzes Vorbeilaufen erzeugt keine Begegnung.
///  3. AUSREISSER ABSCHNEIDEN: Ein plötzlicher Sprung um mehr als
///     [sprungSchwelle] dBm gegenüber dem laufenden Mittelwert wird
///     verworfen. Hält der Sprung an (drei Verwerfungen in Folge), ist
///     es keine Unschärfe mehr, sondern eine echte Änderung - dann wird
///     das Fenster mit dem neuen Wert neu begonnen.
///
/// Die Zeit kommt aus einer austauschbaren Uhr ([uhr]): im Test wird
/// eine Fake-Signalverlauf-Zeit gesteckt, im Betrieb ist es
/// `DateTime.now`. Damit sind die Verläufe im Test exakt bestimmbar,
/// ohne Sekundenlang zu warten.
///
/// Die Klasse ist bewusst OHNE Flutter-Abhängigkeit: sie rechnet nur.
library;

import 'package:flutter/foundation.dart';

/// Ein Begegnungs-Urteil der Signal-Glättung.
class TransitMessUrteil {
  const TransitMessUrteil({required this.bestaetigt, required this.geglaettet});

  /// Ob die Begegnung bestätigt ist (Verweildauer UND genug Messpunkte).
  final bool bestaetigt;

  /// Das geglättete Signal (Mittelwert der letzten Fenster-Messungen).
  final int geglaettet;
}

/// Der Messzustand EINES Tokens.
class _Messung {
  _Messung(this.ersteSichtung);

  /// Zeitpunkt der ersten Sichtung (Start der Verweildauer).
  final DateTime ersteSichtung;

  /// Die akzeptierten Messwerte (höchstens [TransitSignalGlaettung.fenster]).
  final List<int> proben = <int>[];

  /// In Folge verworfene Ausreißer (für den echten Sprung).
  int ausreisserFolge = 0;

  /// Schon als Begegnung gewertet?
  bool gewertet = false;

  /// Bewegter Mittelwert der akzeptierten Messwerte.
  int mittelwert() {
    if (proben.isEmpty) return 0;
    var summe = 0;
    for (final p in proben) {
      summe += p;
    }
    return (summe / proben.length).round();
  }
}

/// Die Signal-Glättung: nimmt Messungen auf und bestätigt Begegnungen.
class TransitSignalGlaettung {
  TransitSignalGlaettung({
    this.fenster = 5,
    this.minMesspunkte = 3,
    this.minVerweildauer = const Duration(seconds: 20),
    this.sprungSchwelle = 25,
    DateTime Function()? uhr,
  }) : _uhr = uhr ?? DateTime.now;

  /// Wie viele Messungen in den bewegten Mittelwert eingehen.
  final int fenster;

  /// Mindestzahl akzeptierter Messpunkte für eine Begegnung.
  final int minMesspunkte;

  /// Mindest-Verweildauer in der Nähe für eine Begegnung.
  final Duration minVerweildauer;

  /// Ab wie viel dBm Abstand zum Mittelwert ein Wert ein Ausreißer ist.
  final int sprungSchwelle;

  /// Die Zeitquelle (im Test austauschbar).
  final DateTime Function() _uhr;

  final Map<String, _Messung> _messungen = <String, _Messung>{};

  /// Nimmt eine Messung auf und liefert das Urteil.
  ///
  /// Der zurückgegebene Wert ist nur bei einer BESTÄTIGTEN Begegnung
  /// gesetzt (genau einmal pro Token) - sonst null. Das geglättete
  /// Signal steckt im Urteil; die RSSI-Schwelle des Modus (Messe = nur
  /// starke Signale) legt die Umgebungsschicht darüber.
  TransitMessUrteil? messen(String token, int rssi) {
    final jetzt = _uhr();
    final m = _messungen.putIfAbsent(token, () => _Messung(jetzt));

    // Regel 3: Ausreißer abschneiden. Erst ab zwei akzeptierten Werten
    // gibt es einen Mittelwert, gegen den sich ein Sprung messen lässt.
    if (m.proben.length >= 2) {
      final mittel = m.mittelwert();
      if ((rssi - mittel).abs() > sprungSchwelle) {
        m.ausreisserFolge++;
        // Hält der Sprung an, ist es eine echte Änderung der Lage
        // (Person ist näher gekommen) und kein Flackern: neu beginnen,
        // statt den neuen Wert ewig zu verwerfen.
        if (m.ausreisserFolge >= 3) {
          _messungen[token] = _Messung(jetzt)..proben.add(rssi);
        }
        return null;
      }
    }
    m.ausreisserFolge = 0;
    m.proben.add(rssi);
    // Regel 1: bewegter Mittelwert - nur die letzten [fenster] Werte.
    while (m.proben.length > fenster) {
      m.proben.removeAt(0);
    }

    // Schon gewertet: die Begegnung wird pro Token GENAU EINMAL
    // bestätigt (die Umgebungsschicht meldet sie ohnehin nur einmal).
    if (m.gewertet) return null;

    // Regel 2: Mindest-Verweildauer UND Mindestzahl Messpunkte.
    if (m.proben.length < minMesspunkte) return null;
    if (jetzt.difference(m.ersteSichtung) < minVerweildauer) return null;
    m.gewertet = true;
    return TransitMessUrteil(bestaetigt: true, geglaettet: m.mittelwert());
  }

  /// Das aktuelle geglättete Signal eines Tokens (null = noch nichts
  /// Akzeptiertes). Für Mess-Tests und Diagnose.
  @visibleForTesting
  int? geglaettet(String token) {
    final m = _messungen[token];
    if (m == null || m.proben.isEmpty) return null;
    return m.mittelwert();
  }

  /// Alles verwerfen (neue Sitzung / neuer Radarlauf).
  void zuruecksetzen() => _messungen.clear();
}
