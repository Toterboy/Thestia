// Der Lade-Merker - das Sicherheitsnetz gegen den stillen Absturz beim
// Laden eines KI-Modells.
//
// WAS HIER GEPRÜFT WIRD (19.12.2026, NUTZERBEFUND "Wenn ich das KI
// Modell lade schließt sich die App"):
//   * ein sauber beendetes Laden entfernt den Merker wieder,
//   * ein sichtbarer Ladefehler entfernt den Merker (die App hat
//     überlebt - es war kein Absturz),
//   * ein liegen gebliebener Merker (der Absturz) wird beim nächsten
//     Start gemeldet, und die Engine lädt dieses Modell NICHT noch
//     einmal (keine Endlosschleife starten, laden, sterben),
//   * ein ANDERES Modell lädt trotz des Merkers,
//   * ein Error aus der Brücke (keine Exception!) wird zur sichtbaren
//     Meldung und entkommt nicht als unbehandelter Fehler,
//   * der Zustand zeigt den Hinweis OHNE erneuten Ladeversuch,
//   * das Löschen des Modells räumt auch seinen Merker auf.
//
// DER WEG: Controller und Engine sind nachgebaut - auf dem Testrechner
// gibt es kein llama.cpp (die native Bibliothek gibt es nur im
// Android-Build). Der Merker arbeitet mit einem echten Temp-Ordner.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:llama_flutter_android/llama_flutter_android.dart';

import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_lade_merker.dart';
import 'package:thestia/services/sanctuary/sanctuary_llama_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';

/// Der nachgebaute Controller (ohne llama.cpp).
///
/// DER WEG: Ausgebaut ist nur, was die Engine nutzt (laden, stoppen,
/// aufräumen) - alles andere läuft über noSuchMethod und würde bei
/// einem Aufruf sichtbar scheitern.
class _FakeController implements LlamaController {
  _FakeController({this.wirft});

  /// Der Fehler, den loadModel werfen soll (auch ein Error ist erlaubt -
  /// genau der Fall "unbehandelte Ausnahme im Lade-Thread").
  final Object? wirft;

  /// Die Pfade, die an den Controller gingen (in der Reihenfolge).
  final List<String> geladenePfade = <String>[];

