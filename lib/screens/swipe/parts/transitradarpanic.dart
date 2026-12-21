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
  /// NUTZERRUECKMELDUNG 21.12.2026: "Wenn ich 'Transit aus' drücke,
  /// wird mein Profil automatisch unsichtbar/pausiert - das ist ein Bug,
  /// das sollte nicht so sein."
  ///
  /// JETZT stoppt der Knopf NUR Transit (Radar/Scan/Beacon). Die
  /// PROFIL-SICHTBARKEIT bleibt unangetastet - die Sichtbarkeits-Pause
  /// ist eine Sache der Einstellungen/Privatsphäre. Die bestehende
  /// Ruhe-Logik dort (paused == hidden) bleibt unverändert und wird
  /// hier weder gesetzt noch aufgehoben.
  ///
  /// Bewusst OHNE Bestätigungs-Dialog und OHNE zweite Meldung danach:
  /// der Zustand selbst ("Transit ist aus." plus der kurze Hinweis)
  /// sagt, was gilt. Ein Panik-Knopf, der nachfragt, ist keiner.
  Future<void> _panicAus() async {
    await ref.read(transitProvider.notifier).deactivate();
  }

  /// "Transit an": genauso einfach wieder zurück.
  ///
  /// AUCH HIER gilt: die Profil-Sichtbarkeit wird NICHT angefasst.
  /// Sie bleibt, was die Einstellungen sagen.
  ///
  /// Mit den vorhandenen Selbst-Angaben startet das Radar direkt, sonst
  /// über den bekannten Start-Ablauf mit Merkmalsauswahl (die Pflicht
  /// vor dem Start bleibt bestehen - mit Berechtigungs-Dialogen wie
  /// immer).
  Future<void> _panicAn() async {
    final transit = ref.read(transitProvider.notifier);
    if (ref.read(transitProvider).selfTags.isEmpty) {
      // Ohne Selbst-Angaben kann niemand finden - dann der bekannte
      // Ablauf, der sie abfragt.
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
