// Die Format-Analyse des Hörprobe-Selbsttests.
//
// Der Selbsttest selbst braucht ein echtes Gerät (Mikrofon, Plugin) -
// seine ANALYSE der Strom-Rahmen ist aber rein und wird hier geprüft:
// ein ADTS-Rahmen beginnt mit 12 Sync-Bits (0xFFF), und ohne diese
// Köpfe wäre die Datei nicht spielbar (genau das ist der Grund, warum
// die Hörprobe einen Gerätetest braucht).
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/widgets/common/hoerprobe_selbsttest.dart';

void main() {
  group('Die ADTS-Analyse des Hörprobe-Selbsttests', () {
    test('erkennt ADTS-Köpfe in den Strom-Teilen', () {
      // Zwei Rahmen: 0xFFF1 ... und 0xFFF9 ...
      final teile = <List<int>>[
        <int>[0xFF, 0xF1, 0x50, 0x80, 0x01, 0x00],
        <int>[0xFF, 0xF9, 0x50, 0x80],
      ];

      final ergebnis = HoerprobeSelbsttest.analysiereFuerTest(teile);

      expect(ergebnis.syncGefunden, isTrue);
      expect(ergebnis.rahmen, 2);
      expect(ergebnis.bytes, 10);
      expect(ergebnis.kopfHex, 'ff f1 50 80');
    });

    test('eine Datei OHNE ADTS-Köpfe wird als unspielbar erkannt', () {
      // Rohe PCM- oder kaputte Daten ohne 0xFFF-Sync.
      final teile = <List<int>>[
        <int>[0x12, 0x34, 0x56, 0x78],
        <int>[0x00, 0x11, 0x22],
      ];

      final ergebnis = HoerprobeSelbsttest.analysiereFuerTest(teile);

      expect(ergebnis.syncGefunden, isFalse);
      expect(ergebnis.rahmen, 0);
    });

    test('fast-Sync (0xFF, 0x0F) zählt nicht', () {
      // Die oberen 4 Bits des zweiten Bytes müssen 0xF sein.
      final teile = <List<int>>[
        <int>[0xFF, 0x0F, 0x50, 0x80],
      ];

      final ergebnis = HoerprobeSelbsttest.analysiereFuerTest(teile);

      expect(ergebnis.syncGefunden, isFalse);
    });

    test('leere Teile stürzen nicht ab', () {
      final ergebnis = HoerprobeSelbsttest.analysiereFuerTest(<List<int>>[
        <int>[],
        <int>[],
      ]);

      expect(ergebnis.syncGefunden, isFalse);
      expect(ergebnis.bytes, 0);
      expect(ergebnis.kopfHex, isEmpty);
    });
  });
}
