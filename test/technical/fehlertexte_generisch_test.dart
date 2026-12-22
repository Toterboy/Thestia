// Generische Fehlermeldungen (Sicherheits-Check Punkt 2).
//
// WAS HIER GEPRÜFT WIRD:
//   * in lib/ wird KEIN Rohfehler mehr in eine Meldung eingestreut
//     (keine "{'error': ...}"-Übergabe an L10n),
//   * die Texte tragen keine Fehler-Platzhalter mehr - mit GENAU
//     EINER dokumentierten Ausnahme (die Verbindungsdiagnose des
//     Chats zeigt bewusst den letzten Fehler, damit Nutzer ihn
//     melden können),
//   * die alte Vorlage "Fehler: {error}" ist verschwunden.
//
// Der Rest ist Verhalten und steht in den angepassten Fällen der
// Bildschirm-Tests (z. B. test/screens/zufallchat_verbindung_test.dart).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';

void main() {
  /// Alle Dart-Dateien unter lib/.
  Iterable<File> dateien() =>
      Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));

  group('die Nutzeroberfläche zeigt keine Rohfehler mehr', () {
    test('keine Übergabe von Rohfehlern an die Texte', () {
      final funde = <String>[];
      final muster = RegExp(
        r"'(error|fehler)':\s*[^,}]*($\e\b|toString|message)",
        multiLine: true,
      );
      for (final datei in dateien()) {
        final name = datei.path.replaceAll('\\', '/');
        final zeilen = datei.readAsLinesSync();
        for (var i = 0; i < zeilen.length; i++) {
          if (muster.hasMatch(zeilen[i])) funde.add('$name:${i + 1}');
        }
      }
      expect(
        funde,
        isEmpty,
        reason:
            'Rohfehler (Exception-Strings, HTTP-Status) gehören nicht '
            'auf den Bildschirm - gefunden: $funde',
      );
    });

    test('die Fehler-Vorlage "Fehler: {error}" ist verschwunden', () {
      expect(
        L10n.tWithoutContext('common.errorWith'),
        isNot('Fehler: {error}'),
      );
      for (final datei in Directory(
        'lib/l10n/strings',
      ).listSync().whereType<File>()) {
        expect(
          datei.readAsStringSync().contains('common.errorWith'),
          isFalse,
          reason:
              'Die Vorlage lädt dazu ein, Rohfehler anzuzeigen - sie ist '
              'durch generische Meldungen ersetzt.',
        );
      }
    });

    test('nur die Verbindungsdiagnose darf noch einen Platzhalter haben', () {
      final mitPlatzhalter = <String>[];
      for (final datei in Directory(
        'lib/l10n/strings',
      ).listSync().whereType<File>()) {
        final zeilen = datei.readAsLinesSync();
        for (var i = 0; i < zeilen.length; i++) {
          if (!zeilen[i].contains('{error}')) continue;
          mitPlatzhalter.add('${datei.path}:${i + 1}: ${zeilen[i].trim()}');
        }
      }
      expect(
        mitPlatzhalter,
        everyElement(contains('chat.connError')),
        reason:
            'Die bewusste Ausnahme ist die Verbindungsdiagnose des '
            'Chats ("Letzter Fehler"): sie gehört zum Melden von '
            'Problemen und ist auf die Diagnose-Zeile begrenzt. '
            'Gefunden: $mitPlatzhalter',
      );
    });
  });
}
