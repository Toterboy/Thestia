// Der Lade-Merker - das Sicherheitsnetz gegen den stillen Absturz beim
// Laden eines KI-Modells.
//
// WARUM (19.12.2026, NUTZERBEFUND "Wenn ich das KI Modell lade schließt
// sich die App"): Ein nativer Absturz (SIGSEGV/GGML_ASSERT) oder ein
// Kill durch Androids Low-Memory-Killer beendet den Prozess OHNE jede
// Meldung - der Nutzer sieht nur, wie die App verschwindet. Es gibt
// keinen Fehlerpfad, der etwas anzeigen könnte, WEIL der Prozess tot
// ist. Genau dann hilft eine Datei auf der Festplatte.
//
// DER WEG: Bevor das Laden beginnt, schreibt die Engine den Modell-
// Pfad in diesen Merker. Erst NACHDEM das Laden zurückgekehrt ist
// (gleichgültig ob mit Erfolg oder mit sichtbarem Fehler), wird der
// Merker wieder gelöscht - die App hat das Laden also überlebt.
//
// BLEIBT DER MERKER LIEGEN, ist die App mitten im Laden gestorben.
// Beim nächsten Start sagt die App das dem Nutzer ("Der letzte
// Ladeversuch hat die App beendet") und lädt dieses Modell nicht noch
// einmal automatisch - sonst wäre die Endlosschleife da: App startet,
// lädt, stirbt. Der Weg heraus ist das Löschen des Modells (die
// Modell-Liste hat den Knopf) - oder das Laden eines ANDEREN Modells,
// dessen sauberes Ende den Merker ersetzt.
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'package:thestia/utils/common/best_effort.dart';

/// Der Merker: der Pfad des Modells, bei dem die App beim Laden starb.
class SanctuaryLadeMerker {
  SanctuaryLadeMerker({Directory? basis})
    // ignore: prefer_initializing_formals
    : _basis = basis;

  /// Das Verzeichnis des Merkers (im Test ein Temp-Ordner).
  ///
  /// DER WEG: Dasselbe Verzeichnis wie die Modelle selbst - die
  /// Modell-Liste zeigt ausschließlich `*.gguf`, der Merker ist mit
  /// seiner `.txt`-Endung dort unsichtbar.
  final Directory? _basis;

  /// Der Name der Merker-Datei.
  static const String dateiName = 'lade_unfall.txt';

  /// Die Merker-Datei.
  Future<File> _datei() async {
    final ordner =
        _basis ??
        Directory('${(await getApplicationSupportDirectory()).path}/sanctuary');
    if (!await ordner.exists()) {
      await ordner.create(recursive: true);
    }
    return File('${ordner.path}/$dateiName');
  }

  /// Merkt: das Laden dieses Modells beginnt jetzt.
  ///
  /// Stirbt die App dabei, bleibt dieser Eintrag stehen.
  Future<void> setzen(String pfad) async {
    await bestEffort('Lade-Merker setzen', () async {
      final datei = await _datei();
      await datei.writeAsString(pfad, flush: true);
    });
  }

  /// Löscht den Merker - die App hat ein Laden überlebt.
  Future<void> loesen() async {
    await bestEffort('Lade-Merker lösen', () async {
      final datei = await _datei();
      if (await datei.exists()) {
        await datei.delete();
      }
    });
  }

  /// Löscht den Merker nur, wenn er zu diesem Modell gehört.
  ///
  /// DER WEG: Wird ein anderes Modell geladen, darf der Unfall eines
  /// fremden Modells nicht still verschwinden - und ein eigener Merker
  /// darf nicht das fremde Unfall-Protokoll löschen.
  Future<void> loesenWenn(String pfad) async {
    final gemerkt = await auslesen();
    if (gemerkt == null) return;
    if (!gleicherPfad(gemerkt, pfad)) return;
    await loesen();
  }

  /// Der Pfad des Modells, bei dem die App beim Laden starb (null =
  /// keiner bekannt).
  Future<String?> auslesen() async {
    return bestEffortOr<String?>('Lade-Merker lesen', () async {
      final datei = await _datei();
      if (!await datei.exists()) return null;
      final inhalt = (await datei.readAsString()).trim();
      return inhalt.isEmpty ? null : inhalt;
    }, null);
  }

  /// Sind zwei Pfade dieselbe Datei?
  ///
  /// DER WEG: Auf Android trennt ein Schrägstrich, im Test auf
  /// Windows auch ein Backslash - beide werden verglichen. Der
  /// Vergleich ist außerdem unabhängig von der Groß-/Kleinschreibung
  /// (Dateisysteme unterscheiden da unterschiedlich streng).
  static bool gleicherPfad(String a, String b) {
    String normiert(String pfad) => pfad.replaceAll('\\', '/').toLowerCase();
    return normiert(a) == normiert(b);
  }
}
