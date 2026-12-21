// Die Denkstufe im Reflexions-Chat: das PLUS-MENÜ in der Textblase
// (NUTZERWUNSCH 20.12.2026, überarbeitet 21.12.2026).
//
// DER NUTZERWUNSCH (20.12.2026): "DENKSTUFE (REASONING): ein-/aus-
// schaltbar … AN = das Modell überlegt sichtbar/ausführlich (LFM3-
// Familie kann das), AUS = direkte Antwort. … Die Einstellung wirkt
// auf den nächsten Lade-/Antwortlauf und bleibt pro Gespräch
// gespeichert." Und: "die Umsetzung soll die Denkstufe an die Engine
// durchreichen."
//
// NUTZERWUNSCH (21.12.2026): "Die Symbole über der Eingabe
// (Gluehbirne etc.) nehmen Platz weg: NEU gibt es einen PLUS-KNOPF
// LINKS IN DER TEXTBUBBLE … Das Plus öffnen ein kleines Menü mit:
// (a) 'Nachdenken an/aus' (Zustand sichtbar), (b) 'Bild hinzufügen'
// (NUR bei multimodalen Modellen sichtbar)." Die Glühbirne ist damit
// weg - die Denkstufe lebt im Plus-Menü.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Menüpunkt "Nachdenken" ist da und zeigt seinen Zustand
//     (Text "an"/"aus" und Häkchen - auch für Screenreader),
//   * die Weiche geht an die Engine durch (erzeuge bekommt denkstufe),
//   * bei Modellen OHNE Reasoning-Unterstützung bleibt die Weiche zu
//     (die Engine bekommt denkstufe = false, egal wie der Schalter
//     steht - Gemma 4 E2B kann es z. B. nicht),
//   * die Einstellung bleibt pro Gespräch gespeichert und kommt beim
//     Öffnen eines gespeicherten Gesprächs zurück.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/providers/sanctuary/sanctuary_gespraeche_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/screens/sanctuary/ki_chat_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/sanctuary/sanctuary_prompt.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_inkognito.dart';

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

/// Die nachgebaute Engine - sie merkt sich die Denkstufe jedes Laufs.
class _FakeEngine implements SanctuaryEngine {
  /// Die Denkstufe jedes erzeuge-Aufrufs (in der Reihenfolge).
  final List<bool> denkstufen = <bool>[];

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
    denkstufen.add(denkstufe);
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

/// Der Speicher für die Gespräche (im Test eine Karte).
class _FakeGespraecheSpeicher implements SanctuaryGespraecheSpeicher {
  final Map<String, String> box = <String, String>{};

  @override
  Future<List<SanctuaryGespraech>> alle() async => <SanctuaryGespraech>[
    for (final roh in box.values)
      if (SanctuaryGespraech.ausJson(roh) != null)
        SanctuaryGespraech.ausJson(roh)!,
  ];

  @override
  Future<void> schreiben(SanctuaryGespraech gespraech) async {
    box[gespraech.id] = gespraech.alsJson;
  }

  @override
  Future<void> loeschen(String id) async => box.remove(id);

