// Die empfohlenen KI-Modelle für den Sanctuary (Plan 0.11.0).
//
// ENTSCHEIDUNG DES BETREIBERS (27.11.2026): "KI Modelle muss man
// einfach selbst herunterladen. Ein paar könnte man aber vielleicht als
// Empfehlung nennen oder so."
//
// DER WEG: Die App lädt NICHTS selbst herunter - der Nutzer holt die
// GGUF-Datei selbst (Browser, Dateimanager, PC) und importiert sie.
// Die App nennt dazu ein paar Empfehlungen: Name, Herkunft, Größe,
// RAM-Bedarf und Lizenz.
//
// WARUM DAS GUT IST: Die App ruft keinen fremden Dienst ab - kein
// Metadatenabruf, keine IP-Adresse bei einem US-Anbieter. Wer das Modell
// herunterlädt, entscheidet das selbst (und kann einen eigenen Spiegel
// nehmen). Das Drittlandproblem stellt sich damit nicht.

/// Ein empfohlenes Modell.
///
/// DER HINWEIS: Die Angaben sind Empfehlungen, keine Garantie - die
/// Lizenz hängt vom jeweiligen Repository ab und muss vor dem Download
/// geprüft werden. Deshalb steht sie hier als Text und nicht als
/// durchgesetzte Bedingung.
class SanctuaryEmpfehlung {
  const SanctuaryEmpfehlung({
    required this.id,
    required this.name,
    required this.herkunft,
    required this.groesseMb,
    required this.ramMb,
    this.ramMbBis,
    required this.lizenz,
    required this.beschreibung,
    required this.quantisierungen,
    required this.kannDenken,
    required this.kannBilder,
  });

  /// Der technische Name (der Schlüssel in der Liste).
  final String id;

  /// Der Name, den der Nutzer sieht.
  final String name;

  /// Woher das Modell kommt (die Firma und das Lager).
  final String herkunft;

  /// Die Größe der Datei in MB (die übliche Variante Q4_K_M).
  final int groesseMb;

  /// Wie viel RAM das Modell beim Laden UND Betrieb braucht (untere
  /// Grenze des realistischen Peaks, in MB).
  ///
  /// BEFUND (20.12.2026, Zettel-Punkt "RAM-Schätzungen"): Die alten
  /// Werte ("noch ein GB obendrauf") waren DEUTLICH zu optimistisch -
  /// eine Nachmessung von Gemma 4 E2B (Datei 1,1 GB) zeigte 2,7-3,4 GB
  /// Peak beim Laden mit -c 2048 -b 512 (PC-Messung b13501): Gewichte,
  /// KV-Cache, Rechenpuffer UND der Lade-Überhang brauchen zusammen
  /// ein Vielfaches der Datei. Die App darf Geräte nicht zu optimistisch
  /// einschätzen - deshalb hier ehrliche Peaks, und wo nur geschätzt
  /// ist, eine Spanne ([ramMbBis]) oder "ca." in [ramSpanne].
  final int ramMb;

  /// Die obere Grenze des RAM-Bedarfs in MB (null = nur eine grobe
  /// "ca."-Angabe ohne bekannte Spanne).
  final int? ramMbBis;

  /// Der RAM-Bedarf als ehrlicher Text: "2,7 bis 3,4 GB" bei bekannter
  /// Spanne, sonst "ca. X GB".
  String get ramSpanne {
    String gb(int mb) {
      final text = (mb / 1000).toStringAsFixed(1).replaceAll('.', ',');
      return text.endsWith(',0') ? text.substring(0, text.length - 2) : text;
    }

    final bis = ramMbBis;
    if (bis != null && bis > ramMb) return '${gb(ramMb)} bis ${gb(bis)} GB';
    return 'ca. ${gb(ramMb)} GB';
  }

  /// Die Lizenz (ein Hinweis - vor dem Download prüfen).
  final String lizenz;

  /// Wofür das Modell gut ist.
  final String beschreibung;

  /// Die Quantisierungen, die es davon gibt.
  final List<String> quantisierungen;

