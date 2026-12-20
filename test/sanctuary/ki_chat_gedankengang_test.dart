// Der Gedankengang im Gespräch: Trennung von Denken und Antwort, das
// aufklappbare Element und sein Live-Wachstum (NUTZERWUNSCH 20.12.2026).
//
// DER NUTZERWUNSCH: "Wenn die Denkstufe AN ist und das Modell nachdenkt,
// soll der Gedankengang IM GESPRÄCH sichtbar sein - aber aufgeräumt:
// als AUFKLAPPBARES Element ('Denkt nach…' während des Laufs, danach
// z. B. 'Gedankengang' oder 'Nachgedacht'), Tippen klappt auf/zu. Das
// Antwort-Blasen-Text enthält NUR die eigentliche Antwort." Und: "die
// Trennung muss auch bei Teil-Antworten stabil sein. Teste das mit
// Fake-Ausgaben (Denk-Block + Antwort gemischt, nur Antwort,
// unterbrochener Denk-Block)."
//
// WAS HIER GEPRÜFT WIRD:
//   * die Trennung (reine Logik): gemischt, nur Antwort, unterbrochener
//     Denk-Block, mehrere Blöcke, Stück-für-Stück stabil,
//   * das Element: aufklappen, zuklappen, Inhalt, "Denkt nach…" beim
//     Lauf,
//   * im Gespräch: die Blase trägt NUR die Antwort, der Gedankengang
//     steht darüber (aufklappbar), bei ausgeschalteter Denkstufe gibt
//     es kein Element,
//   * Live-Wachstum: der Gedankengang wächst während des Laufs sichtbar.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/screens/sanctuary/ki_chat_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_gedankengang.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_gedankengang.dart';

/// Der schnelle Zwischenspeicher für die Einstellungen.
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

/// Die nachgebaute Engine: sie liefert fertige Stücke oder hält eine
/// offene Erzeugung (für das Live-Wachstum).
class _FakeEngine implements SanctuaryEngine {
  _FakeEngine({this.stuecke = const <String>[]});

  /// Die Stücke, die die Engine am Stück liefert.
  final List<String> stuecke;

  /// Die offene Erzeugung (das Live-Wachstum schickt hier hinein).
  final StreamController<String> offen = StreamController<String>.broadcast();

  @override
  bool istGeladen = false;

  @override
  String? geladenerPfad;

  @override
  bool get verfuegbar => true;

  @override
  Future<void> laden(
    String pfad, {
    required int threads,
    required int kontext,
    int? groesseBytes,
  }) async {
    istGeladen = true;
    geladenerPfad = pfad;
  }

  @override
  Stream<String> erzeuge(
    String systemPrompt,
    List<SanctuaryChatNachricht> verlauf, {
    int maxTokens = 384,
    double temperatur = 0.7,
    bool denkstufe = false,
  }) async* {
    for (final stueck in stuecke) {
      yield stueck;
    }
    yield* offen.stream;
  }

  @override
  Future<void> stopp() async {
    if (!offen.isClosed) await offen.close();
  }

