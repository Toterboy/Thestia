// Eigene Symbole für die Merkmals-Auswahl von Transit Spark.
//
// NUTZERRUECKMELDUNG 21.12.2026 (Punkt 4): "Sneaker, Stiefel, Sandalen
// und Halbschuhe sehen IDENTISCH aus; der Schal sieht aus wie ein quer
// gelegtes Smartphone."
//
// BEFUND: Der Katalog zeichnete die vier Schuhe alle mit
// `Icons.ice_skating` und den Schal mit `Icons.stay_current_landscape`
// - das IST ein quer gelegtes Smartphone. Auch pullover/jacke/weste
// (`Icons.dry_cleaning`) und hose/jeans/leggings
// (`Icons.checkroom_outlined`) waren je Kategorie untereinander
// identisch.
//
// DER WEG: ein eigenes Symbol-Set wie bei den Entdeckungs-Modi
// (lib/widgets/common/mode_icons.dart): [CustomPainter] statt
// Bild-Asset - sie skalieren scharf auf jede Dichte, nehmen die
// Theme-Farbe an und passen zum Stil der übrigen selbst gezeichneten
// Symbole (Umriss, 24er-Viewport, Inhalt im 17er-Feld).
//
// Die BESCHRIFTUNG bleibt - jeder Chip trägt seinen Text (für
// Screenreader und für alle, die ein Symbol nicht lesen). Die Symbole
// sind eine HILFE zur Unterscheidung, nie die einzige Information.
library;

import 'package:flutter/material.dart';

import 'package:thestia/models/transit/transit_models.dart';

/// Kantenlänge des 24x24-Viewports (wie mode_icons.dart).
const double _viewport = 24.0;

/// Seitenlänge des Inhaltsfelds (wie mode_icons.dart - dort nachgemessen:
/// Material-Glyphen zeichnen in ein 20er-Feld, ihre Tinte ist kleiner).
const double _inhalt = 17.0;

/// Versatz des Inhaltsfelds im Viewport.
const double _inset = (_viewport - _inhalt) / 2.0;

/// Strich-Pinsel mit runden Enden - für alles, was Linie ist.
Paint _strich(Color color, double breite) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeWidth = breite
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

/// Flächiger Pinsel.
Paint _flaeche(Color color) => Paint()..color = color;

/// Grundlinie für ein Schuh-Profil: der Boden steht auf y = 13.2.
const double _boden = 13.2;

/// Die gemeinsame Zeichenstärke der Konturen.
const double _kontur = 1.35;

/// Die dünnere Zeichenstärke für Binnendetails (Naht, Knöpfe).
const double _detail = 0.95;

/// Basis: 24x24-Viewport, Inhalt im 17er-Feld.
abstract class _TransitSymbolPainter extends CustomPainter {
  _TransitSymbolPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    // Inhalt zentral ins Viewport legen: skaliert von 24 auf die echte
    // Größe und verschiebt um den Innenabstand.
    canvas.scale(size.width / _viewport);
    canvas.translate(_inset, _inset);
    // Ab hier ist das Koordinatensystem _inhalt x _inhalt.
    malen(canvas);
    canvas.restore();
  }

  void malen(Canvas canvas);

  @override
  bool shouldRepaint(_TransitSymbolPainter alt) => alt.color != color;
}

/// Ein Merkmal-Symbol im App-Stil.
///
/// Fällt für Merkmale ohne eigenes Symbol auf die Material-Glyphe des
/// Katalogs zurück ([TransitTag.icon]) - die Beschriftung des Chips
/// trägt wie immer den Text.
class TransitTagIcon extends StatelessWidget {
  const TransitTagIcon({
    super.key,
    required this.slug,
    required this.color,
    this.size = 18,
  });

  /// Der Slug des Merkmals (z. B. 'sneaker').
  final String slug;

  /// Die Zeichenfarbe (Theme-Farbe des umgebenden Chips).
  final Color color;

  /// Kantenlänge des Symbols.
  final double size;

  /// Hat dieses Merkmal ein eigenes Symbol?
  static bool hatEigenesSymbol(String slug) => _symbole.containsKey(slug);

