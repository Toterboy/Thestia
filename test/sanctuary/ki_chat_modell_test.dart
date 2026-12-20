// Die Modelle des KI-Gesprächs: die Auswahl und die Laden-/
// Entladen-Kontrolle (NUTZERWUNSCH 18.12.2026: "Baue jetzt aber noch
// ein Entladen-Button vom KI-Modell ein, damit man über Laden und
// Entladen Kontrolle hat.").
//
// NUTZERWUNSCH (18.12.2026, zweiter Wunsch): "Der eigentliche Chat
// mit der KI soll nicht auf dem selben Screen sein wie die
// Einstellungen mit der Rolle." Seitdem gehört ALLES VORBEREITENDE -
// auch die Modell-Auswahl und das Laden/Entladen - auf die
// Vorbereitung (ki_vorbereitung_screen.dart). Geprüft wird deshalb
// meist dort; der Start selbst bleibt im Gespräch.
//
// WAS HIER GEPRÜFT WIRD:
//   * zwischen den importierten Modellen lässt sich wählen (und die
//     Wahl ist sichtbar),
//   * ein gelöschtes Modell startet nicht mehr (Audit 4, H2),
//   * die Statuszeile sagt ehrlich "Modell: geladen/entladen" - und
//     nennt, WELCHES Modell im Speicher liegt,
//   * "Modell laden" lädt (ohne Reflexion), "Modell entladen" gibt den
//     Speicher frei,
//   * während einer Reflexion ist das Entladen gesperrt (erst
//     abbrechen, dann entladen) - der gesperrte Knopf nennt seinen
//     Grund,
//   * beim Verlassen des Gesprächs gibt das Modell frei (Audit 4, H1),
//   * beim Wiederkommen zeigt die Statuszeile den Stand der Engine
//     (H1 verbietet das Schreiben beim Verlassen - der Abgleich holt
//     die Anzeige auf den echten Stand).
//
// DER WEG: Die Engine ist nachgebaut - auf dem Testrechner läuft kein
// llama.cpp. Die Modelle stehen vor dem Aufbau im Dienst (importiert
// wird im Sanctuary-Test).
//
// OHNE SCROLLEN: Die Fläche ist hoch gewählt, damit alles sichtbar
// bleibt - die Liste baut nur das, was im Bild ist.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/screens/sanctuary/ki_chat_screen.dart';
import 'package:thestia/screens/sanctuary/ki_vorbereitung_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/common/buttons.dart';

