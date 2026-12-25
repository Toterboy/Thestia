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
// die Nachrichten des Gesprächs. Die Krisen-Erkennung liegt DARUNTER
// (sie läuft im eigenen Provider, unabhängig von der Engine) - so kann
// weder ein selbst geladenes Modell noch ein Fehler in der Engine sie
// aushebeln.
library;

import 'package:flutter/services.dart' show PlatformException;

/// Die Rolle einer Chat-Nachricht (so geht sie an das Modell).
///
/// NUTZERWUNSCH (18.12.2026): "Der Chat soll mehr wie der Chat mit
/// anderen echten Personen aufgebaut sein." Dazu gehört, dass das
/// Modell die vorigen Nachrichten DESSEN Gesprächs mitbekommt - jede
/// Nachricht trägt ihre Rolle (die Namen versteht die Chat-Vorlage des
/// Modells).
enum SanctuaryChatRolle {
  /// Die Anweisung an das Modell (der System-Prompt).
  system('system'),

  /// Der Mensch.
  nutzer('user'),

  /// Das Modell.
  ki('assistant');

  const SanctuaryChatRolle(this.wire);

  /// Der Name, den die Chat-Vorlage des Modells versteht.
  final String wire;
}

/// Eine Nachricht des Gesprächs (Rolle und Text).
///
/// NUTZERWUNSCH (20.12.2026): "Die Modell-Antworten sollen das MODELL
/// ALS ABSENDER zeigen (wie eine Person im Chat)." Jede KI-Nachricht
/// merkt sich deshalb den Namen des Modells, das sie geschrieben hat
/// ([absender]) - beim Modellwechsel mitten im Gespräch bleibt der
/// Verlauf stimmig.
///
/// Und (20.12.2026, Gedankengang): die Antwort-Verarbeitung trennt den
/// Denk-Block (die Marken "think" auf/zu der LFM3-Familie, siehe
/// sanctuaryTrenneAntwort) vom Antwort-Text - der Gedankengang steht
/// gesondert ([gedanke]) und wird als aufklappbares Element gezeigt,
/// die Blase trägt nur die eigentliche Antwort. [gedankeDauer] merkt
/// dazu, wie lange das Modell nachgedacht hat (NUTZERWUNSCH
/// 21.12.2026: "Nachgedacht für X Sekunden").
class SanctuaryChatNachricht {
  const SanctuaryChatNachricht({
    required this.rolle,
    required this.text,
    this.gedanke,
    this.gedankeDauer,
    this.absender,
  });

  /// Eine Nachricht des Menschen.
  const SanctuaryChatNachricht.nutzer(this.text)
    : rolle = SanctuaryChatRolle.nutzer,
      gedanke = null,
      gedankeDauer = null,
      absender = null;

  /// Eine Nachricht des Modells.
  ///
  /// [absender] ist der Anzeige-Name des schreibenden Modells,
  /// [gedanke] der abgetrennte Gedankengang und [gedankeDauer] die
  /// Dauer der Denkpause in Sekunden.
  const SanctuaryChatNachricht.ki(
    this.text, {
    this.gedanke,
    this.gedankeDauer,
    this.absender,
  }) : rolle = SanctuaryChatRolle.ki;

  /// Wer geschrieben hat.
  final SanctuaryChatRolle rolle;

  /// Der Text.
  final String text;

  /// Der Gedankengang zum Text (Denkstufe an, sonst null).
  final String? gedanke;

  /// Wie lange das Modell für den Gedankengang gebraucht hat (in
  /// Sekunden, null = nicht gemessen, z. B. bei alten Gesprächen).
  ///
  /// NUTZERWUNSCH (21.12.2026): "Nachgedacht für X Sekunden" - die
  /// Dauer reist mit der Nachricht, damit sie auch im wiederher-
  /// gestellten Gespräch steht.
  final int? gedankeDauer;

  /// Der Anzeige-Name des Modells, das diese Nachricht geschrieben hat
  /// (bei Nachrichten des Menschen null).
  final String? absender;

