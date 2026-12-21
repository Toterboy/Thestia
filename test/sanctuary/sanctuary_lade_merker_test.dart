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
// DER BUILD-BEZUG (20.12.2026, NUTZERBEFUND "wenn jetzt ein fix
// machst und es dann trotzdem nicht starten können weil das Zeug
// verweigert wurde"):
//   * die Build-Nummer liegt im Merker, und in DEMSELBEN Build sperrt
//     der Unfall weiter,
//   * nach einem Update (andere Build-Nummer) ist die Sperre weg -
//     die Warnzeile erscheint, geladen werden darf sofort,
//   * ein alter Eintrag ohne Build-Angabe sperrt nicht,
//   * der Knopf "Trotzdem versuchen" hebt die Sperre einmalig auf,
//     und stirbt die App ein zweites Mal, gilt sie wieder,
//   * die Warnzeile nach einem Update erscheint nur einmalig.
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
import 'package:thestia/services/storage/local_storage.dart';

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
  _UnfallEngine(this.unfallPfad, {this.unfallGesperrt = true});

  /// Der gemeldete Unfall (wird beim Aufheben zurückgesetzt).
  String? unfallPfad;

  /// Gilt die Sperre für den Unfall noch (derselbe Build)?
  bool unfallGesperrt;

  /// Wurde die Sperre über [ladeUnfallLoesen] aufgehoben?
  bool sperreAufgehoben = false;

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
    bool denkstufe = false,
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

  @override
  Future<bool> ladeUnfallGesperrt(String pfad) async => unfallGesperrt;

  @override
  Future<void> ladeUnfallLoesen(String pfad) async {
    sperreAufgehoben = true;
    unfallPfad = null;
  }
}

/// Der schnelle Zwischenspeicher für die eigenen Modell-Namen.
class _Speicher implements LocalStorage {
  final Map<String, String> _daten = <String, String>{};

  @override
  Future<void> saveString(String key, String value) async =>
      _daten[key] = value;

  @override
  Future<String?> getString(String key) async => _daten[key];

  @override
  Future<void> saveBool(String key, bool value) async =>
      _daten[key] = value.toString();

  @override
  Future<bool?> getBool(String key) async =>
      _daten[key] == null ? null : _daten[key] == 'true';

  @override
  Future<void> remove(String key) async => _daten.remove(key);

  @override
  Future<void> saveInt(String key, int value) async =>
      _daten[key] = value.toString();

  @override
  Future<int?> getInt(String key) async =>
      _daten[key] == null ? null : int.tryParse(_daten[key]!);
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
      final notifier = SanctuaryModelleNotifier(service, merker, _Speicher());
      await notifier.laden();

