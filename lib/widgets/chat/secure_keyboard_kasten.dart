// Der Kasten der Tastatur (0.12.2).
//
// NUTZERBEFUND (21.12.2026): "links, rechts UND unterhalb der Tastatur
// ist noch Luft - die Tastatur soll die Breite besser nutzen (bis fast
// an den Rand) und nach unten den Platz füllen (die Einklappen-Leiste
// unten links bleibt wie besprochen)" und "RUNDUNGEN: der Hintergrund
// der Tastatur ist ein eckiger Kasten - ABGERUNDET machen (Radius im
// Stil der App, weiche Karten)".
//
// BEFUND A1 (22.12.2026, Sparsamkeits-Prüfung): "Die Tastatur wird auf
// BILDSCHIRM-Breite gebaut, nicht auf die ihres Platzes." Der Kasten
// legte seinen Inhalt auf die Bildschirmbreite minus 4 aus und meldete
// nach außen die kleinere Größe seines Platzes - er zeichnete OHNE
// CLIP darüber hinaus und lief zusätzlich nach unten über die
// gemeldete Box (zusatzHoehe). Am Composer am unteren Bildschirmrand
// war das gewollt (NUTZERWUNSCH 21.12.2026: "Tastatur volle Breite bis
// zum Rand"), im Dialog "Nachricht überdenken" ragten die äußeren
// Tasten 38 Pixel über den Dialog hinaus: Taps dorthin verfehlten die
// Tasten, trafen die Barriere und SCHLOSSEN den Dialog (Betreiberbefund
// "Der Nachricht-überdenken-Button funktioniert nicht").
//
// DER WEG: Der Kasten rechnet nur noch mit seinem PLATZ - den
// Randbedingungen, die das übergeordnete Layout mitgibt. Er meldet
// exakt das, was er zeichnet: kein Kind ragt mehr über die Box hinaus,
// auch die Höhe nicht (die Zusatzhöhe gibt es nicht mehr, siehe
// [_RenderKasten]). "Bis zum Rand" ist eine Option ([randZuRand]), die
// ausschließlich dort gilt, wo der Platz bis zum Bildschirmrand
// reicht: der Composer setzt sie, der Dialog nicht.
//
// WARUM EIN EIGENES RENDER-OBJEKT (und kein LayoutBuilder): die
// Tastatur steht auch IN Dialogen (Nachricht überdenken), und
// `AlertDialog` misst seinen Inhalt über Intrinsics ("wie breit muss
// der Dialog sein"). Ein LayoutBuilder kann Intrinsics nicht
// beantworten ("LayoutBuilder does not support returning intrinsic
// dimensions") und lässt den Dialog abstürzen. Das Render-OBJECT
// bekommt die Randbedingungen ganz regulär im Layout und reicht die
// Intrinsics wie zuvor an seinen Inhalt durch.
//
// DER WEG: Die Datei ist ein eigener Teil, weil die Hauptdatei sonst
// über der Grenze von 1000 Zeilen läge (test/code_datei_groessen_test.dart).
part of 'secure_keyboard.dart';

/// Der Rand des Kastens zur Bildschirmkante ("bis fast an den Rand").
///
/// Zwei Pixel: nah genug an der Kante, dass die Luft weg ist, und
/// weit genug, dass die Rundung des Kastens nicht an der
/// Bildschirmkante hängt. Der Wert zählt nur für die Option
/// [_TastaturKasten.randZuRand] (der Composer am Bildschirmrand).
const double _kastenRand = 2;

/// Der Radius des Kastens (NUTZERBEFUND 21.12.2026).
///
/// "ABGERUNDET machen (Radius im Stil der App, weiche Karten)" - der
/// Wert entspricht den Karten des Themas (lib/theme/app_theme.dart,
/// _cardTheme) und ist weicher als die Tasten selbst (Radius 10).
const double _kastenRadius = 24;

