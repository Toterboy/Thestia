// Der Kasten der Tastatur (0.12.1).
//
// NUTZERBEFUND (21.12.2026): "links, rechts UND unterhalb der Tastatur
// ist noch Luft - die Tastatur soll die Breite besser nutzen (bis fast
// an den Rand) und nach unten den Platz füllen (die Einklappen-Leiste
// unten links bleibt wie besprochen)" und "RUNDUNGEN: der Hintergrund
// der Tastatur ist ein eckiger Kasten - ABGERUNDET machen (Radius im
// Stil der App, weiche Karten)".
//
// DER WEG: Die Datei ist ein eigener Teil, weil die Hauptdatei sonst
// über der Grenze von 1000 Zeilen läge (test/code_datei_groessen_test.dart).
part of 'secure_keyboard.dart';

/// Der Rand des Kastens zum Bildschirmrand ("bis fast an den Rand").
///
/// Zwei Pixel: nah genug an der Kante, dass die Luft weg ist, und
/// weit genug, dass die Rundung des Kastens nicht an der
/// Bildschirmkante hängt.
const double _kastenRand = 2;

/// Der Radius des Kastens (NUTZERBEFUND 21.12.2026).
///
/// "ABGERUNDET machen (Radius im Stil der App, weiche Karten)" - der
/// Wert entspricht den Karten des Themas (lib/theme/app_theme.dart,
/// _cardTheme) und ist weicher als die Tasten selbst (Radius 10).
const double _kastenRadius = 24;

/// Der Rand über den Tasten im Kasten (Teil der Kastenhöhe).
const double _kastenRandOben = 2;

/// Wie breit der Platz der Tastatur mindestens sein muss, damit der
/// Kasten über ihn hinaus wächst (60 Prozent der Bildschirmbreite).
///
/// Die Tastatur ist eine volle Breite am unteren Bildschirmrand. In
/// einer schmalen Einbettung (Dialog, Seitenspalte) gilt das nicht -
/// dort bleibt der Kasten bei der Größe seines Platzes.
const double _kastenMinPlatzAnteil = 0.6;

/// Der Kasten der Tastatur: abgerundet, bis fast an den Bildschirmrand
/// reichend und nach unten den Platz füllend (0.12.1).
///
/// WARUM ÜBER DEN EIGENEN PLATZ HINAUS: Die Luft um die Tastatur
/// herum entsteht NICHT in der Tastatur - sie entsteht in ihrer
/// Einbettung. Der Reflexions-Chat legt um die Eingabezeile mitsamt
/// Tastatur 12 Pixel links und rechts an und stellt unter die Tastatur
/// einen eigenen Streifen für die Systemleiste; eine
/// `MediaQuery.removePadding(removeBottom: true)`-Einbettung versteckt
/// der Tastatur zusätzlich den Systemrand, den die Einklappen-Leiste
/// sonst selbst aufnimmt. Für den Nutzer sieht das aus wie "links,
/// rechts und unterhalb der Tastatur ist noch Luft" - dreimal gemeldet
/// (19., 20. und 21.12.2026), denn an der Einbettung hat sich nichts
/// geändert.
///
/// DER WEG: [_RenderKasten] legt den Inhalt größer aus als den Platz
/// der Tastatur und meldet nach außen nur die Größe des Platzes - der
/// Kasten liegt damit in dem Raum, den die Einbettung übrig lässt:
/// fast bis an den Bildschirmrand (2 Pixel Luft für die Rundung) und
/// nach unten bis zum Rand. Höhe und Breite der Tasten springen
/// dadurch nicht, und die gemeldete Höhe bleibt 358 + sichtbarer
/// Systemrand (die Bestandstests halten die Maße fest).
///
/// WARUM EIN EIGENES RENDER-OBJEKT (und kein LayoutBuilder): Die
/// Tastatur steht auch IN Dialogen (Nachricht überdenken), und
/// `AlertDialog` misst seinen Inhalt über Intrinsics ("wie breit muss
/// der Dialog sein"). Ein LayoutBuilder kann Intrinsics nicht
/// beantworten ("LayoutBuilder does not support returning intrinsic
/// dimensions") und lässt den Dialog abstürzen. Das Render-OBJECT
/// bekommt die Randbedingungen ganz regulär im Layout und reicht die
/// Intrinsics wie zuvor an seinen Inhalt durch.
///
/// EHRLICHE GRENZE: Was außerhalb des Platzes der Tastatur liegt, ist
/// tippsicher nur dort, wo die Einbettung es noch durchlässt - Flutter
/// liefert Taps nicht außerhalb der Box der übergeordneten Elemente
/// aus. Auf die Taste selbst wirkt das nicht: ihre Mitte bleibt
/// tippbar, und wer die Tastatur ohnehin ohne Rand einbettet (die
/// anderen Chats), hat diesen Fall gar nicht.
class _TastaturKasten extends SingleChildRenderObjectWidget {
  const _TastaturKasten({
    required Widget inhalt,
    required this.platzHoehe,
    required this.zusatzHoehe,
    required this.bildschirmBreite,
  }) : super(child: inhalt);

