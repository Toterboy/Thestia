// Der Import der KI-Modelle (Plan 0.11.0, der Sanctuary).
//
// ENTSCHEIDUNG DES BETREIBERS (27.11.2026): "KI Modelle muss man
// einfach selbst herunterladen." Der Nutzer holt die GGUF-Datei selbst
// (Browser, Dateimanager, PC) und importiert sie hier.
//
// DER WEG: Die App prüft die Datei (echtes GGUF? passt die Größe?), kopiert
// sie in ihr eigenes Verzeichnis (eine Datei im Download-Ordner wäre beim
// Aufräumen weg) und merkt sie sich.
//
// DIE PRÜFUNGEN:
//   * die Datei muss existieren und lesbar sein,
//   * sie muss eine GGUF-Datei sein (die Signatur "GGUF" am Anfang),
//   * sie muss zwischen 50 MB und 20 GB groß sein (das sind echte
//     Modelle - alles Kleine wäre keine brauchbare Datei).
//
// DER SPEICHER: Dart kann den freien Speicher des Geräts nicht
// auslesen (das gibt es nur mit einem Zusatz-Werkzeug). Der Import
// meldet deshalb die Größe des Modells - die App kann dem Nutzer
// sagen, wie viel Platz es braucht.
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'package:thestia/models/sanctuary/sanctuary_empfehlung.dart';
import 'package:thestia/utils/common/best_effort.dart';