  @override
  Future<void> aufraeumen() async {
    istGeladen = false;
    geladenerPfad = null;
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

/// Der Dienst-Ersatz (ohne echte Dateiarbeit).
class _FakeDienst extends SanctuaryModellService {
  @override
  Future<List<SanctuaryModell>> importierteModelle() async => <SanctuaryModell>[
    SanctuaryModell(
      pfad: '/geraet/sanctuary/lfm3-mini-it-q4_k_m.gguf',
      groesseBytes: 2048 * 1024,
      importiertAm: DateTime(2026, 11, 28),
    ),
  ];

  @override
  Future<SanctuaryImportErgebnis> importieren(String pfad) async {
    return const SanctuaryImportErgebnis.fehler(
      SanctuaryImportFehler.dateiFehlt,
    );
  }

  @override
  Future<void> loeschen(String pfad) async {}
}

/// Baut einen Denk-Block mit [inhalt] (die offizielle LFM3-Form).
String denkBlock(String inhalt) =>
    '$sanctuaryDenkMarkeAuf$inhalt$sanctuaryDenkMarkeZu';

void main() {
  group('Die Trennung von Gedankengang und Antwort', () {
    test('nur Antwort: alles bleibt Antwort, kein Gedankengang', () {
      final teile = sanctuaryTrenneAntwort('Hallo, das ist die Antwort.');

      expect(teile.antwort, 'Hallo, das ist die Antwort.');
      expect(teile.gedanke, isEmpty);
    });

    test('Denk-Block und Antwort gemischt: sauber getrennt', () {
      final roh = '${denkBlock('Erst denken.')} Die Antwort.';
      final teile = sanctuaryTrenneAntwort(roh);

      expect(teile.gedanke, 'Erst denken.');
      expect(teile.antwort, 'Die Antwort.');
    });

    test('Text vor und nach dem Block bleibt die Antwort', () {
      final roh = 'Kurz. ${denkBlock('Denken.')} Weiter.';
      final teile = sanctuaryTrenneAntwort(roh);

      expect(teile.gedanke, 'Denken.');
      expect(teile.antwort, 'Kurz. Weiter.');
    });

    test('unterbrochener Denk-Block: alles nach der Öffnung ist Gedanke', () {
      final roh = 'Hallo.$sanctuaryDenkMarkeAuf Denkt noch';
      final teile = sanctuaryTrenneAntwort(roh);

      expect(teile.antwort, 'Hallo.');
      expect(teile.gedanke, 'Denkt noch');
    });

    test('mehrere Blöcke sammeln sich, die Reste werden die Antwort', () {
      final roh = '${denkBlock('a')}X${denkBlock('b')}Y';
      final teile = sanctuaryTrenneAntwort(roh);

      expect(teile.gedanke, 'a\nb');
      expect(teile.antwort, 'X Y');
    });

    test('die Trennung ist bei TEIL-Antworten stabil', () {
      // DER NUTZERWUNSCH: "die Trennung muss auch bei Teil-Antworten
      // stabil sein." Der ganze Text bis hierher wird jedes Mal neu
      // zerlegt - ein aufgerissenes Tag macht nichts kaputt.
      const roh = 'Antwort.';
      final zustand = <String>[
        roh,
        '$roh$sanctuaryDenkMarkeAuf',
        '$roh${sanctuaryDenkMarkeAuf}erst',
        '$roh${denkBlock('erst')}',
        '$roh${denkBlock('erst')} fertig',
      ];
      final erwartung = <(String, String)>[
        ('Antwort.', ''),
        ('Antwort.', ''),
        ('Antwort.', 'erst'),
        ('Antwort.', 'erst'),
        ('Antwort. fertig', 'erst'),
      ];
      for (var i = 0; i < zustand.length; i++) {
        final teile = sanctuaryTrenneAntwort(zustand[i]);
        expect(teile.antwort, erwartung[i].$1, reason: 'Zustand $i');
        expect(teile.gedanke, erwartung[i].$2, reason: 'Zustand $i');
      }
    });
  });

  group('Das aufklappbare Element', () {
    testWidgets('Tippen klappt auf und wieder zu', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SanctuaryGedankengang(text: 'Erst denken.')),
        ),
      );

      // ZU: die Beschriftung ist da, der Inhalt nicht.
      expect(find.text('Gedankengang'), findsOneWidget);
      expect(find.text('Erst denken.'), findsNothing);

      await tester.tap(find.text('Gedankengang'));
      await tester.pumpAndSettle();
      expect(find.text('Erst denken.'), findsOneWidget);

      await tester.tap(find.text('Gedankengang'));
      await tester.pumpAndSettle();
      expect(find.text('Erst denken.'), findsNothing);
    });