  /// Kann das Modell vor der Antwort nachdenken (Denkstufe)?
  ///
  /// RECHERCHE (21.12.2026, Quellen im Bericht): Die Familie LFM3
  /// ("Thinking: the model reasons step by step before it answers",
  /// Modellkarte LiquidAI/LFM3-VL-2B) und Spark-X2.5 (Thinking-Modus
  /// standardmäßig an, XHToken/Spark-X2.5 README) und Qwen 3.5 (4B:
  /// "thinking mode on by default", Qwen/Qwen3.5-4B) denken sichtbar
  /// nach. Die Gemma-4-Familie hat KEINEN Denk-Modus - dort gibt es
  /// kein `enable_thinking` und keine Gedankenblöcke. Die Karten
  /// sagen das ehrlich, statt jedes Modell gleich aussehen zu lassen.
  final bool kannDenken;

  /// Kann das Modell Bilder lesen (multimodal)?
  ///
  /// RECHERCHE (21.12.2026, Quellen im Bericht): Gemma 4 (alle
  /// Größen), Qwen 3.5 (früh verschmolzenes Vision-Modell) und
  /// LFM3-VL ("VL" = Vision-Language) lesen Bilder - Spark-X2.5 ist
  /// reines Text-Modell. WICHTIG für die Ehrlichkeit der Karten: DIE
  /// LAUFZEIT der App kann heute noch KEINE Bilder (v0.12) - das
  /// steht als klarer Zusatz auf jeder Karte, die Bilder kann.
  ///
  /// FÜR BILDER BRAUCHT ES MEHR ALS DIE GGUF-DATEI: llama.cpp lädt
  /// zum Modell zusätzlich die kleine Projektions-Datei (mmproj, z.
  /// B. "mmproj-LFM3-VL-2B-Q8_0.gguf", ca. 200 MB) - sie übersetzt
  /// die Bildmerkmale in die Sprache des Modells. Ohne sie bleibt es
  /// ein Text-Modell.
  final bool kannBilder;

  /// Der Text für die Oberfläche (der Schlüssel im l10n).
  String get textKey => 'sanctuary.model.$id';

  /// Der Text für die Lizenz (der Schlüssel im l10n).
  ///
  /// DER WEG: Die Lizenz ist ein Hinweis, kein Download - deshalb steht
  /// sie in den Texten und nicht im Code.
  String get lizenzTextKey => 'sanctuary.lizenz.$id';

  /// Die Größe je Quantisierung (in MB).
  ///
  /// DER WEG: Die Werte sind Erfahrungswerte - das genaue Gewicht hängt
  /// vom Aufbau des Modells ab (die Zahl der Schichten, die
  /// Architektur). Sie helfen beim Planen ("passt das noch auf meinen
  /// Speicher?"), sie sind keine Zusage. Die Basis ist [groesseMb] (die
  /// übliche Variante Q4_K_M).
  Map<String, int> get quantisierungenGroessen {
    final ergebnis = <String, int>{};
    for (final q in quantisierungen) {
      ergebnis[q] = switch (q) {
        'Q3_K_S' => (groesseMb * 0.85).round(),
        'IQ3' => (groesseMb * 0.70).round(),
        'Q5_K_M' => (groesseMb * 1.15).round(),
        'Q6_K' => (groesseMb * 1.30).round(),
        _ => groesseMb,
      };
    }
    return ergebnis;
  }
}

/// Der Katalog: die Modelle, die die App empfiehlt.
///
/// DER KATALOG IST EINE INFORMATION, KEIN DOWNLOAD: Die App nennt die
/// Modelle - heruntergeladen wird selbst.
///
/// DIE GRÖSSEN: Sie stammen aus dem Plan (27.11.2026) und sind
/// Erfahrungswerte für die mobile Nutzung. Sie können je nach
/// Quantisierung abweichen - der Import prüft die tatsächliche Größe
/// und warnt, wenn der Speicher nicht reicht.
class SanctuaryKatalog {
  SanctuaryKatalog._();

