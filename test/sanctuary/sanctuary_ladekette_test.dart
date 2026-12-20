// Die Ladekette des Sanctuary: vom Import bis zum Ladeversuch
// (NUTZERBEFUND 19.12.2026: "Das KI Modell lässt sich jetzt zwar
// importieren aber nicht laden.").
//
// WAS HIER GEPRÜFT WIRD:
//   * der Pfad, den der Import speichert, ist GENAU der Pfad, den das
//     Laden bekommt (kein Pfad-Mismatch, keine Umbenennung unterwegs),
//   * die Datei, die das Laden erreicht, beginnt mit der
//     GGUF-Signatur (kein halb kopierter Rest),
//   * ein gescheitertes Laden meldet seinen GRUND (M4: nie still
//     verschlucken) - nicht mehr "Vielleicht ist der Speicher zu voll",
//   * ein "lädt"-Stand eines stillgelegten Laufs sperrt das Laden
//     nicht mehr still (der Knopf "Modell laden" war sonst für immer
//     gesperrt - ohne jede Meldung),
//   * ein Entladen WÄHREND des Ladens gibt das Modell am Ende frei
//     (sonst blieben 1-3 GB RAM belegt),
//   * nach einem Fehler lädt ein kleines Modell wieder normal
//     (Regression).
//
// DER WEG: Die Engine ist nachgebaut (auf dem Testrechner gibt es kein
// llama.cpp), der Import läuft ECHT in einem Temp-Ordner - nur die
// Datei ist winzig (ein echtes Modell wäre zu groß für einen Test).
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:llama_flutter_android/llama_flutter_android.dart';

import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_llama_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';

/// Die nachgebaute Engine (ohne llama.cpp).
class _FakeEngine implements SanctuaryEngine {
  _FakeEngine({this.fehler, this.ladungTor});

  /// Der Fehler, den das Laden werfen soll.
  Object? fehler;

  /// Hält das Laden an der Pforte auf (für Rennen um den Zustand).
  final Completer<void>? ladungTor;

  /// Die Pfade, die geladen wurden (in der Reihenfolge).
  final List<String> ladePfade = <String>[];

  /// Die Größen, die mitgegeben wurden.
  final List<int?> ladeGroessen = <int?>[];

  bool _geladen = false;
  String? _pfad;

  @override
  bool get istGeladen => _geladen;

  @override
  String? get geladenerPfad => _pfad;

  @override
  bool get verfuegbar => true;

  @override
  Future<void> laden(
    String pfad, {
    required int threads,
    required int kontext,
    int? groesseBytes,
  }) async {
    final tor = ladungTor;
    if (tor != null) await tor.future;
    final fehler = this.fehler;
    if (fehler != null) throw fehler;
    ladePfade.add(pfad);
    ladeGroessen.add(groesseBytes);
    _geladen = true;
    _pfad = pfad;
  }

  @override
  Stream<String> erzeuge(
    String systemPrompt,
    List<SanctuaryChatNachricht> verlauf, {
    int maxTokens = 384,
    double temperatur = 0.7,
    bool denkstufe = false,
  }) async* {
    yield 'ok';
  }

  @override
  Future<void> stopp() async {}

  @override
  Future<void> aufraeumen() async {
    _geladen = false;
    _pfad = null;
  }

  @override
  Future<void> entladen() => aufraeumen();

  @override
  Future<String?> ladeUnfall() async => null;

  @override
  Future<bool> ladeUnfallGesperrt(String pfad) async => true;

  @override
  Future<void> ladeUnfallLoesen(String pfad) async {}
}

/// Der nachgebaute Controller (für die Engine-Ebene, ohne llama.cpp).
class _FakeController implements LlamaController {
  _FakeController({this.fehler, this.tor});

  /// Der Fehler, den loadModel werfen soll.
  final Object? fehler;

  /// Hält loadModel an der Pforte auf.
  final Completer<void>? tor;

  /// Die geladenen Pfade.
  final List<String> geladenePfade = <String>[];

  /// Wurde der Controller (und damit das Modell) freigegeben?
  int disposeZaehler = 0;