  /// Der Painter für Tests und Vorschauen (null = Material-Glyphe).
  @visibleForTesting
  static CustomPainter? symbolFuer(String slug, Color color) {
    final bau = _symbole[slug];
    return bau == null ? null : bau(color);
  }

  /// Slug -> Painter-Baukasten. Die Reihenfolge ist egal; wichtig ist,
  /// dass JEDES Merkmal einer Kategorie mit identischer Material-Glyphe
  /// hier ein eigenes Symbol hat (Nutzerbefund "sehen identisch aus").
  static final Map<String, _TransitSymbolPainter Function(Color)> _symbole = {
    // Schuhe: vorher alle Icons.ice_skating.
    'sneaker': SneakerMaler.new,
    'stiefel': StiefelMaler.new,
    'sandalen': SandalenMaler.new,
    'halbschuhe': HalbschuheMaler.new,
    // Schal: vorher Icons.stay_current_landscape (ein Smartphone).
    'schal': SchalMaler.new,
    // Oberteile: vorher hemd+hoodie beide Icons.checkroom und
    // pullover+jacke+weste alle Icons.dry_cleaning.
    'hemd': HemdMaler.new,
    'bluse': BluseMaler.new,
    'hoodie': HoodieMaler.new,
    'pullover': PulloverMaler.new,
    'jacke': JackeMaler.new,
    'weste': WesteMaler.new,
    // Unterteile: vorher hose+jeans+leggings alle
    // Icons.checkroom_outlined.
    'hose': HoseMaler.new,
    'jeans': JeansMaler.new,
    'leggings': LeggingsMaler.new,
  };

  @override
  Widget build(BuildContext context) {
    final bau = _symbole[slug];
    if (bau == null) {
      // Material-Glyphe des Katalogs - nur die Symbole der genannten
      // Verwechslungen sind neu gezeichnet.
      final tag = TransitTag.bySlug(slug);
      return Icon(tag?.icon ?? Icons.help_outline, size: size, color: color);
    }
    // Bewusst OHNE eigene Semantik: der Text des Chips bleibt die
    // Beschriftung (Screenreader!) - das Symbol ist nur die Hilfe.
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: bau(color)),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Schuhe: vier klar verschiedene Profile (Nutzerbefund: alle identisch)
// ---------------------------------------------------------------------------

/// Sneaker: flache Sohle, dicker Sohlenrand, Schnür-Punkte.
///
/// Unterschied zum Halbschuh: KEIN Absatz, eine dicke Mittelsohle und
/// drei Schnür-Punkte als gefüllte Kreise - Striche verschwimmen bei
/// 18 dp zu einem Balken, Punkte bleiben stehen.
class SneakerMaler extends _TransitSymbolPainter {
  SneakerMaler(super.color);

  @override
  void malen(Canvas canvas) {
    final k = _strich(color, _kontur);
    // Obermaterial mit flachem Rist.
    canvas.drawPath(
      Path()
        ..moveTo(3.2, 6.8)
        ..lineTo(2.6, 10.6)
        ..quadraticBezierTo(2.4, 12.2, 3.6, 12.3)
        ..lineTo(13.8, 12.3)
        ..quadraticBezierTo(16.0, 12.1, 15.4, 10.4)
        ..lineTo(11.2, 9.2)
        ..lineTo(8.8, 6.8)
        ..close(),
      k,
    );
    // Dicke Mittelsohle - der Unterschied zum feinen Halbschuh. Mit
    // ABSTAND zum Boden gezeichnet, sonst verschmilzt beides.
    canvas.drawLine(
      const Offset(2.8, 10.5),
      const Offset(15.2, 10.3),
      _strich(color, _detail),
    );
    // Drei Schnür-Punkte auf dem Rist - mit Abstand zur Kante, sonst
    // verschmilzt jeder Punkt mit dem Umriss.
    canvas.drawCircle(const Offset(7.6, 8.6), 0.55, _flaeche(color));
    canvas.drawCircle(const Offset(8.9, 9.1), 0.55, _flaeche(color));
    canvas.drawCircle(const Offset(10.2, 9.6), 0.55, _flaeche(color));
  }
}

/// Stiefel: hoher Schaft mit Absatz.
///
/// Das Erkennungszeichen ist der SCHAFT - kein anderes Schuh steigt so
/// weit hinten hoch.
class StiefelMaler extends _TransitSymbolPainter {
  StiefelMaler(super.color);

