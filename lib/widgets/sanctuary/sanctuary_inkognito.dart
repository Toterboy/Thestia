// Der Inkognito-Knopf des Reflexions-Chats (NUTZERWUNSCH 20.12.2026,
// überarbeitet 21.12.2026).
//
// DER NUTZERWUNSCH (21.12.2026): "Das Inkognito-Symbol 'Auge' weg ->
// GEIST. ZWEI Zustände, DEUTLICH unterscheidbar: gefüllter Geist =
// Inkognito an (wird nicht gespeichert), nur Kontur/leicht = normal
// (wird gespeichert)." Und: "wenn Inkognito aktiv, soll ein RAHMEN um
// den ganzen Bildschirm erscheinen (abgerundet, Akzentfarbe, dezent) -
// man erkennt: das ist ein vorübergehender Chat."
//
// DIE LÖSUNG: Ein eigener Geist ([SanctuaryGeistSymbol]), gemalt und
// nicht aus einer Schrift geholt - die übliche Symbolschrift hat
// keinen Geist, und ZWEI deutlich unterscheidbare Zustände braucht
// es genau:
//   * GEFÜLLT (die ganze Fläche): Inkognito an - das Gespräch wird
//     NICHT gespeichert (die Vorgabe, Datenschutz-Vorgabe vom
//     19.12.2026),
//   * NUR KONTUR (leicht, dünn): Inkognito aus - das Gespräch wird
//     gespeichert.
// Der Knopf trägt den Zustand als Text (Tooltip UND Screenreader):
// "Inkognito an: Dieses Gespräch wird nicht gespeichert." Die kurze
// Textzeile in der Kopfzeile ist dafür ENTFALLEN (NUTZERWUNSCH
// 21.12.2026: "die Textzeile ENTFERNEN - der Geist-Button deckt es ab,
// selbsterklaerend").
//
// DER RAHMEN: [SanctuaryInkognitoRahmen] legt sich als reine
// BEMALUNG über den Bildschirm (CustomPaint, IgnorePointer). Er
// verändert das Layout NICHT (kein Verschieben, kein Abschneiden,
// nichts liegt über Tastatur oder Eingabe - er zeichnet nur einen
// dünnen, abgerundeten Rand in den äußersten Pixeln), siehe
// test/sanctuary/ki_chat_geist_test.dart.
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';

/// Der kurze Hinweis zum Speicher-Zustand (Tooltip und Screenreader).
///
/// DER WEG: Die Frage "wird das Gespräch behalten?" wird immer in
/// ganzen Sätzen beantwortet - fürs Auge und für Screenreader.
String sanctuaryInkognitoText(BuildContext context, bool wirdBehalten) {
  return wirdBehalten
      ? L10n.t(context, 'sanctuary.inkognitoAus')
      : L10n.t(context, 'sanctuary.inkognitoAn');
}

/// Ein Geist als Symbol - gefüllt oder nur als Kontur.
///
/// NUTZERWUNSCH (21.12.2026): "ZWEI Zustände, DEUTLICH
/// unterscheidbar: gefüllter Geist = Inkognito an, nur Kontur/leicht
/// = normal." Gemalt wird er (die Schriften der Symbole haben keinen
/// Geist) - die Tests finden ihn über seinen Typ und lesen den
/// Zustand ([gefüllt]) ab.
class SanctuaryGeistSymbol extends StatelessWidget {
  const SanctuaryGeistSymbol({
    required this.gefuellt,
    this.farbe,
    this.groesse = 24,
    super.key,
  });

  /// Ist der Geist gefüllt (Inkognito an) oder nur eine Kontur?
  final bool gefuellt;

  /// Die Farbe (sonst die ruhige Textfarbe des Themas).
  final Color? farbe;

