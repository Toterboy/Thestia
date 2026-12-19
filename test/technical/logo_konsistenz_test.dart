// Logo-Konsistenz: Farben und Inhalt aller Icon-Dateien gegen das Original.
//
// ANLASS (19.12.2026, NUTZERWUNSCH): "das Applogo ist eher so ein helles
// Lila und nicht das gleiche wie das eigentliche". Gemessen war der
// Verlauf der abgeleiteten Icons viel zu hell (Mittelwert (198, 108,
// 180) gegen das Original (190, 63, 165), Sättigung 0,48 gegen 0,74) -
// die runde Variante wirkte wie ein leerer Verlaufs-Kreis ohne Inhalt.
//
// WAS HIER GEPRÜFT WIRD (Test c):
//   * die Komplett-Logos (Launcher-Fallback, Store-Icons, Web-Icons,
//     iOS) haben dieselben Farben wie `website/logo.png`,
//   * die Verlaufs-Ebene des adaptiven Icons ist SATT (nicht blass)
//     und enthält KEIN Motiv (das liegt in der Vordergrund-Ebene),
//   * die Vordergrund-Ebene enthält das Motiv in den Originalfarben,
//   * die runden Badges (Benachrichtigungs-Large-Icon, Splash) zeigen
//     Inhalt UND Originalfarben,
//   * die Splash-Bilder haben einen TRANSPARENTEN Rand (nicht schwarz),
//   * die monochrome Ebene ist rein weiß.
//
// Die Werte sind Mittelwerte über die opaken Pixel; die Schwellen sind
// bewusst lockerer als die Messung (Skalierungen und Weichzeichner
// verschieben die Mittel leicht), aber deutlich enger als der alte
// Fehler (Differenz ~50 pro Kanal).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// Die gemessenen Kennzahlen einer Bilddatei.
class _Werte {
  _Werte({
    required this.mittel,
    required this.mittelDunkel,
    required this.mittelHell,
    required this.saettigung,
    required this.hellAnteil,
    required this.opakAnteil,
  });

  /// RGB-Mittel aller opaken Pixel.
  final List<double> mittel;

  /// RGB-Mittel der dunklen Pixel (min(r,g,b) < 88) = der Verlauf.
  final List<double> mittelDunkel;

  /// RGB-Mittel der hellen Pixel (min(r,g,b) > 104) = das Motiv.
  final List<double> mittelHell;

  /// Mittlere Sättigung der opaken Pixel (0 = grau, 1 = voll satt).
  final double saettigung;

  /// Anteil heller Pixel an den opaken Pixeln (das Motiv).
  final double hellAnteil;

  /// Anteil opaker Pixel an allen Pixeln.
  final double opakAnteil;

  double abstand(List<double> anderes) {
    var max = 0.0;
    for (var i = 0; i < 3; i++) {
      final d = (mittel[i] - anderes[i]).abs();
      if (d > max) max = d;
    }
    return max;
  }
}

_Werte _messe(String pfad) {
  final datei = File(pfad);
  if (!datei.existsSync()) {
    fail(
      'Die Datei fehlt: $pfad - sie muss aus '
      'assets/images/thestia_icon_base.png erzeugt werden.',
    );
  }
  final bild = img.decodePng(datei.readAsBytesSync());
  if (bild == null) fail('$pfad ist kein lesbares PNG.');

  var opak = 0, hell = 0, dunkel = 0, gesamt = 0;
  var r = 0.0, g = 0.0, b = 0.0;
  var dr = 0.0, dg = 0.0, db = 0.0;
  var hr = 0.0, hg = 0.0, hb = 0.0;
  var sat = 0.0;
  for (final p in bild) {
    gesamt++;
    if (p.a.toInt() < 200) continue;
    opak++;
    final pr = p.r.toDouble(), pg = p.g.toDouble(), pb = p.b.toDouble();
    r += pr;
    g += pg;
    b += pb;
    final maxK = pr > pg ? (pr > pb ? pr : pb) : (pg > pb ? pg : pb);
    final minK = pr < pg ? (pr < pb ? pr : pb) : (pg < pb ? pg : pb);
    sat += maxK > 0 ? (maxK - minK) / maxK : 0.0;
    if (minK > 104) {
      hell++;
      hr += pr;
      hg += pg;
      hb += pb;
    } else if (minK < 88) {
      dunkel++;
      dr += pr;
      dg += pg;
      db += pb;
    }
  }
  if (opak == 0) fail('$pfad hat keine opaken Pixel.');

  List<double> mittel(List<double> summe, int anzahl) => anzahl == 0
      ? <double>[0, 0, 0]
      : <double>[summe[0] / anzahl, summe[1] / anzahl, summe[2] / anzahl];

  return _Werte(
    mittel: mittel(<double>[r, g, b], opak),
    mittelDunkel: mittel(<double>[dr, dg, db], dunkel),
    mittelHell: mittel(<double>[hr, hg, hb], hell),
    saettigung: sat / opak,
    hellAnteil: hell / opak,
    opakAnteil: opak / gesamt,
  );
}

