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
// lädt, stirbt. Die Wege heraus sind: der Knopf "Trotzdem versuchen"
// (hebt die Sperre einmal auf), das Löschen des Modells (die Modell-
// Liste hat den Knopf) - oder ein APP-UPDATE.
//
// DER BUILD-BEZUG (20.12.2026, NUTZERBEFUND "wenn jetzt ein fix
// machst und es dann trotzdem nicht starten können weil das Zeug
// verweigert wurde"): Der Merker speichert AUCH die Build-Nummer der
// App, die beim Laden gestorben ist. Ist die installierte App eine
// ANDERE (das war also ein Update - der neue Build kann gefixt sein),
// gilt die Sperre NICHT mehr. Gezeigt wird der Hinweis dann einmalig,
// geladen werden darf sofort wieder.
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'package:thestia/services/storage/app_config_service.dart';

import 'package:thestia/utils/common/best_effort.dart';

/// Der Eintrag des Merkers: das Modell und der App-Stand beim Absturz.
class SanctuaryLadeUnfall {
  const SanctuaryLadeUnfall(this.pfad, this.buildNummer);

  /// Der Pfad des Modells, bei dem die App beim Laden starb.
  final String pfad;

  /// Die Build-Nummer der App, die dabei abgestürzt ist.
  ///
  /// `null` = ein alter Eintrag ohne Build-Angabe (aus einer früheren
  /// Fassung der Datei). Weil sich die App seitdem geändert hat, ist
  /// das wie ein anderer Build: der Eintrag warnt, sperrt aber nicht.
  final int? buildNummer;
}

/// Der Merker: der Pfad des Modells, bei dem die App beim Laden starb.
class SanctuaryLadeMerker {
  SanctuaryLadeMerker({Directory? basis, Future<int> Function()? buildNummer})
    // ignore: prefer_initializing_formals
    : _basis = basis,
      // ignore: prefer_initializing_formals
      _buildNummer = buildNummer;

  /// Das Verzeichnis des Merkers (im Test ein Temp-Ordner).
  ///
  /// DER WEG: Dasselbe Verzeichnis wie die Modelle selbst - die
  /// Modell-Liste zeigt ausschließlich `*.gguf`, der Merker ist mit
  /// seiner `.txt`-Endung dort unsichtbar.
  final Directory? _basis;

  /// Wie die aktuelle Build-Nummer gelesen wird (im Test gesetzt).
  ///
  /// DER WEG: Ohne Angabe liest [AppConfigService.currentBuildNumber]
  /// sie aus der Plattform - der Test übergibt eine feste Zahl, damit
  /// der Build-Wechsel ohne Plattform-Aufruf nachgespielt werden kann.
  final Future<int> Function()? _buildNummer;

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

  /// Die Build-Nummer der laufenden App (für den Vergleich).
  Future<int> _jetzigeBuildNummer() async {
    final holen = _buildNummer;
    if (holen != null) return holen();
    return AppConfigService.currentBuildNumber();
  }

  /// Merkt: das Laden dieses Modells beginnt jetzt - MIT der
  /// Build-Nummer der App, die den Versuch wagt.
  ///
  /// Stirbt die App dabei, bleibt dieser Eintrag stehen - und die
  /// Build-Nummer sagt später, in WELCHEM App-Stand das passiert ist.
  Future<void> setzen(String pfad) async {
    await bestEffort('Lade-Merker setzen', () async {
      final datei = await _datei();
      final bau = await _jetzigeBuildNummer();
      await datei.writeAsString('$pfad\n$bau', flush: true);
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

  /// Der Eintrag: Modell-Pfad und Build-Nummer (null = keiner bekannt).
  Future<SanctuaryLadeUnfall?> unfallAuslesen() async {
    return bestEffortOr<SanctuaryLadeUnfall?>('Lade-Merker lesen', () async {
      final datei = await _datei();
      if (!await datei.exists()) return null;
      final zeilen = (await datei.readAsString()).split('\n');
      final pfad = zeilen.first.trim();
      if (pfad.isEmpty) return null;
      final bau = zeilen.length > 1 ? int.tryParse(zeilen[1].trim()) : null;
      return SanctuaryLadeUnfall(pfad, bau);
    }, null);
  }

  /// Der Pfad des Modells, bei dem die App beim Laden starb (null =
  /// keiner bekannt).
  Future<String?> auslesen() async => (await unfallAuslesen())?.pfad;

  /// Sperrt dieser Eintrag das Laden des Modells in DIESEM App-Stand?
  ///
  /// DER WEG (20.12.2026): Gesperrt ist nur, wer in DEMSELBEN Build
  /// abgestürzt ist. Ein Eintrag aus einem anderen Build (oder ein
  /// alter ohne Build-Angabe) gehört zu einer App, die es so nicht
  /// mehr gibt - der neue Build kann gefixt sein. Dieser Fall warnt
  /// nur noch (Hinweiszeile) und lädt wieder.
  Future<bool> istGesperrt(String pfad) async {
    final unfall = await unfallAuslesen();
    if (unfall == null) return false;
    if (!gleicherPfad(unfall.pfad, pfad)) return false;
    final bau = unfall.buildNummer;
    if (bau == null) return false;
    return bau == await _jetzigeBuildNummer();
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
