import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:thestia/services/server/crash_journal.dart';
import 'package:thestia/services/storage/local_storage.dart';

/// Die EINZIGE Stelle für interne Diagnose-Ausgaben der App.
///
/// WARUM ES DAS GIBT (Sicherheits-Check): `debugPrint` und `print`
/// schreiben auch in Release-Builds weiter - sichtbar im Systemprotokoll
/// des Geräts für alle mit Zugriff darauf (Ablage per adb, Debugger,
/// Fehlermeldungen fremder Plugins). Solche Ausgaben enthalten
/// Fehlerdetails, Sitzungs- und manchmal Nutzerdaten.
///
/// DESHALB: Alles, was intern protokolliert werden soll, läuft über
/// [appLog]. Im Debug-Betrieb geht die Meldung wie gewohnt an
/// `debugPrint` - Tests können die Ausgabe weiter aufzeichnen, indem sie
/// `debugPrint` gegen eine Aufzeichnung austauschen. In Release-Builds
/// unterbleibt die Bildschirmausgabe.
///
/// ABER NICHT SPURLOS (22.12.2026, Sparsamkeits-Prüfung Punkt A4):
/// Die Meldung geht in JEDEM Betrieb in den [DiagnosePuffer] - auch im
/// Release. Vorher war ein Feldfehler doppelt unsichtbar: keine
/// Bildschirmausgabe (Sicherheits-Runde), kein Log, kein Material für
/// den Bug-Report. Der Puffer liegt lokal und verschlüsselt auf dem
/// Gerät; einen Ausschnitt schickt der Bug-Report-Bildschirm NUR mit
/// ausdrücklich bestätigtem Einverständnis des Nutzers raus.
///
/// Für eine bewusste Betriebsmeldung im Release gibt es genau einen
/// dokumentierten Ausweg (`developer.log` in
/// lib/services/auth/passkey_auth.dart) - alles andere gehört hierher
/// oder ins Crash-Journal (lib/services/server/crash_journal.dart).
void appLog(String? nachricht, {int? wrapWidth}) {
  DiagnosePuffer.merke(nachricht);
  if (appLogStumm) return;
  if (!kDebugMode) return;
  debugPrint(nachricht, wrapWidth: wrapWidth);
}

/// Schalter für Tests: auf `true` gesetzt gibt [appLog] nichts aus.
///
/// DER GRUND: Der Release-Fall (`kDebugMode` == false) lässt sich im
/// Testbetrieb nicht herstellen - die Tests laufen im Debug-Modus. Dieser
/// Schalter bildet dasselbe Verhalten ab ("keine Ausgabe"), damit die
/// Stummschaltung selbst prüfbar bleibt (siehe
/// test/technical/release_log_stumm_test.dart).
///
/// WICHTIG: Der [DiagnosePuffer] wird auch im Stumm-Modus gefüllt -
/// genau das ist der Zweck des Puffers (siehe oben).
@visibleForTesting
bool appLogStumm = false;

/// Der Ringpuffer der letzten internen Diagnose-Meldungen.
///
/// WARUM (Sparsamkeits-Prüfung 22.12.2026, Punkt A4): Nach der
/// Sicherheits-Runde waren die internen Logs in Release-Builds stumm
/// und Rohfehler gingen nicht mehr auf den Bildschirm. Die im Commit
/// versprochenen "Einzelheiten im internen Protokoll" gab es nur für
/// Abstürze (CrashJournal) und bestEffort-Fehler. Die vielen
/// gewöhnlichen catch-Blöcke mit [appLog] landeten im Release im
/// Nichts.
///
/// DER PUFFER: [appLog] schreibt jede Meldung hierher - auch im
/// Release. Gehalten werden die letzten [maxZeilen] Meldungen mit
/// Zeitstempel, ältere fallen raus (Ringpuffer). Die Ablage ist lokal
/// und verschlüsselt, dieselbe wie beim CrashJournal - sie
/// funktioniert ohne Netz.
///
/// DATENSCHUTZ: Es landet nur, was [appLog] sieht - interne
/// Diagnosen, das ist der Zweck des Kanals. Keine Chat-Inhalte, keine
/// Texteingaben. Zusätzlich läuft jede Meldung durch die
/// Redigierregel des CrashJournals ([CrashJournal.redact]): Fehler-
/// meldungen fremder Dienste können E-Mail-Adressen oder Token
/// enthalten, und die Puffer-Datei darf keine personenbezogenen
/// Daten enthalten. Nichts verlässt das Gerät von selbst - der
/// Ausschnitt geht nur mit dem Bug-Report raus, und nur mit dem
/// beim Senden bestätigten Einverständnis (Bug-Report-Bildschirm).
///
/// Die Meldungen selbst werden NICHT neu gesetzt: der Puffer fängt
/// automatisch alles auf, was [appLog] sieht. Es gibt also keine
/// zweite Log-Stelle, die jemand vergessen könnte.
class DiagnosePuffer {
  DiagnosePuffer._();