void main() {
  // DIE EINZIGE WAHRHEIT: das Komplett-Logo. website/logo.png ist die
  // veröffentlichte Fassung, assets/images/thestia_icon_base.png die
  // Arbeitsquelle - beide müssen übereinstimmen.
  final referenz = _messe('website/logo.png');
  final quelle = _messe('assets/images/thestia_icon_base.png');

  test('Quelle und veröffentlichtes Logo sind dasselbe', () {
    expect(
      quelle.abstand(referenz.mittel),
      lessThanOrEqualTo(6),
      reason:
          'assets/images/thestia_icon_base.png (Arbeitsquelle) und '
          'website/logo.png (veröffentlicht) müssen dieselben Farben '
          'haben - sonst gibt es zwei "Originale".',
    );
    expect(
      referenz.saettigung,
      greaterThanOrEqualTo(0.65),
      reason: 'Das Original ist KRÄFTIG rosa->violett.',
    );
  });

  test('Verlaufs-Ebene: satt wie das Original, ohne Motiv', () {
    // Test (c): die Hintergrund-Ebene war der Kern des "hellen Lila"-
    // Befunds: eine geglättete Ausgleichsebene statt der Originalfarben.
    for (final pfad in [
      'assets/images/thestia_icon_background.png',
      'android/app/src/main/res/drawable-mdpi/ic_launcher_background.png',
      'android/app/src/main/res/drawable-hdpi/ic_launcher_background.png',
      'android/app/src/main/res/drawable-xhdpi/ic_launcher_background.png',
      'android/app/src/main/res/drawable-xxhdpi/ic_launcher_background.png',
      'android/app/src/main/res/drawable-xxxhdpi/ic_launcher_background.png',
    ]) {
      final werte = _messe(pfad);
      expect(
        werte.saettigung,
        greaterThanOrEqualTo(0.75),
        reason:
            '$pfad: der Verlauf muss SATT sein (Original-Verlauf '
            'gemessen: Sättigung ~0,9). Der alte Fehler war eine blasse, '
            'zu helle Ebene (Sättigung 0,48, "helles Lila").',
      );
      expect(
        werte.abstand(referenz.mittelDunkel),
        lessThanOrEqualTo(30),
        reason:
            '$pfad: die Farben müssen zum Verlauf des Originals '
            'passen (gemessen: Original (${referenz.mittelDunkel.map((v) => v.round()).join(', ')})).',
      );
      expect(
        werte.hellAnteil,
        lessThanOrEqualTo(0.01),
        reason:
            '$pfad: die Hintergrund-Ebene darf KEIN Motiv enthalten '
            '(das liegt in der Vordergrund-Ebene).',
      );
    }
  });

  test('Vordergrund-Ebene: das Motiv in den Originalfarben', () {
    for (final pfad in [
      'assets/images/thestia_icon_foreground.png',
      'android/app/src/main/res/drawable-xxxhdpi/ic_launcher_foreground.png',
    ]) {
      final werte = _messe(pfad);
      expect(
        werte.hellAnteil,
        greaterThanOrEqualTo(0.4),
        reason:
            '$pfad: das Motiv (Herz-Paar, Funkeln, Schriftzug) muss '
            'deutlich vorhanden sein - eine leere Ebene lässt auf dem '
            'Gerät nur den Verlaufs-Kreis übrig.',
      );
      expect(
        werte.abstand(referenz.mittelHell),
        lessThanOrEqualTo(25),
        reason: '$pfad: die Motiv-Farben müssen wie im Original sein.',
      );
      expect(
        werte.opakAnteil,
        lessThanOrEqualTo(0.2),
        reason: '$pfad: die Ebene ist TRANSPARENT (nur das Motiv).',
      );
    }
  });

  test('Komplett-Logos: dieselben Farben wie das Original', () {
    for (final pfad in [
      'android/app/src/main/res/mipmap-mdpi/ic_launcher.png',
      'android/app/src/main/res/mipmap-hdpi/ic_launcher.png',
      'android/app/src/main/res/mipmap-xhdpi/ic_launcher.png',
      'android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png',
      'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png',
      'fastlane/metadata/android/de-DE/images/icon.png',
      'fastlane/metadata/android/en-US/images/icon.png',
      'web/icons/Icon-192.png',
      'web/icons/Icon-512.png',
      'web/favicon.png',
      'website/favicon.png',
      'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png',
    ]) {
      final werte = _messe(pfad);
      expect(
        werte.abstand(referenz.mittel),
        lessThanOrEqualTo(30),
        reason:
            '$pfad: die Farben weichen vom Original ab '
            '(${werte.mittel.map((v) => v.round()).join(', ')} gegen '
            '${referenz.mittel.map((v) => v.round()).join(', ')}).',
      );
      expect(
        werte.saettigung,
        greaterThanOrEqualTo(0.6),
        reason: '$pfad: zu blass - das Original ist kräftig rosa->violett.',
      );
      expect(
        werte.hellAnteil,
        greaterThanOrEqualTo(0.05),
        reason: '$pfad: das Motiv fehlt fast vollständig.',
      );
    }
  });

  test('Runde Badges: Inhalt und Originalfarben', () {
    // Das Large-Icon der Benachrichtigung und die Splash-Kreise: rund,
    // aber mit demselben Motiv und denselben Farben.
    for (final pfad in [
      'android/app/src/main/res/drawable-mdpi/notification_large_icon.png',
      'android/app/src/main/res/drawable-hdpi/notification_large_icon.png',
      'android/app/src/main/res/drawable-xhdpi/notification_large_icon.png',
      'android/app/src/main/res/drawable-xxhdpi/notification_large_icon.png',
      'android/app/src/main/res/drawable-xxxhdpi/notification_large_icon.png',
      'android/app/src/main/res/drawable-mdpi/android12splash.png',
      'android/app/src/main/res/drawable-xxxhdpi/android12splash.png',
      'android/app/src/main/res/drawable-mdpi/splash.png',
      'android/app/src/main/res/drawable-xxxhdpi/splash.png',
    ]) {
      final werte = _messe(pfad);
      expect(
        werte.abstand(referenz.mittel),
        lessThanOrEqualTo(45),
        reason: '$pfad: die Farben weichen vom Original ab.',
      );
      expect(
        werte.saettigung,
        greaterThanOrEqualTo(0.65),
        reason: '$pfad: zu blass (der alte Befund: "helles Lila").',
      );
      expect(
        werte.hellAnteil,
        greaterThanOrEqualTo(0.03),
        reason:
            '$pfad: der Kreis zeigt fast nur Verlauf - das Motiv '
            '(Herz-Paar, Funkeln, Schriftzug) fehlt.',
      );
    }
  });

  test('Maskable-Web-Icons: Motiv in der Safe-Zone auf sattem Verlauf', () {
    for (final pfad in [
      'web/icons/Icon-maskable-192.png',
      'web/icons/Icon-maskable-512.png',
    ]) {
      final werte = _messe(pfad);
      expect(
        werte.saettigung,
        greaterThanOrEqualTo(0.75),
        reason:
            '$pfad: zu blass. Vor dem Fix zeigte dieses Icon das '
            'alte Vorlagen-"W" auf einem hellen Verlauf.',
      );
      expect(
        werte.hellAnteil,
        greaterThanOrEqualTo(0.02),
        reason: '$pfad: das Motiv fehlt.',
      );
    }
  });

  test('Splash-Bilder: transparenter Rand statt schwarzer Kasten', () {
    for (final pfad in [
      'assets/images/thestia_splash.png',
      'assets/images/thestia_splash_android12.png',
    ]) {
      final werte = _messe(pfad);
      expect(
        werte.abstand(referenz.mittel),
        lessThanOrEqualTo(25),
        reason: '$pfad: die Farben weichen vom Original ab.',
      );
      expect(
        werte.hellAnteil,
        greaterThanOrEqualTo(0.05),
        reason: '$pfad: das Motiv fehlt.',
      );
      final bild = img.decodePng(File(pfad).readAsBytesSync())!;
      final ecke = bild.getPixel(0, 0);
      expect(
        ecke.a.toInt(),
        lessThan(10),
        reason:
            '$pfad: die Ecke muss TRANSPARENT sein. Der alte Fehler '
            'war ein schwarzer Kasten um das Logo (Bild ohne Alpha-'
            'Kanal erzeugt).',
      );
    }
  });

  test('monochrome Ebene: reines Weiss für Themed Icons', () {
    for (final pfad in [
      'android/app/src/main/res/drawable-mdpi/ic_launcher_monochrome.png',
      'android/app/src/main/res/drawable-xxxhdpi/ic_launcher_monochrome.png',
    ]) {
      final werte = _messe(pfad);
      for (final kanal in werte.mittel) {
        expect(
          kanal,
          greaterThanOrEqualTo(250),
          reason:
              '$pfad: die monochrome Ebene muss WEISS sein - Android '
              'färbt sie je nach Hintergrund ein.',
        );
      }
    }
  });
}