/// Der schnelle Zwischenspeicher für die Einstellungen (der Screen
/// fragt den KI-Regler ab).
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
  _FakeEngine({this.stuecke = const <String>[], this.haeltOffen = true});

  /// Die Token, die die Engine liefert.
  final List<String> stuecke;

  /// Hält die Erzeugung offen (eine laufende Reflexion).
  ///
  /// DER WEG: Nur wer offen bleibt, zeigt den gesperrten
  /// Entladen-Knopf.
  final bool haeltOffen;

  /// Die offene Erzeugung (für [haeltOffen]).
  final StreamController<String> offen = StreamController<String>.broadcast();

  /// Die Pfade, die geladen wurden (in der Reihenfolge).
  final List<String> geladenePfade = <String>[];

  /// Wurde die Erzeugung angehalten? (Audit 4, K2)
  bool gestoppt = false;

  /// Wurde das Modell wieder freigegeben? (Audit 4, H1)
  bool freigegeben = false;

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
    geladenePfade.add(pfad);
    istGeladen = true;
    geladenerPfad = pfad;
  }

  @override
  Stream<String> erzeuge(
    String systemPrompt,
    List<SanctuaryChatNachricht> verlauf, {
    int maxTokens = 384,
    double temperatur = 0.7,
  }) async* {
    for (final stueck in stuecke) {
      yield stueck;
    }
    if (haeltOffen) yield* offen.stream;
  }

  @override
  Future<void> stopp() async {
    gestoppt = true;
    if (!offen.isClosed) await offen.close();
  }

  @override
  Future<void> aufraeumen() async {
    freigegeben = true;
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
  /// Die Modelle, die der Screen sehen soll.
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

/// Ein importiertes Modell (für die Auswahl).
SanctuaryModell modell(String name) => SanctuaryModell(
  pfad: '/geraet/sanctuary/$name',
  groesseBytes: 2048 * 1024,
  importiertAm: DateTime(2026, 11, 28),
);

void main() {
  late _FakeDienst dienst;

  setUp(() {
    dienst = _FakeDienst();
  });

  /// Die Ersetzungen für jeden Aufbau (Dienst, Einstellungen, Engine).
  List<Override> erzeugen(_FakeEngine engine) => <Override>[
    localStorageProvider.overrideWithValue(_Speicher()),
    sanctuaryModellServiceProvider.overrideWithValue(dienst),
    sanctuaryEngineProvider.overrideWithValue(engine),
  ];

  /// Zeigt [inhalt] in einem Container - und gibt ihn zurück.
  ///
  /// DER WEG: Der Container überlebt Bildschirm-Wechsel (wie der
  /// Riverpod-Container der App). Vorbereitung und Gespräch teilen
  /// sich so denselben Zustand - genau wie im echten Weg.
  Future<ProviderContainer> zeige(
    WidgetTester tester,
    Widget inhalt, {
    _FakeEngine? engine,
    ProviderContainer? container,
  }) async {
    final kasten =
        container ??
        ProviderContainer(overrides: erzeugen(engine ?? _FakeEngine()));
    if (container == null) addTearDown(kasten.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: kasten,
        child: MaterialApp(home: inhalt),
      ),
    );
    await tester.pump();
    return kasten;
  }

  /// Baut die Vorbereitung auf (Modell-Auswahl und
  /// Laden-/Entladen-Kontrolle).
  Future<ProviderContainer> baueVorbereitung(
    WidgetTester tester, {
    _FakeEngine? engine,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    return zeige(tester, const KiVorbereitungScreen(), engine: engine);
  }

  /// Schreibt in das Eingabefeld des Chats.
  ///
  /// DER WEG: Das Feld der App ist gesperrt (die eigene Tastatur
  /// tippt darüber) - erst der Umschalter macht es zur
  /// System-Tastatur, in die der Test schreiben kann (wie in
  /// test/dating_hour/bereich_chat_test.dart).
  Future<void> schreibe(WidgetTester tester, String text) async {
    // Nur beim ersten Mal umschalten - danach tippt der Test schon in
    // die System-Tastatur (der Umschalter zeigt dann ein anderes
    // Symbol).
    final umschalter = find.byIcon(Icons.keyboard_outlined);
    if (umschalter.evaluate().isNotEmpty) {
      await tester.tap(umschalter);
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
  }

  /// Schreibt den Text und startet die Reflexion (die offen bleibt).
  ///
  /// NUTZERWUNSCH (19.12.2026): "wie im normalen Chat" - die
  /// Senden-Taste rechts im Feld startet.
  Future<void> reflexion(WidgetTester tester, String text) async {
    await schreibe(tester, text);
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Der Knopf mit diesem Label (für die Prüfung "ausgegraut?").
  SecondaryButton knopf(WidgetTester tester, String label) => tester
      .widget<SecondaryButton>(find.widgetWithText(SecondaryButton, label));

  group('Die Modell-Auswahl', () {
    testWidgets('zwischen Modellen lässt sich wählen', (tester) async {
      dienst.modelle
        ..add(modell('eins.gguf'))
        ..add(modell('zwei.gguf'));
      await baueVorbereitung(tester);

      // VOR DER WAHL: Das erste Modell ist ausgewählt.
      expect(find.textContaining('eins.gguf'), findsWidgets);

      await tester.tap(find.text('zwei.gguf'));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining(
          L10n.tf(
            tester.element(find.byType(Scaffold)),
            'sanctuary.modellGewaehlt',
            {'modell': 'zwei.gguf'},
          ),
        ),
        findsOneWidget,
        reason:
            'Die Wahl muss sichtbar sein - sonst weiß der Nutzer '
            'nicht, womit reflektiert wird.',
      );
    });

    testWidgets('ein gelöschtes Modell startet nicht mehr', (tester) async {
      // AUDIT 4 (H2): die Auswahl zeigte nach dem Löschen weiter auf die
      // gelöschte Datei - der Start lief dann gegen einen Pfad ins
      // Nichts und meldete fälschlich "Speicher voll".
      dienst.modelle
        ..add(modell('eins.gguf'))
        ..add(modell('zwei.gguf'));
      final engine = _FakeEngine(stuecke: <String>['ok'], haeltOffen: false);
      final container = await baueVorbereitung(tester, engine: engine);

      await tester.tap(find.text('zwei.gguf'));
      await tester.pump();

      // DAS LÖSCHEN der ausgewählten Datei (über die Verwaltung).
      await container
          .read(sanctuaryModelleProvider.notifier)
          .loeschen('/geraet/sanctuary/zwei.gguf');
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining(
          L10n.tf(
            tester.element(find.byType(Scaffold)),
            'sanctuary.modellGewaehlt',
            {'modell': 'eins.gguf'},
          ),
        ),
        findsOneWidget,
        reason:
            'Nach dem Löschen fällt die Auswahl auf das übrig '
            'gebliebene Modell zurück.',
      );

      // UND DER START im Gespräch lädt genau dieses - nicht die
      // gelöschte Datei (der Zustand lebt im geteilten Provider).
      await zeige(tester, const KiChatScreen(), container: container);
      await reflexion(tester, 'Mir geht es schlecht.');
      expect(engine.geladenePfade, <String>['/geraet/sanctuary/eins.gguf']);
    });
  });

  group('Laden und Entladen', () {
    testWidgets('die Statuszeile zeigt "entladen", solange nichts im '
        'Speicher ist', (tester) async {
      dienst.modelle.add(modell('gemma.gguf'));
      await baueVorbereitung(tester);

      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellNichtGeladen')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellLaden')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellEntladen')),
        findsNothing,
      );
    });

    testWidgets('ohne gewähltes Modell lädt nichts', (tester) async {
      await baueVorbereitung(tester);

      final laden = knopf(
        tester,
        L10n.tWithoutContext('sanctuary.modellLaden'),
      );
      expect(
        laden.onPressed,
        isNull,
        reason: 'Ohne Modell gibt es nichts zu laden.',
      );
    });

    testWidgets('der Knopf "Modell laden" lädt das Modell', (tester) async {
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine();
      await baueVorbereitung(tester, engine: engine);

      await tester.tap(
        find.text(L10n.tWithoutContext('sanctuary.modellLaden')),
      );
      await tester.pumpAndSettle();

      expect(engine.istGeladen, isTrue);
      expect(engine.geladenePfade, <String>['/geraet/sanctuary/gemma.gguf']);
      expect(
        find.textContaining(
          L10n.tf(
            tester.element(find.byType(Scaffold)),
            'sanctuary.modellGeladen',
            {'modell': 'gemma.gguf'},
          ),
        ),
        findsOneWidget,
        reason:
            'Die Statuszeile nennt den echten Stand - und auch, '
            'WELCHES Modell im Speicher liegt.',
      );
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellEntladen')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellLaden')),
        findsNothing,
      );
    });

    testWidgets('der Knopf "Modell entladen" gibt den Speicher frei', (
      tester,
    ) async {
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine();
      await baueVorbereitung(tester, engine: engine);
      await tester.tap(
        find.text(L10n.tWithoutContext('sanctuary.modellLaden')),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.text(L10n.tWithoutContext('sanctuary.modellEntladen')),
      );
      await tester.pumpAndSettle();

      expect(
        engine.freigegeben,
        isTrue,
        reason: 'Ein Modell belegt 1-3 GB RAM - entladen heißt frei.',
      );
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellNichtGeladen')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellLaden')),
        findsOneWidget,
      );
    });

    testWidgets('während einer Reflexion ist das Entladen gesperrt', (
      tester,
    ) async {
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine();
      final container = await baueVorbereitung(tester, engine: engine);

      // EINE LAUFENDE REFLEXION (der Zustand hängt am geteilten
      // Provider - die Sperre gilt auf der Vorbereitung genauso wie im
      // Gespräch).
      unawaited(
        container
            .read(sanctuaryInferenzProvider.notifier)
            .starte('Hallo', modellPfad: '/geraet/sanctuary/gemma.gguf'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // DER KNOPF IST DA, aber gesperrt.
      final gesperrt = knopf(
        tester,
        L10n.tWithoutContext('sanctuary.modellEntladen'),
      );
      expect(
        gesperrt.onPressed,
        isNull,
        reason:
            'Während eine Reflexion läuft, darf nicht entladen werden - '
            'der Weg heißt: erst abbrechen, dann entladen.',
      );
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellEntladenGesperrt')),
        findsOneWidget,
        reason: 'Der gesperrte Knopf nennt seinen Grund.',
      );

      // NACH DEM ABBRUCH ist der Weg frei (der Abbruch-Knopf steht
      // neben der Sperre - "erst abbrechen, dann entladen").
      await tester.tap(find.text(L10n.tWithoutContext('sanctuary.abbrechen')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final frei = knopf(
        tester,
        L10n.tWithoutContext('sanctuary.modellEntladen'),
      );
      expect(frei.onPressed, isNotNull, reason: 'Nichts läuft mehr.');
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellEntladenGesperrt')),
        findsNothing,
      );
    });

    testWidgets('beim Verlassen des Gesprächs gibt das Modell frei', (
      tester,
    ) async {
      // AUDIT 4 (H1): ein geladenes Modell belegt 1-3 GB RAM - es blieb
      // sonst für die Lebenszeit der App im Speicher.
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine(stuecke: <String>['ok'], haeltOffen: false);
      await tester.binding.setSurfaceSize(const Size(400, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await zeige(tester, const KiChatScreen(), engine: engine);
      await reflexion(tester, 'Mir geht es schlecht.');
      expect(engine.geladenePfade, isNotEmpty);

      // DER WEG ZURÜCK: der Screen verschwindet.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump();

      expect(
        engine.freigegeben,
        isTrue,
        reason: 'Beim Verlassen muss der Modell-Speicher frei werden.',
      );
    });

    testWidgets('beim Wiederkommen zeigt die Statuszeile den Stand der '
        'Engine', (tester) async {
      // AUDIT 4 (H1): beim Verlassen wird der Zustand NICHT
      // beschrieben (der Notify lief sonst auf ein totes Element).
      // Der zurückkehrende Bildschirm holt die Anzeige auf den echten
      // Stand - ohne diesen Abgleich stünde "geladen" da, wo die
      // Engine längst frei hat.
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine();
      await tester.binding.setSurfaceSize(const Size(400, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // EIN CONTAINER für beide Besuche (die Provider sind dieselben).
      final container = ProviderContainer(overrides: erzeugen(engine));
      addTearDown(container.dispose);

      await zeige(tester, const KiVorbereitungScreen(), container: container);
      await tester.tap(
        find.text(L10n.tWithoutContext('sanctuary.modellLaden')),
      );
      await tester.pumpAndSettle();
      expect(engine.istGeladen, isTrue);

      // WEG UND WIEDER HER: der Screen gibt beim Verlassen frei.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      expect(engine.freigegeben, isTrue);

      await zeige(tester, const KiVorbereitungScreen(), container: container);
      await tester.pump();
      await tester.pump();
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellNichtGeladen')),
        findsOneWidget,
        reason:
            'Die Anzeige folgt der Engine - nicht einem veralteten '
            'Zustand aus dem letzten Besuch.',
      );
    });
  });
}
