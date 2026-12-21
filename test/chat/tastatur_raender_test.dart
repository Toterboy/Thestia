// Die Ränder der eigenen Tastatur (NUTZERBEFUND 21.12.2026).
//
// DIE BEFUNDE (in der Reihenfolge des Betreibers):
//  1. ZAHLENREIHE: "bei 1-0 bleibt rechts ein Platz frei - die Zahlen
//     sollen den Platz VOLL nutzen (linker Rand bis rechter Rand wie
//     die Buchstaben darunter). Zahlen ebenfalls breiter/gleich
//     verteilt."
//  2. RÄNDER: "links, rechts UND unterhalb der Tastatur ist noch Luft -
//     die Tastatur soll die Breite besser nutzen (bis fast an den
//     Rand) und nach unten den Platz füllen (die Einklappen-Leiste
//     unten links bleibt wie besprochen)."
//  3. RUNDUNGEN: "der Hintergrund der Tastatur ist ein eckiger Kasten -
//     ABGERUNDET machen (Radius im Stil der App, weiche Karten)."
//  4. SYMBOLSEITEN: "links/rechts sind oft Lücken (wirkt
//     unvollständig) - entweder fehlende Zeichen ergänzen ... oder die
//     Reihen so verteilen, dass KEINE Lücken bleiben (gleichmäßige
//     Breite)."
//
// WAS HIER GEPRÜFT WIRD (Mess-Tests, ZAHLEN statt "sieht gut aus"):
//   (a) die Zahlenreihe erreicht beide Ränder (dx der ersten Taste am
//       Rand, dx + Breite der letzten an der Bildschirmbreite) - die
//       Ziffern sind gleich verteilt und breiter als die Buchstaben,
//       die Zahlen werden hier FESTGEHALTEN,
//   (b) Höhe und Breite der Tastatur sind über alle Modi dieselben
//       (Buchstaben, beide Symbolseiten, Emoji, Großschreibung),
//   (c) der Hintergrund ist ein abgerundeter Kasten - geprüft am Typ
//       der Dekoration und am Radius (festgehalten),
//   (d) jede Reihe jeder Ebene füllt die Breite aus (gemessene
//       Reihen-Breiten, keine Lücken links oder rechts),
//   (e) in der Einbettung des Reflexions-Chats (12 Pixel Rand links/
//       rechts, der Systemrand der Tastatur versteckt, Streifen für
//       die Systemleiste darunter) reicht der Kasten bis fast an den
//       Bildschirmrand und nach unten bis zum Rand - die gemeldete
//       Höhe der Tastatur bleibt dabei unverändert.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/settings/tastatur_einstellungen.dart';
import 'package:thestia/widgets/chat/secure_keyboard.dart';

/// Die Testfläche (Telefon wie im Ernstfall).
const Size _flaeche = Size(390, 844);

