// Die Engine auf llama.cpp (Plan 0.11.0).
//
// WAS HIER GEPRÜFT WIRD:
//   * die Engine meldet, wenn die Bibliothek fehlt (kein Modell auf
//     diesem Gerät),
//   * sie prüft den freien Arbeitsspeicher, bevor sie das Modell lädt,
//     und nennt beide Zahlen,
//   * sie fängt einen fehlenden Plugin-Ersatz (das ist ein Error, keine
//     Exception - auf einem 32-Bit-Gerät),
//   * sie fängt jeden anderen Fehler als "laden fehlgeschlagen",
//   * sie gibt den Speicher wieder frei,
//   * ihr Lade-Status (istGeladen, geladenerPfad) folgt dem Modell -
//     die Quelle für die Laden-/Entladen-Kontrolle des Nutzers
//     (NUTZERWUNSCH 18.12.2026).
//
// DER WEG: Die Brücke zum nativen Teil (LlamaController) ist nachgebaut
// - auf dem Testrechner gibt es keine llama.cpp-Bibliothek.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:llama_flutter_android/llama_flutter_android.dart';

import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_llama_engine.dart';

/// Die nachgebaute Brücke zum nativen Teil.
class _FakeController extends LlamaController {
  _FakeController({this.freierRam = 0, this.ladeFehler});

  /// Der freie Arbeitsspeicher (0 = unbekannt).
  final int freierRam;

  /// Der Fehler beim Laden (null = es lädt).
  final Object? ladeFehler;

  /// Wurde das Modell freigegeben?
  bool freigegeben = false;

  /// Wurde ein Modell geladen?
  bool geladen = false;

  @override
  Future<void> loadModel({
    required String modelPath,
    int threads = 4,
    int contextSize = 2048,
    int? gpuLayers,
  }) async {
    final fehler = ladeFehler;
    if (fehler != null) throw fehler;
    geladen = true;
  }

  @override
  Future<GpuInfo> detectGpu() async => GpuInfo(
    vulkanSupported: false,
    gpuName: 'None',
    vulkanApiVersion: -1,
    deviceLocalMemoryBytes: -1,
    freeRamBytes: freierRam,
    recommendedGpuLayers: 0,
  );

  @override
  Future<void> dispose() async {
    freigegeben = true;
  }
}

