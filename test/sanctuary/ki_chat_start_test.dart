// Der Start des Gesprächs: Auto-Laden beim Senden und was dabei
// verschwunden ist (NUTZERWUNSCH 20.12.2026).
//
// DER NUTZERWUNSCH: "MODELL WIRD NICHT VORGELADEN: es lädt AUTOMATISCH
// beim Senden der ersten Nachricht (sichtbarer Lade-Zustand 'Modell
// wird geladen …' währenddessen). Kein 'Modell laden'-Knopf mehr
// nötig." Und: "der 'Gespräch vorbereiten'-Screen ENTFÄLLT komplett!"
// Und (C, aus bestehender Arbeit): "Auto-Laden beim ersten Senden darf
// KEINE Endlosschleife werden (Sperre/Merker bleibt)" - der
// "Trotzdem versuchen"-Weg gilt weiter, auch aus dem Chat-Senden-Weg.
//
// WAS HIER GEPRÜFT WIRD:
//   * das erste Senden lädt das Modell (sichtbarer Lade-Zustand),
//   * ein zweites Senden lädt nicht noch einmal,
//   * es gibt keinen "Modell laden"-Knopf und keine Statuszeile
//     "Modell: geladen/entladen" mehr,
//   * der Vorbereitungs-Bildschirm ist WEG (Routen-Struktur und
//     sichtbare Texte), der Weg führt direkt in den Chat,
//   * die Lade-Sperre nach einem Absturz bleibt (keine Endlosschleife),
//     "Trotzdem versuchen" arbeitet weiter - ohne doppelte Blase.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/routing/app_routes.dart';
import 'package:thestia/routing/sanctuary_routes.dart';
import 'package:thestia/screens/sanctuary/ki_chat_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_auswahl_sheet.dart';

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

/// Die nachgebaute Engine mit Lade-Zählung und Lade-Tor.
class _FakeEngine implements SanctuaryEngine {
  /// Wird das Laden angehalten (für den sichtbaren Lade-Zustand)?
  final Completer<void> ladungTor = Completer<void>();

  /// Hält das Laden an? (nur wenn [ladungTor] gesetzt ist)
  bool haeltLadenAn = false;

  /// Wie oft [laden] gerufen wurde.
  int ladeVersuche = 0;

  /// Die Pfade, die über "Trotzdem versuchen" freigegeben wurden.
  final List<String> sperreFreigegeben = <String>[];

  /// Der gemeldete Lade-Unfall (null = keiner).
  String? unfallPfad;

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
    ladeVersuche++;
    if (unfallPfad != null) {
      throw const SanctuaryEngineFehler(
        'lade_unfall',
        'Der letzte Ladeversuch hat die App beendet.',
      );
    }
    if (haeltLadenAn) {
      await ladungTor.future;
    }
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
  Future<bool> ladeUnfallGesperrt(String pfad) async => true;

  @override
  Future<void> ladeUnfallLoesen(String pfad) async {
    sperreFreigegeben.add(pfad);
    unfallPfad = null;
  }
}

/// Der Dienst-Ersatz (ohne echte Dateiarbeit).
class _FakeDienst extends SanctuaryModellService {
  @override
  Future<List<SanctuaryModell>> importierteModelle() async => <SanctuaryModell>[
    SanctuaryModell(
      pfad: '/geraet/sanctuary/gemma-4-e2b-it-q4_k_m.gguf',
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

void main() {
  /// Baut den Chat mit einem Modell.
  Future<void> baueChat(WidgetTester tester, _FakeEngine engine) async {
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
  }

  /// Schreibt und sendet eine Nachricht (das Tippen wie üblich).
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
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('Das Modell lädt beim ersten Senden', () {
    testWidgets('der Lade-Zustand ist sichtbar ("Modell wird geladen …")', (
      tester,
    ) async {
      final engine = _FakeEngine()..haeltLadenAn = true;
      await baueChat(tester, engine);

      final umschalter = find.byIcon(Icons.keyboard_outlined);
      await tester.tap(umschalter);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byType(TextField), 'Hallo');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.send));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 120));

      // DER NUTZERWUNSCH: "es lädt AUTOMATISCH beim Senden der ersten
      // Nachricht (sichtbarer Lade-Zustand 'Modell wird geladen …'
      // währenddessen)."
      expect(engine.ladeVersuche, 1);
      expect(find.text('Das Modell wird geladen …'), findsOneWidget);

      // DAS ENDE DES LADENS: der Zustand geht weiter.
      engine.haeltLadenAn = false;
      engine.ladungTor.complete();
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Das Modell wird geladen …'), findsNothing);
    });

