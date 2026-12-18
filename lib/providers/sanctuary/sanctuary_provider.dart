// Die Provider des Sanctuary (Plan 0.11.0).
//
// DER WEG: Der Sanctuary läuft vollständig auf dem Gerät - es gibt dort
// keinen Server. Die Provider halten deshalb nur das, was lokal ist:
// die importierten Modelle und den erkannten Krisenhinweis.
//
// DIE SICHERHEITSSCHICHT: Die Krisen-Erkennung gehört UNTERHALB der
// Prompt-Ebene (Plan 0.11.0). Deshalb sitzt sie in einem eigenen
// Provider, den die Oberfläche unabhängig vom Modell benutzt - weder
// ein selbst geladenes GGUF noch ein manipuliertes Modell kann sie
// aushebeln.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/services/sanctuary/sanctuary_krise.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/utils/common/best_effort.dart';

/// Der Dienst, der die Modelle verwaltet.
///
/// DER WEG: Ohne eigene Angaben nutzt er das Verzeichnis der App (im
/// Test ein Temp-Ordner) - deshalb ist er ein Provider und keine
/// Konstante.
final sanctuaryModellServiceProvider = Provider<SanctuaryModellService>((ref) {
  return SanctuaryModellService();
});

/// Die importierten Modelle (die Oberfläche zeigt sie als Liste).
class SanctuaryModelleNotifier extends StateNotifier<List<SanctuaryModell>> {
  SanctuaryModelleNotifier(this._service) : super(const <SanctuaryModell>[]) {
    laden();
  }

  final SanctuaryModellService _service;

  /// Lädt die Liste neu (nach dem Import oder dem Löschen).
  Future<void> laden() async {
    await bestEffort('sanctuary.modelle laden', () async {
      final modelle = await _service.importierteModelle();
      if (mounted) state = modelle;
    });
  }

  /// Importiert eine GGUF-Datei (das Ergebnis wird zurückgegeben, damit
  /// die Oberfläche den Grund eines Fehlers zeigen kann).
  Future<SanctuaryImportErgebnis> importieren(String pfad) async {
    final ergebnis = await bestEffortOr<SanctuaryImportErgebnis>(
      'sanctuary.import',
      () => _service.importieren(pfad),
      const SanctuaryImportErgebnis.fehler(
        SanctuaryImportFehler.kopierenFehlgeschlagen,
      ),
    );
    if (ergebnis.ok) await laden();
    return ergebnis;
  }

  /// Löscht ein Modell.
  Future<void> loeschen(String pfad) async {
    await _service.loeschen(pfad);
    await laden();
  }
}

/// Die importierten Modelle.
final sanctuaryModelleProvider =
    StateNotifierProvider<SanctuaryModelleNotifier, List<SanctuaryModell>>((
      ref,
    ) {
      return SanctuaryModelleNotifier(
        ref.watch(sanctuaryModellServiceProvider),
      );
    });

/// Das Modell, das der Nutzer für die Reflexion gewählt hat
/// (null = keines ausdrücklich gewählt).
///
/// NUTZERWUNSCH (18.12.2026): "Der eigentliche Chat mit der KI soll
/// nicht auf dem selben Screen sein wie die Einstellungen mit der
/// Rolle." Die Modell-Auswahl lebt seitdem auf der Vorbereitung, das
/// Gespräch liest sie hier - die Wahl muss deshalb über beide
/// Bildschirme hinweg bestehen und liegt im Provider-Zustand (wie
/// schon die Gesprächsrolle).
final gewaehltesModellProvider = StateProvider<SanctuaryModell?>((ref) {
  return null;
});

/// Das Modell, mit dem reflektiert wird (das gewählte, sonst das erste).
///
/// AUDIT 4 (H2): eine Auswahl, die es nicht mehr gibt (gelöscht), wird
/// ignoriert - sonst hieße es weiter "Für diese Reflexion: X" und der
/// Start lief gegen eine gelöschte Datei.
SanctuaryModell? sanctuaryModellFuer(
  List<SanctuaryModell> modelle,
  SanctuaryModell? gewaehlt,
) {
  if (gewaehlt != null && modelle.any((m) => m.pfad == gewaehlt.pfad)) {
    return gewaehlt;
  }
  return modelle.isEmpty ? null : modelle.first;
}

/// Der erkannte Krisenhinweis (null = keiner).
class SanctuaryKriseNotifier extends StateNotifier<SanctuaryKrise?> {
  SanctuaryKriseNotifier() : super(null);

  /// Die zuletzt gemeldete Stufe (auch wenn der Hinweis weggetippt wurde).
  KriseStufe? _stufe;

  /// Wurde der Hinweis weggetippt?
  bool _verborgen = false;

  /// Prüft einen Text und merkt sich das Ergebnis.
  ///
  /// DER WEG: Die Prüfung läuft bei jedem Tastendruck - deshalb ist sie
  /// billig (ein paar Zeichenvergleiche). Der Hinweis wird nur gesetzt,
  /// wenn sich die Stufe ändert - sonst würde die Oberfläche bei jedem
  /// Tastendruck neu aufgebaut.
  void pruefe(String text) {
    final gefunden = SanctuaryKrise.finde(text);
    if (gefunden == null) {
      _stufe = null;
      _verborgen = false;
      if (state != null) state = null;
      return;
    }
    final alt = state;
    if (alt != null &&
        alt.stufe == gefunden.stufe &&
        alt.treffer == gefunden.treffer) {
      return;
    }
    if (_verborgen) {
      // Nach dem Wegtippen kommt nur eine stärkere Stufe wieder.
      final bekannt = _stufe;
      if (bekannt == null || gefunden.stufe.index > bekannt.index) {
        _verborgen = false;
        _stufe = gefunden.stufe;
        state = gefunden;
      }
      return;
    }
    _stufe = gefunden.stufe;
    state = gefunden;
  }

  /// Verhindert, dass der Hinweis beim nächsten Tastendruck wieder
  /// auftaucht (der Nutzer hat ihn weggetippt).
  ///
  /// DER WEG: Das Wegtippen ist erlaubt (nemand in einer Krise soll
  /// nicht festgehalten werden) - aber der Knopf in der Kopfzeile
  /// bleibt, damit die Hilfe wieder erreichbar ist.
  void verbergen() {
    if (state == null) return;
    _verborgen = true;
    state = null;
  }

  /// Wurde der Hinweis weggetippt (der Knopf in der Kopfzeile)?
  ///
  /// DER WEG: Der Knopf ist nur dann sichtbar, wenn es etwas zu zeigen
  /// gibt - nach dem Wegtippen also immer (die Hilfe bleibt erreichbar).
  bool get verborgen => _verborgen;
}

/// Der Krisenhinweis (null = keiner).
final sanctuaryKriseProvider =
    StateNotifierProvider<SanctuaryKriseNotifier, SanctuaryKrise?>((ref) {
      return SanctuaryKriseNotifier();
    });
