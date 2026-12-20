// Die Vorbereitung des KI-Gesprächs: die Rollen mit ihren
// Erläuterungen (NUTZERWUNSCH 18.12.2026).
//
// DER BEFUND: "Es soll kurz erläutert werden wofür die Rollen sind.
// Also jede einzeln wann man welche nimmt." UND: "Der eigentliche
// Chat mit der KI soll nicht auf dem selben Screen sein wie die
// Einstellungen mit der Rolle."
//
// WAS HIER GEPRÜFT WIRD:
//   * jede der drei Rollen steht mit Namen UND ihrer Erläuterung auf
//     dem eigenen Vorbereitungs-Bildschirm,
//   * die Auswahl bleibt im Provider-Zustand (sie überlebt den
//     Bildschirm),
//   * der Weg führt über "Gespräch starten" in das Gespräch,
//   * der Chat zeigt die gewählte Rolle nur noch als HINWEIS - ohne
//     Auswahl-UI (keine Chips),
//   * die Auswahl-Karten ändern beim Antippen nichts an ihrer Lage
//     (stabile Abmessungen, siehe test/widgets/layout_stabilitaet_test.dart).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/routing/sanctuary_routes.dart';
import 'package:thestia/screens/sanctuary/ki_chat_screen.dart';
import 'package:thestia/screens/sanctuary/ki_vorbereitung_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/sanctuary/sanctuary_prompt.dart';
import 'package:thestia/services/storage/local_storage.dart';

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

/// Die nachgebaute Engine (ohne llama.cpp).
class _FakeEngine implements SanctuaryEngine {
  _FakeEngine({this.unfallPfad, this.unfallGesperrt = true});

  /// Der gemeldete Lade-Unfall (null = keiner).
  String? unfallPfad;

  /// Gilt die Sperre für den Unfall noch (derselbe Build)?
  bool unfallGesperrt;

  /// Die Pfade, die über "Trotzdem versuchen" freigegeben wurden.
  final List<String> freigegeben = <String>[];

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
  }) async* {}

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
  Future<String?> ladeUnfall() async => unfallPfad;

  @override
  Future<bool> ladeUnfallGesperrt(String pfad) async => unfallGesperrt;

  @override
  Future<void> ladeUnfallLoesen(String pfad) async {
    freigegeben.add(pfad);
    unfallPfad = null;
  }
}