  @override
  void malen(Canvas canvas) {
    final k = _strich(color, _kontur);
    canvas.drawPath(
      Path()
        ..moveTo(4.2, 2.4)
        ..lineTo(3.4, 9.8)
        ..quadraticBezierTo(3.0, 11.4, 3.0, 12.4)
        ..lineTo(3.0, _boden)
        ..lineTo(5.8, _boden)
        ..lineTo(5.8, 12.4)
        ..lineTo(13.8, 12.4)
        ..quadraticBezierTo(15.8, 12.2, 15.3, 10.6)
        ..lineTo(9.6, 9.8)
        ..lineTo(8.4, 2.4)
        ..close(),
      k,
    );
    // Saum des Schafts.
    canvas.drawLine(
      const Offset(4.0, 3.8),
      const Offset(8.3, 3.8),
      _strich(color, _detail),
    );
    // Absatzkante.
    canvas.drawLine(
      const Offset(5.8, 12.4),
      const Offset(5.8, 13.2),
      _strich(color, _detail),
    );
  }
}

/// Sandalen: dünne Sohle und zwei Riemen.
///
/// Das Erkennungszeichen ist der OFFENE Fuß: unter den Riemen liegt
/// frei, die Sohle ist eine dünne Linie - kein geschlossenes
/// Obermaterial wie bei den anderen Schuhen.
class SandalenMaler extends _TransitSymbolPainter {
  SandalenMaler(super.color);

  @override
  void malen(Canvas canvas) {
    final k = _strich(color, _kontur);
    // Dünne Sohle mit leicht aufgebogenem Zeh.
    canvas.drawPath(
      Path()
        ..moveTo(2.6, _boden)
        ..lineTo(14.2, _boden)
        ..quadraticBezierTo(15.8, 13.0, 15.6, 11.6),
      k,
    );
    // Zwei Riemen als Bogen - dazwischen und darunter bleibt frei.
    // Die Kontrollpunkte liegen HOCH über dem Ziel: eine quadratische
    // Bezier erreicht nur die halbe Höhe ihrer Kontrollpunkte.
    canvas.drawPath(
      Path()
        ..moveTo(4.4, 12.9)
        ..quadraticBezierTo(6.2, 3.4, 8.0, 12.9),
      k,
    );
    canvas.drawPath(
      Path()
        ..moveTo(9.8, 12.9)
        ..quadraticBezierTo(11.6, 3.4, 13.4, 12.9),
      k,
    );
  }
}

/// Halbschuhe: feines Oberleder, spitzer Zeh, kleiner Absatz.
///
/// Das Erkennungszeichen gegen den Sneaker: ein Absatz und eine glatte
/// Naht statt Mittelsohle und Schnürung.
class HalbschuheMaler extends _TransitSymbolPainter {
  HalbschuheMaler(super.color);

  @override
  void malen(Canvas canvas) {
    final k = _strich(color, _kontur);
    canvas.drawPath(
      Path()
        ..moveTo(3.2, 8.2)
        ..lineTo(2.6, 11.4)
        ..lineTo(2.6, _boden)
        ..lineTo(5.2, _boden)
        ..lineTo(5.2, 12.3)
        ..lineTo(13.4, 12.3)
        ..quadraticBezierTo(15.8, 12.1, 15.3, 10.4)
        ..lineTo(10.2, 9.4)
        ..lineTo(7.6, 8.2)
        ..close(),
      k,
    );
    // Glattes Oberleder: eine lange Naht, kein Sohlenpolster.
    canvas.drawPath(
      Path()
        ..moveTo(7.8, 8.9)
        ..quadraticBezierTo(10.4, 9.8, 13.4, 10.2),
      _strich(color, _detail),
    );
  }
}

// ---------------------------------------------------------------------------
// Accessoires: der Schal war ein Smartphone
// ---------------------------------------------------------------------------

/// Schal: ein gewelltes Tuch mit Fransen an den Enden.
///
/// Vorher `Icons.stay_current_landscape` - ein quer gehaltenes
/// Smartphone. Jetzt: ein gewellter Stoffstreifen mit Fransen - zwei
/// parallele Wellenlinien, geschlossene Enden, Quaste an beiden Enden.
/// Das ist FABRIC und damit das Gegenteil eines Geräts.
class SchalMaler extends _TransitSymbolPainter {
  SchalMaler(super.color);

