// SICHERUNG (25.12.2026) für den "exit 3"-Fehler im Live-Aufräumen.
//
// BEFUND: psql ersetzt Variablen (:'konto_a') NICHT innerhalb eines
// $$-Blocks. Der alte Kontroll-Block des Aufräum-Skripts scheiterte
// deshalb unter psql mit einem Syntaxfehler, ON_ERROR_STOP=1 machte
// daraus exit 3 - und weil der Fehler mitten in der Transaktion war,
// rollte die ganze Aufräum-Transaktion zurück: es wurde nie etwas
// gelöscht und die Testdaten der Testpuppen stapelten sich.
//
// DIESE SICHERUNG hält die zwei Heil-Regeln fest:
//   1. Konten-Variablen stehen NIE in einem $$-Block (sondern werden
//      vorher über set_config in die Sitzung gehoben und im Block per
//      current_setting gelesen),
//   2. das Match-Aufräumen hat kein Zeitfenster (ein Fenster wie
//      "nur die letzten 2 Stunden" ließ alten Müll ewig liegen).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final quelle = File('tool/db/cleanup_transit_testdata.sql')
      .readAsStringSync();

  /// Der Text ohne alle $$-Zitate (genau dort ersetzt psql nichts).
  String ohneDollarBloecke(String text) =>
      text.replaceAll(RegExp(r'\$\$.*?\$\$', dotAll: true), '');

  test(r'die Konten-Variablen stehen NIE in einem $$-Block', () {
    expect(
      RegExp(r"\$\$.*?':konto_[ab]'", dotAll: true).hasMatch(quelle),
      isFalse,
      reason:
          'psql ersetzt :\'konto_a\'/:\'konto_b\' nicht innerhalb eines '
          '\$\$-Blocks - der Block scheitert dann mit einem Syntaxfehler '
          '(exit 3) und rollt die ganze Aufraeum-Transaktion zurueck '
          '(Befund 25.12.2026). Die Konten gehen vorher ueber set_config '
          'in die Sitzung und werden im Block per current_setting gelesen.',
    );
    expect(
      ohneDollarBloecke(quelle).contains(":'konto_a'"),
      isTrue,
      reason: 'Ohne die Variablen wuerde das Skript gar nicht aufraeumen.',
    );
  });

  test('der Kontroll-Block liest die Konten ueber current_setting', () {
    expect(quelle.contains("set_config('thestia.konto_a'"), isTrue);
    expect(quelle.contains("set_config('thestia.konto_b'"), isTrue);
    expect(quelle.contains("current_setting('thestia.konto_a')"), isTrue);
    expect(quelle.contains("current_setting('thestia.konto_b')"), isTrue);
  });

  test('das Match-Aufraeumen hat kein Zeitfenster', () {
    expect(
      quelle.contains('interval'),
      isFalse,
      reason:
          'Ein Zeitfenster (z. B. "nur die letzten 2 Stunden") ließ '
          'aeltere Test-Matches fuer immer liegen - beide Konten sind '
          'Testpuppen, jedes Match zwischen ihnen ist Testdaten-Muell.',
    );
  });
}