      await notifier.loeschen('${temp.path}/a.gguf');
      // Das Räumen des Merkers läuft neben dem Löschen her (es darf
      // den Knopf nie aufhalten) - auf seinen Abschluss wird gewartet.
      // GEWARTET WIRD AUF DEN WERT, nicht auf eine feste Zahl von
      // Schleifendurchläufen: die Datei-I/O braucht je nach Rechner
      // mal länger, mal kürzer (20.12.2026 unter Last gesehen: die
      // Schleife war schneller als die Platte - deshalb ist die
      // OBERGRENZE großzügig: 300 Durchgänge à 20 ms, ein Wert-Fund
      // bricht sie ohnehin ab).
      for (var i = 0; i < 300; i++) {
        if (await merker.auslesen() == null) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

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

  group('Der Merker ist build-bezogen', () {
    test('in diesem Build bleibt die Sperre stehen', () async {
      final merker = SanctuaryLadeMerker(
        basis: temp,
        buildNummer: () async => 42,
      );
      await merker.setzen('/modelle/a.gguf');

      expect(
        await merker.istGesperrt('/modelle/a.gguf'),
        isTrue,
        reason:
            'Der Absturz war in DIESEM Build - die Sperre schützt vor '
            'der Endlosschleife starten, laden, sterben.',
      );
    });

    test('die Build-Nummer liegt im Merker', () async {
      final merker = SanctuaryLadeMerker(
        basis: temp,
        buildNummer: () async => 7,
      );
      await merker.setzen('/modelle/a.gguf');

      final unfall = await merker.unfallAuslesen();
      expect(unfall?.pfad, '/modelle/a.gguf');
      expect(
        unfall?.buildNummer,
        7,
        reason:
            'Ohne Build-Nummer ließe sich später nicht sagen, in '
            'welchem App-Stand die App gestorben ist.',
      );
    });

    test(
      'nach einem Update (andere Build-Nummer) ist die Sperre weg',
      () async {
        var bau = 42;
        final merker = SanctuaryLadeMerker(
          basis: temp,
          buildNummer: () async => bau,
        );
        await merker.setzen('/modelle/a.gguf');
        // DAS UPDATE: eine andere Build-Nummer ist installiert.
        bau = 43;

        expect(
          await merker.istGesperrt('/modelle/a.gguf'),
          isFalse,
          reason:
              'NUTZERBEFUND 20.12.2026: "wenn jetzt ein fix machst und es '
              'dann trotzdem nicht starten können weil das Zeug verweigert '
              'wurde" - nach dem Update muss geladen werden dürfen.',
        );

        // Und die Engine lädt tatsächlich wieder.
        final controller = _FakeController();
        final engine = SanctuaryLlamaEngine(
          controller: controller,
          verfuegbar: true,
          merker: merker,
        );
        await engine.laden('/modelle/a.gguf', threads: 4, kontext: 2048);
        expect(controller.geladenePfade, <String>['/modelle/a.gguf']);
      },
    );

    test('ein alter Eintrag ohne Build-Angabe sperrt nicht', () async {
      final merker = SanctuaryLadeMerker(
        basis: temp,
        buildNummer: () async => 42,
      );
      await File('${temp.path}/lade_unfall.txt')
          .writeAsString('/modelle/a.gguf');

      expect(
        await merker.istGesperrt('/modelle/a.gguf'),
        isFalse,
        reason:
            'Der Eintrag stammt aus einer früheren Fassung der Datei - '
            'und damit aus einer anderen App. Gezeigt wird der Hinweis, '
            'gesperrt wird nicht.',
      );
      expect(
        await merker.auslesen(),
        '/modelle/a.gguf',
        reason: 'Der Hinweis selbst bleibt lesbar.',
      );
    });
  });

  group('Der Knopf "Trotzdem versuchen"', () {
    test('hebt die Sperre für einen Versuch auf', () async {
      final merker = SanctuaryLadeMerker(
        basis: temp,
        buildNummer: () async => 42,
      );
      await merker.setzen('/modelle/a.gguf');
      final controller = _FakeController();
      final engine = SanctuaryLlamaEngine(
        controller: controller,
        verfuegbar: true,
        merker: merker,
      );

      // ZUERST steht die Sperre (der Absturz war in diesem Build).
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

      // DER KNOPF: einmalig freigeben - danach wird geladen.
      await engine.ladeUnfallLoesen('/modelle/a.gguf');
      await engine.laden('/modelle/a.gguf', threads: 4, kontext: 2048);

      expect(
        controller.geladenePfade,
        <String>['/modelle/a.gguf'],
        reason:
            'Nach "Trotzdem versuchen" muss der Ladeversuch möglich '
            'sein - sonst bleibt ein gefixter Build untestbar.',
      );
    });

    test('stirbt die App ein zweites Mal, gilt die Sperre wieder', () async {
      final merker = SanctuaryLadeMerker(
        basis: temp,
        buildNummer: () async => 42,
      );
      await merker.setzen('/modelle/a.gguf');

      await merker.loesenWenn('/modelle/a.gguf'); // der Knopf
      expect(await merker.istGesperrt('/modelle/a.gguf'), isFalse);

      // Die Engine legt den Merker vor JEDEM Versuch wieder an -
      // stirbt die App dabei, ist der Eintrag wieder da.
      await merker.setzen('/modelle/a.gguf');
      expect(
        await merker.istGesperrt('/modelle/a.gguf'),
        isTrue,
        reason: 'Die Freigabe gilt genau einen Versuch - keine Dauerfreigabe.',
      );
    });

    test('der Zustand räumt die Sperre ab und lädt', () async {
      final engine = _UnfallEngine('/modelle/a.gguf');
      final notifier = SanctuaryInferenzNotifier(engine);
      await notifier.ladeUnfallPruefen();
      expect(notifier.state.ladeUnfallFuer('/modelle/a.gguf'), isTrue);

      await notifier.modellLaden(pfad: '/modelle/a.gguf', trotzdem: true);
      await pumpEventQueue();

      expect(engine.sperreAufgehoben, isTrue);
      expect(engine.geladen, isTrue);
      expect(
        notifier.state.ladeUnfallPfad,
        isNull,
        reason: 'Die Warnzeile ist mit dem Knopf abgeräumt.',
      );
      expect(notifier.state.ladeUnfallFuer('/modelle/a.gguf'), isFalse);
    });

    test(
      'versuchWiederholen hängt die Nachricht nicht ein zweites Mal',
      () async {
        // DER WEG (20.12.2026, NUTZERBEFUND "Beim Laden, also ich gebe
        // eine Nachricht ein, dann lädt ja das Modell"): Der Chat lädt
        // das Modell über das SENDEN - die Nachricht des gescheiterten
        // Versuchs liegt schon im Gespräch.
        final engine = _UnfallEngine('/modelle/a.gguf');
        final notifier = SanctuaryInferenzNotifier(engine);
        await notifier.ladeUnfallPruefen();
        notifier.gespraechLaden([const SanctuaryChatNachricht.nutzer('Hallo')]);

        await notifier.versuchWiederholen(modellPfad: '/modelle/a.gguf');
        await pumpEventQueue();

        expect(engine.sperreAufgehoben, isTrue);
        expect(engine.geladen, isTrue);
        expect(
          notifier.state.verlauf.map((n) => n.text).toList(),
          <String>['Hallo'],
          reason:
              'Die Nachricht steht schon im Gespräch - ein zweites '
              'Senden käme als zweite Blase dazu.',
        );
      },
    );
  });

  group('Nach einem Update', () {
    test('die Warnzeile erscheint - ohne Sperre', () async {
      final engine = _UnfallEngine('/modelle/a.gguf', unfallGesperrt: false);
      final notifier = SanctuaryInferenzNotifier(engine);

      await notifier.ladeUnfallPruefen();

      expect(
        notifier.state.ladeUnfallPfad,
        '/modelle/a.gguf',
        reason: 'Der Hinweis darf erscheinen (NUTZERWUNSCH 20.12.2026).',
      );
      expect(
        notifier.state.ladeUnfallFuer('/modelle/a.gguf'),
        isFalse,
        reason: 'Gesperrt wird aber NICHT - der neue Build kann gefixt sein.',
      );
    });

    test('die Warnzeile erscheint nur einmalig', () async {
      final engine = _UnfallEngine('/modelle/a.gguf', unfallGesperrt: false);
      final notifier = SanctuaryInferenzNotifier(engine);

      await notifier.ladeUnfallPruefen();
      await pumpEventQueue();
      expect(
        engine.sperreAufgehoben,
        isTrue,
        reason: 'Der veraltete Eintrag räumt sich selbst ab.',
      );

      await notifier.ladeUnfallPruefen();
      expect(
        notifier.state.ladeUnfallPfad,
        isNull,
        reason: 'Beim nächsten Mal ist die Warnzeile weg - sie warnt einmalig.',
      );
    });
  });
}