  /// Die Kantenlänge des Symbols.
  final double groesse;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(groesse),
      painter: _GeistMaler(
        gefuellt: gefuellt,
        farbe: farbe ?? Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// Der Maler für den Geisten (Kopf, Körper, Wellen-Saum, zwei Augen).
class _GeistMaler extends CustomPainter {
  const _GeistMaler({required this.gefuellt, required this.farbe});

  final bool gefuellt;
  final Color farbe;

  @override
  void paint(Canvas canvas, Size size) {
    final breite = size.width;
    final hoehe = size.height;
    final kopf = breite / 2;
    final pfad = Path()
      ..moveTo(0, hoehe)
      ..lineTo(0, kopf)
      ..arcToPoint(
        Offset(breite, kopf),
        radius: Radius.circular(kopf),
        clockwise: true,
      )
      ..lineTo(breite, hoehe);
    // DER SAUM: drei Bögen nach oben (der klassische Geist-Schwung).
    final segment = breite / 3;
    for (var i = 0; i < 3; i++) {
      final ziel = breite - (i + 1) * segment;
      pfad.quadraticBezierTo(
        ziel + segment / 2,
        hoehe - segment * 0.9,
        ziel,
        hoehe,
      );
    }
    pfad.close();
    final stift = Paint()..color = farbe;
    if (gefuellt) {
      canvas.drawPath(pfad, stift);
    } else {
      canvas.drawPath(
        pfad,
        stift
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.width * 0.09,
      );
    }
    // DIE AUGEN: zwei Punkte - bei beiden Zuständen sichtbar (die
    // Kontur trägt sie in ihrer eigenen Farbe, der gefüllte Geist in
    // der Gegenfarbe seiner Fläche).
    final augen = Paint()
      ..color = gefuellt
          ? (farbe.computeLuminance() > 0.5 ? Colors.black : Colors.white)
          : farbe;
    final radius = breite * 0.09;
    canvas.drawCircle(Offset(breite * 0.35, kopf * 0.95), radius, augen);
    canvas.drawCircle(Offset(breite * 0.65, kopf * 0.95), radius, augen);
  }

  @override
  bool shouldRepaint(_GeistMaler alt) =>
      alt.gefuellt != gefuellt || alt.farbe != farbe;
}

/// Der Inkognito-Knopf oben rechts im Chat.
class SanctuaryInkognitoKnopf extends StatelessWidget {
  const SanctuaryInkognitoKnopf({
    required this.wirdBehalten,
    required this.onToggle,
    super.key,
  });

  /// Wird das Gespräch auf dem Gerät behalten?
  ///
  /// FALSCH ist die VORGABE (Datenschutz-Vorgabe vom 19.12.2026:
  /// nichts wird ohne ausdrückliche Zustimmung gespeichert) - dann ist
  /// Inkognito AN (der gefüllte Geist).
  final bool wirdBehalten;

  /// Schaltet zwischen "wird gespeichert" und "wird nicht gespeichert".
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    final inkognitoAn = !wirdBehalten;
    return Semantics(
      // EIGENER KNOTEN (container): der Zustand bleibt genau diesem
      // Knopf zugeordnet (für Screenreader klar benannt).
      container: true,
      button: true,
      toggled: inkognitoAn,
      label: sanctuaryInkognitoText(context, wirdBehalten),
      child: ExcludeSemantics(
        child: IconButton(
          // DER ZUSTAND IST GRAFISCH SICHTBAR: gefüllter Geist
          // (Inkognito an = wird nicht gespeichert) oder nur Kontur
          // (Inkognito aus = wird gespeichert).
          icon: SanctuaryGeistSymbol(
            gefuellt: inkognitoAn,
            farbe: inkognitoAn
                ? thema.colorScheme.primary
                : thema.colorScheme.onSurfaceVariant,
          ),
          tooltip: sanctuaryInkognitoText(context, wirdBehalten),
          onPressed: onToggle,
        ),
      ),
    );
  }
}

/// Der Rahmen um den Bildschirm, solange Inkognito aktiv ist.
///
/// NUTZERWUNSCH (21.12.2026): "wenn Inkognito aktiv, soll ein RAHMEN
/// um den ganzen Bildschirm erscheinen (abgerundet, Akzentfarbe,
/// dezent) … Der Rahmen darf die Bedienung nicht stören (nicht
/// abschneiden, nicht überlappen)."
///
/// DER WEG: Der Rahmen wird GEMALT und nicht als Kasten um das Kind
/// gelegt - damit verschiebt er nichts (kein Padding, keine neuen
/// Maße) und liegt auch keiner Bedienung im Weg (IgnorePointer). Der
/// Rand sitzt in den äußersten Pixeln, wo nur Hintergrund ist.
class SanctuaryInkognitoRahmen extends StatelessWidget {
  const SanctuaryInkognitoRahmen({
    required this.aktiv,
    required this.child,
    super.key,
  });

  /// Ist Inkognito aktiv (dann gibt es den Rahmen)?
  final bool aktiv;

  /// Der Bildschirm-Inhalt.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!aktiv) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        // NUR BEMALUNG: der Rahmen fängt keine Berührung ab.
        IgnorePointer(
          child: CustomPaint(
            painter: _RahmenMaler(farbe: Theme.of(context).colorScheme.primary),
          ),
        ),
      ],
    );
  }
}

/// Der Maler für den abgerundeten, dezenten Rahmen.
class _RahmenMaler extends CustomPainter {
  const _RahmenMaler({required this.farbe});

  final Color farbe;

  @override
  void paint(Canvas canvas, Size size) {
    const rand = 4.0;
    final rechteck = Rect.fromLTWH(
      rand,
      rand,
      size.width - 2 * rand,
      size.height - 2 * rand,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rechteck, const Radius.circular(20)),
      Paint()
        ..color = farbe.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_RahmenMaler alt) => alt.farbe != farbe;
}
