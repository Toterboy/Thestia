import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Die Zwischenablage mit Selbstreinigung.
///
/// WARUM ES DAS GIBT (Sicherheits-Check): Was in die Zwischenablage
/// kopiert wird (Backup-Codes, Kontaktdaten), verbleibt dort, bis
/// etwas anderes kopiert wird - auch nach dem Schließen der App. Auf
/// gemeinsam genutzten Geräten kann es so von der nächsten Person
/// gelesen werden. [kopieren] leert die Zwischenablage deshalb nach
/// kurzer Zeit automatisch wieder.
///
/// BEWUSSTE GRENZEN (ehrlich benannt):
/// * Gelesen wird NICHT zurück - viele Systeme erlauben das Lesen der
///   Zwischenablage im Hintergrund nicht mehr (Android ab Version 10).
///   Gelöscht wird deshalb blind nach Ablauf der Frist.
/// * Kopiert der Nutzer ZWISCHENDRIN etwas anderes (über diese Klasse),
///   gewinnt die jüngste Kopie: die Zählung [_generation] verhindert,
///   dass eine alte Frist eine neue Kopie wieder löscht. Fremde Kopien
///   außerhalb der App sieht diese Klasse nicht - sie würden beim
///   Ablauf der Frist überschrieben. Die Frist ist deshalb kurz
///   gewählt, aber lang genug zum Einfügen.
///
/// TESTBARKEIT: Das Aufschieben ([planen]) und das Schreiben
/// ([schreiben]) sind austauschbar - Tests können die Löschung
/// gezielt auslösen, ohne auf echte Timers zu warten.
class Zwischenablage {
  Zwischenablage._();

  /// Wie lange der kopierte Text liegen bleibt, bevor gelöscht wird.
  static Duration leerungsVerzoegerung = const Duration(seconds: 60);

  /// Schreibt in die Zwischenablage (austauschbar für Tests).
  @visibleForTesting
  static Future<void> Function(String text) schreiben = _inZwischenablage;

  /// Plant eine spätere Aufgabe (austauschbar für Tests).
  @visibleForTesting
  static void Function(Duration dauer, void Function() aufgabe) planen =
      _mitTimerPlanen;

  /// Zähler der Kopien: eine ältere Frist löscht nie eine jüngere Kopie.
  static int _generation = 0;

  /// Der Standard-Schreiber (echte Zwischenablage) - zum Zurücksetzen
  /// nach einem Test.
  static Future<void> standardSchreiben(String text) => _inZwischenablage(text);

  /// Der Standard-Planer (echte Frist) - zum Zurücksetzen nach einem Test.
  static void standardPlanen(Duration dauer, void Function() aufgabe) =>
      _mitTimerPlanen(dauer, aufgabe);

  /// Kopiert [text] und plant das automatische Leeren der Zwischenablage.
  static Future<void> kopieren(String text) async {
    await schreiben(text);
    final meineGeneration = ++_generation;
    planen(leerungsVerzoegerung, () {
      if (meineGeneration != _generation) return;
      unawaited(leeren());
    });
  }

  /// Leert die Zwischenablage (bewusst mit einem leeren Text, nicht
  /// mit `null` - manche Systeme behandeln `null` als "nichts tun").
  static Future<void> leeren() async {
    await schreiben('');
  }

  static Future<void> _inZwischenablage(String text) =>
      Clipboard.setData(ClipboardData(text: text));

  static void _mitTimerPlanen(Duration dauer, void Function() aufgabe) {
    unawaited(Future<void>.delayed(dauer, aufgabe));
  }
}