void main() {
  // DER BINDING: Die Brücke (LlamaController) registriert ihre Kanäle
  // beim Bauen - das braucht den Binding.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Die Engine', () {
    test('ohne die Bibliothek lädt sie kein Modell', () async {
      final engine = SanctuaryLlamaEngine(
        controller: _FakeController(),
        verfuegbar: false,
      );

      expect(engine.verfuegbar, isFalse);
      await expectLater(
        engine.laden('/m.gguf', threads: 4, kontext: 2048),
        throwsA(
          isA<SanctuaryEngineFehler>().having(
            (f) => f.code,
            'code',
            'keine_bibliothek',
          ),
        ),
        reason:
            'Auf einem Gerät ohne die Bibliothek (32 Bit) darf die App '
            'nicht crashen, sondern muss es sagen.',
      );
    });

    test('sie prüft den freien Arbeitsspeicher vor dem Laden', () async {
      final engine = SanctuaryLlamaEngine(
        controller: _FakeController(freierRam: 1024 * 1024 * 1024),
        verfuegbar: true,
      );

      await expectLater(
        engine.laden(
          '/m.gguf',
          threads: 4,
          kontext: 2048,
          groesseBytes: 2 * 1024 * 1024 * 1024,
        ),
        throwsA(
          isA<SanctuaryEngineFehler>()
              .having((f) => f.code, 'code', 'kein_arbeitsspeicher')
              .having(
                (f) => f.text,
                'Text nennt beide Zahlen',
                contains('2048'),
              ),
        ),
        reason:
            'Ein Modell, das nicht in den Arbeitsspeicher passt, soll das '
            'vorher sagen - mit den Zahlen.',
      );
    });

    test('mit genug Arbeitsspeicher lädt sie das Modell', () async {
      final controller = _FakeController(freierRam: 8 * 1024 * 1024 * 1024);
      final engine = SanctuaryLlamaEngine(
        controller: controller,
        verfuegbar: true,
      );

      await engine.laden(
        '/m.gguf',
        threads: 4,
        kontext: 2048,
        groesseBytes: 2 * 1024 * 1024 * 1024,
      );

      expect(controller.geladen, isTrue);
    });

    test(
      'ein fehlender Plugin-Ersatz wird als "keine Bibliothek" gemeldet',
      () async {
        final engine = SanctuaryLlamaEngine(
          controller: _FakeController(
            ladeFehler: MissingPluginException('keine Bibliothek'),
          ),
          verfuegbar: true,
        );

        await expectLater(
          engine.laden('/m.gguf', threads: 4, kontext: 2048),
          throwsA(
            isA<SanctuaryEngineFehler>().having(
              (f) => f.code,
              'code',
              'keine_bibliothek',
            ),
          ),
        );
      },
    );

    test(
      'jeder andere Fehler wird als "laden fehlgeschlagen" gemeldet',
      () async {
        final engine = SanctuaryLlamaEngine(
          controller: _FakeController(ladeFehler: StateError('kaputt')),
          verfuegbar: true,
        );

        await expectLater(
          engine.laden('/m.gguf', threads: 4, kontext: 2048),
          throwsA(
            isA<SanctuaryEngineFehler>().having(
              (f) => f.code,
              'code',
              'laden_fehlt',
            ),
          ),
        );
      },
    );

    test('ohne geladenes Modell erzeugt sie nichts', () {
      final engine = SanctuaryLlamaEngine(
        controller: _FakeController(),
        verfuegbar: true,
      );

      expect(
        () => engine.erzeuge('System', const <SanctuaryChatNachricht>[
          SanctuaryChatNachricht.nutzer('Text'),
        ]),
        throwsA(isA<SanctuaryEngineFehler>()),
      );
    });

    test('das Aufräumen gibt das Modell frei', () async {
      final controller = _FakeController();
      final engine = SanctuaryLlamaEngine(
        controller: controller,
        verfuegbar: true,
      );
      await engine.laden('/m.gguf', threads: 4, kontext: 2048);

      await engine.aufraeumen();

      expect(controller.freigegeben, isTrue);
      // Das zweite Aufräumen ist ein No-op (und wirft nicht).
      await engine.aufraeumen();
    });

    test('der Lade-Status folgt dem Modell', () async {
      // NUTZERWUNSCH (18.12.2026): "...damit man über Laden und
      // Entladen Kontrolle hat." Die Statuszeile braucht die Wahrheit
      // der Engine - und die nennt auch, WELCHES Modell im Speicher
      // liegt.
      final controller = _FakeController();
      final engine = SanctuaryLlamaEngine(
        controller: controller,
        verfuegbar: true,
      );

      expect(engine.istGeladen, isFalse);
      expect(engine.geladenerPfad, isNull);

      await engine.laden('/m.gguf', threads: 4, kontext: 2048);

      expect(engine.istGeladen, isTrue);
      expect(engine.geladenerPfad, '/m.gguf');

      await engine.entladen();

      expect(engine.istGeladen, isFalse);
      expect(engine.geladenerPfad, isNull);
      expect(
        controller.freigegeben,
        isTrue,
        reason: 'Das Entladen gibt den Speicher frei - wie das Aufräumen.',
      );
    });

    test('das Entladen ohne Modell wirft nicht', () async {
      // DER WEG: Das Entladen ist ein Sauber-Machen - ein Modell, das
      // nicht da ist, ist kein Fehler (sonst wäre der Knopf ein
      // Risiko).
      final engine = SanctuaryLlamaEngine(
        controller: _FakeController(),
        verfuegbar: true,
      );

      await engine.entladen();
      await engine.entladen();
    });
  });
}
