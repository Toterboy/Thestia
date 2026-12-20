// Die Absender der Blasen: das Modell als "Person" im Chat
// (NUTZERWUNSCH 20.12.2026).
//
// DER NUTZERWUNSCH: "Die Modell-Antworten sollen das MODELL ALS ABSENDER
// zeigen (wie eine Person im Chat) - z. B. 'Gemma 4 E2B' bzw. der
// Anzeige-Name des geladenen Modells über/in der Blase, statt des
// heutigen Sammel-Labels ('Die Antwort'/'KI'). Der Nutzer-Seite bleibt
// 'Du'. Beim Modellwechsel mitten im Gespräch zeigt jede Blase den
// Namen des Modells, das sie geschrieben hat (Verlauf bleibt stimmig).
// Screenreader: die Sender-Namen müssen klar als Absender vorlesbar
// sein."
//
// WAS HIER GEPRÜFT WIRD:
//   * eigene Nachrichten heißen "Du", Modell-Antworten tragen den
//     Anzeige-Name ihres Modells ("Gemma 4 E2B" für die passende
//     Datei),
//   * nach einem Modellwechsel zeigt JEDE Blase den Namen des Modells,
//     das sie geschrieben hat,
//   * ohne Namen steht "Die KI" (alte Nachrichten),
//   * Screenreader lesen den Namen als Absender ("X schreibt: …"),
//   * gespeicherte und wiederhergestellte Gespräche behalten Absender
//     und Gedankengang.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/screens/sanctuary/ki_chat_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_chat_blase.dart';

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

/// Die nachgebaute Engine: pro Lauf eine Antwort.
class _FakeEngine implements SanctuaryEngine {
  _FakeEngine({this.antworten = const <List<String>>[]});

  /// Die Antworten (eine Stück-Liste je Lauf).
  final List<List<String>> antworten;

  int _laeufe = 0;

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
    final stuecke = _laeufe < antworten.length ? antworten[_laeufe] : const [];
    _laeufe++;
    for (final stueck in stuecke) {
      yield stueck;
    }
  }

  @override
  Future<void> stopp() async {}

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
  _FakeDienst(this.modelle);

  final List<SanctuaryModell> modelle;

  @override
  Future<List<SanctuaryModell>> importierteModelle() async =>
      List<SanctuaryModell>.from(modelle);

  @override
  Future<SanctuaryImportErgebnis> importieren(String pfad) async {
    return const SanctuaryImportErgebnis.fehler(
      SanctuaryImportFehler.dateiFehlt,
    );
  }

  @override
  Future<void> loeschen(String pfad) async {
    modelle.removeWhere((m) => m.pfad == pfad);
  }
}

/// Ein importiertes Modell (für die Auswahl).
SanctuaryModell modell(String name) => SanctuaryModell(
  pfad: '/geraet/sanctuary/$name',
  groesseBytes: 2048 * 1024,
  importiertAm: DateTime(2026, 11, 28),
);