  /// Wie viele Meldungen gehalten werden - die ältesten fallen raus.
  static const int maxZeilen = 200;

  /// Wie lange eine Meldung höchstens bleibt (Höchstdauer).
  ///
  /// DER GRUND: Ein Puffer ohne Zeitgrenze speichert auch den Zustand
  /// von vor Monaten - für die Fehlerdiagnose wertlos, für die
  /// Datenspeicherung aber dauerhaft da.
  static const Duration maxAlter = Duration(days: 14);

  /// Wie lang eine einzelne Meldung höchstens wird.
  ///
  /// DER GRUND: Ein riesiger Stacktrace soll die Datei nicht
  /// aufblähen - es bleibt der Anfang, der den Fehler benennt.
  static const int maxZeichenProMeldung = 2000;

  static const String _key = 'diagnose_puffer';

  /// Die gehaltenen Meldungen, älteste zuerst.
  static final List<_PufferZeile> _zeilen = [];

  /// Die einmalige Ladung der Ablage (Neustart-Übernahme).
  static Future<void>? _ladung;

  /// Die Schreibkette: alle Speicherungen laufen nacheinander.
  static Future<void> _kette = Future<void>.value();

  /// Steht schon eine Speicherung an? Dann übernimmt sie den
  /// neuesten Stand - es wird nicht doppelt geschrieben.
  static bool _schreibenGeplant = false;

  /// Störungen des Puffers selbst (Speichern, Laden, Redigieren).
  ///
  /// GEZÄHLT STATT GELOGGT: Eine Fehlermeldung des Puffers über
  /// [appLog] würde wieder im Puffer landen, eine Speicherung
  /// auslösen, die wieder scheitert - eine Schleife im Fehlerkanal.
  static int _stoerungen = 0;

  /// Nimmt eine Diagnose-Meldung auf - aufgerufen von [appLog].
  static void merke(String? nachricht) {
    if (nachricht == null || nachricht.isEmpty) return;
    try {
      var text = CrashJournal.redact(nachricht);
      if (text.length > maxZeichenProMeldung) {
        text = '${text.substring(0, maxZeichenProMeldung)}...';
      }
      _zeilen.add(_PufferZeile(DateTime.now().millisecondsSinceEpoch, text));
      _rotiere();
      _planeSpeichern();
    } catch (_) {
      // Ein defekter Puffer darf [appLog] nie stören - die Meldung
      // geht an debugPrint weiter, als hätte es den Puffer nicht.
      _stoerungen++;
    }
  }

  /// Der Ausschnitt für den Bug-Report: die letzten Meldungen mit
  /// Zeitstempel, eine pro Zeile.
  static Future<String> ausschnitt() async {
    await _sicherGeladen();
    return [for (final zeile in _zeilen) zeile.formatiert()].join('\n');
  }

