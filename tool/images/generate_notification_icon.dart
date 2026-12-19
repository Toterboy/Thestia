// tool/images/generate_notification_icon.dart
//
// Erzeugt das Android-Small-Icon der Benachrichtigung als VECTOR
// DRAWABLE: eine klar gezeichnete Herz-Silhouette, monochrom.
//
// WARUM EIN VECTOR DRAWABLE (NUTZERWUNSCH 19.12.2026): "Das
// Herzsymbol bei den Benachrichtigungspopups außerhalb der App sieht
// nicht gut aus." Bisher lag hier ein PNG (96x96, weich gezeichnete
// Füllfläche). Android skaliert das Small Icon auf 24 dp - aus der
// weichen Rasterfläche wurde dabei ein verwaschener Klumpen. Ein
// Vector Drawable wird in jeder Größe scharf gerendert.
//
// MONOCHROM IST PFLICHT: das Small Icon ist eine reine ALPHA-MASKE.
// Android färbt die Form mit der Akzentfarbe der Benachrichtigung ein;
// jeder nicht-transparente, nicht-weisse Farbwert würde dabei zu einem
// grauen Klumpen. Deshalb gibt der Pfad AUSSCHLIESSLICH Weiß (#FFFFFF)
// mit Alpha 255 aus - alles andere bleibt transparent.
//
// DIE KURVE: dieselbe parametrische Herz-Kurve wie schon das PNG
// (16*sin^3, 13*cos - 5*cos2 - 2*cos3 - cos4), symmetrisch, mit
// ruhigen Rundungen. Sie wird hier in glatte Pfad-Segmente übersetzt
// (180 Stützpunkte reichen für eine runde Kontur aus) und in die
// 24x24-Viewbox eingepasst - mit Rand, damit auch eine eventuelle
// Systemmaske nichts abschneidet.
//
// Output: android/app/src/main/res/drawable/notification_icon.xml
//         (das alte notification_icon.png wird entfernt - beides
//         zusammen wäre ein doppelter Ressourcenname und ein
//         Build-Fehler)
//
// Ausführen: dart run tool/images/generate_notification_icon.dart
//
// DIE EINZIGE LOGO-QUELLE des Projekts bleibt
// `assets/images/thestia_icon_base.png` - dieses Small-Icon ist
// bewusst KEINE Ableitung davon (ein Logo wird bei 24 dp unlesbar),
// sondern eine einfache Form daraus: ein Herz als Zeichen der App.

import 'dart:io';
import 'dart:math' as math;

void main() {
  // Geometrie der Viewport-Box.
  const viewport = 24.0;
  const rand = 2.2; // Luft ringsum, damit nichts angeschnitten wird
  const stuetzpunkte = 180;

  // --- Herz-Kurve abtasten -------------------------------------------
  //
  // In mathematischer Orientierung (y nach oben) liegt die Spitze
  // unten bei y = -17, die Lappen oben bei y = +11,6.
  final kurve = <List<double>>[];
  for (var i = 0; i < stuetzpunkte; i++) {
    final t = i / stuetzpunkte * 2 * math.pi;
    final x = 16 * math.pow(math.sin(t), 3).toDouble();
    final y =
        13 * math.cos(t) -
        5 * math.cos(2 * t) -
        2 * math.cos(3 * t) -
        math.cos(4 * t);
    kurve.add([x, y]);
  }

  // --- In die Viewport-Box einpassen ---------------------------------
  var xMin = double.infinity, xMax = -double.infinity;
  var yMin = double.infinity, yMax = -double.infinity;
  for (final p in kurve) {
    xMin = math.min(xMin, p[0]);
    xMax = math.max(xMax, p[0]);
    yMin = math.min(yMin, p[1]);
    yMax = math.max(yMax, p[1]);
  }
  // Einheitlich skalieren (kein Verzerren) und zentrieren. y wird
  // umgekehrt: mathematisch oben -> Bildschirm oben.
  final nutzbar = viewport - 2 * rand;
  final skalierung = nutzbar / math.max(xMax - xMin, yMax - yMin);
  final versatzX = (viewport - (xMax - xMin) * skalierung) / 2;
  final versatzY = (viewport - (yMax - yMin) * skalierung) / 2;

  String zahl(double v) => v.toStringAsFixed(2);

  final pfad = StringBuffer();
  for (var i = 0; i < kurve.length; i++) {
    final px = versatzX + (kurve[i][0] - xMin) * skalierung;
    final py = versatzY + (yMax - kurve[i][1]) * skalierung;
    pfad.write('${i == 0 ? 'M' : 'L'}${zahl(px)} ${zahl(py)} ');
  }
  pfad.write('Z');

  // --- Vector Drawable schreiben -------------------------------------
  //
  // Der Kommentar im XML erklärt die Alpha-Maske - wer das Icon
  // ändert, soll nicht auf die Idee kommen, Farbe hineinzumalen.
  const xmlHeader =
      '<?xml version="1.0" encoding="utf-8"?>\n'
      '<!-- Erzeugt von tool/images/generate_notification_icon.dart - nicht\n'
      '     von Hand ändern.\n\n'
      '     Small-Icon der Benachrichtigung (Statusleiste, Popup). Android\n'
      '     behandelt diese Datei als REINE ALPHA-MASKE und färbt die Form\n'
      '     mit der Akzentfarbe der Benachrichtigung ein. Deshalb sind hier\n'
      '     ausschließlich Weiß (#FFFFFF) und Transparenz erlaubt - jede\n'
      '     andere Farbe rendert als grauer Klumpen. -->\n'
      '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
      '    android:width="24dp"\n'
      '    android:height="24dp"\n'
      '    android:viewportWidth="24"\n'
      '    android:viewportHeight="24">\n'
      '    <path\n'
      '        android:fillColor="#FFFFFF"\n'
      '        android:pathData="';
  const xmlFooter = '"/>\n</vector>\n';

  final ziel = File('android/app/src/main/res/drawable/notification_icon.xml');
  ziel.writeAsStringSync('$xmlHeader$pfad$xmlFooter');
  stdout.writeln('Geschrieben: ${ziel.path} ($stuetzpunkte Stützpunkte)');

  // Das alte PNG gehört zum selben Ressourcennamen - entfernen, sonst
  // bricht der Android-Build mit "duplicate resource".
  final alt = File('android/app/src/main/res/drawable/notification_icon.png');
  if (alt.existsSync()) {
    alt.deleteSync();
    stdout.writeln('Entfernt: ${alt.path} (ersetzt durch das Vector Drawable)');
  }
}