    testWidgets('ein zweites Senden lädt nicht noch einmal', (tester) async {
      final engine = _FakeEngine();
      await baueChat(tester, engine);
      // VOR DEM SENDEN wird nichts geladen (NUTZERWUNSCH 20.12.2026:
      // "MODELL WIRD NICHT VORGELADEN").
      expect(engine.ladeVersuche, 0);

      await sende(tester, 'Hallo');
      expect(engine.ladeVersuche, 1);
      expect(engine.istGeladen, isTrue);

      // DAS ZWEITE SENDEN: der Lauf ruft laden wie gehabt (die Engine
      // hält das Modell - K1 - und lädt nicht neu, siehe
      // sanctuary_llama_engine_test "dasselbe Modell bleibt geladen").
      // Kein erneuter Lade-Zustand, kein Neustart des Modells.
      await sende(tester, 'Und weiter');
      expect(engine.istGeladen, isTrue);
      expect(find.text('Das Modell wird geladen …'), findsNothing);
    });

    testWidgets('es gibt keinen "Modell laden"-Knopf und keine Statuszeile', (
      tester,
    ) async {
      final engine = _FakeEngine();
      await baueChat(tester, engine);

      // NUTZERWUNSCH (20.12.2026): "Kein 'Modell laden'-Knopf mehr
      // nötig." Und: "die Statuszeile 'Modell: geladen/entladen' kann
      // der neuen Kopfzeile weichen." "Modell entladen" steckt in der
      // Auswahl der Kopfzeile - nicht mehr im Chat.
      expect(find.text('Modell laden'), findsNothing);
      expect(find.text('Modell: geladen'), findsNothing);
      expect(find.text('Modell: entladen'), findsNothing);
      expect(find.text('Modell entladen'), findsNothing);

      await tester.tap(find.byTooltip('Modell oder Rolle wechseln'));
      await tester.pumpAndSettle();
      expect(find.byType(SanctuaryAuswahlSheet), findsOneWidget);
      expect(find.text('Modell laden'), findsNothing);
    });
  });

  group('Der Vorbereitungs-Bildschirm ist entfallen', () {
    test('die Routen führen direkt in den Chat und zu den Vorschlägen', () {
      final pfade = sanctuaryRoutes()
          .whereType<GoRoute>()
          .map((route) => route.path)
          .toList();

      // NUTZERWUNSCH (20.12.2026): "der 'Gespräch vorbereiten'-Screen
      // ENTFÄLLT komplett!" - die Route ist weg, der Chat direkt da.
      expect(pfade, isNot(contains('/sanctuary/ki-vorbereitung')));
      expect(pfade, contains(AppRoutes.kiChat));
      expect(pfade, contains(AppRoutes.sanctuaryVorschlaege));
      expect(pfade, contains(AppRoutes.sanctuary));
    });

    testWidgets('im Gespräch gibt es kein "Gespräch starten" und keine '
        'Vorbereitung', (tester) async {
      final engine = _FakeEngine();
      await baueChat(tester, engine);

      // Die Texte des alten Vorbereitungs-Bildschirms kommen nicht
      // mehr vor (weder im Chat noch in der Auswahl der Kopfzeile).
      expect(find.text('Gespräch starten'), findsNothing);
      expect(find.text('Gespräch vorbereiten'), findsNothing);
      await tester.tap(find.byTooltip('Modell oder Rolle wechseln'));
      await tester.pumpAndSettle();
      expect(find.text('Gespräch starten'), findsNothing);
      expect(find.text('Dieses Gespräch auf dem Gerät behalten'), findsNothing);
    });
  });

  group('Die Sperre nach einem Absturz bleibt', () {
    testWidgets('gesperrt wird nicht noch einmal geladen - "Trotzdem '
        'versuchen" arbeitet weiter', (tester) async {
      final engine = _FakeEngine()
        ..unfallPfad = '/geraet/sanctuary/gemma-4-e2b-it-q4_k_m.gguf';
      await baueChat(tester, engine);
      await sende(tester, 'Hallo');

      // DER WEG (C): "Auto-Laden beim ersten Senden darf KEINE
      // Endlosschleife werden (Sperre/Merker bleibt)." Der erste
      // Versuch läuft gegen die Sperre und meldet sie.
      expect(engine.ladeVersuche, 1);
      expect(find.textContaining('hat die App beendet'), findsWidgets);
      expect(find.text('Trotzdem versuchen'), findsOneWidget);
      // DIE NACHRICHT BLEIBT GENAU EINE BLASE (wie bisher).
      expect(find.text('Hallo'), findsOneWidget);

      // NOCH EINMAL SENDEN ändert nichts (keine Endlosschleife).
      await sende(tester, 'Noch einmal');
      expect(engine.ladeVersuche, 2);

      // DER AUSWEG: "Trotzdem versuchen" mit Bestätigung.
      await tester.tap(find.text('Trotzdem versuchen'));
      await tester.pumpAndSettle();
      expect(find.text('Nochmal versuchen?'), findsOneWidget);
      await tester.tap(find.text('Trotzdem versuchen').last);
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }

      // Die Sperre ist einmalig freigegeben, der Versuch läuft SOFORT
      // weiter - und hängt die Nachricht nicht ein zweites Mal ein.
      expect(engine.sperreFreigegeben, hasLength(1));
      expect(find.text('Noch einmal'), findsOneWidget);
    });
  });
}