  /// Leert den Puffer - Arbeitsspeicher UND Ablage.
  ///
  /// Das ist der Löschweg: CrashJournal.clear() ruft das auf, und
  /// dort hängen Abmeldung und Kontolöschung (auth_provider.dart).
  static Future<void> leere() async {
    _zeilen.clear();
    await _kette;
    try {
      final storage = await _speicher();
      await storage.remove(_key);
    } catch (_) {
      // Gezählt statt geloggt (siehe [_stoerungen]).
      _stoerungen++;
    }
  }

  /// Die Anzahl der gehaltenen Meldungen (für Tests).
  @visibleForTesting
  static int get anzahl => _zeilen.length;

  /// Die gezählten Störungen des Puffers (für Tests).
  @visibleForTesting
  static int get stoerungen => _stoerungen;

  /// Wartet, bis alle geplanten Speicherungen durch sind (für Tests).
  @visibleForTesting
  static Future<void> warteAufSpeichern() => _kette;

  /// Simuliert einen Neustart: die Ablage bleibt, der Arbeits-
  /// speicher und der Ladestand sind wieder leer.
  ///
  /// Dient auch der Abgrenzung der Tests: ein Test füllt, der nächste
  /// beginnt wie ein frischer App-Start.
  @visibleForTesting
  static Future<void> setzeZurueck() async {
    await _kette;
    _zeilen.clear();
    _ladung = null;
    _schreibenGeplant = false;
    _stoerungen = 0;
  }

  /// Entfernt, was zu alt ist, und begrenzt die Zahl der Meldungen.
  static void _rotiere() {
    final grenze = DateTime.now().subtract(maxAlter).millisecondsSinceEpoch;
    _zeilen.removeWhere((zeile) => zeile.zeit < grenze);
    if (_zeilen.length > maxZeilen) {
      _zeilen.removeRange(0, _zeilen.length - maxZeilen);
    }
  }

  /// Plant eine Speicherung; mehrere Meldungen in kurzer Folge
  /// schreiben nur einmal (der Lauf übernimmt den neuesten Stand).
  static void _planeSpeichern() {
    if (_schreibenGeplant) return;
    _schreibenGeplant = true;
    // IM WURZEL-BEREICH: [appLog] kann aus jedem Bereich kommen -
    // auch aus einem Test-Bereich mit künstlicher Zeitachse
    // (testWidgets). Eine DORT geplante Kette würde nie fertig, sobald
    // der Test vorbei ist: alles, was später auf sie wartet (das
    // Leeren, die nächste Testrunde), hängt dann für immer. Im
    // Wurzel-Bereich läuft die Speicherung mit dem echten Ablauf mit
    // und ist immer zu Ende zu bekommen.
    Zone.root.run(() {
      _kette = _kette.then((_) => _schreibeEinmal());
    });
  }

  static Future<void> _schreibeEinmal() async {
    _schreibenGeplant = false;
    try {
      // ERST LADEN, DANN SCHREIBEN: Sonst überschreibt ein Neustart-
      // Speicher den Bestand des Vorgängerlaufs mit den paar Zeilen
      // des neuen Starts.
      await _sicherGeladen();
      final daten = jsonEncode([
        for (final zeile in _zeilen) zeile.nachSpeicher(),
      ]);
      final storage = await _speicher();
      await storage.saveString(_key, daten);
    } catch (_) {
      // KEIN [appLog] hier (siehe [_stoerungen]): Der
      // Speichervorgang würde sich selbst melden, wieder schreiben
      // wollen und wieder scheitern - eine Endlosschleife.
      _stoerungen++;
    }
  }

  /// Die einmalige Ladung - ebenfalls im Wurzel-Bereich (siehe
  /// [_planeSpeichern]): eine Ladung, die im Test-Bereich einer
  /// künstlichen Zeitachse hängen bleibt, würde jedes spätere Warten
  /// blockieren.
  static Future<void> _sicherGeladen() {
    final vorhanden = _ladung;
    if (vorhanden != null) return vorhanden;
    final ladung = Zone.root.run(_lade);
    _ladung = ladung;
    return ladung;
  }

