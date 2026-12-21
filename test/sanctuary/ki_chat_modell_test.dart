// Die Modelle des KI-Gesprächs: die Auswahl und das Laden/Entladen
// (NUTZERWUNSCH 18.12.2026: "Baue jetzt aber noch ein Entladen-Button
// vom KI-Modell ein, damit man über Laden und Entladen Kontrolle
// hat.").
//
// REDESIGN (20.12.2026): "der 'Gespräch vorbereiten'-Screen ENTFÄLLT
// komplett!" Die Modell-Auswahl und das Entladen leben seitdem im
// BLATT der antippbaren Kopfzeile (`SanctuaryAuswahlSheet`). Einen
// "Modell laden"-Knopf gibt es nicht mehr: das Modell lädt beim SENDEN
// der ersten Nachricht automatisch (sichtbar als Blase links "Das
// Modell wird geladen …"). Die alte Statuszeile "Modell: geladen/
// entladen" ist weg - die Information steckt im Blatt ("geladen" beim
// Modell, das im Speicher liegt).
//
// WAS HIER GEPRÜFT WIRD:
//   * zwischen den importierten Modellen lässt sich im Blatt wählen
//     (die Wahl liegt im Provider, das Häkchen zeigt sie),
//   * ein gelöschtes Modell startet nicht mehr (Audit 4, H2),
//   * das Modell lädt beim Senden automatisch - der Lade-Zustand steht
//     als Blase links, danach zeigt das Blatt "geladen" beim Modell,
//     das im Speicher liegt,
//   * "Modell entladen" gibt den Speicher frei,
//   * während einer Reflexion ist das Entladen gesperrt (erst
//     abbrechen, dann entladen) - der gesperrte Knopf nennt seinen
//     Grund,
//   * während eines Laufs ist der Modellwechsel gesperrt (mit klarem
//     Hinweis) - die Rollen bleiben wählbar,
//   * beim Verlassen des Gesprächs gibt das Modell frei (Audit 4, H1),
//   * beim Wiederkommen holt der Abgleich (`statusAbgleichen`) die
//     Anzeige auf den Stand der Engine.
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
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/sanctuary/sanctuary_prompt.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/common/buttons.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_auswahl_sheet.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_chat_blase.dart';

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
  _FakeEngine({
    this.stuecke = const <String>[],
    this.haeltOffen = true,
    this.ladenHaeltOffen = false,
  });

  /// Die Token, die die Engine liefert.
  final List<String> stuecke;

  /// Hält die Erzeugung offen (eine laufende Reflexion).
  ///
  /// DER WEG: Nur wer offen bleibt, zeigt den gesperrten
  /// Entladen-Knopf.
  final bool haeltOffen;

  /// Hält das LADEN offen (der Lade-Zustand bleibt sichtbar).
  ///
  /// DER WEG: Erst nach [ladeFreigabe] ist das Modell da - bis dahin
  /// steht die Lade-Blase im Gespräch. So ist der Zustand "wird
  /// geladen" prüfbar, obwohl der Testrechner alles sofort erledigen
  /// würde.
  final bool ladenHaeltOffen;

  /// Die Freigabe für das offene Laden (für [ladenHaeltOffen]).
  final Completer<void> ladeFreigabe = Completer<void>();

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
    if (ladenHaeltOffen) await ladeFreigabe.future;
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
  /// Die Modelle, die die Oberfläche sehen soll.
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
  /// Riverpod-Container der App). Blatt und Gespräch teilen sich so
  /// denselben Zustand - genau wie im echten Weg.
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

  /// Baut das Gespräch auf (KiChatScreen).
  Future<ProviderContainer> baueChat(
    WidgetTester tester, {
    _FakeEngine? engine,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    return zeige(tester, const KiChatScreen(), engine: engine);
  }

  /// Baut das Auswahl-Blatt der Kopfzeile auf (Modell und Rolle).
  ///
  /// DER WEG: Das Blatt ist ein eigenes Widget (NUTZERWUNSCH
  /// 20.12.2026) - die Tests pumpen es direkt, wo es nur um Modell und
  /// Entladen geht. Wo es um das Gespräch geht, öffnet der Test es wie
  /// der Nutzer über die Kopfzeile (siehe [oeffneBlatt]).
  Future<ProviderContainer> baueBlatt(
    WidgetTester tester, {
    _FakeEngine? engine,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    return zeige(
      tester,
      const Scaffold(body: SanctuaryAuswahlSheet()),
      engine: engine,
    );
  }

  /// Öffnet das Blatt über die antippbare Kopfzeile (ihr Hinweis sagt
  /// "Modell oder Rolle wechseln").
  Future<void> oeffneBlatt(WidgetTester tester) async {
    await tester.tap(
      find.byTooltip(L10n.tWithoutContext('sanctuary.kopfOeffnen')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Schließt das Blatt wieder.
  Future<void> schliesseBlatt(WidgetTester tester) async {
    Navigator.of(tester.element(find.byType(SanctuaryAuswahlSheet))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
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

  /// Treibt eine laufende Reflexion an (Strom-Schritte abarbeiten).
  ///
  /// DER WEG: Die Erzeugung läuft als Strom - in Schritten pumpen
  /// (wie in ki_chat_screen_test), sonst liegen Teile davon.
  Future<void> treibe(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Schreibt den Text und startet die Reflexion über die Senden-Taste
  /// (NUTZERWUNSCH 19.12.2026: "wie im normalen Chat"). Das Modell
  /// lädt dabei SELBST beim Senden (NUTZERWUNSCH 20.12.2026).
  Future<void> reflexion(WidgetTester tester, String text) async {
    await schreibe(tester, text);
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    await treibe(tester);
  }

  /// Der Knopf mit diesem Label (für die Prüfung "ausgegraut?").
  SecondaryButton knopf(WidgetTester tester, String label) => tester
      .widget<SecondaryButton>(find.widgetWithText(SecondaryButton, label));

  /// Das Häkchen in der Modell-Zeile zu diesem Anzeige-Namen.
  ///
  /// DER WEG: Der feste Häkchen-Slot sitzt in der Zeile - die Auswahl
  /// ist deshalb dort sichtbar, wo sie hingehört.
  Finder haekchenUnter(WidgetTester tester, String name) => find.descendant(
    of: find.ancestor(
      of: find.textContaining(name),
      matching: find.byType(Card),
    ),
    matching: find.byIcon(Icons.check_circle),
  );

  group('Die Modell-Auswahl', () {
    testWidgets('zwischen Modellen lässt sich wählen', (tester) async {
      dienst.modelle
        ..add(modell('eins.gguf'))
        ..add(modell('zwei.gguf'));
      final container = await baueBlatt(tester);

      // VOR DER WAHL: Das erste Modell ist ausgewählt (ohne ausdrückliche
      // Wahl gilt das erste der Liste).
      expect(find.textContaining('eins.gguf'), findsWidgets);
      expect(haekchenUnter(tester, 'eins.gguf'), findsOneWidget);

      await tester.tap(find.textContaining('zwei.gguf'));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        container.read(gewaehltesModellProvider)?.pfad,
        '/geraet/sanctuary/zwei.gguf',
        reason:
            'Die Wahl muss im Provider liegen - sie hält über beide '
            'Bildschirme hinweg.',
      );
      expect(
        haekchenUnter(tester, 'zwei.gguf'),
        findsOneWidget,
        reason:
            'Die Wahl muss sichtbar sein - sonst weiß der Nutzer '
            'nicht, womit reflektiert wird.',
      );
      expect(haekchenUnter(tester, 'eins.gguf'), findsNothing);
    });

    testWidgets('ein gelöschtes Modell startet nicht mehr', (tester) async {
      // AUDIT 4 (H2): die Auswahl zeigte nach dem Löschen weiter auf die
      // gelöschte Datei - der Start lief dann gegen einen Pfad ins
      // Nichts und meldete fälschlich "Speicher voll".
      dienst.modelle
        ..add(modell('eins.gguf'))
        ..add(modell('zwei.gguf'));
      final engine = _FakeEngine(stuecke: <String>['ok'], haeltOffen: false);
      final container = await baueBlatt(tester, engine: engine);

      await tester.tap(find.textContaining('zwei.gguf'));
      await tester.pump();
      expect(
        container.read(gewaehltesModellProvider)?.pfad,
        '/geraet/sanctuary/zwei.gguf',
      );

      // DAS LÖSCHEN der ausgewählten Datei (über die Verwaltung).
      await container
          .read(sanctuaryModelleProvider.notifier)
          .loeschen('/geraet/sanctuary/zwei.gguf');
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('zwei.gguf'),
        findsNothing,
        reason: 'Die gelöschte Datei taucht nicht mehr auf.',
      );
      expect(
        haekchenUnter(tester, 'eins.gguf'),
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
    testWidgets('das Modell lädt beim Senden automatisch', (tester) async {
      // AUTO-LADEN (NUTZERWUNSCH 20.12.2026): "es lädt AUTOMATISCH beim
      // Senden der ersten Nachricht." Einen "Modell laden"-Knopf gibt
      // es nicht mehr - wer sendet, lädt. Sichtbar wird das als Blase
      // links, danach zeigt das Blatt "geladen" beim Modell.
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine(
        stuecke: <String>['ok'],
        haeltOffen: false,
        ladenHaeltOffen: true,
      );
      await baueChat(tester, engine: engine);

      await schreibe(tester, 'Hallo');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      // DER LADE-ZUSTAND: die Blase links sagt es - und die Engine ist
      // schon gefragt (das Laden hält nur noch offen).
      expect(
        find.text(L10n.tWithoutContext('sanctuary.kiLaedt')),
        findsOneWidget,
        reason: 'Beim Senden lädt das Modell - sichtbar für den Nutzer.',
      );
      expect(engine.geladenePfade, <String>['/geraet/sanctuary/gemma.gguf']);

      // NACH DEM LADEN kommt die Antwort.
      engine.ladeFreigabe.complete();
      await treibe(tester);

      expect(find.text('ok'), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('sanctuary.kiLaedt')),
        findsNothing,
      );

      // UND DAS BLATT zeigt den ehrlichen Stand: "geladen" steht beim
      // Modell, das im Speicher liegt (die alte Statuszeile ist weg).
      await oeffneBlatt(tester);
      expect(
        find.text(L10n.tWithoutContext('sanctuary.geladenKurz')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text(L10n.tWithoutContext('sanctuary.geladenKurz')),
            matching: find.byType(Card),
          ),
          matching: find.textContaining('gemma.gguf'),
        ),
        findsOneWidget,
        reason: 'Der Hinweis "geladen" steht beim Modell im Speicher.',
      );
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellEntladen')),
        findsOneWidget,
      );
    });

    testWidgets('ohne Modell startet nichts und das Blatt sagt es', (
      tester,
    ) async {
      // AUDIT 4 (H2) im leeren Fall: ohne importiertes Modell gibt es
      // nichts zu laden - die Auswahl sagt das klar.
      final engine = _FakeEngine();
      await baueChat(tester, engine: engine);
      expect(
        find.text(L10n.tWithoutContext('sanctuary.keinModell')),
        findsOneWidget,
      );

      await schreibe(tester, 'Hallo');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(engine.geladenePfade, isEmpty, reason: 'Ohne Modell lädt nichts.');
      expect(
        find.byType(SanctuaryChatBlase),
        findsNothing,
        reason: 'Ohne Modell startet keine Reflexion.',
      );

      await oeffneBlatt(tester);
      expect(
        find.descendant(
          of: find.byType(SanctuaryAuswahlSheet),
          matching: find.text(L10n.tWithoutContext('sanctuary.keinModell')),
        ),
        findsOneWidget,
        reason: 'Das Blatt sagt, dass noch kein Modell da ist.',
      );
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellEntladen')),
        findsNothing,
      );
    });

    testWidgets('ohne geladenes Modell zeigt das Blatt kein Entladen', (
      tester,
    ) async {
      dienst.modelle.add(modell('gemma.gguf'));
      await baueBlatt(tester);

      expect(find.textContaining('gemma.gguf'), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('sanctuary.geladenKurz')),
        findsNothing,
        reason: 'Nichts im Speicher - dann kein "geladen".',
      );
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellEntladen')),
        findsNothing,
        reason: 'Ohne geladenes Modell gibt es nichts freizugeben.',
      );
    });

    testWidgets('der Knopf "Modell entladen" gibt den Speicher frei', (
      tester,
    ) async {
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine();
      final container = await baueBlatt(tester, engine: engine);

      // GELADEN wie beim Senden (derselbe Weg wie das Auto-Laden).
      await container
          .read(sanctuaryInferenzProvider.notifier)
          .modellLaden(pfad: '/geraet/sanctuary/gemma.gguf');
      await tester.pump();
      await tester.pump();
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellEntladen')),
        findsOneWidget,
      );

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
        find.text(L10n.tWithoutContext('sanctuary.modellEntladen')),
        findsNothing,
      );
      expect(
        find.text(L10n.tWithoutContext('sanctuary.geladenKurz')),
        findsNothing,
      );
    });

    testWidgets('während einer Reflexion ist das Entladen gesperrt', (
      tester,
    ) async {
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine();
      await baueChat(tester, engine: engine);

      // EINE LAUFENDE REFLEXION (der Zustand hängt am geteilten
      // Provider - die Sperre gilt im Blatt genauso wie im Gespräch).
      await reflexion(tester, 'Hallo');

      // DER ABBRUCH IST DER WEG: die Senden-Taste ist zur Stop-Taste
      // geworden, ihr Hinweis sagt "Abbrechen" ("erst abbrechen, dann
      // entladen").
      expect(find.byIcon(Icons.stop), findsOneWidget);
      expect(
        find.byTooltip(L10n.tWithoutContext('sanctuary.abbrechen')),
        findsOneWidget,
      );

      await oeffneBlatt(tester);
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

      // NACH DEM ABBRUCH ist der Weg frei (der Abbruch steht an der
      // Stop-Taste - "erst abbrechen, dann entladen").
      await schliesseBlatt(tester);
      await tester.tap(find.byIcon(Icons.stop));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await oeffneBlatt(tester);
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

    testWidgets('während eines Laufs ist der Modellwechsel gesperrt', (
      tester,
    ) async {
      // NUTZERWUNSCH (20.12.2026): "jederzeit möglich, wenn die KI
      // gerade NICHT schreibt ... Während eines laufenden Beitrags
      // gesperrt (mit klarem Hinweis)." Die Rollen bleiben wählbar -
      // sie wirken auf den nächsten Lauf.
      dienst.modelle
        ..add(modell('eins.gguf'))
        ..add(modell('zwei.gguf'));
      final engine = _FakeEngine();
      final container = await baueChat(tester, engine: engine);
      await reflexion(tester, 'Hallo');

      await oeffneBlatt(tester);
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellWechselGesperrt')),
        findsOneWidget,
        reason: 'Der gesperrte Wechsel nennt seinen Grund.',
      );
      expect(
        tester
            .widget<InkWell>(
              find.ancestor(
                of: find.textContaining('zwei.gguf'),
                matching: find.byType(InkWell),
              ),
            )
            .onTap,
        isNull,
        reason: 'Die Modell-Zeilen sind während des Laufs nicht antippbar.',
      );
      await tester.tap(find.textContaining('zwei.gguf'));
      await tester.pump();
      expect(
        container.read(gewaehltesModellProvider),
        isNull,
        reason: 'Der Wechsel ist gesperrt - die Wahl bleibt unberührt.',
      );

      // DIE ROLLEN BLEIBEN WÄHLBAR (sie wirken auf den nächsten Lauf).
      await tester.tap(find.text('Nachdenken'));
      await tester.pump();
      expect(
        container.read(sanctuaryInferenzProvider).rolle,
        SanctuaryGespraechsrolle.nachdenken,
      );

      // NACH DEM LAUF ist der Wechsel wieder frei.
      await schliesseBlatt(tester);
      await tester.tap(find.byIcon(Icons.stop));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await oeffneBlatt(tester);
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellWechselGesperrt')),
        findsNothing,
      );
      await tester.tap(find.textContaining('zwei.gguf'));
      await tester.pump();
      expect(
        container.read(gewaehltesModellProvider)?.pfad,
        '/geraet/sanctuary/zwei.gguf',
        reason: 'Ohne Lauf lässt sich das Modell wechseln.',
      );
    });

    testWidgets('beim Verlassen des Gesprächs gibt das Modell frei', (
      tester,
    ) async {
      // AUDIT 4 (H1): ein geladenes Modell belegt 1-3 GB RAM - es blieb
      // sonst für die Lebenszeit der App im Speicher.
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine(stuecke: <String>['ok'], haeltOffen: false);
      await baueChat(tester, engine: engine);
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

    testWidgets('beim Wiederkommen holt der Abgleich den Stand der Engine', (
      tester,
    ) async {
      // AUDIT 4 (H1): beim Verlassen wird der Zustand NICHT beschrieben
      // (der Notify lief sonst auf ein totes Element). Der zurückkehrende
      // Bildschirm holt die Anzeige mit dem Abgleich (`statusAbgleichen`)
      // auf den Stand der Engine - ohne diesen Abgleich stünde "geladen"
      // da, wo die Engine längst frei hat.
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine();
      final container = await baueBlatt(tester, engine: engine);

      await container
          .read(sanctuaryInferenzProvider.notifier)
          .modellLaden(pfad: '/geraet/sanctuary/gemma.gguf');
      await tester.pump();
      await tester.pump();
      expect(
        find.text(L10n.tWithoutContext('sanctuary.geladenKurz')),
        findsOneWidget,
        reason: 'Das Blatt zeigt: das Modell liegt im Speicher.',
      );

      // WEG UND WIEDER HER: der Bildschirm gibt beim Verlassen frei (so
      // wie im Gespräch im dispose) - der Zustand bleibt dabei
      // unberührt (H1).
      await container
          .read(sanctuaryInferenzProvider.notifier)
          .modellFreigeben();
      await tester.pump();
      expect(engine.freigegeben, isTrue);
      expect(
        container.read(sanctuaryInferenzProvider).modellGeladen,
        isTrue,
        reason: 'H1: beim Verlassen wird nicht geschrieben.',
      );
      expect(
        find.text(L10n.tWithoutContext('sanctuary.geladenKurz')),
        findsOneWidget,
        reason: 'Ohne Abgleich bliebe der alte Stand stehen.',
      );

      // DER ABGLEICH beim Wiederkommen (das Gespräch ruft ihn im
      // Anfang) holt die Anzeige auf den echten Stand.
      container.read(sanctuaryInferenzProvider.notifier).statusAbgleichen();
      await tester.pump();
      await tester.pump();
      expect(
        find.text(L10n.tWithoutContext('sanctuary.geladenKurz')),
        findsNothing,
        reason:
            'Die Anzeige folgt der Engine - nicht einem veralteten '
            'Zustand aus dem letzten Besuch.',
      );
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellEntladen')),
        findsNothing,
      );
    });
  });
}