  @override
  void malen(Canvas canvas) {
    final k = _strich(color, _kontur);
    final d = _strich(color, _detail);
    // Obere Kante des Tuchs - eine fließende Welle (S-Kurve: die
    // beiden Bögen laufen in entgegengesetzte Richtung, sonst liest
    // sich die Form als Linse statt als Stoff).
    canvas.drawPath(
      Path()
        ..moveTo(1.6, 6.2)
        ..quadraticBezierTo(5.4, 4.2, 8.5, 6.2)
        ..quadraticBezierTo(11.6, 8.2, 15.4, 6.2),
      k,
    );
    // Untere Kante - parallel versetzt.
    canvas.drawPath(
      Path()
        ..moveTo(1.6, 9.6)
        ..quadraticBezierTo(5.4, 7.6, 8.5, 9.6)
        ..quadraticBezierTo(11.6, 11.6, 15.4, 9.6),
      k,
    );
    // Die geschlossenen Enden.
    canvas.drawLine(const Offset(1.6, 6.2), const Offset(1.6, 9.6), d);
    canvas.drawLine(const Offset(15.4, 6.2), const Offset(15.4, 9.6), d);
    // Fransen links.
    for (var i = 0; i < 3; i++) {
      final x = 2.2 + i * 0.8;
      canvas.drawLine(Offset(x, 10.5), Offset(x, 12.5), d);
    }
    // Fransen rechts - dort liegt die Unterkante tiefer, deshalb
    // etwas weiter unten (sonst wachsen sie auf die Kante).
    for (var i = 0; i < 3; i++) {
      final x = 13.2 + i * 0.8;
      canvas.drawLine(Offset(x, 11.4), Offset(x, 13.4), d);
    }
  }
}

// ---------------------------------------------------------------------------
// Oberteile: je ein Merkmal mit eigener Silhouette
// ---------------------------------------------------------------------------

/// Der gemeinsame Oberteil-Körper: Schultern, Ärmel, Bund.
///
/// [aermel] false zeichnet die Weste: schmale Schulter, Armausschnitt
/// statt Ärmel.
void _koerper(Canvas canvas, Color color, {bool aermel = true}) {
  final k = _strich(color, _kontur);
  final p = Path()..moveTo(6.4, 3.4);
  if (aermel) {
    p
      ..lineTo(3.2, 4.8)
      ..lineTo(1.8, 10.6)
      ..lineTo(3.6, 11.4)
      ..lineTo(4.0, 8.4)
      ..lineTo(4.0, 15.0)
      ..lineTo(13.0, 15.0)
      ..lineTo(13.0, 8.4)
      ..lineTo(13.4, 11.4)
      ..lineTo(15.2, 10.6)
      ..lineTo(13.8, 4.8);
  } else {
    p
      ..lineTo(4.8, 4.4)
      ..quadraticBezierTo(4.2, 6.4, 4.2, 8.2)
      ..lineTo(4.2, 15.0)
      ..lineTo(12.8, 15.0)
      ..lineTo(12.8, 8.2)
      ..quadraticBezierTo(12.8, 6.4, 12.2, 4.4);
  }
  canvas.drawPath(
    p
      ..lineTo(10.6, 3.4)
      ..close(),
    k,
  );
}

/// Hemd: Kragen, Knopfleiste, lange Ärmel.
class HemdMaler extends _TransitSymbolPainter {
  HemdMaler(super.color);