  /// Übernimmt die Meldungen des Vorgängerlaufs aus der Ablage.
  static Future<void> _lade() async {
    try {
      final storage = await _speicher();
      final roh = await storage.getString(_key);
      if (roh == null || roh.isEmpty) return;
      final daten = jsonDecode(roh);
      if (daten is! List) return;
      // ZUSAMMENFÜHREN STATT SORTIEREN: Die Meldungen dieses Laufs
      // stehen schon in zeitlicher Folge, die geladenen auch (so wurde
      // geschrieben). Eine Sortierung würde Meldungen mit gleichem
      // Zeitpunkt vertauschen - ein Zusammenführen zweier geordneter
      // Listen hält die Reihenfolge. Doppeleinträge (gleiche Meldung,
      // gleicher Zeitpunkt aus derselben Speicherung) fallen raus.
      final vorhanden = {for (final z in _zeilen) '${z.zeit}|${z.text}'};
      final geladen = <_PufferZeile>[];
      for (final roheZeile in daten) {
        final zeile = _PufferZeile.vonSpeicher(roheZeile);
        if (zeile == null) continue;
        if (!vorhanden.add('${zeile.zeit}|${zeile.text}')) continue;
        geladen.add(zeile);
      }
      final eigen = _zeilen.toList();
      _zeilen
        ..clear()
        ..addAll(_fuehreZusammen(geladen, eigen));
      _rotiere();
    } catch (_) {
      // Gezählt statt geloggt (siehe [_stoerungen]).
      _stoerungen++;
    }
  }

  /// Führt zwei zeitlich geordnete Listen zusammen - die geladenen
  /// Meldungen (älterer Lauf) vor den eigenen bei gleichem Zeitpunkt.
  static List<_PufferZeile> _fuehreZusammen(
    List<_PufferZeile> geladen,
    List<_PufferZeile> eigen,
  ) {
    final mischung = <_PufferZeile>[];
    var i = 0;
    var j = 0;
    while (i < geladen.length || j < eigen.length) {
      final nimmtGeladen =
          j >= eigen.length ||
          (i < geladen.length && geladen[i].zeit <= eigen[j].zeit);
      if (nimmtGeladen) {
        mischung.add(geladen[i++]);
      } else {
        mischung.add(eigen[j++]);
      }
    }
    return mischung;
  }

  /// Die verschlüsselte, lokale Ablage - dieselbe wie beim
  /// CrashJournal. Ohne Netz lauffähig.
  static Future<LocalStorage> _speicher() async => SecurePreferencesStorage();
}

/// Eine einzelne Meldung des [DiagnosePuffer]: Zeitpunkt und Text.
class _PufferZeile {
  const _PufferZeile(this.zeit, this.text);

  /// Zeitpunkt der Meldung (Millisekunden seit 1970).
  final int zeit;

  /// Die Meldung - bereinigt ([CrashJournal.redact]) und gekürzt.
  final String text;

  /// Für die Ablage: `[zeit, text]`.
  List<Object> nachSpeicher() => <Object>[zeit, text];

  /// Aus der Ablage zurück; `null`, wenn die Zeile nicht passt.
  static _PufferZeile? vonSpeicher(Object? roh) {
    if (roh is! List || roh.length < 2) return null;
    final zeit = roh[0];
    final text = roh[1];
    if (zeit is! int || text is! String) return null;
    return _PufferZeile(zeit, text);
  }

  /// Für den Ausschnitt: `2026-12-22 14:03:11  Meldung`.
  String formatiert() => '${_zeitText(zeit)}  $text';
}

/// Der Zeitpunkt als `JJJJ-MM-TT SS:MM:SS` (lokale Zeit).
String _zeitText(int millisekunden) {
  final zeitpunkt = DateTime.fromMillisecondsSinceEpoch(millisekunden);
  String zwei(int wert) => wert.toString().padLeft(2, '0');
  return '${zeitpunkt.year}-${zwei(zeitpunkt.month)}-${zwei(zeitpunkt.day)} '
      '${zwei(zeitpunkt.hour)}:${zwei(zeitpunkt.minute)}:${zwei(zeitpunkt.second)}';
}