  /// Die Stufe 1: kompakt und akkusparend (für die meisten Geräte).
  static const List<SanctuaryEmpfehlung> stufe1 = <SanctuaryEmpfehlung>[
    SanctuaryEmpfehlung(
      id: 'gemma4e2b',
      name: 'Gemma 4 E2B',
      herkunft: 'Google (Hugging Face)',
      groesseMb: 1100,
      // GEMESSEN (PC-Messung b13501): 2,7-3,4 GB Peak beim Laden mit
      // -c 2048 -b 512. Die alten 1,5 GB waren die Datei plus ein GB -
      // und damit zu knapp für KV-Cache, Rechenpuffer und Lade-Überhang.
      ramMb: 2700,
      ramMbBis: 3400,
      lizenz: 'Apache-2.0 (Prüfen vor dem Download)',
      beschreibung: 'Kompakt und schnell - das Modell für die meisten Geräte.',
      quantisierungen: <String>['Q4_K_M', 'Q5_K_M', 'Q3_K_S'],
      // GEMMA-4-FORSCHUNG (21.12.2026): Bilder JA (ViT-Bildencoder,
      // auch Audio), aber KEIN Denk-Modus - deshalb kannDenken: false.
      kannDenken: false,
      kannBilder: true,
    ),
    SanctuaryEmpfehlung(
      id: 'spark25',
      name: 'Spark-X2.5 1.7B',
      herkunft: 'iFlytek (Hugging Face)',
      groesseMb: 1200,
      // UNGEMESSEN: dieselbe Größenklasse wie Gemma 4 E2B, deshalb
      // dieselbe Größenordnung plus Reserve ("ca. 3 bis 4 GB").
      ramMb: 3000,
      ramMbBis: 4000,
      lizenz: 'Lizenz des Repositorys prüfen',
      beschreibung:
          'Gut im Deutschen, kompakt - eine gute Wahl für lange Texte.',
      quantisierungen: <String>['Q4_K_M', 'Q5_K_M', 'Q3_K_S'],
      // SPARK-X2.5-FORSCHUNG (21.12.2026): Ein Denk-Modus ist da
      // (standardmäßig an, abschaltbar) - aber das Modell ist reines
      // TEXT-Modell ("Input: Text, Image (no)"), deshalb kannBilder:
      // false.
      kannDenken: true,
      kannBilder: false,
    ),
    // LFM3-VL-2B (NEU 21.12.2026, NUTZERWUNSCH "Punkt F"): "kann
    // LFM3-VL-2B Bilder (ja, VL = Vision-Language) und was BRAUCHT es
    // dafür (mmproj)?" - beides steht jetzt ehrlich auf der Karte:
    // Bilder JA, und die App sagt dazu, dass ihre eigene Bild-Funktion
    // noch kommt (v0.12). Das Modell gehört zur LFM3-Familie, die die
    // Laufzeit ohnehin am besten kennt (eigene Chat-Vorlage mit
    // sichtbarer Denkstufe).
    SanctuaryEmpfehlung(
      id: 'lfm3vl2b',
      name: 'LFM3-VL-2B',
      herkunft: 'Liquid AI (Hugging Face)',
      groesseMb: 1100,
      // UNGEMESSEN: dieselbe Größenklasse wie Gemma 4 E2B (Datei
      // 1,1 GB bei Q4_K_M) - deshalb dieselbe Größenordnung. Für
      // Bilder braucht das Modell zusätzlich die kleine
      // Projektions-Datei (mmproj, ca. 200 MB); die kommt erst mit
      // der Bild-Funktion (v0.12) dazu.
      ramMb: 2700,
      ramMbBis: 3400,
      lizenz: 'LFM Open License (Prüfen vor dem Download)',
      beschreibung: 'Klein, sieht Bilder und denkt vor der Antwort nach.',
      quantisierungen: <String>['Q4_K_M', 'Q5_K_M', 'Q6_K'],
      // LFM3-FORSCHUNG (21.12.2026): "it reasons step by step before
      // it answers" (Modellkarte LiquidAI/LFM3-VL-2B) und VL =
      // Vision-Language - Bilder und sogar Videos, nativ in der
      // Auflösung.
      kannDenken: true,
      kannBilder: true,
    ),
  ];