  @override
  Future<void> alleLoeschen() async => box.clear();
}

/// Ein importiertes Modell (für die Auswahl).
SanctuaryModell modell(String name) => SanctuaryModell(
  pfad: '/geraet/sanctuary/$name',
  groesseBytes: 2048 * 1024,
  importiertAm: DateTime(2026, 11, 28),
);

void main() {
  /// Baut den Chat mit genau einem Modell auf.
  ///
  /// DER WEG: eigener Container (UncontrolledProviderScope) - beim
  /// Verlassen des Chats muss der Gesprächs-Notifer weiterleben, damit
  /// das Gespräch beim Abschluss geschrieben werden kann (sonst wäre
  /// der Container mit dem Bildschirm weg).
  Future<ProviderContainer> baueChat(
    WidgetTester tester, {
    required _FakeEngine engine,
    required String modellName,
    _FakeGespraecheSpeicher? speicher,
    String? gespraechId,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(_Speicher()),
        sanctuaryModellServiceProvider.overrideWithValue(
          _FakeDienst(<SanctuaryModell>[modell(modellName)]),
        ),
        sanctuaryEngineProvider.overrideWithValue(engine),
        if (speicher != null)
          sanctuaryGespraecheSpeicherProvider.overrideWithValue(speicher),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: KiChatScreen(gespraechId: gespraechId)),
      ),
    );
    await tester.pump();
    await tester.pump();
    return container;
  }

  /// Verlässt den Chat (das Gespräch wird abgeschlossen, wie beim
  /// Weggehen - der Container bleibt wie in der App bestehen).
  Future<void> verlasseChat(
    WidgetTester tester,
    ProviderContainer container,
  ) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SizedBox()),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  /// Schreibt eine Nachricht und sendet sie (die Engine antwortet nicht).
  Future<void> sende(WidgetTester tester, String text) async {
    // Nur beim ersten Mal umschalten (wie in ki_chat_screen_test) -
    // danach tippt der Test schon in die System-Tastatur.
    final umschalter = find.byIcon(Icons.keyboard_outlined);
    if (umschalter.evaluate().isNotEmpty) {
      await tester.tap(umschalter);
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Öffnet das Plus-Menü in der Textblase.
  ///
  /// NUTZERWUNSCH (21.12.2026): "Das Plus öffnen ein kleines Menü"
  /// - der Knopf sitzt links in der Textblase.
  Future<void> oeffnePlusMenue(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
  }

  /// Schaltet die Denkstufe über das Plus-Menü um.
  Future<void> denkstufeWechseln(WidgetTester tester) async {
    await oeffnePlusMenue(tester);
    await tester.tap(find.textContaining('Nachdenken:'));
    await tester.pumpAndSettle();
  }

  group('Das Plus-Menü zeigt Nachdenken mit seinem Zustand', () {
    testWidgets('am Anfang steht "Nachdenken: aus"', (tester) async {
      final semantics = tester.ensureSemantics();
      await baueChat(
        tester,
        engine: _FakeEngine(),
        modellName: 'lfm3-mini-it-q4_k_m.gguf',
      );

      // AUS am Anfang: der Zustand steht im Menü (Text UND Häkchen).
      await oeffnePlusMenue(tester);
      expect(find.text('Nachdenken: aus'), findsOneWidget);
      expect(find.text('Nachdenken: an'), findsNothing);
      semantics.dispose();
    });

    testWidgets('Gemma 4 E2B kann nicht nachdenken: die Weiche bleibt zu', (
      tester,
    ) async {
      // NUTZERWUNSCH (20.12.2026): "NUR … Modelle, die Reasoning
      // unterstützen (LFM3 erkennbar am Namen/Metadaten; Gemma 4 E2B
      // kann es z. B. nicht)." Der Menüpunkt bleibt eine
      // Gesprächs-Einstellung (sie wirkt, sobald ein Modell kann) -
      // die WEICHE zur Engine bleibt bei Gemma aber zu: der Lauf
      // bekommt denkstufe = false.
      final engine = _FakeEngine();
      await baueChat(
        tester,
        engine: engine,
        modellName: 'gemma-4-e2b-it-q4_k_m.gguf',
      );

      await denkstufeWechseln(tester);
      await sende(tester, 'Hallo');

      expect(engine.denkstufen, <bool>[false]);
    });
  });

  group('Die Denkstufe schaltet um', () {
    testWidgets('an = "Nachdenken: an", aus = "Nachdenken: aus" (auch für '
        'Screenreader)', (tester) async {
      // FÜR SCREENREADER: der Menüpunkt nennt den Zustand klar
      // (Text und Häkchen).
      final semantics = tester.ensureSemantics();
      await baueChat(
        tester,
        engine: _FakeEngine(),
        modellName: 'lfm3-mini-it-q4_k_m.gguf',
      );

      await denkstufeWechseln(tester);

      // AN: der Zustand steht so im Menü.
      await oeffnePlusMenue(tester);
      expect(find.text('Nachdenken: an'), findsOneWidget);
      await tester.tap(find.text('Nachdenken: an'));
      await tester.pumpAndSettle();

      // AUS: wieder zurück.
      await oeffnePlusMenue(tester);
      expect(find.text('Nachdenken: aus'), findsOneWidget);
      // Der Semantics-Handle geht am Ende des Tests zurück - sonst
      // meckert das Test-Gerüst über die offene Prüfung.
      semantics.dispose();
    });

    testWidgets('die Weiche geht an die Engine durch', (tester) async {
      final engine = _FakeEngine();
      await baueChat(
        tester,
        engine: engine,
        modellName: 'lfm3-mini-it-q4_k_m.gguf',
      );

      // AUS: der Lauf bekommt denkstufe = false.
      await sende(tester, 'Hallo');
      expect(engine.denkstufen, <bool>[false]);

      // AN: der NÄCHSTE Lauf bekommt denkstufe = true (die Einstellung
      // wirkt auf den nächsten Lade-/Antwortlauf).
      await denkstufeWechseln(tester);
      await sende(tester, 'Und weiter');
      expect(engine.denkstufen, <bool>[false, true]);
    });
  });

  group('Die Einstellung bleibt pro Gespräch gespeichert', () {
    testWidgets('ein gespeichertes Gespräch stellt die Denkstufe wieder her', (
      tester,
    ) async {
      final speicher = _FakeGespraecheSpeicher();
      // EIN GESPEICHERTES GESPRÄCH mit eingeschalteter Denkstufe.
      final alt = SanctuaryGespraech(
        id: 'alt-1',
        geaendertAm: DateTime(2026, 12, 20),
        rolle: SanctuaryGespraechsrolle.unterstuetzung,
        nachrichten: const <SanctuaryChatNachricht>[
          SanctuaryChatNachricht.nutzer('Hallo'),
        ],
        denkstufe: true,
      );
      speicher.box[alt.id] = alt.alsJson;

      await baueChat(
        tester,
        engine: _FakeEngine(),
        modellName: 'lfm3-mini-it-q4_k_m.gguf',
        speicher: speicher,
        gespraechId: 'alt-1',
      );
      await tester.pumpAndSettle();

      // DIE WIEDERHERSTELLUNG: die Denkstufe steht wieder auf "an".
      await oeffnePlusMenue(tester);
      expect(find.text('Nachdenken: an'), findsOneWidget);
    });

    testWidgets('beim Verlassen wird die Denkstufe mitgeschrieben', (
      tester,
    ) async {
      final speicher = _FakeGespraecheSpeicher();
      final container = await baueChat(
        tester,
        engine: _FakeEngine(),
        modellName: 'lfm3-mini-it-q4_k_m.gguf',
        speicher: speicher,
      );
      await denkstufeWechseln(tester);
      await sende(tester, 'Hallo');

      // INKOGNITO AUS = "wird gespeichert" (die Vorgabe ist "nicht
      // speichern" - behalten heißt hier bewusst einschalten).
      await tester.tap(find.byType(SanctuaryInkognitoKnopf));
      await tester.pump();

      // Das Gespräch endet mit dem Bildschirm.
      await verlasseChat(tester, container);

      expect(speicher.box, hasLength(1));
      final gespraech = SanctuaryGespraech.ausJson(speicher.box.values.first)!;
      expect(gespraech.denkstufe, isTrue);
      expect(gespraech.nachrichten, isNotEmpty);
    });

    testWidgets('die gespeicherte Denkstufe überlebt den Speicher', (
      tester,
    ) async {
      // DER WEG: die Denkstufe reist über das JSON (wie die Rolle) -
      // der Gedankengang reist als Teil der Nachricht mit.
      final gespraech = SanctuaryGespraech(
        id: 'rund-1',
        geaendertAm: DateTime(2026, 12, 20),
        rolle: SanctuaryGespraechsrolle.nachdenken,
        nachrichten: const <SanctuaryChatNachricht>[
          SanctuaryChatNachricht.ki(
            'Die Antwort.',
            gedanke: 'Erst nachgedacht.',
            absender: 'Gemma 4 E2B',
          ),
        ],
        denkstufe: true,
      );
      final wieder = SanctuaryGespraech.ausJson(gespraech.alsJson)!;

      expect(wieder.denkstufe, isTrue);
      expect(wieder.rolle, SanctuaryGespraechsrolle.nachdenken);
      expect(wieder.nachrichten.single.gedanke, 'Erst nachgedacht.');
      expect(wieder.nachrichten.single.absender, 'Gemma 4 E2B');
    });
  });
}
