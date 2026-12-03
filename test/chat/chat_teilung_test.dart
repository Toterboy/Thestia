// Die Teilung großer Chat-Nachrichten.
//
// ANLASS (03.12.2026, Betreiber): "Sprachnachrichten, Nachrichten und
// Bilder sollen nicht limitiert werden (zumindest nicht so schnell -
// viel später)." DAVOR war die 512-KB-Grenze pro Hülle zugleich die
// Grenze der Nachricht - große Fotos wurden still verworfen, lange
// Sprachnachrichten abgelehnt.
//
// WAS HIER GEPRÜFT WIRD:
//   * kleine Nachrichten bleiben EIN Rahmen mit unveränderten
//     Metadaten (unverändertes Draht-Format),
//   * große Nachrichten werden geteilt - jeder Rahmen passt sicher in
//     die Hülle der Gegenseite,
//   * der Empfänger setzt zusammen (auch außer der Reihe), trägt die
//     ursprünglichen Metadaten weiter und belässt es bei einem
//     begrenzten Aufbewahrungsfenster.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/services/chat/nachrichtenteilung.dart';
import 'package:thestia/services/chat/signal_envelope.dart';
import 'package:thestia/utils/chat/exif_stripper.dart';

/// Ein BLOCK aus Bytes, der sich schlecht komprimieren lässt (fake't
/// die Größe einer Sprachnachricht).
Uint8List bloecke(int groesse) =>
    Uint8List.fromList(List<int>.generate(groesse, (i) => i % 251));