/// Der Dienst-Ersatz (ohne echte Dateiarbeit).
class _FakeDienst extends SanctuaryModellService {
  final List<SanctuaryModell> modelle = <SanctuaryModell>[];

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

void main() {
  late _FakeDienst dienst;

  setUp(() {
    dienst = _FakeDienst();
  });

  /// Die Ersetzungen für jeden Aufbau.
  ///
  /// [engine] erlaubt einen Unfall-Merker (die Verweigerung nach
  /// einem Absturz, siehe _FakeEngine).
  List<Override> erzeugen({_FakeEngine? engine}) => <Override>[
    localStorageProvider.overrideWithValue(_Speicher()),
    sanctuaryModellServiceProvider.overrideWithValue(dienst),
    sanctuaryEngineProvider.overrideWithValue(engine ?? _FakeEngine()),
  ];

  /// Baut den Vorbereitungs-Bildschirm allein.
  Future<ProviderContainer> baueVorbereitung(
    WidgetTester tester, {
    _FakeEngine? engine,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer(overrides: erzeugen(engine: engine));
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: KiVorbereitungScreen()),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  /// Baut den Weg Vorbereitung -> Gespräch (mit den echten Routen).
  Future<void> baueAblauf(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final router = GoRouter(
      initialLocation: AppRoutes.kiVorbereitung,
      routes: sanctuaryRoutes(),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: erzeugen(),
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('Die Rollen mit ihren Erläuterungen', () {
    testWidgets('jede Rolle sagt, wann man sie nimmt', (tester) async {
      await baueVorbereitung(tester);

      // DER BEFUND: "Es soll kurz erläutert werden wofür die Rollen
      // sind. Also jede einzeln wann man welche nimmt."
      expect(find.text('Wobei soll ich helfen?'), findsOneWidget);

      expect(find.text('Unterhalten'), findsOneWidget);
      expect(
        find.textContaining('einfach plaudern und ablenken'),
        findsOneWidget,
        reason: 'Unterhalten erklärt, WANN man sie nimmt.',
      );

      expect(find.text('Unterstützung'), findsOneWidget);
      expect(
        find.textContaining('auf dem Herzen liegt'),
        findsOneWidget,
        reason: 'Unterstützung erklärt, WANN man sie nimmt.',
      );

      expect(find.text('Nachdenken'), findsOneWidget);
      expect(
        find.textContaining('gründlich durchdenken'),
        findsOneWidget,
        reason: 'Nachdenken erklärt, WANN man sie nimmt.',
      );
    });

    testWidgets('die Auswahl bleibt im Provider-Zustand gewählt', (
      tester,
    ) async {
      final container = await baueVorbereitung(tester);

      // VORHER: die ruhige Standardrolle.
      expect(
        container.read(sanctuaryInferenzProvider).rolle,
        sanctuaryStandardRolle,
      );

      await tester.tap(find.text('Nachdenken'));
      await tester.pumpAndSettle();

      expect(
        container.read(sanctuaryInferenzProvider).rolle,
        SanctuaryGespraechsrolle.nachdenken,
        reason:
            'Die Wahl liegt im Provider-Zustand - sie bleibt während '
            'der Sitzung gewählt (NUTZERWUNSCH 18.12.2026).',
      );
    });
  });

  group('Der Weg in das Gespräch', () {
    testWidgets('der Chat zeigt die Rolle als Hinweis, ohne Auswahl-UI', (
      tester,
    ) async {
      await baueAblauf(tester);

      // AUF DER VORBEREITUNG wählen ...
      await tester.tap(find.text('Unterhalten'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gespräch starten'));
      await tester.pumpAndSettle();

      // ... und im GESPRÄCH landen (NUTZERWUNSCH 18.12.2026: "Der
      // eigentliche Chat mit der KI soll nicht auf dem selben Screen
      // sein wie die Einstellungen mit der Rolle.").
      expect(find.byType(KiChatScreen), findsOneWidget);
      expect(
        find.textContaining('Rolle:'),
        findsOneWidget,
        reason: 'Die gewählte Rolle darf als Hinweis erscheinen.',
      );
      expect(find.textContaining('Unterhalten'), findsWidgets);
      expect(
        find.byType(ChoiceChip),
        findsNothing,
        reason:
            'Aber ohne Auswahl-UI: die Auswahl lebt auf der '
            'Vorbereitung, nicht im Gespräch.',
      );
    });

    testWidgets('der Hinweis folgt der gewählten Rolle', (tester) async {
      await baueAblauf(tester);

      await tester.tap(find.text('Nachdenken'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gespräch starten'));
      await tester.pumpAndSettle();

      expect(
        find.text('Rolle: Nachdenken'),
        findsOneWidget,
        reason:
            'Der Hinweis nennt die WIRKLICH gewählte Rolle - '
            'sonst weiß man im Gespräch nicht, wer spricht.',
      );
    });
  });

  group('Die Verweigerung nach einem Absturz', () {
    /// Ein Modell in der Liste (ohne Modell gibt es nichts zu wählen).
    void modellEintragen() {
      dienst.modelle.add(
        SanctuaryModell(
          pfad: '/modelle/a.gguf',
          groesseBytes: 1024,
          importiertAm: DateTime(2026, 12, 20),
        ),
      );
    }

    testWidgets('der Knopf "Trotzdem versuchen" hebt die Sperre einmal auf', (
      tester,
    ) async {
      // DER ABSTURZ IN DIESEM BUILD: der Merker sperrt, die Warnzeile
      // steht, und der Knopf "Modell laden" ist tot.
      final engine = _FakeEngine(unfallPfad: '/modelle/a.gguf');
      modellEintragen();
      await baueVorbereitung(tester, engine: engine);

      expect(find.textContaining('hat die App beendet'), findsOneWidget);
      expect(find.text('Trotzdem versuchen'), findsOneWidget);

      await tester.tap(find.text('Trotzdem versuchen'));
      await tester.pumpAndSettle();

      // DIE WARNUNG (NUTZERWUNSCH 20.12.2026): "Die App ist beim
      // letzten Laden abgestürzt - nochmal versuchen?"
      expect(find.text('Nochmal versuchen?'), findsOneWidget);
      expect(
        find.textContaining('beim letzten Laden abgestürzt'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Trotzdem versuchen'));
      await tester.pumpAndSettle();

      expect(engine.freigegeben, <String>['/modelle/a.gguf']);
      expect(
        engine.geladenerPfad,
        '/modelle/a.gguf',
        reason: 'Nach der Bestätigung wird der Versuch gewagt.',
      );
    });

    testWidgets('Abbrechen im Dialog lässt die Sperre stehen', (tester) async {
      final engine = _FakeEngine(unfallPfad: '/modelle/a.gguf');
      modellEintragen();
      await baueVorbereitung(tester, engine: engine);

      await tester.tap(find.text('Trotzdem versuchen'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Abbrechen'));
      await tester.pumpAndSettle();

      expect(engine.freigegeben, isEmpty);
      expect(engine.geladenerPfad, isNull);
    });

    testWidgets('nach einem Update warnt die Zeile, sperrt aber nicht', (
      tester,
    ) async {
      // DER ANDERE BUILD: der Unfall passierte in einer älteren App -
      // die Warnzeile erscheint, gesperrt wird aber nichts.
      final engine = _FakeEngine(
        unfallPfad: '/modelle/a.gguf',
        unfallGesperrt: false,
      );
      modellEintragen();
      await baueVorbereitung(tester, engine: engine);

      expect(find.textContaining('älteren Stand'), findsOneWidget);
      expect(
        find.text('Trotzdem versuchen'),
        findsNothing,
        reason: 'Ohne Sperre gibt es nichts freizugeben.',
      );

      // Der Knopf "Modell laden" ist lebendig - getippt wird geladen.
      await tester.tap(find.text('Modell laden'));
      await tester.pumpAndSettle();
      expect(engine.geladenerPfad, '/modelle/a.gguf');
    });
  });
}
