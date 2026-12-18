// Die Inferenz-Engine des Sanctuary (Plan 0.11.0).
//
// DER WEG: Die App redet nicht direkt mit llama.cpp, sondern mit
// diesem Interface. Das hat zwei Gründe:
//   * Der Test setzt eine nachgebaute Engine ein - auf dem Testrechner
//     läuft kein llama.cpp (die native Bibliothek gibt es nur im
//     Android-Build).
//   * Ein Wechsel der Engine (ein anderes Paket, ein eigener Build)
//     ändert nur diese Datei und nicht die Oberfläche.
//
// DIE SICHERHEITSSCHICHT: Die Engine kennt nur den System-Prompt und
// den Text des Nutzers. Die Krisen-Erkennung liegt DARUNTER (sie läuft
// im eigenen Provider, unabhängig von der Engine) - so kann weder ein
// selbst geladenes Modell noch ein Fehler in der Engine sie aushebeln.
library;

/// Die Engine des Sanctuary.
///
/// DER WEG: Der Weg ist bewusst klein - laden, erzeugen, entladen,
/// aufräumen. Alles andere (der Prompt, die Krisen-Erkennung, die
/// Oberfläche) liegt außerhalb.
abstract class SanctuaryEngine {
  /// Läuft die Engine auf diesem Gerät?
  ///
  /// DER WEG: Die native Bibliothek gibt es nur für arm64 (der 32-Bit-
  /// Build der App bringt sie nicht mit). Auf einem solchen Gerät
  /// sagt die Engine "nein" - die Oberfläche erklärt das dem Nutzer,
  /// statt einen Absturz zu produzieren.
  bool get verfuegbar;

  /// Ist gerade ein Modell geladen?
  ///
  /// NUTZERWUNSCH (18.12.2026): "Baue jetzt aber noch ein Entladen-
  /// Button vom KI-Modell ein, damit man über Laden und Entladen
  /// Kontrolle hat." Die Anzeige "Modell: geladen/entladen" braucht
  /// dafür eine ehrliche Quelle - und das ist die Engine selbst.
  bool get istGeladen;

  /// Der Pfad des gerade geladenen Modells (null = nichts geladen).
  ///
  /// DER WEG: Der Status soll ehrlich sein, auch nach einem Wechsel:
  /// ist ein ANDERES Modell geladen als das gewählte, sagt die
  /// Statuszeile dennoch die Wahrheit ("geladen (a.gguf)"). Ein
  /// reiner Wahrheitswert könnte das nicht unterscheiden.
  String? get geladenerPfad;

  /// Lädt das Modell (der Pfad liegt auf dem Gerät).
  ///
  /// [groesseBytes] ist die Größe der Datei (die Engine prüft damit den
  /// freien Arbeitsspeicher, bevor sie das Modell lädt).
  ///
  /// Wirft [SanctuaryEngineFehler], wenn das Modell nicht geladen
  /// werden kann (fehlende Datei, zu wenig Speicher, fehlende
  /// Bibliothek).
  Future<void> laden(
    String pfad, {
    required int threads,
    required int kontext,
    int? groesseBytes,
  });

  /// Erzeugt die Antwort (Token für Token).
  ///
  /// [systemPrompt] und [nutzertext] werden als Chat geformt - die
  /// Engine sucht das Chat-Format des Modells selbst (am Dateinamen).
  Stream<String> erzeuge(
    String systemPrompt,
    String nutzertext, {
    int maxTokens = 384,
    double temperatur = 0.7,
  });

  /// Hält die laufende Erzeugung AN (ohne das Modell zu entladen).
  ///
  /// AUDIT 4 (K2): "Abbrechen" muss auch die NATIVE Erzeugung stoppen -
  /// sonst dekodiert llama.cpp bis maxTokens weiter (CPU/Akku) und ein
  /// neuer Start meldet "Already generating".
  Future<void> stopp();

  /// Gibt den Speicher wieder frei (das Modell aus dem RAM).
  Future<void> aufraeumen();

  /// Entlädt das Modell bewusst (der Knopf des Nutzers).
  ///
  /// NUTZERWUNSCH (18.12.2026): "...damit man über Laden und Entladen
  /// Kontrolle hat."
  ///
  /// DER WEG: Das Entladen ist das Freigeben mit einem Namen für die
  /// Oberfläche - es ruft intern `aufraeumen()` auf und ist ein
  /// eigener Weg NUR als sichtbare Handlung. Wie das Aufräumen darf
  /// es nie einen Fehler werfen: ein Modell, das sich nicht sauber
  /// freigeben lässt, darf den Bildschirm nicht zerlegen.
  Future<void> entladen();
}

/// Warum die Engine nicht arbeiten konnte.
class SanctuaryEngineFehler implements Exception {
  const SanctuaryEngineFehler(this.code, this.text);

  /// Der Code (für die Oberfläche).
  final String code;

  /// Der Text (deutsch).
  final String text;

  /// Die Bibliothek fehlt (das Gerät kann es nicht).
  static const SanctuaryEngineFehler keineBibliothek = SanctuaryEngineFehler(
    'keine_bibliothek',
    'Auf diesem Gerät lässt sich kein Modell laden (die App bringt die '
        'Inferenz nur für 64-Bit-Geräte mit).',
  );

  /// Das Modell ließ sich nicht laden.
  static const SanctuaryEngineFehler ladenFehlgeschlagen =
      SanctuaryEngineFehler(
        'laden_fehlt',
        'Das Modell ließ sich nicht laden. Vielleicht ist der Speicher '
            'zu voll.',
      );

  @override
  String toString() => 'SanctuaryEngineFehler($code): $text';
}
