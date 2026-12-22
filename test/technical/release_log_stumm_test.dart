// Die Stummschaltung der Diagnose-Ausgaben (Sicherheits-Check Punkt 1).
//
// WAS HIER GEPRÜFT WIRD:
//   * appLog gibt im Stumm-Modus (und damit im Release) nichts aus,
//   * ohne Stumm-Modus geht die Meldung wie gewohnt an debugPrint -
//     Tests können die Ausgabe weiter aufzeichnen,
//   * lib/ enthält KEINE rohen debugPrint-/print-Aufrufe mehr (die
//     Quelltext-Prüfung hält das fest, damit es nicht zurückwächst),
//   * es bleibt GENAU EIN bewusster Betriebs-Log (developer.log in
//     passkey_auth.dart, mit dokumentiertem Grund) - alle anderen
//     Ausgaben laufen über appLog und sind im Release stumm.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/utils/common/app_log.dart';

void main() {
  group('appLog', () {
    tearDown(() => appLogStumm = false);

    test('im Stumm-Modus kommt nichts an', () {
      final protokoll = <String>[];
      final vorher = debugPrint;
      debugPrint = (nachricht, {wrapWidth}) {
        if (nachricht != null) protokoll.add(nachricht);
      };
      addTearDown(() => debugPrint = vorher);

      appLogStumm = true;
      appLog('darf nicht erscheinen');

      expect(protokoll, isEmpty, reason: 'Release heißt: keine Ausgabe.');
    });

    test('ohne Stumm-Modus geht die Meldung an debugPrint', () {
      final protokoll = <String>[];
      final vorher = debugPrint;
      debugPrint = (nachricht, {wrapWidth}) {
        if (nachricht != null) protokoll.add(nachricht);
      };
      addTearDown(() => debugPrint = vorher);

      appLog('[Test] eine Meldung');

      expect(
        protokoll,
        ['[Test] eine Meldung'],
        reason:
            'Im Debug-Betrieb bleibt die Ausgabe erhalten - sonst wäre '
            'die Fehlersuche tot.',
      );
    });

    test(
      'im Stumm-Modus füllt die Meldung trotzdem den Diagnose-Puffer',
      () async {
        final protokoll = <String>[];
        final vorher = debugPrint;
        debugPrint = (nachricht, {wrapWidth}) {
          if (nachricht != null) protokoll.add(nachricht);
        };
        addTearDown(() => debugPrint = vorher);

        // DER RELEASE-FALL (Sparsamkeits-Prüfung Punkt A4): Die Ausgabe
        // ist stumm - die Meldung darf aber nicht spurlos verschwinden.
        // Sie geht in den Diagnose-Puffer, aus dem der Bug-Report einen
        // Ausschnitt mitbestätigt mitschicken kann. Sonst ist ein
        // Feldfehler doppelt unsichtbar (keine Ausgabe, kein Protokoll).
        await DiagnosePuffer.setzeZurueck();
        appLogStumm = true;
        appLog('[Test] nur im Puffer');
        appLogStumm = false;

        expect(protokoll, isEmpty, reason: 'Stumm heißt: keine Ausgabe.');
        final ausschnitt = await DiagnosePuffer.ausschnitt();
        expect(
          ausschnitt,
          contains('nur im Puffer'),
          reason:
              'appLog schweigt beim Drucken, schreibt aber in den Puffer - '
              'genau das macht den Ausweg aus der Diagnose-Sackgasse aus.',
        );
        await DiagnosePuffer.setzeZurueck();
      },
    );
  });

  group('lib/ hat keine rohen Ausgaben mehr', () {
    /// Alle Dart-Dateien unter lib/.
    Iterable<File> dateien() =>
        Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'));

    test('kein debugPrint und kein print außerhalb der erlaubten Datei', () {
      final funde = <String>[];
      for (final datei in dateien()) {
        final name = datei.path.replaceAll('\\', '/');
        if (name.endsWith('utils/common/app_log.dart')) continue;
        final zeilen = datei.readAsLinesSync();
        for (var i = 0; i < zeilen.length; i++) {
          final roh = zeilen[i].trim();
          // Kommentare dürfen über die Funktionen sprechen.
          if (roh.startsWith('//') || roh.startsWith('*')) continue;
          if (roh.contains('debugPrint(') || roh.contains('print(')) {
            funde.add('$name:${i + 1}');
          }
        }
      }
      expect(
        funde,
        isEmpty,
        reason:
            'Rohe Ausgaben laufen auch im Release weiter (logcat, '
            'Debugger). Alles gehört über appLog - gefunden: $funde',
      );
    });

    test('genau ein bewusster Betriebs-Log bleibt', () {
      final betriebsLogs = <String>[];
      for (final datei in dateien()) {
        final name = datei.path.replaceAll('\\', '/');
        final zeilen = datei.readAsLinesSync();
        for (var i = 0; i < zeilen.length; i++) {
          final roh = zeilen[i].trim();
          if (roh.startsWith('//') || roh.startsWith('*')) continue;
          final istLog =
              roh.contains('developer.log(') ||
              RegExp(r'(?<![\w.])log\(').hasMatch(roh);
          if (istLog) betriebsLogs.add('$name:${i + 1}');
        }
      }
      expect(
        betriebsLogs,
        hasLength(1),
        reason:
            'Höchstens EINE bewusste Betriebsmeldung darf im Release '
            'sichtbar bleiben (dokumentiert in passkey_auth.dart) - '
            'gefunden: $betriebsLogs',
      );
      expect(
        betriebsLogs.single,
        contains('services/auth/passkey_auth.dart'),
        reason: 'Der erlaubte Betriebs-Log ist der dokumentierte.',
      );
    });
  });
}