  @override
  void malen(Canvas canvas) {
    _koerper(canvas, color);
    final d = _strich(color, _detail);
    // Kragen: zwei Dreiecke.
    canvas.drawPath(
      Path()
        ..moveTo(6.4, 3.4)
        ..lineTo(8.5, 6.0)
        ..lineTo(7.2, 6.6)
        ..close(),
      d,
    );
    canvas.drawPath(
      Path()
        ..moveTo(10.6, 3.4)
        ..lineTo(8.5, 6.0)
        ..lineTo(9.8, 6.6)
        ..close(),
      d,
    );
    // Knopfleiste mit zwei Knöpfen.
    canvas.drawLine(const Offset(8.5, 6.2), const Offset(8.5, 15.0), d);
    canvas.drawCircle(const Offset(8.5, 9.2), 0.5, _flaeche(color));
    canvas.drawCircle(const Offset(8.5, 12.2), 0.5, _flaeche(color));
  }
}

/// Bluse: wie das Hemd, aber mit großer Schleife am Kragen.
///
/// Die Schleife ist bewusst GROSS: bei 18 dp bleibt nur die Silhouette
/// erkennbar, ein kleines Schleifchen verschwindet im Kragen.
class BluseMaler extends _TransitSymbolPainter {
  BluseMaler(super.color);

  @override
  void malen(Canvas canvas) {
    _koerper(canvas, color);
    final d = _strich(color, _detail);
    // Die Schleife am Ausschnitt.
    canvas.drawPath(
      Path()
        ..moveTo(8.5, 5.2)
        ..lineTo(6.2, 4.2)
        ..lineTo(6.2, 6.6)
        ..close(),
      d,
    );
    canvas.drawPath(
      Path()
        ..moveTo(8.5, 5.2)
        ..lineTo(10.8, 4.2)
        ..lineTo(10.8, 6.6)
        ..close(),
      d,
    );
    canvas.drawCircle(const Offset(8.5, 5.3), 0.8, _flaeche(color));
    // Weiche Falllinien statt Knopfleiste.
    canvas.drawPath(
      Path()
        ..moveTo(6.8, 8.6)
        ..quadraticBezierTo(8.5, 10.0, 10.2, 8.6),
      d,
    );
  }
}

/// Hoodie: Kapuze und Bauchtasche.
class HoodieMaler extends _TransitSymbolPainter {
  HoodieMaler(super.color);

  @override
  void malen(Canvas canvas) {
    _koerper(canvas, color);
    final d = _strich(color, _detail);
    // Die Kapuze über den Schultern.
    canvas.drawPath(
      Path()
        ..moveTo(5.6, 3.6)
        ..quadraticBezierTo(8.5, 1.2, 11.4, 3.6)
        ..quadraticBezierTo(8.5, 5.6, 5.6, 3.6)
        ..close(),
      _strich(color, _kontur),
    );
    // Kordel.
    canvas.drawLine(const Offset(7.6, 5.8), const Offset(7.6, 7.6), d);
    canvas.drawLine(const Offset(9.4, 5.8), const Offset(9.4, 7.6), d);
    // Die Bauchtasche.
    canvas.drawPath(
      Path()
        ..moveTo(5.8, 12.0)
        ..lineTo(5.8, 14.4)
        ..lineTo(11.2, 14.4)
        ..lineTo(11.2, 12.0),
      d,
    );
  }
}

/// Pullover: runder Halsausschnitt und Bündchen.
class PulloverMaler extends _TransitSymbolPainter {
  PulloverMaler(super.color);

  @override
  void malen(Canvas canvas) {
    _koerper(canvas, color);
    final d = _strich(color, _detail);
    // Runder Ausschnitt.
    canvas.drawPath(
      Path()
        ..moveTo(6.6, 3.5)
        ..quadraticBezierTo(8.5, 5.4, 10.4, 3.5),
      d,
    );
    // Bündchen unten - mit Abstand zum Bund, sonst verschmilzt es.
    canvas.drawLine(const Offset(4.0, 12.8), const Offset(13.0, 12.8), d);
  }
}

/// Jacke: offene Front mit Revers (kein geschlossener Körper).
class JackeMaler extends _TransitSymbolPainter {
  JackeMaler(super.color);

  @override
  void malen(Canvas canvas) {
    _koerper(canvas, color);
    final k = _strich(color, _kontur);
    final d = _strich(color, _detail);
    // Die offene Front: zwei Revers-Linien vom Kragen zum Bund -
    // bewusst steil und weit auseinander, sonst werden sie zum
    // dritten Knopfleisten-Balken.
    canvas.drawLine(const Offset(8.5, 4.6), const Offset(5.9, 15.0), k);
    canvas.drawLine(const Offset(8.5, 4.6), const Offset(11.1, 15.0), k);
    // Revers-Kanten.
    canvas.drawLine(const Offset(6.4, 3.4), const Offset(8.5, 6.2), d);
    canvas.drawLine(const Offset(10.6, 3.4), const Offset(8.5, 6.2), d);
  }
}

/// Weste: ärmellos, V-Ausschnitt, Knöpfe.
class WesteMaler extends _TransitSymbolPainter {
  WesteMaler(super.color);

