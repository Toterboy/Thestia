// Die Engine auf llama.cpp: das Wechseln zwischen Modellen (Audit 4,
// "das Laden von Modellen").
//
// WAS HIER GEPRÜFT WIRD:
//   * ein ANDERES Modell wird wirklich geladen (K1: der Wechsel war
//     vorher ein stiller No-Op - die Antwort kam weiter vom alten
//     Modell, obwohl der Nutzer ein anderes gewählt hatte),
//   * dasselbe Modell bleibt geladen (kein sinnloses Nachladen),
//   * vor dem Wechsel gibt die Engine das alte Modell frei,
//   * das Anhalten hält auch den nativen Teil an (K2),
//   * zwei gleichzeitige Läufe laufen nacheinander, nicht
//     durcheinander (K3 - der Controller wirft sonst "Already
//     loading" und der Fehler hieß "Speicher voll").
//
// DER WEG: Der Controller ist nachgebaut - auf dem Testrechner gibt es
// kein llama.cpp (die native Bibliothek gibt es nur im Android-Build).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:llama_flutter_android/llama_flutter_android.dart';

import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_llama_engine.dart';

/// Der nachgebaute Controller (ohne llama.cpp).
///
/// DER WEG: ausgebaut ist nur, was die Engine nutzt (laden, stoppen,
/// aufräumen) - alles andere läuft über noSuchMethod und würde bei
/// einem Aufruf sichtbar scheitern.
class _FakeController implements LlamaController {
  _FakeController({this.tor});

  /// Hält loadModel an der Pforte auf (für K3).
  final Completer<void>? tor;

  /// Die Pfade, die geladen wurden (in der Reihenfolge).
  final List<String> geladenePfade = <String>[];

  /// Wurde das Modell freigegeben?
  bool freigegeben = false;

  /// Wurde die Erzeugung angehalten?
  bool gestoppt = false;

  /// Wie viele loadModel-Aufrufe liefen gleichzeitig (K3)?
  int gleichzeitig = 0;
  int maxGleichzeitig = 0;

  @override
  Future<void> loadModel({
    required String modelPath,
    int threads = 4,
    int contextSize = 2048,
    int? gpuLayers,
  }) async {
    gleichzeitig++;
    if (gleichzeitig > maxGleichzeitig) maxGleichzeitig = gleichzeitig;
    final tor = this.tor;
    if (tor != null) await tor.future;
    geladenePfade.add(modelPath);
    gleichzeitig--;
  }

  @override
  Future<void> stop() async {
    gestoppt = true;
  }

  @override
  Future<void> dispose() async {
    freigegeben = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Eine Engine mit nachgebaute[m] Controller.
SanctuaryLlamaEngine _engineMit(_FakeController controller) =>
    SanctuaryLlamaEngine(controller: controller, verfuegbar: true);

void main() {
  group('Das Wechseln zwischen Modellen', () {
    test('ein anderes Modell wird wirklich geladen', () async {
      // AUDIT 4 (K1): ohne Pfad-Merker war der Wechsel ein stiller
      // No-Op - die Antwort kam weiter vom ALTEN Modell.
      final controller = _FakeController();
      final engine = _engineMit(controller);

      await engine.laden('/a.gguf', threads: 4, kontext: 2048);
      await engine.laden('/b.gguf', threads: 4, kontext: 2048);

      expect(controller.geladenePfade, <String>['/a.gguf', '/b.gguf']);
      expect(
        controller.freigegeben,
        isTrue,
        reason:
            'Vor dem Wechsel muss das alte Modell frei werden - sonst '
            'liegen zwei Modelle im RAM.',
      );
    });

    test('dasselbe Modell bleibt geladen', () async {
      final controller = _FakeController();
      final engine = _engineMit(controller);

      await engine.laden('/a.gguf', threads: 4, kontext: 2048);
      await engine.laden('/a.gguf', threads: 4, kontext: 2048);

      expect(controller.geladenePfade, <String>[
        '/a.gguf',
      ], reason: 'Die zweite Frage läuft sofort - ohne Neuladen.');
      expect(controller.freigegeben, isFalse);
    });

    test('nach dem Aufräumen lässt sich neu laden', () async {
      final controller = _FakeController();
      final engine = _engineMit(controller);

      await engine.laden('/a.gguf', threads: 4, kontext: 2048);
      await engine.aufraeumen();
      await engine.aufraeumen();
      await engine.laden('/a.gguf', threads: 4, kontext: 2048);

      expect(controller.freigegeben, isTrue);
      expect(controller.geladenePfade, <String>['/a.gguf', '/a.gguf']);
    });

    test('nach dem Entladen lässt sich neu laden', () async {
      // NUTZERWUNSCH (18.12.2026): "Baue jetzt aber noch ein Entladen-
      // Button vom KI-Modell ein, damit man über Laden und Entladen
      // Kontrolle hat." Das Entladen nutzt denselben Weg wie das
      // Aufräumen - danach lädt es wieder.
      final controller = _FakeController();
      final engine = _engineMit(controller);

      await engine.laden('/a.gguf', threads: 4, kontext: 2048);
      await engine.entladen();

      expect(controller.freigegeben, isTrue);
      expect(engine.istGeladen, isFalse);

      await engine.laden('/a.gguf', threads: 4, kontext: 2048);

      expect(controller.geladenePfade, <String>['/a.gguf', '/a.gguf']);
    });
  });

  group('Das Anhalten und der Nebenläufer', () {
    test('das Anhalten hält auch den nativen Teil an', () async {
      // AUDIT 4 (K2): "Abbrechen" muss bis zu llama.cpp durchreichen -
      // sonst dekodiert das Modell bis maxTokens weiter.
      final controller = _FakeController();
      final engine = _engineMit(controller);

      await engine.laden('/a.gguf', threads: 4, kontext: 2048);
      await engine.stopp();

      expect(controller.gestoppt, isTrue);
    });

    test('zwei gleichzeitige Läufe laufen nacheinander', () async {
      // AUDIT 4 (K3): zwei gleichzeitige loadModel-Aufrufe werfen im
      // Controller "Already loading" - und dieser Fehler hieß beim
      // Nutzer "Vielleicht ist der Speicher zu voll".
      final tor = Completer<void>();
      final controller = _FakeController(tor: tor);
      final engine = _engineMit(controller);

      final eins = engine.laden('/a.gguf', threads: 4, kontext: 2048);
      final zwei = engine.laden('/b.gguf', threads: 4, kontext: 2048);
      tor.complete();
      await Future.wait<void>(<Future<void>>[eins, zwei]);

      expect(
        controller.maxGleichzeitig,
        1,
        reason: 'Die Ladevorgänge dürfen sich nicht überschneiden.',
      );
      expect(controller.geladenePfade, <String>['/a.gguf', '/b.gguf']);
    });

    test('der Start ohne geladene Bibliothek wird gemeldet', () async {
      final engine = SanctuaryLlamaEngine(
        controller: _FakeController(),
        verfuegbar: false,
      );

      await expectLater(
        engine.laden('/a.gguf', threads: 4, kontext: 2048),
        throwsA(SanctuaryEngineFehler.keineBibliothek),
      );
    });
  });
}
