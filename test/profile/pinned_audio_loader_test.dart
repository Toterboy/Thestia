import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/utils/media/pinned_audio_loader.dart';

import '../support/plugin_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ladeDatei schreibt die Bytes in eine Temp-Datei', () async {
    await mockPfadProvider();
    GepinnteAudio.testAbruf = (url) async =>
        Uint8List.fromList(<int>[1, 2, 3, 4]);

    final pfad = await GepinnteAudio.ladeDatei(
      'https://example.supabase.co/intro.m4a',
      kennung: 'test',
    ).timeout(const Duration(seconds: 5));

    expect(pfad, contains('pinned_test.bin'));
    GepinnteAudio.testAbruf = null;
  });

  testWidgets('ladeDatei läuft auch in der FakeAsync-Zone', (tester) async {
    // Bewusst OHNE mockPfadProvider: dessen asyncer Temp-Ordner hängt
    // in der FakeAsync-Zone. Genau deshalb gibt es testOrdner.
    GepinnteAudio.testAbruf = (url) async =>
        Uint8List.fromList(<int>[1, 2, 3, 4]);
    GepinnteAudio.testOrdner ??= Directory.systemTemp
        .createTempSync('thesia_zona_test')
        .path;

    String? pfad;
    await tester.runAsync(() async {
      pfad = await GepinnteAudio.ladeDatei(
        'https://example.supabase.co/intro.m4a',
        kennung: 'zona',
      );
    });
    expect(pfad, contains('pinned_zona.bin'));
    GepinnteAudio.testAbruf = null;
    GepinnteAudio.testOrdner = null;
  });
}