/// Der Rand über den Tasten im Kasten (Teil der Kastenhöhe).
const double _kastenRandOben = 2;

/// Der Kasten der Tastatur: abgerundet, in seinem Platz bis an die
/// Ränder reichend und nach unten den Platz füllend (0.12.2).
///
/// DIE GRÖSSE KOMMT AUS DEM PLATZ (A1, 22.12.2026): [_RenderKasten]
/// rechnet mit den Randbedingungen des Elterns - nie wieder mit der
/// Bildschirmbreite. Wo der Platz bis zum Bildschirmrand reicht (der
/// Composer), füllt die Tastatur ihn von Rand zu Rand aus und hält
/// dabei wie gewohnt [_kastenRand] Pixel Luft zur Bildschirmkante
/// (NUTZERWUNSCH 21.12.2026: "die Tastatur soll die Breite besser
/// nutzen (bis fast an den Rand)"). Wo der Platz das nicht tut (der
/// Dialog "Nachricht überdenken"), bleibt die Tastatur bei ihrem
/// Platz: die äußeren Tasten liegen im Dialog, sind antippbar und
/// können die Dialog-Barriere nicht mehr treffen.
///
/// EHRLICHE GRENZE: Die Box meldet, was sie zeichnet - kein Kind liegt
/// darüber hinaus, auch nicht nach unten. Die frühere Zusatzhöhe für
/// den versteckten Systemrand gibt es deshalb nicht mehr (siehe
/// [_RenderKasten]): sie lag in der App-Einbettung ohnehin hinter dem
/// Bildschirmrand und wurde nur unsichtbar über den Rahmen hinaus
/// gezeichnet.
class _TastaturKasten extends SingleChildRenderObjectWidget {
  const _TastaturKasten({
    required Widget inhalt,
    required this.platzHoehe,
    required this.randZuRand,
    required this.bildschirmBreite,
  }) : super(child: inhalt);

  /// Die Höhe des Kastens: die Höhe seines Inhalts (358 + sichtbarer
  /// Systemrand, über alle Modi gleich).
  final double platzHoehe;

  /// "Bis zum Rand" als Option (A1, 22.12.2026).
  ///
  /// true (der Composer am unteren Bildschirmrand): der Kasten füllt
  /// seinen Platz von Rand zu Rand aus und hält [_kastenRand] Pixel
  /// Luft zur Bildschirmkante - wo der Platz bis zum Rand reicht,
  /// reicht die Tastatur mit.
  ///
  /// false (Standard, der Dialog): kein Bezug zum Bildschirmrand -
  /// der Kasten füllt seinen Platz vollständig aus, wie breit der auch
  /// sei ("Zahlenreihe volle Breite des Platzes").
  final bool randZuRand;

  /// Die Breite des Bildschirms.
  ///
  /// A1: nur noch die OBERGRENZE der Option [randZuRand] und der
  /// Notanker, wenn die Einbettung keine Breite vorgibt. Die
  /// Rechengrundlage bleibt immer der Platz.
  final double bildschirmBreite;

  @override
  _RenderKasten createRenderObject(BuildContext context) => _RenderKasten(
    platzHoehe: platzHoehe,
    randZuRand: randZuRand,
    bildschirmBreite: bildschirmBreite,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderKasten renderObject) {
    if (renderObject.platzHoehe != platzHoehe ||
        renderObject.randZuRand != randZuRand ||
        renderObject.bildschirmBreite != bildschirmBreite) {
      renderObject
        ..platzHoehe = platzHoehe
        ..randZuRand = randZuRand
        ..bildschirmBreite = bildschirmBreite
        ..markNeedsLayout();
    }
  }
}