void main() {
  group('Das Zerlegen', () {
    test('eine kleine Nachricht bleibt EIN Rahmen, unverändert', () {
      final daten = bloecke(1000);

      final teile = zerlegeNachricht(
        daten,
        gruppe: 'g1',
        metadata: const {'durationSeconds': 12},
      );

      expect(teile, hasLength(1));
      expect(identical(teile.single.daten, daten), isTrue);
      expect(
        teile.single.metadata,
        const {'durationSeconds': 12},
        reason:
            'KEINE Teilungs-Metadaten - das Draht-Format bleibt das alte, '
            'die andere App-Version versteht jeden Rahmen wie bisher.',
      );
    });

    test('eine große Nachricht wird geteilt, jeder Rahmen passt', () {
      final groesse = maxChunkRohbytes * 2 + 12345;
      final daten = bloecke(groesse);

      final teile = zerlegeNachricht(daten, gruppe: 'g1');

      expect(teile, hasLength(3));
      var zusammengesetzt = <int>[];
      for (var i = 0; i < teile.length; i++) {
        final teil = teile[i];
        expect(
          passtInChatBudget(teil.daten.length),
          isTrue,
          reason:
              'Jeder Rahmen muss in die Hülle passen - sonst wäre die '
              'Teilung nur die alte Kappung in Einzelstücken.',
        );
        expect(teil.metadata?[chunkIndexKey], i);
        expect(teil.metadata?[chunkCountKey], 3);
        expect(teil.metadata?[chunkGroupKey], 'g1');
        zusammengesetzt = [...zusammengesetzt, ...teil.daten];
      }
      expect(
        zusammengesetzt,
        daten,
        reason: 'In der Summe muss exakt die Originalnachricht stehen.',
      );
    });

    test('die eigenen Metadaten reisen bei jedem Teil mit', () {
      final daten = bloecke(maxChunkRohbytes + 10);

      final teile = zerlegeNachricht(
        daten,
        gruppe: 'g2',
        metadata: const {'durationSeconds': 77},
      );

      expect(teile.length, greaterThan(1));
      for (final teil in teile) {
        expect(teil.metadata?['durationSeconds'], 77);
      }
    });
  });

  group('Das Zusammensetzen', () {
    late TeilungsEmpfaenger empfaenger;

    setUp(() => empfaenger = TeilungsEmpfaenger());

    // Der Empfänger arbeitet mit dem ROHEN Eingang (inkl. Teilungs-
    // Schlüsseln) - deshalb hier der kleine Umweg über die Schlüssel.
    ZusammengesetzterRahmen? roh(
      Uint8List daten, {
      String gruppe = 'g',
      int index = 0,
      int anzahl = 1,
      String contentType = 'image/jpeg',
      Map<String, dynamic>? metadata,
    }) => empfaenger.nimm(gruppe, (
      data: daten,
      contentType: contentType,
      metadata: anzahl > 1
          ? <String, dynamic>{
              ...?metadata,
              chunkGroupKey: gruppe,
              chunkIndexKey: index,
              chunkCountKey: anzahl,
            }
          : metadata,
    ));

    test('alle Teile ergeben exakt die Originalnachricht', () {
      final originals = [bloecke(500), bloecke(700), bloecke(300)];

      expect(roh(originals[0], index: 0, anzahl: 3), isNull);
      expect(roh(originals[1], index: 1, anzahl: 3), isNull);
      final fertig = roh(originals[2], index: 2, anzahl: 3);

      expect(fertig, isNotNull);
      expect(fertig!.data, [...originals[0], ...originals[1], ...originals[2]]);
      expect(fertig.contentType, 'image/jpeg');
      expect(
        fertig.metadata?[chunkGroupKey],
        isNull,
        reason:
            'Die Teilungs-Schlüssel sind danach WEG - der Verbraucher '
            'sieht dieselben Metadaten wie bei einer ungeteilten '
            'Nachricht.',
      );
      expect(
        empfaenger.offeneGruppen,
        0,
        reason: 'Der Satz ist abgeschlossen.',
      );
    });

    test('Teile dürfen außer der Reihe eintreffen', () {
      final originals = [bloecke(100), bloecke(200)];

      expect(roh(originals[1], index: 1, anzahl: 2), isNull);
      final fertig = roh(originals[0], index: 0, anzahl: 2);

      expect(fertig!.data, [...originals[0], ...originals[1]]);
    });

    test('die eigenen Metadaten bleiben erhalten', () {
      roh(
        bloecke(10),
        index: 0,
        anzahl: 2,
        metadata: const {'durationSeconds': 42},
      );
      final fertig = roh(
        bloecke(20),
        index: 1,
        anzahl: 2,
        metadata: const {'durationSeconds': 42},
      );

      expect(fertig!.metadata?['durationSeconds'], 42);
      expect(fertig.metadata, isNot(contains(chunkIndexKey)));
    });

    test('widersprüchliche Angaben werden nicht geraten', () {
      expect(roh(bloecke(10), index: 0, anzahl: 2), isNull);
      final falsch = roh(bloecke(10), index: 1, anzahl: 5);

      expect(
        falsch,
        isNull,
        reason:
            'Eine andere Teilezahl zum selben Satz ist angreifbar '
            'gedacht - hier wird nichts zusammengeraten.',
      );
      expect(empfaenger.offeneGruppen, 1);
    });

    test('unlesbare Teile- Angaben werden verworfen', () {
      // Index außerhalb der Teilezahl.
      final rohRahmen = empfaenger.nimm('kaputt', (
        data: bloecke(5),
        contentType: 'image/jpeg',
        metadata: <String, dynamic>{
          chunkGroupKey: 'kaputt',
          chunkIndexKey: 9,
          chunkCountKey: 2,
        },
      ));
      expect(rohRahmen, isNull);
      expect(empfaenger.offeneGruppen, 0, reason: 'Kein Halter ohne Sinn.');
    });

    test('der Aufbewahrungssatz ist begrenzt', () {
      for (var i = 0; i < 6; i++) {
        roh(bloecke(5), gruppe: 'g$i', index: 0, anzahl: 2);
      }

      expect(
        empfaenger.offeneGruppen,
        lessThanOrEqualTo(4),
        reason:
            'Die Gegenseite bestimmt nicht, wie viel Speicher sie hier '
            'belegt - die älteste Gruppe weicht.',
      );
    });
  });
}
