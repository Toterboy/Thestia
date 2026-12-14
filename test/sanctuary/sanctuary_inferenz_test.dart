// Die Inferenz im Sanctuary (Plan 0.11.0) - der Zustand und der Weg
// zum Modell.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Zustand läuft von "ruht" über "lädt" und "läuft" bis "fertig",
//   * die Tokens des Modells kommen im Zustand an (Token für Token),
//   * ein Fehler der Engine wird als Fehler angezeigt (nicht als
//     Absturz),
//   * das Abbrechen hält die Erzeugung an - auch die NATIVE des
//     Modells (Audit 4, K2),
//   * abgebrochene Läufe schreiben nicht mehr in den Zustand (K3),
//   * das Zurücksetzen gibt das Modell wieder frei.
//
// DER WEG: Die Engine ist nachgebaut - auf dem Testrechner läuft kein
// llama.cpp (die native Bibliothek gibt es nur im Android-Build).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_prompt.dart';

/// Die nachgebaute Engine (ohne llama.cpp).
class _FakeEngine implements SanctuaryEngine {
  _FakeEngine({this.stuecke = const <String>[], this.fehler, this.ladungTor});

  /// Die Token, die die Engine liefert.
  final List<String> stuecke;

  /// Der Fehler, den die Engine beim Laden werfen soll.
  final Object? fehler;

  /// Hält das Laden an der Pforte auf (für Lauf-Rennen, Audit 4, K3).
  final Completer<void>? ladungTor;

  /// Wurde ein Modell geladen?
  bool geladen = false;

  /// Der Pfad des geladenen Modells.
  String? pfad;

  /// Wurde das Modell wieder freigegeben?
  bool freigegeben = false;

  /// Wurde die Erzeugung angehalten? (Audit 4, K2)
  bool gestoppt = false;

  /// Der System-Prompt, den die Engine bekommen hat.
  String? systemPrompt;

  /// Der Text des Nutzers, den die Engine bekommen hat.
  String? nutzertext;

  /// Die Größe, die die Engine bekommen hat.
  int? groesse;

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
    geladen = true;
    this.pfad = pfad;
    groesse = groesseBytes;
  }

  @override
  Stream<String> erzeuge(
    String systemPrompt,
    String nutzertext, {
    int maxTokens = 384,
    double temperatur = 0.7,
  }) async* {
    this.systemPrompt = systemPrompt;
    this.nutzertext = nutzertext;
    for (final stueck in stuecke) {
      yield stueck;
    }
  }

  @override
  Future<void> stopp() async {
    gestoppt = true;
  }

  @override
  Future<void> aufraeumen() async {
    freigegeben = true;
  }
}