  @override
  Future<void> loadModel({
    required String modelPath,
    int threads = 4,
    int contextSize = 2048,
    int? gpuLayers,
  }) async {
    geladenePfade.add(modelPath);
    final wirft = this.wirft;
    if (wirft != null) throw wirft;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Die nachgebaute Engine für den Zustand (sie meldet einen Unfall).
class _UnfallEngine implements SanctuaryEngine {
  _UnfallEngine(this.unfallPfad);

  final String? unfallPfad;

  bool geladen = false;

  @override
  bool get istGeladen => geladen;

  @override
  String? get geladenerPfad => geladen ? '/modell.gguf' : null;

  @override
  bool get verfuegbar => true;

  @override
  Future<void> laden(
    String pfad, {
    required int threads,
    required int kontext,
    int? groesseBytes,
  }) async {
    geladen = true;
  }

  @override
  Stream<String> erzeuge(
    String systemPrompt,
    List<SanctuaryChatNachricht> verlauf, {
    int maxTokens = 384,
    double temperatur = 0.7,
  }) async* {}

  @override
  Future<void> stopp() async {}

  @override
  Future<void> aufraeumen() async {
    geladen = false;
  }

  @override
  Future<void> entladen() async {
    geladen = false;
  }

  @override
  Future<String?> ladeUnfall() async => unfallPfad;
}

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('lade_merker_test');
  });

  tearDown(() async {
    if (await temp.exists()) {
      await temp.delete(recursive: true);
    }
  });

  group('Der Lade-Merker', () {
    test('setzen, lesen, lösen', () async {
      final merker = SanctuaryLadeMerker(basis: temp);

      await merker.setzen('/modelle/a.gguf');
      expect(await merker.auslesen(), '/modelle/a.gguf');

      await merker.loesen();
      expect(
        await merker.auslesen(),
        isNull,
        reason: 'Nach dem Lösen darf kein Unfall mehr gemeldet werden.',
      );
    });

    test('ohne Datei meldet der Merker keinen Unfall', () async {
      final merker = SanctuaryLadeMerker(basis: temp);
      expect(await merker.auslesen(), isNull);
    });

    test('loesenWenn löscht nur den eigenen Eintrag', () async {
      final merker = SanctuaryLadeMerker(basis: temp);
      await merker.setzen('/modelle/a.gguf');

      await merker.loesenWenn('/modelle/b.gguf');
      expect(
        await merker.auslesen(),
        '/modelle/a.gguf',
        reason: 'Der Unfall eines anderen Modells darf nicht verschwinden.',
      );

      await merker.loesenWenn('/modelle/a.gguf');
      expect(await merker.auslesen(), isNull);
    });

    test('der Pfadvergleich verträgt beide Trenner', () {
      expect(
        SanctuaryLadeMerker.gleicherPfad(r'C:\x\a.gguf', 'C:/x/a.gguf'),
        isTrue,
      );
      expect(
        SanctuaryLadeMerker.gleicherPfad('/x/a.gguf', '/x/b.gguf'),
        isFalse,
      );
    });
  });

  group('Die Engine mit dem Merker', () {
    test('ein sauber beendetes Laden entfernt den Merker', () async {
      final merker = SanctuaryLadeMerker(basis: temp);
      final controller = _FakeController();
      final engine = SanctuaryLlamaEngine(
        controller: controller,
        verfuegbar: true,
        merker: merker,
      );

      await engine.laden('/modelle/a.gguf', threads: 4, kontext: 2048);

      expect(
        await merker.auslesen(),
        isNull,
        reason:
            'Die App hat das Laden überlebt - der Merker darf nicht '
            'liegen bleiben, sonst meldet der nächste Start fälschlich '
            'einen Absturz.',
      );
    });

    test('ein sichtbarer Ladefehler entfernt den Merker', () async {
      // Die App lebt nach einem gemeldeten Fehler weiter - der Merker
      // ist nur für den WIRKLICHEN Absturz da.
      final merker = SanctuaryLadeMerker(basis: temp);
      final controller = _FakeController(
        wirft: Exception('Failed to load model: unknown model architecture'),
      );
      final engine = SanctuaryLlamaEngine(
        controller: controller,
        verfuegbar: true,
        merker: merker,
      );

      await expectLater(
        engine.laden('/modelle/a.gguf', threads: 4, kontext: 2048),
        throwsA(isA<SanctuaryEngineFehler>()),
      );
      expect(await merker.auslesen(), isNull);
    });

    test(
      'nach einem Absturz lädt die Engine das Modell nicht noch einmal',
      () async {
        // DER SIMULIERTE ABSTURZ: Die App starb mitten im Laden - der
        // Merker blieb liegen (mehr kann ein Test nicht abbilden: ein
        // echter Absturz beendet auch den Testprozess).
        final merker = SanctuaryLadeMerker(basis: temp);
        await merker.setzen('/modelle/a.gguf');

        final controller = _FakeController();
        final engine = SanctuaryLlamaEngine(
          controller: controller,
          verfuegbar: true,
          merker: merker,
        );

        await expectLater(
          engine.laden('/modelle/a.gguf', threads: 4, kontext: 2048),
          throwsA(
            isA<SanctuaryEngineFehler>().having(
              (f) => f.code,
              'code',
              'lade_unfall',
            ),
          ),
        );
        expect(
          controller.geladenePfade,
          isEmpty,
          reason:
              'Ohne diese Sperre wäre die Endlosschleife da: App startet, '
              'lädt, stirbt. Der Controller darf NICHT gerufen werden.',
        );
        expect(
          await merker.auslesen(),
          '/modelle/a.gguf',
          reason:
              'Der Merker bleibt stehen - nur das Löschen des Modells '
              'räumt ihn auf.',
        );
      },
    );

    test('ein anderes Modell lädt trotz des Merkers', () async {
      final merker = SanctuaryLadeMerker(basis: temp);
      await merker.setzen('/modelle/a.gguf');

      final controller = _FakeController();
      final engine = SanctuaryLlamaEngine(
        controller: controller,
        verfuegbar: true,
        merker: merker,
      );

      await engine.laden('/modelle/b.gguf', threads: 4, kontext: 2048);

      expect(controller.geladenePfade, <String>['/modelle/b.gguf']);
    });

    test(
      'ein Error aus der Brücke wird zur Meldung, nicht zum Absturz',
      () async {
        // DIE FEHLERKLASSE (19.12.2026): Ein Error ist KEINE Exception -
        // ein "catch (e: Exception)" oder "on Exception" lässt ihn
        // durch, und eine unbehandelte Ausnahme im Lade-Thread tötet den
        // Prozess. Die Engine muss auch ihn zur Meldung machen (M4).
        final merker = SanctuaryLadeMerker(basis: temp);
        final controller = _FakeController(
          wirft: StateError('Already loading'),
        );
        final engine = SanctuaryLlamaEngine(
          controller: controller,
          verfuegbar: true,
          merker: merker,
        );

        await expectLater(
          engine.laden('/modelle/a.gguf', threads: 4, kontext: 2048),
          throwsA(isA<SanctuaryEngineFehler>()),
        );
        expect(await merker.auslesen(), isNull);
      },
    );
  });

  group('Der Zustand zeigt den Unfall', () {
    test('der Hinweis erscheint ohne erneuten Ladeversuch', () async {
      // "App-Start meldet es": Die Oberfläche fragt beim Erscheinen den
      // Merker ab (statusAbgleichen -> ladeUnfallPruefen) - es wird
      // also GEMELDET, bevor irgendjemand noch einmal lädt.
      final notifier = SanctuaryInferenzNotifier(
        _UnfallEngine('/modelle/a.gguf'),
      );

      await notifier.ladeUnfallPruefen();

      expect(notifier.state.ladeUnfallPfad, '/modelle/a.gguf');
      expect(notifier.state.ladeUnfallFuer('/modelle/a.gguf'), isTrue);
      expect(notifier.state.ladeUnfallFuer('/modelle/b.gguf'), isFalse);
    });

    test('ohne Merker bleibt die Hinweiszeile weg', () async {
      final notifier = SanctuaryInferenzNotifier(_UnfallEngine(null));

      await notifier.ladeUnfallPruefen();

      expect(notifier.state.ladeUnfallPfad, isNull);
    });
  });

  group('Das Löschen des Modells räumt auf', () {
    test('der Merker des gelöschten Modells verschwindet', () async {
      final merker = SanctuaryLadeMerker(basis: temp);
      await merker.setzen('${temp.path}/a.gguf');

      final service = SanctuaryModellService(basis: temp);
      final notifier = SanctuaryModelleNotifier(service, merker);
      await notifier.laden();

      await notifier.loeschen('${temp.path}/a.gguf');
      // Das Räumen des Merkers läuft neben dem Löschen her (es darf
      // den Knopf nie aufhalten) - auf seinen Abschluss wird gewartet.
      await pumpEventQueue();

      expect(
        await merker.auslesen(),
        isNull,
        reason:
            'Ohne dieses Räumen stünde die Absturz-Meldung noch, wenn '
            'die Datei längst weg ist - und ein neu importiertes Modell '
            'mit demselben Namen wäre fälschlich gesperrt.',
      );
    });
  });
}