  /// Die Stufe 2: großer und gründlicher (braucht mehr RAM und Speicher).
  static const List<SanctuaryEmpfehlung> stufe2 = <SanctuaryEmpfehlung>[
    SanctuaryEmpfehlung(
      id: 'qwen35',
      name: 'Qwen 3.5 4B',
      herkunft: 'Alibaba (Hugging Face)',
      groesseMb: 2900,
      // UNGEMESSEN: 4-B-Klasse mit fast 3 GB Gewicht - Gewichte plus
      // KV-Cache, Rechenpuffer und Lade-Überhang ("ca. 5,5 bis 6,5 GB").
      ramMb: 5500,
      ramMbBis: 6500,
      lizenz: 'Apache-2.0 (Prüfen vor dem Download)',
      beschreibung:
          'Gründlicher und sprachstark - für lange, schwierige Texte.',
      quantisierungen: <String>['Q4_K_M', 'Q5_K_M', 'Q6_K', 'IQ3'],
      // QWEN-3.5-FORSCHUNG (21.12.2026): Die 4B ist von Anfang an
      // multimodal (Text, Bilder, Video) und hat einen Denk-Modus,
      // der standardmäßig AN ist (abschaltbar).
      kannDenken: true,
      kannBilder: true,
    ),
    SanctuaryEmpfehlung(
      id: 'gemma4e4b',
      name: 'Gemma 4 E4B',
      herkunft: 'Google (Hugging Face)',
      groesseMb: 2500,
      // UNGEMESSEN: aus der E2B-Messung hochgerechnet (2,5-fache
      // Gewichte, größerer KV-Cache und Puffer) - "ca. 5 bis 6 GB".
      ramMb: 5000,
      ramMbBis: 6000,
      lizenz: 'Apache-2.0 (Prüfen vor dem Download)',
      beschreibung:
          'Ausgewogen und schnell - der beste Kompromiss aus Qualität und '
          'Größe.',
      quantisierungen: <String>['Q4_K_M', 'Q5_K_M', 'Q6_K', 'IQ3'],
      // GEMMA-4-FORSCHUNG (21.12.2026): wie die kleine Schwester -
      // Bilder JA, aber KEIN Denk-Modus.
      kannDenken: false,
      kannBilder: true,
    ),
    SanctuaryEmpfehlung(
      id: 'spark25gross',
      name: 'Spark-X2.5 4B',
      herkunft: 'iFlytek (Hugging Face)',
      groesseMb: 2900,
      // UNGEMESSEN: wie Qwen 3.5 4B - "ca. 5,5 bis 6,5 GB".
      ramMb: 5500,
      ramMbBis: 6500,
      lizenz: 'Lizenz des Repositorys prüfen',
      beschreibung:
          'Gut im Deutschen, tiefer in der Reflexion - für lange Gespräche.',
      quantisierungen: <String>['Q4_K_M', 'Q5_K_M', 'Q6_K'],
      // SPARK-X2.5-FORSCHUNG (21.12.2026): Denk-Modus ja (wie das
      // kleine Modell), aber reines Text-Modell - keine Bilder.
      kannDenken: true,
      kannBilder: false,
    ),
  ];

  /// Alle Empfehlungen (die leichte Stufe zuerst).
  static List<SanctuaryEmpfehlung> get alle => <SanctuaryEmpfehlung>[
    ...stufe1,
    ...stufe2,
  ];

  /// Die Empfehlung mit diesem technischen Namen (null, wenn unbekannt).
  static SanctuaryEmpfehlung? nachId(String id) {
    for (final e in alle) {
      if (e.id == id) return e;
    }
    return null;
  }

  /// Die Empfehlung, die zum Dateinamen passt (null, wenn keine).
  ///
  /// DER WEG: Der Dateiname nennt das Modell (die Dateien heißen nach
  /// dem Repository). Bei zwei ähnlichen Namen ("spark25" und
  /// "spark25gross") gewinnt der LÄNGERE - sonst würde das kleine Modell
  /// immer zum großen passen.
  ///
  /// AUDIT 4 (M1): Beide Seiten werden NORMALISIERT (Bindestriche,
  /// Punkte, Unterstriche raus). Echte Dateinamen tragen Trennzeichen
  /// ("gemma-4-e2b-q4_k_m.gguf"), die Katalog-IDs nicht ("gemma4e2b") -
  /// der reine contains-Vergleich erkannte damit JEDE echte Datei
  /// nicht und warnte fälschlich vor einem "Fremdmodell".
  static SanctuaryEmpfehlung? passendZu(String dateiname) {
    final kurz = _normalisiert(dateiname);
    SanctuaryEmpfehlung? best;
    for (final e in alle) {
      if (!kurz.contains(_normalisiert(e.id))) continue;
      if (best == null || e.id.length > best.id.length) best = e;
    }
    return best;
  }

  /// Ein Name ohne Trennzeichen (für den Vergleich).
  static String _normalisiert(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'[-_.\s]'), '');
}