void main() {
  group('Der System-Prompt', () {
    /// Der Prompt ohne Zeilenumbrüche (der Text ist umbrechbar).
    final prompt = sanctuarySystemPrompt.replaceAll(RegExp(r'\s+'), ' ');

    test('nennt die Notfallkontakte', () {
      expect(prompt, contains('112'));
      expect(prompt, contains('0800 111 0 111'));
      expect(prompt, contains('14224'));
      expect(prompt, contains('116 123'));
    });

    test('verbietet die Diagnose und das Heilversprechen', () {
      expect(prompt, contains('keine Diagnosen'));
      expect(prompt, contains('keine Therapie'));
    });

    test('sagt genau eine Frage', () {
      expect(prompt, contains('genau eine offene Frage'));
    });
  });

  group('Die Inferenz', () {
    test('läuft von "ruht" bis "fertig"', () async {
      final engine = _FakeEngine(stuecke: <String>['Hallo', ' dir']);
      final notifier = SanctuaryInferenzNotifier(engine);

      expect(notifier.state.phase, InferenzPhase.ruht);

      final lauf = notifier.starte(
        'Mir geht es schlecht.',
        modellPfad: '/m.gguf',
      );
      expect(notifier.state.phase, InferenzPhase.laedt);

      await lauf;

      expect(notifier.state.phase, InferenzPhase.fertig);
      expect(notifier.state.antwort, 'Hallo dir');
      expect(engine.geladen, isTrue);
      expect(engine.pfad, '/m.gguf');
    });

    test('gibt dem Modell den System-Prompt und den Text', () async {
      final engine = _FakeEngine(stuecke: <String>['ok']);
      final notifier = SanctuaryInferenzNotifier(engine);

      await notifier.starte('Mein Text', modellPfad: '/m.gguf');

      expect(engine.systemPrompt, sanctuarySystemPrompt);
      expect(engine.nutzertext, 'Mein Text');
    });

    test('gibt der Engine die Größe des Modells', () async {
      final engine = _FakeEngine(stuecke: <String>['ok']);
      final notifier = SanctuaryInferenzNotifier(engine);

      await notifier.starte(
        'Mein Text',
        modellPfad: '/m.gguf',
        modellGroesse: 2048 * 1024 * 1024,
      );

      expect(
        engine.groesse,
        2048 * 1024 * 1024,
        reason:
            'Die Engine prüft damit den freien Arbeitsspeicher, bevor sie '
            'das Modell lädt.',
      );
    });

    test('ein leerer Text startet nichts', () async {
      final engine = _FakeEngine();
      final notifier = SanctuaryInferenzNotifier(engine);

      await notifier.starte('   ', modellPfad: '/m.gguf');

      expect(engine.geladen, isFalse);
      expect(notifier.state.phase, InferenzPhase.ruht);
    });

    test('ein Fehler der Engine wird angezeigt', () async {
      final engine = _FakeEngine(
        fehler: SanctuaryEngineFehler.ladenFehlgeschlagen,
      );
      final notifier = SanctuaryInferenzNotifier(engine);

      await notifier.starte('Text', modellPfad: '/m.gguf');

      expect(notifier.state.phase, InferenzPhase.fehler);
      expect(notifier.state.fehler, isNotNull);
      expect(notifier.state.fehler, contains('Modell'));
    });

    test('das Abbrechen hält die Erzeugung an', () async {
      final engine = _FakeEngine(stuecke: <String>['a', 'b', 'c']);
      final notifier = SanctuaryInferenzNotifier(engine);

      final lauf = notifier.starte('Text', modellPfad: '/m.gguf');
      notifier.abbrechen();
      await lauf;

      expect(notifier.state.phase, InferenzPhase.ruht);
    });

    test('das Abbrechen hält auch die native Erzeugung an', () async {
      // AUDIT 4 (K2): "Abbrechen" muss bis zu llama.cpp durchreichen -
      // sonst dekodiert das Modell bis maxTokens weiter (CPU/Akku) und
      // ein neuer Start meldet "Already generating".
      final engine = _FakeEngine(stuecke: <String>['a', 'b', 'c']);
      final notifier = SanctuaryInferenzNotifier(engine);

      final lauf = notifier.starte('Text', modellPfad: '/m.gguf');
      notifier.abbrechen();
      await lauf;

      expect(
        engine.gestoppt,
        isTrue,
        reason: 'Die Engine muss das Anhalten der Erzeugung miterleben.',
      );
    });

    test('ein abgebrochener Lauf schreibt nicht mehr in den Zustand', () async {
      // AUDIT 4 (K3): nach Abbrechen + Neustart darf der ERSTE Lauf
      // nicht mehr in den Zustand schreiben - beide Läufe liefen sonst
      // untereinander in dieselbe Anzeige.
      final tor = Completer<void>();
      final engine = _FakeEngine(stuecke: <String>['alt'], ladungTor: tor);
      final notifier = SanctuaryInferenzNotifier(engine);

      final erster = notifier.starte('Text', modellPfad: '/m.gguf');
      notifier.abbrechen();
      final zweiter = notifier.starte('Neu', modellPfad: '/m.gguf');
      tor.complete();
      await Future.wait<void>(<Future<void>>[erster, zweiter]);

      expect(notifier.state.phase, InferenzPhase.fertig);
      expect(
        engine.nutzertext,
        'Neu',
        reason:
            'Nur der ZWEITE Lauf darf die Erzeugung erreichen - der '
            'abgebrochene erste hört nach dem Laden auf.',
      );
      expect(
        notifier.state.antwort,
        'alt',
        reason:
            'Der Zustand am Ende gehört zu genau einem Lauf - sonst '
            'schrieben beide untereinander in dieselbe Anzeige.',
      );
    });

    test('ein laufender Ladevorgang stoppt den Bildschirm nicht', () async {
      // AUDIT 4 (K2): der Abbruch wirkt auch WÄHREND des Ladens -
      // sonst bliebe die Anzeige auf "lädt" stehen.
      final tor = Completer<void>();
      final engine = _FakeEngine(stuecke: <String>['a'], ladungTor: tor);
      final notifier = SanctuaryInferenzNotifier(engine);

      final lauf = notifier.starte('Text', modellPfad: '/m.gguf');
      expect(notifier.state.phase, InferenzPhase.laedt);
      notifier.abbrechen();
      expect(notifier.state.phase, InferenzPhase.ruht);

      tor.complete();
      await lauf;
      expect(notifier.state.phase, InferenzPhase.ruht);
    });

    test('ein "läuft noch" des Modells wird ehrlich gemeldet', () async {
      // AUDIT 4 (M4): der StateError aus dem Controller ("Already
      // generating") hieß bisher "Vielleicht ist der Speicher zu voll" -
      // eine irreführende Meldung für ein reines Warte-Problem.
      final engine = _FakeEngine(fehler: StateError('Already generating'));
      final notifier = SanctuaryInferenzNotifier(engine);

      await notifier.starte('Text', modellPfad: '/m.gguf');

      expect(notifier.state.phase, InferenzPhase.fehler);
      expect(notifier.state.fehler, contains('läuft noch'));
      expect(
        notifier.state.fehler,
        isNot(contains('Speicher')),
        reason: 'Das Problem ist kein Speicherproblem.',
      );
    });

    test('das Zurücksetzen gibt das Modell frei', () async {
      final engine = _FakeEngine(stuecke: <String>['a']);
      final notifier = SanctuaryInferenzNotifier(engine);
      await notifier.starte('Text', modellPfad: '/m.gguf');

      await notifier.zuruecksetzen();

      expect(engine.freigegeben, isTrue);
      expect(notifier.state.phase, InferenzPhase.ruht);
      expect(notifier.state.antwort, isEmpty);
    });

    test('die Erkennung prüft auch die Modellantwort', () {
      // DER WEG: Die Erkennung liegt unter dem Modell - sie prüft
      // jeden Text, auch die Antwort.
      expect(sanctuaryPruefeKrise('Ich will nicht mehr leben.'), isNotNull);
      expect(sanctuaryPruefeKrise('Das klingt nach einem Plan.'), isNull);
    });
  });
}
