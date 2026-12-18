// Der Modell-Import der Sanctuary streamt - er lädt nie die ganze
// Datei in den Speicher (18.12.2026).
//
// NUTZERBEFUND (18.12.2026): "Der Import ist fehlgeschlagen:
// java.lang.Exception: Failed to read file: content://...
// (java.lang.OutOfMemoryError: failed to allocate a 1099627824 byte
// allocation ... Growth limit 268435456.)"
//
// Die gescheiterte Allokation war EXAKT die Dateigröße (1,1 GB): das
// Datei-Auswahl-Plugin (third_party/file_selector_android) las die
// gewählte Datei in einem Stück in einen Byte-Puffer, weil die
// Pigeon-Antwort FileResponse.bytes den Dateiinhalt verlangte. Nicht
// der Speicher des Telefons war das Problem - der Java-Heap der App
// ist auf 256 MB begrenzt (Growth Limit).
//
// WAS HIER FESTGEHALTEN WIRD:
//
//   * Kein Weg des Imports liest die Datei als Ganzes: weder der
//     Dienst (lib/services/sanctuary/sanctuary_modell_service.dart)
//     noch der Plugin-Fork.
//   * Der Dienst kopiert mit einer Puffer-Schleife (File.copy) und
//     liest für die GGUF-Prüfung nur 4 Bytes (openRead(0, 4)).
//   * Der Plugin-Fork allokiert keinen Datei-Puffer mehr
//     (FileResponse.bytes bleibt leer) und die Dart-Seite baut ein
//     dateibasiertes XFile - gelesen wird von der gestreamten Kopie
//     im App-Cache.
//
// Der Test ist statisch: er liest die Quelltexte wie sie sind (im Stil
// von test/security/report_image_server_test.dart). Kommentare werden
// dabei ausgeblendet - sie zitieren absichtlich den alten, gepatchten
// Code.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';

/// Der Quelltext ohne //-Kommentare (für die statischen Prüfungen).
///
/// DER GRUND: Die Kommentare an den gepatchten Stellen zitieren
/// bewusst den alten Code ("new byte[size]", "readFully"). Geprüft
/// wird der ausführbare Code - nicht seine Erläuterung.
String ohneKommentare(String text) {
  return text
      .split('\n')
      .map((zeile) {
        final stelle = zeile.indexOf('//');
        return stelle >= 0 ? zeile.substring(0, stelle) : zeile;
      })
      .join('\n');
}