/// Das Layout des Kastens (siehe [_TastaturKasten]).
///
/// DER KASTEN IST SEIN RAHMEN: Inhalt und gemeldete Box sind immer
/// gleich groß (A1, 22.12.2026) - nichts wird mehr über den Rahmen
/// hinaus gezeichnet, auch die Höhe nicht. Ist die Einbettung knapper
/// als der Kasten (eine niedrige Dialogfläche), gewinnt der Platz: der
/// Inhalt wird in der Box gehalten und von der Rundung des Kastens
/// abgeschnitten (sichtbar bleibt dann nur, was hineinpasst).
///
/// Die Intrinsics laufen wie bei jedem anderen Kasten an den Inhalt
/// durch (die Dialoge messen ihren Inhalt darüber).
class _RenderKasten extends RenderBox
    with RenderObjectWithChildMixin<RenderBox> {
  _RenderKasten({
    required this.platzHoehe,
    required this.randZuRand,
    required this.bildschirmBreite,
  });

  /// Die Höhe des Kastens (die seines Inhalts).
  double platzHoehe;

  /// "Bis zum Rand" als Option (siehe [_TastaturKasten.randZuRand]).
  bool randZuRand;

  /// Die Breite des Bildschirms (Obergrenze und Notanker).
  double bildschirmBreite;

  /// Die Breite des Kastens: die Breite seines PLATZES (A1).
  ///
  /// Nur wo der Platz bis zum Bildschirmrand reicht ([randZuRand], der
  /// Composer), hält der Kasten wie gewohnt [_kastenRand] Pixel Luft
  /// zur Bildschirmkante ("bis fast an den Rand"). Nie wächst er über
  /// seinen Platz hinaus - das war der Fehler von A1.
  double _kastenBreite(double platzBreite) {
    if (!randZuRand) return platzBreite;
    final ziel = bildschirmBreite - 2 * _kastenRand;
    return ziel > 0 && ziel < platzBreite ? ziel : platzBreite;
  }

  @override
  void performLayout() {
    final platzBreite = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : bildschirmBreite;
    final kasten = Size(_kastenBreite(platzBreite), platzHoehe);
    // GEMELDET WIRD, WAS GEBAUT WIRD (A1): Box und Inhalt sind gleich
    // groß - kein Kind zeichnet über den Rahmen hinaus, auch die
    // Zusatzhöhe nicht (die es nicht mehr gibt).
    size = constraints.constrain(kasten);
    final kind = Size(
      kasten.width < size.width ? kasten.width : size.width,
      kasten.height < size.height ? kasten.height : size.height,
    );
    child?.layout(BoxConstraints.tight(kind), parentUsesSize: true);
    if (child != null) {
      // MITTE WAAGERECHT, OBEN SENKRECHT: die Luft der Rundung teilt
      // sich links und rechts - nach oben nie (dort steht die
      // Eingabezeile), nach unten endet der Kasten am Rand seines
      // Platzes.
      (child!.parentData! as BoxParentData).offset = Offset(
        (size.width - kind.width) / 2,
        0,
      );
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    final kindOffset = (child!.parentData! as BoxParentData).offset;
    // Der Inhalt liegt in der Box - ein Clip ist nicht nötig, damit
    // nichts über den gemeldeten Rahmen hinaus sichtbar wird (A1).
    context.paintChild(child!, offset + kindOffset);
  }

  // TIPPEN: RenderBox leitet Taps per Default NICHT an das Kind weiter
  // (das tun erst abgeleitete Kästen wie RenderShiftedBox) - ohne
  // diese Übernahme reagiert keine Taste. Da die Tasten jetzt IMMER im
  // gemeldeten Rahmen liegen, erreichen die Taps sie auch alle (A1:
  // vorher lagen die äußeren Tasten außerhalb der Box und waren tot).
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
    return constraints.constrain(Size(_kastenBreite(platzBreite), platzHoehe));
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    if (child == null) return null;
    final grundlinie = child!.getDistanceToActualBaseline(baseline);
    if (grundlinie == null) return null;
    return grundlinie + (child!.parentData! as BoxParentData).offset.dy;
  }
}
