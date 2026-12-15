// Das Entsperren der App (Nutzerwunsch 15.12.2026): "Beim Anmelden
// direkt Fingerabdruck möglich?"
//
// DER WEG: Zwei Zustände -
//   * die EINSTELLUNG (bleibt gespeichert, "App beim Öffnen
//     entsperren"),
//   * das ENTSPERREN dieser Sitzung (nur im Speicher: beim App-Start
//     wieder zu - genau dann soll die Abfrage kommen).
//
// Wann wird die Abfrage übersprungen? Nach einem echten Login (der
// Nutzer hat sich gerade identifiziert) und in der laufenden Sitzung
// nach dem ersten Entsperren. Gesperrt wird also nur, wenn die App
// MIT einer gespeicherten Session startet.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/services/storage/local_storage.dart';

/// Der Schalter "App beim Öffnen entsperren".
class AppLockEinstellung extends StateNotifier<bool> {
  AppLockEinstellung(this._speicher) : super(false) {
    _lade();
  }

  /// Der Speicher für den Schalter (kein Secret - er entscheidet nur,
  /// OB gefragt wird).
  final LocalStorage _speicher;

  static const String _key = appLockEinstellungKey;

  /// Wurde schon bewusst umgeschaltet?
  ///
  /// DER WEG: Das Laden läuft im Hintergrund. Wer den Schalter
  /// UMSCHALTET, bevor das Laden fertig ist, darf von dem später
  /// eintreffenden Lade-Ergebnis nicht überschrieben werden (Rennen
  /// beim App-Start - live in den Tests gesehen).
  bool _bewusst = false;

  Future<void> _lade() async {
    final geladen = await _speicher.getBool(_key) ?? false;
    if (!_bewusst) state = geladen;
  }

  /// Schaltet um (und merkt sich die Wahl).
  Future<void> setze(bool an) async {
    _bewusst = true;
    state = an;
    await _speicher.saveBool(_key, an);
  }
}

/// Der Schalter (true = beim Öffnen entsperren).
final appLockEinstellungProvider =
    StateNotifierProvider<AppLockEinstellung, bool>((ref) {
      return AppLockEinstellung(ref.watch(localStorageProvider));
    });

/// Ist die App in DIESER Sitzung schon entsperrt?
///
/// Startet als `false` - beim App-Start ist die App also gesperrt,
/// sobald eine gespeicherte Session läuft. Nach Login, nach
/// erfolgreichem Entsperren und beim Einschalten des Schalters
/// (nicht mitten in der Sitzung aussperren) gilt `true`.
final appEntsperrtProvider = StateProvider<bool>((ref) => false);

/// Das Ziel, das vor dem Entsperren angesteuert werden sollte.
///
/// DER WEG: Ein Deep-Link (z. B. aus einer Chat-Benachrichtigung)
/// soll nach dem Entsperren nicht auf der Startseite landen. Die
/// Umleitung merkt sich den ursprünglich gewünschten Pfad hier.
final appLockZielProvider = StateProvider<String?>((ref) => null);
