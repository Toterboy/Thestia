// Die Version des Signal-Drahtformats (Nutzerwunsch 15.12.2026:
// "Checken, ob es update für signal Protokoll gibt und updaten wenn ja").
//
// DER WEG: Jede Nachricht trägt ab jetzt ihre Protokoll-Version mit
// (Feld `pv` in der Signal-Envelope). Bis zum ersten echten
// Protokoll-Update ist das immer 1 - die Voraussetzung dafür, dass ein
// Update (z. B. PQXDH) ÜBERHAUPT ausgerollt werden kann: ohne
// Versionsfeld können alte und neue Clients einander nicht erkennen
// (vorher stand nirgends, welche Generation spricht).
//
// Die Nummer wird von der signierten Sicherheits-Konfiguration
// angehoben (sicherheits_config_service.dart) - so läuft auch ein
// Protokoll-Update ohne neues Release.
class SignalProtokollVersion {
  SignalProtokollVersion._();

  /// Die gesprochene Version (1 = das Format der App bis 0.11.0).
  static int aktuell = 1;

  /// Setzt die zu sprechende Version (nur aus der Sicherheits-Config).
  static void setze(int version) {
    if (version > aktuell) aktuell = version;
  }

  /// Zurück auf den Ausgangszustand (nur für Tests).
  static void zuruecksetzen() => aktuell = 1;
}