  @override
  void malen(Canvas canvas) {
    _koerper(canvas, color, aermel: false);
    final d = _strich(color, _detail);
    // V-Ausschnitt.
    canvas.drawLine(const Offset(6.4, 3.4), const Offset(8.5, 7.2), d);
    canvas.drawLine(const Offset(10.6, 3.4), const Offset(8.5, 7.2), d);
    // Knöpfe.
    canvas.drawCircle(const Offset(8.5, 9.4), 0.5, _flaeche(color));
    canvas.drawCircle(const Offset(8.5, 12.2), 0.5, _flaeche(color));
  }
}

// ---------------------------------------------------------------------------
// Unterteile: Hose, Jeans, Leggings
// ---------------------------------------------------------------------------

/// Der gemeinsame Unterteil-Körper: Bund und zwei Beine.
///
/// Die Beine stehen SYMMETRISCH um die Mitte (8.5): der Schritt sitzt
/// in der Mitte, die Innenkanten laufen nach unten auseinander.
void _beine(
  Canvas canvas,
  Color color, {
  required double bundL,
  required double bundR,
  required double aussenL,
  required double innenL,
  required double innenR,
  required double aussenR,
  required double schritt,
}) {
  final k = _strich(color, _kontur);
  canvas.drawPath(
    Path()
      ..moveTo(bundL, 3.4)
      ..lineTo(bundR, 3.4)
      ..lineTo(aussenR, 15.0)
      ..lineTo(innenR, 15.0)
      ..lineTo(8.5, schritt)
      ..lineTo(innenL, 15.0)
      ..lineTo(aussenL, 15.0)
      ..close(),
    k,
  );
  // Der Bund - mit Abstand zur Oberkante, sonst verschmilzt beides
  // zu einem dicken Block.
  canvas.drawLine(
    Offset(bundL, 5.6),
    Offset(bundR, 5.6),
    _strich(color, _detail),
  );
}

/// Hose: lockere Beine, glattes Obermaterial.
class HoseMaler extends _TransitSymbolPainter {
  HoseMaler(super.color);

  @override
  void malen(Canvas canvas) {
    _beine(
      canvas,
      color,
      bundL: 4.2,
      bundR: 12.8,
      aussenL: 3.4,
      innenL: 7.2,
      innenR: 9.8,
      aussenR: 13.6,
      schritt: 9.2,
    );
  }
}

/// Jeans: Bund mit Taschenbögen und Mittelnaht.
class JeansMaler extends _TransitSymbolPainter {
  JeansMaler(super.color);

  @override
  void malen(Canvas canvas) {
    _beine(
      canvas,
      color,
      bundL: 4.2,
      bundR: 12.8,
      aussenL: 3.6,
      innenL: 7.2,
      innenR: 9.8,
      aussenR: 13.4,
      schritt: 9.2,
    );
    final d = _strich(color, _detail);
    // Zwei Taschenbögen (unter dem Bund, mit Abstand).
    canvas.drawPath(
      Path()
        ..moveTo(4.8, 6.8)
        ..quadraticBezierTo(6.2, 8.4, 7.4, 6.8),
      d,
    );
    canvas.drawPath(
      Path()
        ..moveTo(9.6, 6.8)
        ..quadraticBezierTo(10.8, 8.4, 12.2, 6.8),
      d,
    );
    // Mittelnaht.
    canvas.drawLine(const Offset(8.5, 6.6), const Offset(8.5, 9.0), d);
  }
}

/// Leggings: schmale, eng anliegende Beine.
class LeggingsMaler extends _TransitSymbolPainter {
  LeggingsMaler(super.color);

  @override
  void malen(Canvas canvas) {
    _beine(
      canvas,
      color,
      bundL: 5.2,
      bundR: 11.8,
      aussenL: 5.0,
      innenL: 7.6,
      innenR: 9.4,
      aussenR: 12.0,
      schritt: 8.8,
    );
  }
}
