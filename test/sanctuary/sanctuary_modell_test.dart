// Die KI-Modelle des Sanctuary: der Katalog der Empfehlungen und der
// Import (Plan 0.11.0).
//
// ENTSCHEIDUNG DES BETREIBERS (27.11.2026): "KI Modelle muss man
// einfach selbst herunterladen. Ein paar könnte man aber vielleicht als
// Empfehlung nennen oder so."
//
// WAS HIER GEPRÜFT WIRD:
//   * der Katalog nennt Name, Größe, RAM-Bedarf, Lizenz und die
//     Quantisierungen (die App lädt nichts selbst),
//   * der Import nimmt eine echte GGUF-Datei an und legt sie in das
//     App-Verzeichnis,
//   * eine Datei ohne GGUF-Signatur, eine zu kleine und eine zu große
//     werden abgewiesen (mit dem Grund),
//   * eine fehlende Datei wird abgewiesen,
//   * die importierten Modelle werden gelistet und können gelöscht
//     werden.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/models/sanctuary/sanctuary_empfehlung.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/storage/local_storage.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('thesia_sanctuary');
  });

  tearDown(() async {
    if (temp.existsSync()) {
      temp.deleteSync(recursive: true);
    }
  });

  /// Schreibt eine Datei (mit oder ohne GGUF-Signatur).
  File schreibeDatei(String name, {bool mitGguf = true, int bytes = 4096}) {
    final datei = File('${temp.path}/$name');
    datei.writeAsBytesSync(<int>[
      if (mitGguf) ...<int>[0x47, 0x47, 0x55, 0x46], // "GGUF"
      ...List<int>.filled(bytes, 0),
    ]);
    return datei;
  }

  /// Der Dienst (mit winzigen Grenzen - ein 60-MB-Test wäre langsam).
  SanctuaryModellService dienst() => SanctuaryModellService(
    basis: Directory('${temp.path}/modelle'),
    mindestGroesseMb: 0.001,
    maxGroesseMb: 1,
  );

  group('Der Katalog der Empfehlungen', () {
    test('nennt die Modelle mit ihren Angaben', () {
      expect(SanctuaryKatalog.alle, isNotEmpty);
      for (final empfehlung in SanctuaryKatalog.alle) {
        expect(
          empfehlung.name,
          isNotEmpty,
          reason: 'Jedes Modell braucht einen Namen.',
        );
        expect(empfehlung.herkunft, isNotEmpty);
        expect(
          empfehlung.groesseMb,
          greaterThan(500),
          reason: 'Ein Sprachmodell ist größer als das.',
        );
        // BEFUND 20.12.2026: stand hier nur "größer als die halbe
        // Datei" - die Schätzungen waren deshalb zu optimistisch
        // durchgerutscht. Jetzt: Datei plus Reserve (Details in
        // test/sanctuary/sanctuary_ram_schaetzung_test.dart).
        expect(
          empfehlung.ramMb,
          greaterThanOrEqualTo(empfehlung.groesseMb + 1000),
          reason: 'RAM-Schätzung: Datei plus Reserve für KV, Puffer, Laden.',
        );
        expect(empfehlung.lizenz, isNotEmpty);
        expect(empfehlung.quantisierungen, isNotEmpty);
        expect(empfehlung.textKey, startsWith('sanctuary.model.'));
      }
    });

    test('hat die leichte Stufe zuerst', () {
      expect(SanctuaryKatalog.stufe1, isNotEmpty);
      expect(SanctuaryKatalog.stufe2, isNotEmpty);
      expect(
        SanctuaryKatalog.alle.first.id,
        SanctuaryKatalog.stufe1.first.id,
        reason:
            'Die leichte Stufe kommt zuerst - sie passt auf die meisten '
            'Geräte.',
      );
    });

    test('findet ein Modell über seinen Namen', () {
      final erstes = SanctuaryKatalog.alle.first;
      expect(SanctuaryKatalog.nachId(erstes.id)?.name, erstes.name);
      expect(SanctuaryKatalog.nachId('gibtesnicht'), isNull);
    });

    test('erkennt echte Dateinamen mit Trennzeichen', () {
      // AUDIT 4 (M1): echte Dateinamen tragen Bindestriche und Punkte
      // ("gemma-4-e2b-q4_k_m.gguf"), die Katalog-IDs nicht. Ohne
      // Normalisierung wurde JEDE echte Datei nicht erkannt und als
      // "Fremdmodell: ungeprüfte Qualität" gewarnt.
      expect(
        SanctuaryKatalog.passendZu('gemma-4-e2b-q4_k_m.gguf')?.id,
        'gemma4e2b',
      );
      expect(SanctuaryKatalog.passendZu('Qwen3.5-Q4_K_M.gguf')?.id, 'qwen35');
    });

    test('bei zwei passenden Namen gewinnt der längere', () {
      expect(
        SanctuaryKatalog.passendZu('spark-2-5-gross-q4.gguf')?.id,
        'spark25gross',
        reason: 'Das große Modell darf nicht zum kleinen passen.',
      );
      expect(SanctuaryKatalog.passendZu('spark-2-5-q4.gguf')?.id, 'spark25');
    });

    test('eine unbekannte Datei bleibt fremd', () {
      expect(
        SanctuaryKatalog.passendZu('unbekanntes-modell.gguf'),
        isNull,
        reason:
            'Nur echte Empfehlungen dürfen als geprüft gelten - sonst '
            'verschwindet die Warnung vor Fremdmodellen.',
      );
    });

    test('nennt die Größe je Quantisierung', () {
      final empfehlung = SanctuaryKatalog.alle.first;
      final groessen = empfehlung.quantisierungenGroessen;

      expect(groessen.keys.toSet(), empfehlung.quantisierungen.toSet());
      expect(
        groessen['Q4_K_M'],
        empfehlung.groesseMb,
        reason: 'Die Basis ist die übliche Variante Q4_K_M.',
      );
      expect(
        groessen['Q3_K_S']!,
        lessThan(groessen['Q4_K_M']!),
        reason: 'Q3_K_S ist kleiner als Q4_K_M.',
      );
      expect(
        groessen['Q5_K_M']!,
        greaterThan(groessen['Q4_K_M']!),
        reason: 'Q5_K_M ist größer als Q4_K_M.',
      );
    });
  });

  group('Die Merkmale aus der Forschung (21.12.2026)', () {
    // PUNKT F (NUTZERWUNSCH 21.12.2026): "Eigentlich sollte Gemma 4
    // E2B doch multimodal sein und Bilder unterstützen?" - ja, und
    // die Karten sagen es jetzt ehrlich, zusammen mit dem, was das
    // Modell NICHT kann. BELEGT (Web-/Modell-Doku, Quellen im
    // Bericht):
    //   * Gemma 4 (E2B/E4B): Bilder JA (ViT-Bildencoder, braucht wie
    //     alle llama.cpp-Vision-Modelle die mmproj-Projektionsdatei),
    //     Denk-Modus NEIN (kein enable_thinking, keine Gedankenblöcke),
    //   * LFM3-VL-2B: Bilder JA (VL = Vision-Language, dazu braucht es
    //     die mmproj-Datei), Denken JA ("it reasons step by step
    //     before it answers"),
    //   * Spark-X2.5: Denken JA (Thinking-Modus standardmäßig an),
    //     Bilder NEIN (reines Text-Modell),
    //   * Qwen 3.5 4B: Bilder JA (Text/Bild/Video), Denken JA
    //     (standardmäßig an).
    test('jedes Modell trägt seine Merkmale', () {
      final merkmale = <String, (bool, bool)>{
        'gemma4e2b': (false, true),
        'spark25': (true, false),
        'lfm3vl2b': (true, true),
        'qwen35': (true, true),
        'gemma4e4b': (false, true),
        'spark25gross': (true, false),
      };
      expect(
        merkmale.keys.toSet(),
        SanctuaryKatalog.alle.map((e) => e.id).toSet(),
        reason: 'Jedes Modell des Katalogs hat diese Merkmale.',
      );
      for (final eintrag in merkmale.entries) {
        final e = SanctuaryKatalog.nachId(eintrag.key)!;
        expect(e.kannDenken, eintrag.value.$1, reason: '${e.name}: Nachdenken');
        expect(e.kannBilder, eintrag.value.$2, reason: '${e.name}: Bilder');
      }
    });

    test('LFM3-VL-2B ist als Vorschlag dabei und wird erkannt', () {
      // PUNKT F: "was BRAUCHT es dafür (mmproj)?" - die Antwort steht
      // auf der Karte, dazu muss das Modell IM Katalog sein.
      final e = SanctuaryKatalog.nachId('lfm3vl2b');
      expect(e, isNotNull, reason: 'Die mmproj-Lehre braucht eine Karte.');
      expect(e!.kannBilder, isTrue);
      expect(e.kannDenken, isTrue);
      expect(
        SanctuaryKatalog.passendZu('LFM3-VL-2B-QAD-Q4_0.gguf')?.id,
        'lfm3vl2b',
        reason: 'Der echte Dateiname muss zur Empfehlung passen.',
      );
    });
  });

  group('Der Import', () {
    test('nimmt eine GGUF-Datei an', () async {
      final quelle = schreibeDatei('gemma4e2b-q4.gguf');

      final ergebnis = await dienst().importieren(quelle.path);

      expect(ergebnis.ok, isTrue, reason: 'Die Datei ist ein Modell.');
      expect(ergebnis.fehler, isNull);
      final modell = ergebnis.modell!;
      expect(modell.name, 'gemma4e2b-q4.gguf');
      expect(modell.groesseBytes, greaterThan(0));
      // Die Datei liegt jetzt im App-Verzeichnis.
      expect(File(modell.pfad).existsSync(), isTrue);
    });

    test('weist eine Datei ohne GGUF-Signatur ab', () async {
      final quelle = schreibeDatei('bild.png', mitGguf: false);

      final ergebnis = await dienst().importieren(quelle.path);

      expect(ergebnis.ok, isFalse);
      expect(ergebnis.fehler?.code, 'kein_gguf');
    });

    test('weist eine zu kleine Datei ab', () async {
      final quelle = schreibeDatei('winzig.gguf', bytes: 10);

      final ergebnis = await dienst().importieren(quelle.path);

      expect(ergebnis.ok, isFalse);
      expect(ergebnis.fehler?.code, 'zu_klein');
    });

    test('weist eine fehlende Datei ab', () async {
      final ergebnis = await dienst().importieren(
        '${temp.path}/gibtesnicht.gguf',
      );

      expect(ergebnis.ok, isFalse);
      expect(ergebnis.fehler?.code, 'datei_fehlt');
    });

    test('listet die importierten Modelle', () async {
      await dienst().importieren(schreibeDatei('a.gguf').path);
      await dienst().importieren(schreibeDatei('b.gguf').path);

      final modelle = await dienst().importierteModelle();

      expect(modelle, hasLength(2));
      expect(
        modelle.map((m) => m.name),
        containsAll(<String>['a.gguf', 'b.gguf']),
      );
    });

    test('ein Modell lässt sich löschen', () async {
      final ergebnis = await dienst().importieren(schreibeDatei('a.gguf').path);
      final pfad = ergebnis.modell!.pfad;

      await dienst().loeschen(pfad);

      expect(File(pfad).existsSync(), isFalse);
      expect(await dienst().importierteModelle(), isEmpty);
    });

    test('ein Modell passt zu seiner Empfehlung', () async {
      final empfehlung = SanctuaryKatalog.alle.first;
      final ergebnis = await dienst().importieren(
        schreibeDatei('${empfehlung.id}-q4.gguf').path,
      );

      expect(
        ergebnis.modell!.passtZu(empfehlung),
        isTrue,
        reason:
            'Der Dateiname verrät das Modell - so kann die App die '
            'passende Empfehlung anbieten.',
      );
    });
  });

  group('Der Import über den Provider', () {
    test('ein Fehler beim Kopieren wird als Fehler gemeldet', () async {
      // DER WEG: Der Dienst kann beim Kopieren scheitern (der Speicher
      // ist voll). Der Provider fängt das ab und nennt den Grund -
      // vorher stand dort "Die Datei wurde nicht gefunden", und das war
      // die falsche Antwort: Die Datei war da, der Speicher nicht.
      final container = ProviderContainer(
        overrides: <Override>[
          sanctuaryModellServiceProvider.overrideWithValue(_KaputterDienst()),
          // Der Provider merkt sich inzwischen auch den letzten
          // Lade-Unfall im lokalen Speicher - im Test ein RAM-Speicher.
          localStorageProvider.overrideWithValue(_Speicher()),
        ],
      );
      addTearDown(container.dispose);

      final ergebnis = await container
          .read(sanctuaryModelleProvider.notifier)
          .importieren('/gibtesnicht.gguf');

      expect(ergebnis.ok, isFalse);
      expect(ergebnis.fehler?.code, 'kopieren_fehlt');
    });
  });
}

/// Ein Dienst, dessen Import immer scheitert.
class _KaputterDienst extends SanctuaryModellService {
  @override
  Future<SanctuaryImportErgebnis> importieren(String pfad) async {
    throw StateError('Der Speicher ist voll.');
  }
}

/// Der schnelle Zwischenspeicher im RAM (für den Provider-Test).
class _Speicher implements LocalStorage {
  final Map<String, String> _daten = <String, String>{};

  @override
  Future<void> saveString(String key, String value) async =>
      _daten[key] = value;

  @override
  Future<String?> getString(String key) async => _daten[key];

  @override
  Future<void> saveBool(String key, bool value) async =>
      _daten[key] = value.toString();

  @override
  Future<bool?> getBool(String key) async =>
      _daten[key] == null ? null : _daten[key] == 'true';

  @override
  Future<void> remove(String key) async => _daten.remove(key);

  @override
  Future<void> saveInt(String key, int value) async =>
      _daten[key] = value.toString();

  @override
  Future<int?> getInt(String key) async =>
      _daten[key] == null ? null : int.tryParse(_daten[key]!);
}
