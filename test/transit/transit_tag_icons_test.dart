// Die Merkmals-Symbole von Transit Spark (NUTZERRUECKMELDUNG
// 21.12.2026, Punkt 4: "Sneaker, Stiefel, Sandalen und Halbschuhe sehen
// IDENTISCH aus; der Schal sieht aus wie ein quer gelegtes Smartphone").
//
// WAS HIER GEPRÜFT WIRD:
//   * die verwechselten Merkmale haben EIGENE Symbole (kein geteiltes
//     Material-Icon mehr),
//   * JEDES Symbol des Katalogs zeichnet ohne Fehler,
//   * die Symbole sind paarweise UNTERSCHEIDBAR - gemessen als
//     Pixelvergleich der Rasterbilder, nicht behauptet,
//   * ohne eigenes Symbol bleibt die Material-Glyphe des Katalogs.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/models/transit/transit_models.dart';
import 'package:thestia/widgets/transit_tag_icons.dart';

void main() {
  /// Die Merkmale, die vorher paarweise DASSELBE Icon trugen.
  const verwechselte = [
    'sneaker',
    'stiefel',
    'sandalen',
    'halbschuhe',
    'schal',
    'hemd',
    'bluse',
    'hoodie',
    'pullover',
    'jacke',
    'weste',
    'hose',
    'jeans',
    'leggings',
  ];

  /// Rastert ein Symbol auf 72x72 (3x - so groß wie auf dem Gerät).
  Future<Uint8List> rastern(CustomPainter maler) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    maler.paint(canvas, const Size(72, 72));
    final picture = recorder.endRecording();
    final image = await picture.toImage(72, 72);
    final daten = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return daten!.buffer.asUint8List();
  }

  group('Die Merkmals-Symbole', () {
    test('die verwechselten Merkmale haben eigene Symbole', () {
      for (final slug in verwechselte) {
        expect(
          TransitTagIcon.hatEigenesSymbol(slug),
          isTrue,
          reason:
              '$slug braucht ein eigenes Symbol - vorher trugen mehrere '
              'Merkmale dieselbe Material-Glyphe (Nutzerbefund: "sehen '
              'identisch aus").',
        );
      }
    });

    testWidgets('jedes Symbol des Katalogs zeichnet ohne Fehler', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  for (final tag in TransitTag.catalog)
                    TransitTagIcon(
                      slug: tag.slug,
                      size: 18,
                      color: Colors.black,
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('alle Symbole sind paarweise unterscheidbar (Messung)', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final bilder = <String, Uint8List>{};
        for (final slug in verwechselte) {
          final maler = TransitTagIcon.symbolFuer(slug, Colors.black);
          expect(maler, isNotNull, reason: '$slug hat kein eigenes Symbol.');
          bilder[slug] = await rastern(maler!);
        }
        for (var i = 0; i < verwechselte.length; i++) {
          for (var j = i + 1; j < verwechselte.length; j++) {
            final a = bilder[verwechselte[i]]!;
            final b = bilder[verwechselte[j]]!;
            var gleich = a.length == b.length;
            if (gleich) {
              gleich = true;
              for (var k = 0; k < a.length; k++) {
                if (a[k] != b[k]) {
                  gleich = false;
                  break;
                }
              }
            }
            expect(
              gleich,
              isFalse,
              reason:
                  '${verwechselte[i]} und ${verwechselte[j]} sehen '
                  'PIXELGENAU gleich aus - genau das war der Nutzerbefund.',
            );
          }
        }
      });
    });

    testWidgets('ohne eigenes Symbol bleibt die Material-Glyphe', (
      tester,
    ) async {
      // 'brille' ist nicht Teil der Überarbeitung - es fällt auf die
      // Glyphe des Katalogs zurück.
      expect(TransitTagIcon.hatEigenesSymbol('brille'), isFalse);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TransitTagIcon(slug: 'brille', size: 18, color: Colors.black),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final icon = tester.widget<Icon>(find.byType(Icon));
      expect(icon.icon, TransitTag.bySlug('brille')!.icon);
    });
  });
}