  @override
  Future<void> loadModel({
    required String modelPath,
    int threads = 4,
    int contextSize = 2048,
    int? gpuLayers,
  }) async {
    final tor = this.tor;
    if (tor != null) await tor.future;
    final fehler = this.fehler;
    if (fehler != null) throw fehler;
    geladenePfade.add(modelPath);
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    disposeZaehler++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SanctuaryLlamaEngine _engineMit(_FakeController controller) =>
    SanctuaryLlamaEngine(controller: controller, verfuegbar: true);

void main() {
  group('Die Kette vom Import zum Laden', () {
    late Directory temp;
    late SanctuaryModellService service;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('sanctuary_ladekette');
      // Winzige Dateien: die Prüfungen des Dienstes laufen echt, nur
      // die Größe ist nicht die eines Modells.
      service = SanctuaryModellService(basis: temp, mindestGroesseMb: 0.00001);
    });

    tearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    /// Schreibt eine kleine GGUF-Datei (Signatur + Füllung) und
    /// importiert sie. Rückgabe: das importierte Modell.
    Future<SanctuaryModell> importiere() async {
      final quelle = File('${temp.path}/quelle.gguf');
      await quelle.writeAsBytes(<int>[
        ...'GGUF'.codeUnits,
        ...List<int>.filled(512, 7),
      ]);
      final ergebnis = await service.importieren(quelle.path);
      expect(ergebnis.ok, isTrue, reason: 'Der Import muss klappen.');
      final modelle = await service.importierteModelle();
      expect(modelle, hasLength(1));
      return modelle.single;
    }

    test('der Import-Pfad ist der Lade-Pfad', () async {
      // DER WEG: Der Import legt die Datei ins App-Verzeichnis, die
      // Liste zeigt sie, das Laden bekommt ihren Pfad. Stimmen diese
      // Pfade nicht überein (Umbenennung, URI statt Pfad), scheitert
      // das Laden mit einer Meldung, die nichts verrät.
      final modell = await importiere();
      final engine = _FakeEngine();
      final notifier = SanctuaryInferenzNotifier(engine);

      await notifier.modellLaden(
        pfad: modell.pfad,
        modellGroesse: modell.groesseBytes,
      );

      expect(engine.ladePfade, <String>[modell.pfad]);
      expect(
        File(modell.pfad).existsSync(),
        isTrue,
        reason: 'Die Datei muss dort liegen, wo das Laden sie sucht.',
      );
    });

    test('die Datei beginnt mit der GGUF-Signatur', () async {
      final modell = await importiere();
      final kopf = await File(modell.pfad).openRead(0, 4).first;

      expect(String.fromCharCodes(kopf), 'GGUF');
    });

    test('auch die Reflexion lädt dieselbe Datei', () async {
      final modell = await importiere();
      final engine = _FakeEngine();
      final notifier = SanctuaryInferenzNotifier(engine);

      await notifier.starte('Hallo', modellPfad: modell.pfad);

      expect(engine.ladePfade, <String>[modell.pfad]);
    });
  });

  group('Ein gescheitertes Laden nennt seinen Grund', () {
    test('die Meldung enthält die Ursache der Laufzeit', () async {
      // M4 (NUTZERBEFUND 19.12.2026): "Das KI Modell lässt sich jetzt
      // zwar importieren aber nicht laden" - mit einer Meldung, die
      // nichts mit dem Fehler zu tun hatte. Die Ursache der Laufzeit
      // (hier: die Architektur ist der eingebauten llama.cpp fremd)
      // muss bis zur Anzeige durchkommen.
      final engine = _FakeEngine(
        fehler: SanctuaryEngineFehler.ladenMitGrund(
          "Failed to load model: unknown model architecture: 'lfm3'",
        ),
      );
      final notifier = SanctuaryInferenzNotifier(engine);

      await notifier.modellLaden(pfad: '/lfm3vl.gguf');

      expect(notifier.state.phase, InferenzPhase.fehler);
      expect(notifier.state.fehler, contains('unknown model architecture'));
      expect(
        notifier.state.fehler,
        contains('Grund:'),
        reason: 'Der Grund wird ausdrücklich benannt.',
      );
    });

    test(
      'die Engine gibt den Fehler der Brücke mit seinem Grund weiter',
      () async {
        // Der Pfad, den das Gerät nimmt: die native Laufzeit wirft eine
        // PlatformException mit der Meldung von llama.cpp - die Engine
        // darf daraus nicht wieder "Vielleicht ist der Speicher zu
        // voll" machen.
        final controller = _FakeController(
          fehler: PlatformException(
            code: 'error',
            message: "Failed to load model: unknown model architecture: 'lfm3'",
          ),
        );
        final engine = _engineMit(controller);

        await expectLater(
          engine.laden('/lfm3vl.gguf', threads: 4, kontext: 2048),
          throwsA(
            isA<SanctuaryEngineFehler>()
                .having(
                  (f) => f.text,
                  'text',
                  contains('unknown model architecture'),
                )
                .having(
                  (f) => f.text,
                  'text',
                  isNot(contains('Speicher zu voll')),
                ),
          ),
        );
      },
    );

    test('ein "noch geladen" wird als Wartefehler gemeldet', () async {
      final controller = _FakeController(
        fehler: StateError('Model already loaded'),
      );
      final engine = _engineMit(controller);

      await expectLater(
        engine.laden('/a.gguf', threads: 4, kontext: 2048),
        throwsA(
          isA<SanctuaryEngineFehler>().having(
            (f) => f.text,
            'text',
            contains('entladen'),
          ),
        ),
      );
    });

    test('nach einem Fehler lädt es wieder (kein Sperren)', () async {
      final engine = _FakeEngine(
        fehler: SanctuaryEngineFehler.ladenMitGrund('kaputt'),
      );
      final notifier = SanctuaryInferenzNotifier(engine);
      await notifier.modellLaden(pfad: '/a.gguf');
      expect(notifier.state.phase, InferenzPhase.fehler);

      // Das Gerät meldet danach wieder Erfolg (z. B. ein kleineres
      // Modell) - der Fehler darf den nächsten Versuch nicht sperren.
      engine.fehler = null;
      await notifier.modellLaden(pfad: '/klein.gguf');

      expect(notifier.state.phase, InferenzPhase.ruht);
      expect(notifier.state.modellGeladen, isTrue);
      expect(engine.ladePfade, <String>['/klein.gguf']);
    });
  });