/// Der Kurz-Name eines Modells aus seinem Dateinamen.
///
/// NUTZERWUNSCH (21.12.2026): "Lange Dateinamen KÜRZEN - für ALLE
/// importierten Modelle: 'LFM3-VL-2B-Q4_K_M.bin.gguf' -> 'LFM3-VL-2B'
/// (Quantisierung, Dateienden, Unterstriche-Punkte raus)." Und:
/// "Minus-Zeichen im Namen dürfen bleiben (nicht zu sehr
/// modifizieren)."
///
/// DIE REGEL (in dieser Reihenfolge):
///   1. Der reine Dateiname (ohne Verzeichnis).
///   2. Die DATEIENDUNGEN fallen weg - auch doppelt
///      (".bin.gguf", ".gguf", ".bin").
///   3. Ab der ersten QUANTISIERUNGS-Marke wird abgeschnitten: Muster
///      wie Q4_K_M, Q8_0, Q3_K_S, IQ3_XXS, IQ4_XS, F16, BF16, FP32
///      (egal ob groß, klein oder gemischt) - samt einem vorgelagerten
///      "UD-" (Unsloth-Ausgaben) und einem hinteren "GGUF"-Rest.
///   4. Die übrigen Trennzeichen werden gesprochen freundlich
///      vereinheitlicht: Unterstrich, Punkt und Leerzeichen werden zum
///      Bindestrich (EIN Bindestrich, Ränder abgeschnitten). Ein Punkt
///      zwischen zwei Ziffern bleibt (Versionsnummern wie "3.2" oder
///      "2.5" - "nicht zu sehr modifizieren"), und die Minus-Zeichen
///      des Namens bleiben ohnehin stehen.
///   5. BLIEBE NICHTS ÜBRIG (eine reine Quantisierungs-Datei), gilt
///      der Name ohne Dateiendungen.
String sanctuaryKurzName(String dateiname) {
  var name = dateiname.split(RegExp(r'[/\\]')).last;
  // 2. DIE DATEIENDUNGEN (auch doppelt: "x.bin.gguf").
  while (true) {
    final gekuerzt = name.replaceFirst(
      RegExp(r'\.(gguf|bin)$', caseSensitive: false),
      '',
    );
    if (gekuerzt == name) break;
    name = gekuerzt;
  }
  final notName = name;
  // 3. AB DER QUANTISIERUNG: das Muster sitzt zwischen Trennzeichen
  // (oder am Rand) - Q4_K_M, IQ3_XXS, Q8_0, F16, BF16, FP32 ...
  final quant = RegExp(
    r'(?:^|[-_.\s])(?:ud[-_.\s]+)?'
    r'(?:iq[0-8](?:[_\-.][a-z0-9]+){0,3}|q[0-8](?:[_\-.][a-z0-9]+){0,3}|'
    r'bf16|fp16|fp32|f16|f32)(?=$|[-_.\s])',
    caseSensitive: false,
  );
  final treffer = quant.firstMatch(name);
  var kurz = treffer == null ? name : name.substring(0, treffer.start);
  // Ein hinterer "GGUF"-Rest bleibt manchmal stehen (z. B.
  // "modell-gguf.gguf").
  kurz = kurz.replaceFirst(RegExp(r'[-_.\s]+gguf$', caseSensitive: false), '');
  // 4. DIE TRENZEICHEN: Unterstrich, Punkt und Leerzeichen werden zum
  // Bindestrich - der Punkt zwischen zwei Ziffern bleibt (Versionen).
  final text = StringBuffer();
  for (var i = 0; i < kurz.length; i++) {
    final zeichen = kurz[i];
    final punktZwischenZiffern =
        zeichen == '.' &&
        i > 0 &&
        i + 1 < kurz.length &&
        _istZiffer(kurz[i - 1]) &&
        _istZiffer(kurz[i + 1]);
    if (zeichen == '_' ||
        zeichen == ' ' ||
        (zeichen == '.' && !punktZwischenZiffern)) {
      text.write('-');
    } else {
      text.write(zeichen);
    }
  }
  var sauber = text
      .toString()
      .replaceAll(RegExp(r'-{2,}'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  // 5. DER NOTFALL: nichts übrig (eine reine Quantisierungs-Datei).
  if (sauber.isEmpty) sauber = notName;
  return sauber;
}

/// Ist das Zeichen eine Ziffer (für den Punkt in Versionsnummern)?
bool _istZiffer(String zeichen) =>
    zeichen.codeUnitAt(0) >= 48 && zeichen.codeUnitAt(0) <= 57;

/// Kann ein Modell mit diesem Namen nachdenken (Denkstufe)?
///
/// NUTZERWUNSCH (20.12.2026): "NUR anzeigen bei Modellen, die Reasoning
/// unterstützen (LFM3 erkennbar am Namen/Metadaten; Gemma 4 E2B kann es
/// z. B. nicht)." Erkannt wird die LFM3-Familie am Namen - dieselbe
/// Erkennung, die auch die Chat-Vorlage der Engine wählt (siehe
/// ChatTemplates.kt im Fork). Der Weg über den Namen ist ehrlich
/// bescheiden: er gilt, solange es keine Metadaten in der Datei gibt.
bool sanctuaryKannDenken(String modellName) {
  final name = modellName.toLowerCase();
  return name.contains('lfm3') || name.contains('lfm-3');
}

/// Ist ein Modell mit diesem Namen multimodal (kann Bilder lesen)?
///
/// NUTZERWUNSCH (20.12.2026, Halterung für v0.12): Das Plus-Symbol zum
/// Bild-Anhang erscheint NUR bei multimodalen Modellen. Erkannt wird
/// die Familie am Namen ('-vl', 'vision', 'mmproj') - solche Modelle
/// gibt es in dieser Version noch nicht, deshalb bleibt der Knopf
/// versteckt, bis dieses Merkmal wahr ist.
bool sanctuaryIstMultimodal(String modellName) {
  final name = modellName.toLowerCase();
  return name.contains('-vl') ||
      name.contains('_vl') ||
      name.contains('vl-') ||
      name.contains('vision') ||
      name.contains('mmproj') ||
      name.contains('multimodal');
}

/// Ein importiertes Modell (auf dem Gerät).
class SanctuaryModell {
  const SanctuaryModell({
    required this.pfad,
    required this.groesseBytes,
    required this.importiertAm,
    this.empfehlungId,
    this.eigenerName,
  });

  /// Der Pfad der Datei (im App-Verzeichnis).
  final String pfad;

  /// Die Größe in Bytes.
  final int groesseBytes;

  /// Wann es importiert wurde.
  final DateTime importiertAm;

  /// Die Empfehlung, zu der es gehört (null = ein fremdes Modell).
  final String? empfehlungId;

  /// Der eigene Name des Modells (NUTZERWUNSCH 21.12.2026).
  ///
  /// "MODELL UMBENENNEN: kleines STIFT-SYMBOL … der eigene Name ersetzt
  /// den Dateinamen in der Anzeige (und bleibt gespeichert, pro
  /// Modell/Datei)." Null = nicht umbenannt, dann gilt die Regel aus
  /// Dateiname und Katalog (siehe [anzeigeName]).
  final String? eigenerName;

  /// Der Name (der Dateiname).
  ///
  /// DER WEG: Auf Windows trennt ein Backslash - deshalb wird auf
  /// beide Trenner geachtet.
  String get name {
    final datei = pfad.split(RegExp(r'[/\\]')).last;
    return datei.isEmpty ? pfad : datei;
  }

  /// Die Größe in MB (gerundet).
  int get groesseMb => (groesseBytes / (1024 * 1024)).round();

  /// Kann dieses Modell nachdenken (Denkstufe)?
  ///
  /// NUTZERWUNSCH (20.12.2026): "NUR anzeigen bei Modellen, die
  /// Reasoning unterstützen (LFM3 erkennbar am Namen/Metadaten)." Die
  /// Glühbirne der Eingabe hängt an diesem Merkmal.
  bool get kannDenken => sanctuaryKannDenken(name);

  /// Kann dieses Modell Bilder lesen (multimodal)?
  ///
  /// NUTZERWUNSCH (20.12.2026, v0.12): Die Halterung für den Bild-
  /// Anhang ist fertig - das Plus-Symbol neben dem Eingabefeld zeigt
  /// sich NUR bei multimodalen Modellen. Solche Modelle gibt es in
  /// dieser Version noch nicht (mmproj kommt mit v0.12), deshalb bleibt
  /// der Knopf versteckt, bis dieses Merkmal wahr ist.
  bool get multimodal => sanctuaryIstMultimodal(name);

  /// Der Anzeige-Name des Modells.
  ///
  /// NUTZERWUNSCH (20.12.2026): "Die Modell-Antworten sollen das MODELL
  /// ALS ABSENDER zeigen" - im Gespräch heißt eine Blase dann "Gemma 4
  /// E2B" und nicht "gemma-4-e2b-it-q4_k_m.gguf".
  ///
  /// NUTZERWUNSCH (21.12.2026): "Lange Dateinamen KÜRZEN" und
  /// "MODELL UMBENENNEN" - die Reihenfolge ist:
  ///   1. der EIGENE Name (gespeichert, pro Modell/Datei),
  ///   2. der Katalog-Name (wiedererkannte Empfehlung, z. B. "Gemma 4
  ///      E2B"),
  ///   3. der gekürzte Dateiname (siehe [sanctuaryKurzName], z. B.
  ///      "LFM3-VL-2B" statt "LFM3-VL-2B-Q4_K_M.bin.gguf").
  String get anzeigeName {
    final eigen = eigenerName?.trim();
    if (eigen != null && eigen.isNotEmpty) return eigen;
    return SanctuaryKatalog.passendZu(name)?.name ?? sanctuaryKurzName(name);
  }

  /// Dasselbe Modell mit einem eigenen Namen (null = zurücksetzen).
  SanctuaryModell mitName(String? name) => SanctuaryModell(
    pfad: pfad,
    groesseBytes: groesseBytes,
    importiertAm: importiertAm,
    empfehlungId: empfehlungId,
    eigenerName: name,
  );

  /// Passt das Modell zu einer Empfehlung?
  ///
  /// DER WEG: Über den Dateinamen (die Modelle heißen nach dem
  /// Repository). Eine Prüfung des Inhalts wäre der bessere Weg - der
  /// Dateiname reicht für den Hinweis.
  bool passtZu(SanctuaryEmpfehlung empfehlung) {
    return SanctuaryKatalog.passendZu(name)?.id == empfehlung.id;
  }
}

/// Warum ein Import nicht geklappt hat.
class SanctuaryImportFehler {
  const SanctuaryImportFehler(this.code, this.text);

  /// Der Code (für die Oberfläche).
  final String code;

  /// Der Text (deutsch).
  final String text;

  static const SanctuaryImportFehler dateiFehlt = SanctuaryImportFehler(
    'datei_fehlt',
    'Die Datei wurde nicht gefunden.',
  );
  static const SanctuaryImportFehler keinGguf = SanctuaryImportFehler(
    'kein_gguf',
    'Das ist keine GGUF-Datei (die Signatur "GGUF" fehlt am Anfang).',
  );
  static const SanctuaryImportFehler zuKlein = SanctuaryImportFehler(
    'zu_klein',
    'Die Datei ist zu klein für ein Sprachmodell (mindestens 50 MB).',
  );
  static const SanctuaryImportFehler zuGross = SanctuaryImportFehler(
    'zu_gross',
    'Die Datei ist zu groß für das Modell (höchstens 20 GB).',
  );

  /// Das Kopieren ist gescheitert (meist: der Speicher ist voll).
  ///
  /// DER WEG: Der Fehler ist eigens benannt - vorher landete jeder
  /// Fehler beim Kopieren bei "Die Datei wurde nicht gefunden", und das
  /// war die falsche Antwort: Die Datei war da, der Speicher nicht.
  static const SanctuaryImportFehler kopierenFehlgeschlagen =
      SanctuaryImportFehler(
        'kopieren_fehlt',
        'Die Datei konnte nicht kopiert werden. Ist der Speicher voll?',
      );
}

/// Das Ergebnis eines Imports.
class SanctuaryImportErgebnis {
  const SanctuaryImportErgebnis.erfolg(this.modell) : fehler = null;

  const SanctuaryImportErgebnis.fehler(this.fehler) : modell = null;

  /// Das importierte Modell (null, wenn es nicht geklappt hat).
  final SanctuaryModell? modell;

  /// Der Grund (null, wenn es geklappt hat).
  final SanctuaryImportFehler? fehler;

  /// Hat es geklappt?
  bool get ok => modell != null;
}

/// Der Dienst: die importierten Modelle und der Import.
class SanctuaryModellService {
  SanctuaryModellService({
    this.basis,
    this.mindestGroesseMb = 50,
    this.maxGroesseMb = 20000,
  });

  /// Das Verzeichnis, in dem die Modelle liegen (im Test ein Temp-Ordner).
  final Directory? basis;

  /// Die kleinste Datei, die als Modell gilt (in MB).
  ///
  /// DER GRUND: Der Wert ist ein Parameter - im Test wird eine winzige
  /// Datei benutzt (ein 60-MB-Test wäre langsam).
  final double mindestGroesseMb;

  /// Die größte Datei, die noch sinnvoll ist (in MB).
  final double maxGroesseMb;

  /// Das Verzeichnis der Modelle (im App-Support-Ordner).
  Future<Directory> _verzeichnis() async {
    final ordner = basis;
    final ziel =
        ordner ??
        Directory('${(await getApplicationSupportDirectory()).path}/sanctuary');
    if (!await ziel.exists()) {
      await ziel.create(recursive: true);
    }
    return ziel;
  }

  /// Die importierten Modelle (das neueste zuerst).
  Future<List<SanctuaryModell>> importierteModelle() async {
    final ordner = await _verzeichnis();
    if (!await ordner.exists()) return const <SanctuaryModell>[];
    final liste = <SanctuaryModell>[];
    await for (final eintrag in ordner.list()) {
      if (eintrag is! File) continue;
      if (!eintrag.path.toLowerCase().endsWith('.gguf')) continue;
      final stat = await eintrag.stat();
      liste.add(
        SanctuaryModell(
          pfad: eintrag.path,
          groesseBytes: stat.size,
          importiertAm: stat.modified,
        ),
      );
    }
    liste.sort((a, b) => b.importiertAm.compareTo(a.importiertAm));
    return liste;
  }

  /// Importiert eine GGUF-Datei.
  ///
  /// DER WEG: prüfen, kopieren, merken. Die Originaldatei bleibt, wo
  /// sie ist (der Nutzer hat sie heruntergeladen - die App stört ihn
  /// nicht damit).
  ///
  /// SPEICHER (18.12.2026, NUTZERBEFUND): Der Import stürzte bei
  /// großen GGUF-Modellen mit OutOfMemoryError ab - weil das
  /// Datei-Auswahl-Plugin die GANZE Datei in den Speicher lud
  /// (1099627824 Byte-Allokation für eine 1,1-GB-Datei, Java-Heap der
  /// App nur 256 MB). Gefixt im Fork
  /// third_party/file_selector_android (THESTIA-PATCH 3). DIESE
  /// Methode bleibt die zweite Verteidigungslinie: das Kopieren unten
  /// läuft über `File.copy`, das die Datei mit einem kleinen Puffer
  /// Stück für Stück durchreicht - der Speicherverbrauch wächst nicht
  /// mit der Dateigröße. Kein Schritt dieses Wegs darf die Datei als
  /// Ganzes in den Speicher holen (kein Ganz-Datei-Puffer, kein
  /// Einlesen in eine Byte-Liste); das sichert
  /// test/technical/import_streaming_test.dart ab.
  Future<SanctuaryImportErgebnis> importieren(String quelldatei) async {
    final quelle = File(quelldatei);
    if (!await quelle.exists()) {
      return const SanctuaryImportErgebnis.fehler(
        SanctuaryImportFehler.dateiFehlt,
      );
    }
    final fehler = await _pruefe(quelle);
    if (fehler != null) {
      return SanctuaryImportErgebnis.fehler(fehler);
    }

    final ordner = await _verzeichnis();
    final ziel = File('${ordner.path}/${_dateiname(quelle.path)}');
    // AUDIT 4 (H3): erst in eine Zwischen-Datei kopieren, dann
    // umbenennen. Scheitert der Kopiervorgang (z. B. "Speicher voll"),
    // blieb bisher eine HALB kopierte Datei zurück - sie wurde als
    // Modell gelistet und scheiterte beim Laden mit einer kryptischen
    // Meldung. rename im selben Ordner ist atomar.
    final zwischen = File('${ziel.path}.tmp');
    final kopiert = await bestEffortOr<bool>(
      'sanctuary.import kopieren',
      () async {
        await quelle.copy(zwischen.path);
        await zwischen.rename(ziel.path);
        return true;
      },
      false,
    );
    if (!kopiert) {
      // Der Rest der halben Datei darf nicht liegenbleiben.
      await bestEffort(
        'sanctuary.import Rest entfernen',
        () => zwischen.delete(),
      );
      return const SanctuaryImportErgebnis.fehler(
        SanctuaryImportFehler.kopierenFehlgeschlagen,
      );
    }
    final stat = await ziel.stat();
    return SanctuaryImportErgebnis.erfolg(
      SanctuaryModell(
        pfad: ziel.path,
        groesseBytes: stat.size,
        importiertAm: stat.modified,
      ),
    );
  }

  /// Löscht ein importiertes Modell (die Datei im App-Verzeichnis).
  Future<void> loeschen(String pfad) async {
    await bestEffortOr<void>('sanctuary.loeschen', () async {
      final datei = File(pfad);
      if (await datei.exists()) await datei.delete();
    }, null);
  }

  /// Die Prüfungen vor dem Import (null = alles in Ordnung).
  Future<SanctuaryImportFehler?> _pruefe(File quelle) async {
    final stat = await quelle.stat();
    final mb = stat.size / (1024 * 1024);
    if (mb < mindestGroesseMb) return SanctuaryImportFehler.zuKlein;
    if (mb > maxGroesseMb) return SanctuaryImportFehler.zuGross;

    // DIE SIGNATUR: Eine GGUF-Datei beginnt mit "GGUF".
    //
    // SPEICHER (18.12.2026): Gelesen werden bewusst nur die ersten
    // 4 Bytes (openRead(0, 4) - das Ende ist exklusiv, gemessen: 4
    // Bytes). Der Prüf-Kopf darf nie wachsen: auch bei einem
    // 20-GB-Modell bleiben es 4 Bytes, nie ein Ganz-Datei-Puffer.
    final kopf = await bestEffortOr<List<int>>(
      'sanctuary.kopf lesen',
      () async {
        final bytes = await quelle
            .openRead(0, 4)
            .fold<List<int>>(<int>[], (vorher, bytes) => [...vorher, ...bytes]);
        return bytes;
      },
      const <int>[],
    );
    if (String.fromCharCodes(kopf) != 'GGUF') {
      return SanctuaryImportFehler.keinGguf;
    }
    return null;
  }

  /// Der Name, unter dem das Modell gespeichert wird.
  String _dateiname(String quelle) {
    final datei = quelle.split(RegExp(r'[/\\]')).last;
    return datei.toLowerCase().endsWith('.gguf') ? datei : '$datei.gguf';
  }
}