    testWidgets('während des Laufs heißt es "Denkt nach …" und wächst', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SanctuaryGedankengang(text: 'erst', laeuft: true),
          ),
        ),
      );

      expect(find.text('Denkt nach …'), findsOneWidget);
      await tester.tap(find.text('Denkt nach …'));
      await tester.pumpAndSettle();
      expect(find.text('erst'), findsOneWidget);

      // DAS LIVE-WACHSTUM: derselbe Platzhalter, mehr Inhalt.
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SanctuaryGedankengang(text: 'erst noch mehr', laeuft: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('erst noch mehr'), findsOneWidget);
    });
  });

  group('Im Gespräch', () {
    /// Baut den Chat und sendet [text] - die Engine liefert [stuecke].
    Future<void> baueUndSende(
      WidgetTester tester, {
      required _FakeEngine engine,
      bool denkstufeAn = false,
    }) async {
      await tester.binding.setSurfaceSize(const Size(400, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStorageProvider.overrideWithValue(_Speicher()),
            sanctuaryModellServiceProvider.overrideWithValue(_FakeDienst()),
            sanctuaryEngineProvider.overrideWithValue(engine),
          ],
          child: const MaterialApp(home: KiChatScreen()),
        ),
      );
      await tester.pump();
      if (denkstufeAn) {
        await tester.tap(find.byIcon(Icons.lightbulb_outline));
        await tester.pump();
      }
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byType(TextField), 'Hallo');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    testWidgets(
      'die Blase trägt nur die Antwort, der Gedankengang steht darüber',
      (tester) async {
        final engine = _FakeEngine(
          stuecke: <String>[denkBlock('Erst denken.'), ' Die Antwort.'],
        );
        await baueUndSende(tester, engine: engine, denkstufeAn: true);
        // DER LAUF ENDET: sonst stünde "Denkt nach …" statt "Gedankengang".
        await engine.offen.close();
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump(const Duration(milliseconds: 120));

        // NUR DIE ANTWORT in der Blase (NUTZERWUNSCH 20.12.2026).
        expect(find.text('Die Antwort.'), findsOneWidget);
        expect(find.textContaining('Erst denken'), findsNothing);
        // Der Gedankengang steht als aufklappbares Element darüber.
        expect(find.text('Gedankengang'), findsOneWidget);
        await tester.tap(find.text('Gedankengang'));
        await tester.pumpAndSettle();
        expect(find.text('Erst denken.'), findsOneWidget);
      },
    );

    testWidgets('bei ausgeschalteter Denkstufe gibt es kein Element', (
      tester,
    ) async {
      final engine = _FakeEngine(
        stuecke: <String>[denkBlock('Erst denken.'), ' Die Antwort.'],
      );
      await baueUndSende(tester, engine: engine, denkstufeAn: false);

      // KEIN Anzeige-Element (NUTZERWUNSCH 20.12.2026: "Bei Denkstufe
      // AUS bleibt alles wie besprochen … keine Anzeige").
      expect(find.text('Gedankengang'), findsNothing);
      expect(find.text('Denkt nach …'), findsNothing);
    });

    testWidgets('während des Laufs wächst der Gedankengang sichtbar', (
      tester,
    ) async {
      final engine = _FakeEngine();
      await baueUndSende(tester, engine: engine, denkstufeAn: true);

      // DER LAUF: der Gedankengang läuft Stück für Stück ein.
      engine.offen.add('${sanctuaryDenkMarkeAuf}erst');
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text('Denkt nach …'), findsOneWidget);

      await tester.tap(find.text('Denkt nach …'));
      await tester.pumpAndSettle();
      expect(find.text('erst'), findsOneWidget);

      engine.offen.add(' noch mehr');
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 120));
      // DAS WACHSTUM: der sichtbare Inhalt folgt.
      expect(find.text('erst noch mehr'), findsOneWidget);

      // UND DER SCHLUSS: die Antwort kommt, das Element heißt
      // "Gedankengang".
      engine.offen.add('$sanctuaryDenkMarkeZu Die Antwort.');
      await engine.offen.close();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text('Die Antwort.'), findsOneWidget);
      expect(find.text('Gedankengang'), findsOneWidget);
    });
  });
}