void main() {
  /// Die Tastatur im Test.
  ///
  /// [tester.view.physicalSize] wird gestellt, weil
  /// `MediaQuery.sizeOf` die Größe des VIEWS liest und nicht die der
  /// Testfläche (setSurfaceSize) - die Tastatur rechnet mit der
  /// Bildschirmgröße, und die muss im Test wie am Gerät stimmen.
  Future<void> zeige(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = _flaeche;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.binding.setSurfaceSize(_flaeche);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SecureKeyboard(
              layout: TastaturBelegung.deutsch,
              onCharacter: (_) {},
              onBackspace: () {},
              onEnter: () {},
              onHide: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Der Ebenen-Umschalter "#/ABC" unten - sein Name wechselt mit der
  /// Ebene.
  Finder ebenenTaste() => find.byWidgetPredicate(
    (w) =>
        w is Semantics &&
        (w.properties.label == L10n.tWithoutContext('keyboard.symbols') ||
            w.properties.label == L10n.tWithoutContext('keyboard.letters')),
  );

  /// Die Taste, die zur Symbolseite [nummer] blättert.
  Finder seitenTaste(int nummer) => find.byWidgetPredicate(
    (w) =>
        w is Semantics &&
        w.properties.label ==
            L10n.tWithoutContext('keyboard.symbolPage$nummer'),
  );

  /// Die Tastenfelder der Tastatur: die Materialien in Tastenhöhe
  /// (Werkzeug- und Einklappen-Knöpfe sind 48 hoch und fallen weg).
  List<Rect> tasten(WidgetTester tester, double hoehe) {
    final materialien = find.descendant(
      of: find.byType(SecureKeyboard),
      matching: find.byType(Material),
    );
    final felder = <Rect>[];
    for (var i = 0; i < materialien.evaluate().length; i++) {
      final rect = tester.getRect(materialien.at(i));
      if ((rect.height - hoehe).abs() < 0.5) felder.add(rect);
    }
    return felder;
  }

  /// Die Tastenfelder in Reihen gruppiert (die Baumfolge läuft von
  /// oben nach unten, in der Reihe von links nach rechts).
  List<List<Rect>> reihen(List<Rect> felder) {
    final gruppen = <List<Rect>>[];
    for (final feld in felder) {
      if (gruppen.isNotEmpty &&
          (gruppen.last.first.center.dy - feld.center.dy).abs() < 2) {
        gruppen.last.add(feld);
      } else {
        gruppen.add(<Rect>[feld]);
      }
    }
    return gruppen;
  }

  /// Der Kasten der Tastatur: das Material, das alles umschließt (das
  /// größte im Umfang).
  Rect kastenRect(WidgetTester tester) {
    final materialien = find.descendant(
      of: find.byType(SecureKeyboard),
      matching: find.byType(Material),
    );
    Rect? groesster;
    for (var i = 0; i < materialien.evaluate().length; i++) {
      final rect = tester.getRect(materialien.at(i));
      if (groesster == null ||
          rect.width * rect.height > groesster.width * groesster.height) {
        groesster = rect;
      }
    }
    return groesster!;
  }

  /// Das Material des Kastens (für die Prüfung der Dekoration).
  Material kastenMaterial(WidgetTester tester) {
    final materialien = find.descendant(
      of: find.byType(SecureKeyboard),
      matching: find.byType(Material),
    );
    Material? groesster;
    double flaeche = 0;
    for (var i = 0; i < materialien.evaluate().length; i++) {
      final material = tester.widget<Material>(materialien.at(i));
      final rect = tester.getRect(materialien.at(i));
      if (rect.width * rect.height > flaeche) {
        flaeche = rect.width * rect.height;
        groesster = material;
      }
    }
    return groesster!;
  }

  group('Die Zahlenreihe', () {
    testWidgets('sie füllt beide Ränder aus - Zahlen festgehalten', (
      tester,
    ) async {
      await zeige(tester);
      final gruppen = reihen(tasten(tester, SecureKeyboard.standardTasteHoehe));
      final zahlen = gruppen.first;

      expect(
        zahlen.length,
        10,
        reason: 'Die Zahlenreihe trägt 1 bis 0 - zehn Tasten.',
      );

      // ZAHLEN FESTHALTEN (NUTZERBEFUND 21.12.2026): die Reihe beginnt
      // 1,0 Pixel vom linken Rand und endet 1,0 Pixel vor dem rechten
      // Rand der Tastatur (390 Pixel Fläche). Vorher blieb rechts eine
      // ganze Taste frei: "bei 1-0 bleibt rechts ein Platz frei - die
      // Zahlen sollen den Platz VOLL nutzen (linker Rand bis rechter
      // Rand wie die Buchstaben darunter)."
      expect(
        zahlen.first.left,
        closeTo(1, 1),
        reason:
            'NUTZERBEFUND 21.12.2026: die erste Zahl beginnt am Rand - '
            'wie die Buchstaben darunter.',
      );
      expect(
        _flaeche.width - zahlen.last.right,
        closeTo(1, 1),
        reason:
            'NUTZERBEFUND 21.12.2026: "bei 1-0 bleibt rechts ein Platz '
            'frei" - die letzte Zahl endet jetzt am rechten Rand.',
      );

      // GLEICH VERTEILT UND BREITER: jede Zifferntaste ist 37,0 Pixel
      // breit (vorher 33,5 mit einer Lücke rechts) - der Wert wird
      // festgehalten.
      for (final feld in zahlen) {
        expect(
          feld.width,
          closeTo(37, 0.5),
          reason:
              'NUTZERBEFUND 21.12.2026: "Zahlen ebenfalls breiter/gleich '
              'verteilt" - alle zehn Ziffern teilen sich die Breite '
              'gleichmäßig.',
        );
      }

      // Und breiter als die Buchstabenreihe darunter (33,5 Pixel).
      final buchstabe = gruppen[1].first;
      expect(
        zahlen.first.width,
        greaterThan(buchstabe.width),
        reason: 'Die Zahlen sind breiter als die Buchstaben.',
      );
    });
  });

  group('Die Rundung', () {
    testWidgets('der Hintergrund ist ein abgerundeter Kasten', (tester) async {
      await zeige(tester);
      final material = kastenMaterial(tester);

      // GEPRÜFT AM TYP DER DEKORATION (NUTZERBEFUND 21.12.2026):
      // "der Hintergrund der Tastatur ist ein eckiger Kasten -
      // ABGERUNDET machen (Radius im Stil der App, weiche Karten)".
      expect(
        material.shape,
        isA<RoundedRectangleBorder>(),
        reason:
            'Der Hintergrund der Tastatur war ein eckiger Kasten - er '
            'wird abgerundet wie eine Karte der App.',
      );
      final radius = (material.shape! as RoundedRectangleBorder).borderRadius;
      expect(
        radius,
        BorderRadius.circular(24),
        reason:
            'Der Radius entspricht den Karten des Themas (app_theme.dart, '
            '_cardTheme) - der Wert wird festgehalten.',
      );
    });
  });

  group('Höhe und Breite über alle Modi', () {
    testWidgets('kein Modus lässt die Tastatur springen', (tester) async {
      await zeige(tester);
      final basis = tester.getSize(find.byType(SecureKeyboard));

      Future<void> gleicheGroesse(String modus) async {
        await tester.pump();
        final groesse = tester.getSize(find.byType(SecureKeyboard));
        expect(
          groesse.height,
          closeTo(basis.height, 0.5),
          reason:
              'NUTZERBEFUND 20.12.2026: "wenn ich auf Smiley drücke, '
              'verändert sich die Höhe der Tastatur ... Das ist nervig" '
              '- im Modus "$modus" ist die Höhe unverändert.',
        );
        expect(
          groesse.width,
          closeTo(basis.width, 0.5),
          reason: 'Auch die Breite bleibt im Modus "$modus" dieselbe.',
        );
      }

      await tester.tap(ebenenTaste());
      await gleicheGroesse('Symbolseite 1');
      await tester.tap(seitenTaste(2));
      await gleicheGroesse('Symbolseite 2');
      await tester.tap(seitenTaste(1));
      await gleicheGroesse('Symbolseite 1 zurück');
      await tester.tap(ebenenTaste());
      await gleicheGroesse('Buchstaben');
      await tester.tap(find.byIcon(Icons.emoji_emotions_outlined));
      await gleicheGroesse('Emoji');
      await tester.tap(find.byIcon(Icons.abc));
      await gleicheGroesse('zurück aus dem Emoji');
      await tester.tap(find.byIcon(Icons.arrow_upward));
      await gleicheGroesse('Großbuchstaben');
    });
  });

  group('Die Reihen ohne Lücken', () {
    /// Prüft: jede Reihe beginnt am linken Rand und endet am rechten
    /// Rand der Tastatur (die Reihen-Breite wird gemessen).
    void erwarteVolleReihen(WidgetTester tester, String ebene) {
      final gruppen = reihen(tasten(tester, SecureKeyboard.standardTasteHoehe));
      expect(gruppen, isNotEmpty, reason: 'Auf $ebene sind Tasten da.');
      for (final gruppe in gruppen) {
        final breite = gruppe.last.right - gruppe.first.left;
        expect(
          gruppe.first.left,
          closeTo(1, 1),
          reason:
              'NUTZERBEFUND 21.12.2026: "links/rechts sind oft Lücken '
              '(wirkt unvollständig)" - auf $ebene beginnt die Reihe '
              'bei y=${gruppe.first.center.dy.toStringAsFixed(0)} am '
              'Rand (dx=${gruppe.first.left.toStringAsFixed(1)}).',
        );
        expect(
          _flaeche.width - gruppe.last.right,
          closeTo(1, 1),
          reason:
              'Auf $ebene endet die Reihe bei '
              'y=${gruppe.first.center.dy.toStringAsFixed(0)} am '
              'rechten Rand (gemessene Reihen-Breite: '
              '${breite.toStringAsFixed(1)} von 388 Pixeln).',
        );
      }
    }

    testWidgets('die Buchstabenebene füllt jede Reihe', (tester) async {
      await zeige(tester);
      erwarteVolleReihen(tester, 'der Buchstabenebene');
    });

    testWidgets('die Symbolseite 1 füllt jede Reihe', (tester) async {
      await zeige(tester);
      await tester.tap(ebenenTaste());
      await tester.pump();
      erwarteVolleReihen(tester, 'Symbolseite 1');
    });

    testWidgets('die Symbolseite 2 füllt jede Reihe', (tester) async {
      await zeige(tester);
      await tester.tap(ebenenTaste());
      await tester.pump();
      await tester.tap(seitenTaste(2));
      await tester.pump();
      erwarteVolleReihen(tester, 'Symbolseite 2');
    });
  });

  group('Die Einbettung wie im Reflexions-Chat', () {
    testWidgets('der Kasten füllt den Rand und den Platz nach unten', (
      tester,
    ) async {
      // DIE EINBETTUNG (lib/screens/sanctuary/ki_chat_screen.dart):
      // 12 Pixel Luft links und rechts um Eingabezeile und Tastatur,
      // der Systemrand wird der Tastatur über
      // MediaQuery.removePadding(removeBottom: true) versteckt und
      // liegt als eigener Streifen unter ihr. Genau das war der
      // NUTZERBEFUND 21.12.2026: "links, rechts UND unterhalb der
      // Tastatur ist noch Luft".
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = _flaeche;
      tester.view.viewPadding = const FakeViewPadding(bottom: 24);
      tester.view.padding = const FakeViewPadding(bottom: 24);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);
      await tester.binding.setSurfaceSize(_flaeche);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final daten = MediaQueryData.fromView(tester.view);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: MediaQuery(
                      data: daten.removePadding(removeBottom: true),
                      child: SecureKeyboard(
                        layout: TastaturBelegung.deutsch,
                        onCharacter: (_) {},
                        onBackspace: () {},
                        onHide: () {},
                      ),
                    ),
                  ),
                  // DER RAUM FÜR DIE SYSTEM-LEISTE wie im
                  // Reflexions-Chat - er liegt unter der Tastatur.
                  SizedBox(height: daten.padding.bottom),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // DIE GEMELDETE HÖHE BLEIBT (358 ohne sichtbaren Systemrand) -
      // die Tastatur springt in keinem Modus und keiner Einbettung.
      final tastatur = tester.getRect(find.byType(SecureKeyboard));
      expect(
        tastatur.height,
        closeTo(358, 0.5),
        reason:
            'Die Tastatur meldet weiter die Höhe ihres Platzes - nur '
            'ihr Kasten liegt darüber hinaus.',
      );

      // DER KASTEN reicht bis fast an den Bildschirmrand ...
      final kasten = kastenRect(tester);
      expect(
        kasten.left,
        lessThanOrEqualTo(3),
        reason:
            'NUTZERBEFUND 21.12.2026: "die Tastatur soll die Breite '
            'besser nutzen (bis fast an den Rand)" - vorher ließ die '
            'Einbettung 12 Pixel Luft links (gemessen: '
            '${kasten.left.toStringAsFixed(1)} Pixel).',
      );
      expect(
        _flaeche.width - kasten.right,
        lessThanOrEqualTo(3),
        reason:
            'Rechts gilt dasselbe wie links (gemessen: '
            '${(_flaeche.width - kasten.right).toStringAsFixed(1)} '
            'Pixel).',
      );

      // ... und nach unten bis zum Rand des Bildschirms.
      expect(
        kasten.bottom,
        closeTo(_flaeche.height, 1),
        reason:
            'NUTZERBEFUND 21.12.2026: "nach unten den Platz füllen" - '
            'vorher blieb der Streifen für die Systemleiste leer unter '
            'der Tastatur (gemessenes Kasten-Ende: '
            '${kasten.bottom.toStringAsFixed(1)} von 844 Pixeln).',
      );

      // UND DIE ZAHLENREIHE erreicht auch hier beide Ränder.
      final zahlen = reihen(tasten(tester, SecureKeyboard.standardTasteHoehe))
          .first;
      expect(zahlen.first.left, lessThanOrEqualTo(5));
      expect(_flaeche.width - zahlen.last.right, lessThanOrEqualTo(5));
    });
  });
}