void main() {
  group('Der Importpfad streamt (keine Ganz-Datei-Allokation)', () {
    late String dienst;

    setUpAll(() {
      dienst = ohneKommentare(
        File('lib/services/sanctuary/sanctuary_modell_service.dart')
            .readAsStringSync(),
      );
    });

    test('der Dienst liest die Datei nie als Ganzes', () {
      expect(
        dienst.contains('readAsBytes'),
        isFalse,
        reason:
            'readAsBytes würde die ganze Datei (bis 20 GB) in den '
            'Speicher holen - genau das ließ den Import bei großen '
            'Modellen mit OutOfMemoryError sterben.',
      );
      expect(
        dienst.contains('readAsBytesSync'),
        isFalse,
        reason: 'Auch die synchrone Ganz-Datei-Lesung bleibt verboten.',
      );
      expect(
        dienst.contains('BytesBuilder'),
        isFalse,
        reason:
            'Ein BytesBuilder sammelt den Inhalt an - auch das ist '
            'eine Ganz-Datei-Allokation.',
      );
    });

    test('das Kopieren läuft als Puffer-Schleife (File.copy)', () {
      expect(
        dienst.contains('.copy('),
        isTrue,
        reason:
            'File.copy reicht die Datei mit einem kleinen Puffer Stück '
            'für Stück durch - der Speicherbedarf wächst nicht mit der '
            'Dateigröße.',
      );
    });

    test('der Prüf-Kopf bleibt bei 4 Bytes', () {
      expect(
        dienst.contains('openRead(0, 4)'),
        isTrue,
        reason:
            'Für die GGUF-Signatur werden nur die ersten 4 Bytes '
            'gelesen. Das muss so bleiben - auch bei einem 20-GB-Modell.',
      );
    });
  });

  group('Der Plugin-Fork lädt die Datei nicht in den Speicher', () {
    late String api;
    late String dateiWerkzeuge;
    late String dartSeite;

    setUpAll(() {
      const wurzel =
          'third_party/file_selector_android/android/src/main/java/'
          'dev/flutter/packages/file_selector_android';
      api = ohneKommentare(
        File('$wurzel/FileSelectorApiImpl.java').readAsStringSync(),
      );
      dateiWerkzeuge = ohneKommentare(
        File('$wurzel/FileUtils.java').readAsStringSync(),
      );
      dartSeite = ohneKommentare(
        File(
          'third_party/file_selector_android/lib/src/file_selector_android.dart',
        ).readAsStringSync(),
      );
    });

    test('toFileResponse allokiert keinen Datei-Puffer mehr', () {
      expect(
        api.contains('new byte[size]'),
        isFalse,
        reason:
            'Das war die Stelle des Absturzes: eine Allokation in '
            'Dateigröße (1099627824 Byte für die 1,1-GB-Datei).',
      );
      expect(
        api.contains('readFully'),
        isFalse,
        reason: 'readFully füllte den Ganz-Datei-Puffer.',
      );
      expect(
        api.contains('readAllBytes'),
        isFalse,
        reason: 'Auch readAllBytes wäre eine Ganz-Datei-Lesung.',
      );
      expect(
        api.contains('openInputStream'),
        isFalse,
        reason:
            'Der Inhalt wird nur noch in FileUtils gestreamt kopiert - '
            'FileSelectorApiImpl öffnet selbst keinen Datenstrom mehr.',
      );
    });

    test('FileResponse.bytes bleibt leer', () {
      expect(
        api.contains('new byte[0]'),
        isTrue,
        reason:
            'Die Pigeon-Antwort verlangt ein bytes-Feld - es bleibt '
            'leer, der Inhalt liegt als Kopie im App-Cache.',
      );
    });

    test('die Kopie in FileUtils ist eine kleine Puffer-Schleife', () {
      expect(
        dateiWerkzeuge.contains('new byte[4 * 1024]'),
        isTrue,
        reason: 'Der Kopierpuffer bleibt bei 4 KB.',
      );
      expect(
        dateiWerkzeuge.contains('readAllBytes'),
        isFalse,
        reason: 'Auch hier gilt: kein Ganz-Datei-Puffer.',
      );
      expect(
        dateiWerkzeuge.contains('new byte[size]'),
        isFalse,
        reason: 'Keine Allokation in Dateigröße.',
      );
    });

    test('die Dart-Seite baut ein dateibasiertes XFile', () {
      expect(
        dartSeite.contains('XFile.fromData'),
        isFalse,
        reason:
            'XFile.fromData(file.bytes) hielt die ganze Datei im '
            'Speicher (und der Nachrichten-Kanal kopierte sie ein '
            'zweites Mal).',
      );
      expect(
        dartSeite.contains('XFile(file.path'),
        isTrue,
        reason:
            'Das XFile zeigt auf die gestreamte Kopie im App-Cache - '
            'gelesen wird nur, was gebraucht wird.',
      );
      expect(
        dartSeite.contains('file.bytes'),
        isFalse,
        reason: 'Der Dateiinhalt berührt den Dart-Heap nicht mehr.',
      );
    });
  });

  group('Die Import-Pipeline arbeitet speicherschonend', () {
    late Directory temp;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('thesia_import_stream');
    });

    tearDown(() async {
      if (temp.existsSync()) {
        await temp.delete(recursive: true);
      }
    });

    /// Schreibt eine GGUF-Datei der Größe [bytes] - als Strom, in
    /// kleinen Stücken (auch der Test hält die Datei nie als Ganzes).
    Future<File> schreibeGgufDatei(String name, int bytes) async {
      final datei = File('${temp.path}/$name');
      final ausgabe = datei.openWrite();
      ausgabe.add(const <int>[0x47, 0x47, 0x55, 0x46]); // "GGUF"
      final stueck = List<int>.filled(64 * 1024, 7);
      var rest = bytes - 4;
      while (rest > 0) {
        final n = rest < stueck.length ? rest : stueck.length;
        ausgabe.add(stueck.sublist(0, n));
        rest -= n;
      }
      await ausgabe.flush();
      await ausgabe.close();
      return datei;
    }

    test('eine 2-MB-Datei wird vollständig übernommen', () async {
      final quelle = await schreibeGgufDatei('modell.gguf', 2 * 1024 * 1024);
      final dienst = SanctuaryModellService(
        basis: Directory('${temp.path}/modelle'),
        mindestGroesseMb: 0.001,
        maxGroesseMb: 10,
      );

      final ergebnis = await dienst.importieren(quelle.path);

      expect(ergebnis.ok, isTrue, reason: 'Der Import muss gelingen.');
      expect(
        File(ergebnis.modell!.pfad).lengthSync(),
        2 * 1024 * 1024,
        reason: 'Die Kopie ist vollständig - nicht abgeschnitten.',
      );
    });

    test('der Speicher wächst nicht mit der Dateigröße', () async {
      // DER BEWEIS: Eine Datei, die VIEL größer ist als der erlaubte
      // Speicherzuwachs. Läse der Weg die Datei als Ganzes, müsste der
      // Spitzenbedarf um mindestens die Dateigröße steigen - genau das
      // tötete den Import auf dem Gerät (dort: 1,1 GB gegen 256 MB
      // Java-Heap). Ein vorheriger Lauf erwärmt die Wegstrecke, damit
      // kein einmaliges Aufwärmen als Zuwachs zählt.
      const dateiGroesse = 16 * 1024 * 1024;
      const erlaubterZuwachs = 8 * 1024 * 1024;
      final quelle = await schreibeGgufDatei('gross.gguf', dateiGroesse);
      final dienst = SanctuaryModellService(
        basis: Directory('${temp.path}/modelle'),
        mindestGroesseMb: 0.001,
        maxGroesseMb: 100,
      );

      await dienst.importieren(quelle.path); // Der erwärmende Lauf.
      final vorher = ProcessInfo.maxRss;
      final ergebnis = await dienst.importieren(quelle.path);
      final zuwachs = ProcessInfo.maxRss - vorher;

      expect(ergebnis.ok, isTrue, reason: 'Der Import muss gelingen.');
      expect(
        zuwachs,
        lessThan(erlaubterZuwachs),
        reason:
            'Beim Kopieren von $dateiGroesse Byte wuchs der '
            'Spitzenbedarf um $zuwachs Byte - erlaubt sind höchstens '
            '$erlaubterZuwachs Byte. Streaming bleibt unter dieser '
            'Grenze, eine Ganz-Datei-Lesung liegt immer darüber.',
      );
    });
  });
}
