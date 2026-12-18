// Kontrast-Helfer für Text auf farbigen Flächen.
//
// BEFUND (18.12.2026, Betreiber): "Bei Dating Hour kann man die
// Schrift bei dem Button 'Ich bin dabei' schlecht lesen."
//
// URSACHE: Die Schriftfarbe wurde aus der Helligkeit der FLÄCHE
// geraten (ThemeData.estimateBrightnessForColor) und fiel dabei bei
// hellen Flächen auf "onSurface" aus - im Dark-Theme ist das eine
// HELLE Farbe auf einer HELLEN Fläche (das Theme-Primary ist dort ein
// pastelliges Hell). Genau das passierte beim "Ich bin dabei"-Knopf,
// dessen Fläche die Theme-Farbe trägt.
//
// DER WEG: Wer Text auf eine beliebige Farbe setzt, nimmt die
// Schriftfarbe mit dem BESTEN Kontrast - weiß oder schwarz, je
// nachdem, was auf der Fläche besser lesbar ist. Das ist
// themefest (funktioniert in Light UND Dark mit jeder Akzentfarbe)
// und erfüllt die WCAG-Grenze von 4,5:1 für Fließtext in beiden
// Fällen (die Wahl ist per Definition die bessere der beiden).
import 'dart:math' as math;
import 'dart:ui' show Color;

/// Die relative Helligkeit einer Farbe (WCAG, 0 = schwarz, 1 = weiß).
double kontrastHelligkeit(Color farbe) {
  double kanal(double wert) {
    return wert <= 0.03928
        ? wert / 12.92
        : math.pow((wert + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * kanal(farbe.r) +
      0.7152 * kanal(farbe.g) +
      0.0722 * kanal(farbe.b);
}

/// Das Kontrast-Verhältnis zweier Farben (WCAG, 1 bis 21).
double kontrastVerhaeltnis(Color a, Color b) {
  final heller = math.max(kontrastHelligkeit(a), kontrastHelligkeit(b));
  final dunkler = math.min(kontrastHelligkeit(a), kontrastHelligkeit(b));
  return (heller + 0.05) / (dunkler + 0.05);
}

/// Die Textfarbe mit dem besten Kontrast auf [hintergrund].
///
/// DER WEG: Es gewinnt, was besser lesbar ist - weiß auf dunklen
/// Flächen, schwarz auf hellen. Nie "irgendetwas aus dem Theme", das
/// zufällig dieselbe Helligkeit hat wie der Grund.
Color kontrastTextFarbe(Color hintergrund) {
  const weiss = Color(0xFFFFFFFF);
  const schwarz = Color(0xFF000000);
  return kontrastVerhaeltnis(weiss, hintergrund) >=
          kontrastVerhaeltnis(schwarz, hintergrund)
      ? weiss
      : schwarz;
}