  group('Der geisternde Lade-Zustand', () {
    test('ein stillgelegter Lade-Lauf sperrt das Laden nicht mehr', () async {
      // NUTZERBEFUND (19.12.2026): Wurde beim Verlassen des
      // Bildschirms mitten im Laden freigegeben (modellFreigeben),
      // blieb der Zustand auf "lädt" stehen. Weil die Oberfläche den
      // Knopf "Modell laden" solange sperrt, war danach ALLES still
      // tot: kein Laden, keine Meldung.
      final tor = Completer<void>();
      final engine = _FakeEngine(ladungTor: tor);
      final notifier = SanctuaryInferenzNotifier(engine);

      final lauf = notifier.modellLaden(pfad: '/gross.gguf');
      expect(notifier.state.phase, InferenzPhase.laedt);

      // Der Bildschirm geht weg (H1: ohne Schreiben in den Zustand).
      await notifier.modellFreigeben();
      tor.complete();
      await lauf;

      // Der Lauf ist stillgelegt - der Zustand sagt aber noch "lädt".
      expect(notifier.state.laeuft, isTrue);

      // Der Rückkehr-Abgleich des Bildschirms setzt den Stand zurück -
      // und danach lädt es wieder.
      notifier.statusAbgleichen();
      expect(
        notifier.state.laeuft,
        isFalse,
        reason: 'Ein stillgelegter Lauf darf nicht als "läuft" gelten.',
      );

      await notifier.modellLaden(pfad: '/klein.gguf');
      expect(engine.ladePfade, <String>['/gross.gguf', '/klein.gguf']);
    });

    test('der Abgleich lässt eine fertige Antwort stehen', () async {
      // Regression: nur ein GEISTERNDER "lädt"-Stand wird zurück
      // gesetzt - "fertig" und "fehler" bleiben, wie sie sind.
      final engine = _FakeEngine();
      final notifier = SanctuaryInferenzNotifier(engine);
      await notifier.starte('Hallo', modellPfad: '/a.gguf');
      expect(notifier.state.phase, InferenzPhase.fertig);

      notifier.statusAbgleichen();

      expect(notifier.state.phase, InferenzPhase.fertig);
      expect(notifier.state.antwort, 'ok');
    });
  });

  group('Entladen und Wiederladen', () {
    test(
      'das Entladen WÄHREND des Ladens gibt das Modell am Ende frei',
      () async {
        // Ein Modell belegt 1-3 GB RAM. Wird mitten im Laden entladen
        // (oder der Bildschirm verlassen), darf das Modell nicht
        // nachträglich im Speicher landen - der Wunsch wird nach dem
        // Laden erledigt.
        final tor = Completer<void>();
        final controller = _FakeController(tor: tor);
        final engine = _engineMit(controller);

        final lauf = engine.laden('/gross.gguf', threads: 4, kontext: 2048);
        await engine.entladen();
        tor.complete();
        await lauf;

        expect(
          controller.disposeZaehler,
          greaterThan(0),
          reason: 'Der Controller (und damit das Modell) muss frei werden.',
        );
        expect(engine.istGeladen, isFalse);
        expect(engine.geladenerPfad, isNull);
      },
    );

    test('ein neuer Lade-Wunsch hebt den Freigabe-Wunsch auf', () async {
      // Der SPÄTERE Knopf des Nutzers gewinnt: Wer mitten im Laden
      // entlädt und dann wieder lädt, bekommt das Modell - der alte
      // Freigabe-Wunsch darf es nicht gleich wieder freigeben.
      final tor = Completer<void>();
      final controller = _FakeController(tor: tor);
      final engine = _engineMit(controller);

      final erstes = engine.laden('/gross.gguf', threads: 4, kontext: 2048);
      await engine.entladen();
      final zweites = engine.laden('/klein.gguf', threads: 4, kontext: 2048);
      tor.complete();
      await Future.wait<void>(<Future<void>>[erstes, zweites]);

      expect(engine.istGeladen, isTrue, reason: 'Der letzte Wunsch gewinnt.');
      expect(engine.geladenerPfad, '/klein.gguf');
    });

    test('ein kleines Modell lädt, entlädt und lädt wieder', () async {
      // Regression: der Weg muss für kleine Modelle derselbe bleiben.
      final controller = _FakeController();
      final engine = _engineMit(controller);

      await engine.laden('/klein.gguf', threads: 4, kontext: 2048);
      await engine.entladen();
      await engine.laden('/klein.gguf', threads: 4, kontext: 2048);

      expect(controller.geladenePfade, <String>['/klein.gguf', '/klein.gguf']);
      expect(engine.istGeladen, isTrue);
    });
  });
}