  /// Ist das eine Nachricht des Menschen (nicht des Modells)?
  bool get istNutzer => rolle == SanctuaryChatRolle.nutzer;
}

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
  /// [systemPrompt] geht als ERSTE Nachricht mit Rolle 'system' an das
  /// Modell, [verlauf] ist das Gespräch bis hierher (chronologisch, mit
  /// der letzten Nachricht des Menschen am Ende).
  ///
  /// [denkstufe] (NUTZERWUNSCH 20.12.2026): Bei wahr soll das Modell
  /// WIRKLICH nachdenken - die Vorlage öffnet den Denk-Block (offizielle
  /// Form, siehe LFM3Template im Fork). Bei falsch bleibt alles wie
  /// bisher (leerer Block, direkte Antwort). Nur Modelle mit
  /// Reasoning-Unterstützung reagieren darauf.
  ///
  /// NUTZERWUNSCH (18.12.2026): "Der Chat soll mehr wie der Chat mit
  /// anderen echten Personen aufgebaut sein." Ein echtes Gespräch
  /// erinnert sich - deshalb bekommt das Modell den Verlauf und nicht
  /// nur die letzte Nachricht. Die Chat-Format-Vorlage sucht die Engine
  /// selbst (am Dateinamen des Modells).
  Stream<String> erzeuge(
    String systemPrompt,
    List<SanctuaryChatNachricht> verlauf, {
    int maxTokens = 384,
    double temperatur = 0.7,
    bool denkstufe = false,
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

  /// Der Pfad des Modells, bei dem der letzte Ladeversuch die App
  /// beendet hat (null = keiner bekannt).
  ///
  /// DER WEG (19.12.2026): Der Lade-Merker ist das Sicherheitsnetz für
  /// den stillen Absturz beim Laden (siehe SanctuaryLadeMerker). Die
  /// Oberfläche zeigt den Hinweis schon vor dem nächsten Ladeversuch -
  /// deshalb gehört die Frage in die Schnittstelle. Der Standard sagt
  /// "kein Unfall" - nachgebaute Engines im Test müssen sich nicht
  /// kümmern.
  Future<String?> ladeUnfall() async => null;

  /// Gilt die Sperre für dieses Modell in DIESEM App-Stand noch?
  ///
  /// DER WEG (20.12.2026, NUTZERBEFUND "wenn jetzt ein fix machst und
  /// es dann trotzdem nicht starten können weil das Zeug verweigert
  /// wurde"): Der Lade-Merker ist BUILD-BEZUGEN. Hat der Absturz in
  /// einem ANDEREN Build stattgefunden (also vor einem Update), sperrt
  /// er nicht mehr - der neue Build kann gefixt sein. Dann gibt es nur
  /// noch die Hinweiszeile, und geladen werden darf sofort.
  ///
  /// Der Standard "gesperrt" hält das alte Verhalten: eine
  /// nachgebaute Engine im Test, die einen Unfall meldet, sperrt wie
  /// bisher.
  Future<bool> ladeUnfallGesperrt(String pfad) async => true;

  /// Hebt die Sperre für einen Versuch auf (der Knopf "Trotzdem
  /// versuchen").
  ///
  /// DER WEG (20.12.2026): Der Eintrag des Merkers geht weg - die
  /// Engine legt ihn vor dem nächsten Laden ohnehin wieder an. Stirbt
  /// die App ein zweites Mal, gilt die Sperre also wieder: aufgehoben
  /// ist sie genau für den einen Versuch. Der Standard tut nichts -
  /// nachgebaute Engines im Test haben keinen Merker.
  Future<void> ladeUnfallLoesen(String pfad) async {}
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
  ///
  /// DER WEG (19.12.2026): Diese pauschale Meldung ist der NOTFALL -
  /// sobald der echte Grund bekannt ist, gilt [ladenMitGrund]. Der
  /// NUTZERBEFUND war genau diese Meldung ohne Bezug: "Das KI Modell
  /// lässt sich jetzt zwar importieren aber nicht laden" - dabei war
  /// der wahre Grund längst bekannt (nur nicht sichtbar).
  static const SanctuaryEngineFehler ladenFehlgeschlagen =
      SanctuaryEngineFehler(
        'laden_fehlt',
        'Das Modell ließ sich nicht laden. Vielleicht ist der Speicher '
            'zu voll.',
      );

  /// Das Modell ließ sich nicht laden - MIT dem echten Grund.
  ///
  /// M4 (nie still verschlucken): Der Grund eines gescheiterten
  /// Ladens wird dem Nutzer genannt - so wie beim Import-Fix, wo die
  /// Meldung "Die Datei wurde nicht gefunden" lange auch für "der
  /// Speicher ist voll" stand. [grund] ist die echte Ursache (z. B.
  /// die Meldung der Laufzeit: "unknown model architecture: 'lfm3'").
  factory SanctuaryEngineFehler.ladenMitGrund(String grund) =>
      SanctuaryEngineFehler(
        'laden_fehlt',
        'Das Modell ließ sich nicht laden. Grund: $grund',
      );

  /// Es ist gar kein Modell geladen (Erzeugung ohne Modell).
  static const SanctuaryEngineFehler keinModellGeladen = SanctuaryEngineFehler(
    'kein_modell',
    'Es ist gerade kein Modell geladen. Bitte lade zuerst das Modell.',
  );

  /// Der letzte Ladeversuch mit diesem Modell hat die App beendet.
  ///
  /// DER WEG (19.12.2026, NUTZERBEFUND "Wenn ich das KI Modell lade
  /// schließt sich die App"): Ein nativer Absturz oder ein Kill durch
  /// Androids Low-Memory-Killer beendet den Prozess ohne Meldung. Der
  /// Lade-Merker (siehe SanctuaryLadeMerker) macht diesen Fall beim
  /// nächsten Start sichtbar - und dieses Modell wird nicht noch ein
  /// Mal geladen (sonst: Endlosschleife App startet, lädt, stirbt).
  /// Die Wege heraus sind der Knopf "Trotzdem versuchen" (einmalig)
  /// und das Löschen des Modells in der Modell-Liste.
  factory SanctuaryEngineFehler.ladeUnfall(String modellName) =>
      SanctuaryEngineFehler(
        'lade_unfall',
        'Der letzte Ladeversuch mit "$modellName" hat die App beendet. '
            'Das Modell wird nicht automatisch noch einmal geladen - mit '
            '"Trotzdem versuchen" kannst du es einmalig doch versuchen '
            '(die App stürzt dabei möglicherweise erneut ab), oder '
            'entferne es über "Löschen" in der Modell-Liste. (Ursache '
            'meist: das Modell passt nicht zur Engine, oder der Speicher '
            'reichte nicht.)',
      );

  /// Der Grund eines Fehlers in einem Satz (für die Meldung).
  ///
  /// DER WEG: Bei einer PlatformException ist die Meldung der Grund
  /// (der Code ist nur ein Kürzel der Brücke) - und die Meldungen der
  /// Sprach-Laufzeit (llama.cpp) werden vollständig genannt, weil der
  /// Nutzer sie ausdrücklich sehen wollte (NUTZERBEFUND 19.12.2026).
  /// Nur bei UNBEKANNTEN Fehlern (25.12.2026, Sicherheitslinie) steht
  /// eine Kategorie statt eines rohen Exception-Texts - der Roh-Text
  /// bleibt im internen Protokoll. Nie wird der Grund verworfen (M4).
  static String ursache(Object fehler) {
    if (fehler is SanctuaryEngineFehler) {
      return fehler.text;
    }
    if (fehler is PlatformException) {
      return fehler.message ?? fehler.code;
    }
    return 'unerwarteter Fehler (${fehler.runtimeType})';
  }

  @override
  String toString() => 'SanctuaryEngineFehler($code): $text';
}
