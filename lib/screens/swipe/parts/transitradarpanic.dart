// Die Methoden '_TransitRadarPanic'.
//
// DER WEG: Die Klasse war nah an der Grenze von 1000 Zeilen. Die
// Methoden liegen in einer EXTENSION auf dieselbe Klasse - so haben sie
// weiterhin Zugriff auf die privaten Felder, und der Aufrufer bleibt
// unverändert (`_methode(...)` ist derselbe Name).
//
// Der Test `code_datei_groessen_test` verhindert, dass die Hauptdatei
// wieder zu lang wird.

part of '../transit_radar_screen.dart';

extension _TransitRadarPanic on _TransitRadarScreenState {
  /// Panik-Tipp "Transit aus": EIN Tipp, keine Rückfrage.
  ///
  /// Punkt 1 der Härtung "Transit-Schutz": Der Knopf schaltet die
  /// BESTEHENDE Pausen-Logik (Einstellungen/Privatsphäre,
  /// paused == hidden) und stoppt Radar/Scan/Beacon. Kein zweites
  /// System - dieselbe Steuerung, die auch die Einstellungen nutzen.
  ///
  /// Bewusst OHNE Bestätigungs-Dialog: Ein Panik-Knopf, der nachfragt,
  /// ist keiner. Die Sichtbarkeit lässt sich mit einem zweiten Tipp
  /// genauso einfach zurücknehmen.
  Future<void> _panicAus() async {
    final settings = ref.read(settingsProvider.notifier);
    await settings.setProfileVisibility(ProfileVisibility.hidden);
    await ref.read(transitProvider.notifier).deactivate();
    if (!mounted) return;
    // Der Hinweis "Transit ist aus - du wirst nicht gesehen und siehst
    // niemanden." bleibt dauerhaft als Banner stehen (siehe Build) -
    // hier zusätzlich die kurze Bestätigung direkt nach dem Tipp.
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(L10n.t(context, 'transit.panicOffHint')),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
      ),
    );
  }

  /// Panik-Tipp "Transit an": genauso einfach wieder zurück.
  ///
  /// Die Sichtbarkeit geht auf "Jeder" (dieselbe Regel wie das
  /// bestehende Aufheben der Pause), und das Radar startet wieder -
  /// mit den vorhandenen Selbst-Angaben direkt, sonst über den
  /// bekannten Start-Ablauf mit Merkmalsauswahl.
  Future<void> _panicAn() async {
    await ref
        .read(settingsProvider.notifier)
        .setProfileVisibility(ProfileVisibility.everyone);
    final transit = ref.read(transitProvider.notifier);
    if (ref.read(transitProvider).selfTags.isEmpty) {
      // Ohne Selbst-Angaben kann niemand finden - dann der bekannte
      // Ablauf, der sie abfragt (mit Berechtigungs-Dialogen wie immer).
      await _toggle();
      return;
    }
    final ok = await transit.activate();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'transit.startFailed')),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
        ),
      );
    }
  }
}
