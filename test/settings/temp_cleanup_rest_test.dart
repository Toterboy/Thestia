// Die ÜBERLEBENSRESTE der Sprachpfade (Aufräumen der Temp-Dateien).
//
// ANLASS (01.12.2026, Sicherheitsprüfung): Der Aufräum-Lauf
// (lib/utils/common/temp_cleanup.dart) kannte nur zwei Präfixe
// (`thestia_incoming_`, `wisp_incoming_`). Drei weitere Pfade schreiben
// entschlüsselte Audio-Dateien ins Temp-Verzeichnis und löschen sie im
// Normalfall sofort - nach einem Absturz/Abbruch blieben sie jedoch
// liegen, und das Sicherheitsnetz räumte sie NICHT auf:
//   * `thestia_call_*.m4a`  die Sprachpakete eines Anrufs (Wiedergabe),
//   * `thestia_ptt_*.m4a`   das "Sprechen"-Mikrofon des Anrufs,
//   * `thestia_voice_*.m4a` die eigene Sprachnachricht vor dem Versand.
//
// WAS HIER GEPRÜFT WIRD:
//   * alle drei Reste werden gelöscht,
//   * eine gleichnamige Nicht-Audio-Datei bleibt liegen,
//   * die alten Präfixe funktionieren weiter (Regression).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thestia/utils/common/temp_cleanup.dart';

/// Der Kanal, über den path_provider den Temp-Ordner nennt.
const MethodChannel _pfadKanal = MethodChannel(
  'plugins.flutter.io/path_provider',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('thestia_temp_rest');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pfadKanal, (anfrage) async {
          if (anfrage.method == 'getTemporaryDirectory') return tempDir.path;
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pfadKanal, null);
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  /// Legt eine Datei im Temp-Verzeichnis an.
  Future<File> datei(String name, [String inhalt = 'x']) async {
    final f = File('${tempDir.path}${Platform.pathSeparator}$name');
    await f.writeAsString(inhalt);
    return f;
  }

  test(
    'Anruf-Audio, PTT-Aufnahme und Sprachnachricht werden geloescht',
    () async {
      final anruf = await datei('thestia_call_1700000000000.m4a');
      final ptt = await datei('thestia_ptt_1700000000001.m4a');
      final sprache = await datei('thestia_voice_1700000000002.m4a');

      await cleanupDecryptedTempFiles();

      // DER GRUND: Das E2E-Versprechen gilt auch nach einem Absturz.
      // Was hier liegen bleibt, ist von jedem Programm auf dem Gerät
      // lesbar - die Wiedergabe-Datei eines Anrufs enthält genau die
      // Gespräche, die verschlüsselt übertragen wurden.
      expect(anruf.existsSync(), isFalse, reason: 'Anruf-Audio blieb liegen');
      expect(ptt.existsSync(), isFalse, reason: 'PTT-Aufnahme blieb liegen');
      expect(
        sprache.existsSync(),
        isFalse,
        reason: 'Sprachnachricht blieb liegen',
      );
    },
  );

  test('eine gleichnamige Nicht-Audio-Datei bleibt liegen', () async {
    // TREFFERGENAUIGKEIT: Nur .m4a sind Reste der Sprachpfade. Ein Bild
    // oder Log mit ähnlichem Namen darf nicht mitgelöscht werden.
    final bild = await datei('thestia_call_1700000000000.png');
    final log = await datei('thestia_voice_1700000000002.log');

    await cleanupDecryptedTempFiles();

    expect(bild.existsSync(), isTrue);
    expect(log.existsSync(), isTrue);
  });

  test('die alten Praefixe funktionieren weiter', () async {
    // REGRESSION: Die Erweiterung darf die ursprünglichen Fälle
    // (Audit M-17) nicht ausgebremst haben.
    final neu = await datei('thestia_incoming_1.m4a');
    final alt = await datei('wisp_incoming_2.m4a');

    await cleanupDecryptedTempFiles();

    expect(neu.existsSync(), isFalse);
    expect(alt.existsSync(), isFalse);
  });
}