  /// Die Höhe des Platzes der Tastatur - was die Tastatur nach außen
  /// meldet (358 + sichtbarer Systemrand, über alle Modi gleich).
  final double platzHoehe;

  /// Der Systemrand, den die Einbettung vor der Tastatur versteckt
  /// (z. B. über `MediaQuery.removePadding`). Er wird nach unten
  /// aufgefüllt, statt als Luft unter der Tastatur zu liegen.
  final double zusatzHoehe;

  /// Die Breite des Bildschirms - die Obergrenze für "bis fast an den
  /// Rand".
  final double bildschirmBreite;

  @override
  _RenderKasten createRenderObject(BuildContext context) => _RenderKasten(
    platzHoehe: platzHoehe,
    zusatzHoehe: zusatzHoehe,
    bildschirmBreite: bildschirmBreite,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderKasten renderObject) {
    if (renderObject.platzHoehe != platzHoehe ||
        renderObject.zusatzHoehe != zusatzHoehe ||
        renderObject.bildschirmBreite != bildschirmBreite) {
      renderObject
        ..platzHoehe = platzHoehe
        ..zusatzHoehe = zusatzHoehe
        ..bildschirmBreite = bildschirmBreite
        ..markNeedsLayout();
    }
  }
}

/// Das Layout des Kastens (siehe [_TastaturKasten]).
///
/// Der Inhalt wird auf die Kastengröße gelegt (bis fast an den
/// Bildschirmrand, nach unten mit dem versteckten Systemrand), die Box
/// selbst meldet die Größe des Platzes. Die Intrinsics laufen wie bei
/// jedem anderen Kasten an den Inhalt durch.
class _RenderKasten extends RenderBox
    with RenderObjectWithChildMixin<RenderBox> {
  _RenderKasten({
    required this.platzHoehe,
    required this.zusatzHoehe,
    required this.bildschirmBreite,
  });

  /// Die Höhe des Platzes (was gemeldet wird).
  double platzHoehe;

  /// Der versteckte Systemrand unter dem Platz.
  double zusatzHoehe;

  /// Die Breite des Bildschirms.
  double bildschirmBreite;

  /// Die Breite des Kastens: bis fast an den Bildschirmrand - aber nur,
  /// wo die Tastatur als volle Breite am unteren Rand steht (siehe
  /// [_kastenMinPlatzAnteil]).
  double _kastenBreite(double platzBreite) {
    final ziel = bildschirmBreite - 2 * _kastenRand;
    return (platzBreite >= bildschirmBreite * _kastenMinPlatzAnteil &&
            ziel > platzBreite)
        ? ziel
        : platzBreite;
  }

  @override
  void performLayout() {
    final platzBreite = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : bildschirmBreite;
    final kasten = Size(_kastenBreite(platzBreite), platzHoehe + zusatzHoehe);
    child?.layout(BoxConstraints.tight(kasten), parentUsesSize: true);
    // GEMELDET wird die Größe des Platzes - nur der Inhalt liegt
    // darüber hinaus.
    size = constraints.constrain(Size(platzBreite, platzHoehe));
    if (child != null) {
      // OBEN MITTE: der Kasten wächst nach links, rechts und unten
      // über den Platz hinaus - niemals nach oben (dort steht die
      // Eingabezeile).
      (child!.parentData! as BoxParentData).offset = Offset(
        (size.width - kasten.width) / 2,
        0,
      );
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    final kindOffset = (child!.parentData! as BoxParentData).offset;
    // OHNE CLIP: der Kasten soll sichtbar über den Platz hinausragen.
    context.paintChild(child!, offset + kindOffset);
  }

  // TIPPEN: RenderBox leitet Taps per Default NICHT an das Kind weiter
  // (das tun erst abgeleitete Kästen wie RenderShiftedBox) - ohne
  // diese Übernahme reagiert keine Taste.
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (child == null) return false;
    final kindOffset = (child!.parentData! as BoxParentData).offset;
    return result.addWithPaintOffset(
      offset: kindOffset,
      position: position,
      hitTest: (result, umgeformt) =>
          child!.hitTest(result, position: umgeformt),
    );
  }

  // INTRINSICS: wie bei jedem Kasten antwortet der Inhalt (die
  // Dialoge messen ihren Inhalt darüber - siehe _TastaturKasten).
  @override
  double computeMinIntrinsicWidth(double height) =>
      child?.getMinIntrinsicWidth(height) ?? 0.0;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      child?.getMaxIntrinsicWidth(height) ?? 0.0;

  @override
  double computeMinIntrinsicHeight(double width) =>
      child?.getMinIntrinsicHeight(width) ?? 0.0;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      child?.getMaxIntrinsicHeight(width) ?? 0.0;

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final platzBreite = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : bildschirmBreite;
    return constraints.constrain(Size(platzBreite, platzHoehe));
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    if (child == null) return null;
    final grundlinie = child!.getDistanceToActualBaseline(baseline);
    if (grundlinie == null) return null;
    return grundlinie + (child!.parentData! as BoxParentData).offset.dy;
  }
}