void main() {
  /// Baut den Chat mit den beiden Modellen.
  Future<void> baueChat(
    WidgetTester tester, {
    required _FakeEngine engine,
    String? gespraechId,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(_Speicher()),
          sanctuaryModellServiceProvider.overrideWithValue(
            _FakeDienst(<SanctuaryModell>[
              modell('gemma-4-e2b-it-q4_k_m.gguf'),
              modell('zweites-modell.gguf'),
            ]),
          ),
          sanctuaryEngineProvider.overrideWithValue(engine),
        ],
        child: MaterialApp(home: KiChatScreen(gespraechId: gespraechId)),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  /// Schreibt und sendet eine Nachricht.
  Future<void> sende(WidgetTester tester, String text) async {
    final umschalter = find.byIcon(Icons.keyboard_outlined);
    if (umschalter.evaluate().isNotEmpty) {
      await tester.tap(umschalter);
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.enterText(find.byType(TextField), text);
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

  group('Die Blasen tragen ihre Absender', () {
    testWidgets(
      'die eigene Seite heißt "Du", die Modell-Seite trägt ihren Namen',
      (tester) async {
        await baueChat(
          tester,
          engine: _FakeEngine(
            antworten: <List<String>>[
              <String>['Eine Antwort.'],
            ],
          ),
        );
        await sende(tester, 'Hallo');

        expect(find.text('Du'), findsOneWidget);
        // DER NUTZERWUNSCH: "z. B. 'Gemma 4 E2B' … statt des heutigen
        // Sammel-Labels" - der Anzeige-Name des Modells steht über der
        // Blase (hier: Kopfzeile UND Antwort-Karte, deshalb zwei).
        expect(find.text('Gemma 4 E2B'), findsNWidgets(2));
        expect(find.text('Eine Antwort.'), findsOneWidget);
      },
    );

    testWidgets('nach dem Modellwechsel zeigt jede Blase ihren Schreiber', (
      tester,
    ) async {
      final engine = _FakeEngine(
        antworten: <List<String>>[
          <String>['Erste Antwort.'],
          <String>['Zweite Antwort.'],
        ],
      );
      await baueChat(tester, engine: engine);
      await sende(tester, 'Hallo');

      // DER WECHSEL MITTEN IM GESPRÄCH: das zweite Modell wird gewählt.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(KiChatScreen)),
      );
      final zweites = sanctuaryModellFuer(
        container.read(sanctuaryModelleProvider),
        null,
      );
      expect(zweites, isNotNull);
      container.read(gewaehltesModellProvider.notifier).state = container.read(
        sanctuaryModelleProvider,
      )[1];
      await tester.pump();

      await sende(tester, 'Noch etwas');

      // DER VERLAUF BLEIBT STIMMIG: die erste Antwort heißt "Gemma 4
      // E2B" (als Blase im Verlauf), die zweite trägt das andere Modell
      // (in der Antwort-Karte, dazu die Kopfzeile).
      expect(
        find.descendant(
          of: find.byType(SanctuaryChatBlase),
          matching: find.text('Gemma 4 E2B'),
        ),
        findsOneWidget,
      );
      expect(find.text('zweites-modell.gguf'), findsNWidgets(2));
      expect(find.text('Erste Antwort.'), findsOneWidget);
      expect(find.text('Zweite Antwort.'), findsOneWidget);
    });

    testWidgets('ohne Namen steht "Die KI" (alte Nachrichten)', (tester) async {
      // EINE ALTE NACHRICHT ohne Absender (aus einem früheren Stand).
      final engine = _FakeEngine();
      await baueChat(tester, engine: engine);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(KiChatScreen)),
      );
      container.read(sanctuaryInferenzProvider.notifier).gespraechLaden(
        const <SanctuaryChatNachricht>[
          SanctuaryChatNachricht.ki('Eine alte Antwort.'),
        ],
      );
      await tester.pump();

      expect(find.text('Die KI'), findsOneWidget);
    });

    testWidgets('Screenreader lesen den Namen als Absender', (tester) async {
      final semantics = tester.ensureSemantics();
      await baueChat(
        tester,
        engine: _FakeEngine(
          antworten: <List<String>>[
            <String>['Eine Antwort.'],
          ],
        ),
      );
      await sende(tester, 'Hallo');

      // "Gemma 4 E2B schreibt: …" - klar als Absender vorlesbar
      // (NUTZERWUNSCH 20.12.2026).
      expect(
        find.bySemanticsLabel(RegExp('Gemma 4 E2B schreibt')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel(RegExp('Du schreibt')), findsOneWidget);
      // Der Semantics-Handle geht am Ende des Tests zurück - sonst
      // meckert das Test-Gerüst über die offene Prüfung.
      semantics.dispose();
    });
  });

  group('Gespeicherte Gespräche behalten ihre Absender', () {
    testWidgets(
      'wiederhergestellte Blasen zeigen ihren Schreiber und Gedankengang',
      (tester) async {
        final engine = _FakeEngine();
        await baueChat(tester, engine: engine);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(KiChatScreen)),
        );
        container.read(sanctuaryInferenzProvider.notifier).gespraechLaden(
          const <SanctuaryChatNachricht>[
            SanctuaryChatNachricht.ki(
              'Die Antwort.',
              gedanke: 'Erst nachgedacht.',
              absender: 'Gemma 4 E2B',
            ),
          ],
        );
        await tester.pump();

        expect(
          find.descendant(
            of: find.byType(SanctuaryChatBlase),
            matching: find.text('Gemma 4 E2B'),
          ),
          findsOneWidget,
        );
        expect(find.text('Die Antwort.'), findsOneWidget);
        // Der Gedankengang ist als aufklappbares Element da.
        expect(find.text('Gedankengang'), findsOneWidget);
        await tester.tap(find.text('Gedankengang'));
        await tester.pumpAndSettle();
        expect(find.text('Erst nachgedacht.'), findsOneWidget);
      },
    );
  });
}
