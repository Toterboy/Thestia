// Der KI-Chat als GESPRÄCH: Blasen-Verlauf, Rollen-Auswahl und der
// System-Prompt (NUTZERWUNSCH 18.12.2026): "Der Chat soll mehr wie der
// Chat mit anderen echten Personen aufgebaut sein." Und: "Vielleicht
// könnte man mehrere kurze Systemprompts machen (in allen sollte sowas
// stehen wie, dass nichts Negatives gesagt werden sollte) und dann kann
// man auswählen zwischen z. B. Unterhalten, Unterstützung und co."
//
// REDESIGN (20.12.2026): "der 'Gespräch vorbereiten'-Screen ENTFÄLLT
// komplett!" Die Rollen-Auswahl lebt seitdem im BLATT der antippbaren
// Kopfzeile (`SanctuaryAuswahlSheet`). Der Chat zeigt die Rolle als
// Hinweis in der Kopfzeile ("Rolle: X") und baut die Auswahl NICHT
// mehr selbst. Jede Blase trägt dazu ihren Absender - "Du" für eigene
// Nachrichten, das Modell als Person für die Antworten (NUTZERWUNSCH
// 20.12.2026: "das MODELL ALS ABSENDER").
//
// WAS HIER GEPRÜFT WIRD:
//   * der Verlauf steht als Chatblasen da - eigene Nachrichten rechts
//     und dunkel ("Du"), die der KI links und hell (mit dem Modell als
//     Absender),
//   * während das Modell lädt oder schreibt, sagt eine Blase links,
//     dass die KI schreibt,
//   * die Antwort-Karte zeigt die jüngste Antwort mit "Antwort
//     verwerfen",
//   * zwischen den Rollen lässt sich im BLATT wählen (mit
//     Erläuterungen, NUTZERWUNSCH 18.12.2026: "Der eigentliche Chat
//     mit der KI soll nicht auf dem selben Screen sein wie die
//     Einstellungen mit der Rolle.") und die Wahl bleibt während der
//     Sitzung gewählt,
//   * der Chat zeigt die gewählte Rolle als Hinweis - und die Auswahl
//     passiert im Blatt (keine Auswahl-Karten direkt im Gespräch),
//   * der gewählte System-Prompt geht mit - JEDE Rolle enthält die
//     gemeinsame Sicherheitszeile ("Sage niemals etwas Negatives ..."),
//   * das Modell bekommt das ganze Gespräch als Nachrichten mit ihren
//     Rollen (wie ein echter Gesprächspartner, der sich erinnert).
//
// DER WEG: Die Engine ist nachgebaut (auf dem Testrechner läuft kein
// llama.cpp) und hält fest, was ihr geschickt wurde - nur so ist
// sichtbar, was das Modell zu sehen bekommt.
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
import 'package:thestia/widgets/sanctuary/sanctuary_auswahl_sheet.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_chat_blase.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_rollen.dart';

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
///
/// DER WEG: Sie hält fest, was ihr geschickt wurde (System-Prompt und
/// Gespräch) - der Test prüft damit, was das Modell zu sehen bekommt.
class _FakeEngine implements SanctuaryEngine {
  _FakeEngine({
    this.antworten = const <List<String>>[],
    this.haeltOffen = false,
  });

  /// Die Antworten des Modells (Token-Listen, eine pro Lauf).
  ///
  /// Läuft das Gespräch weiter als die Liste, bekommt jeder Lauf die
  /// letzte Antwort.
  final List<List<String>> antworten;

  /// Hält die Erzeugung offen (eine laufende Reflexion).
  ///
  /// DER WEG: Nur wer offen bleibt, zeigt den Schreib-Zustand. Für die
  /// Blasen des Verlaufs muss die Erzeugung dagegen zu Ende gehen.
  final bool haeltOffen;

  /// Die offene Erzeugung (für [haeltOffen]).
  final StreamController<String> offen = StreamController<String>.broadcast();

  /// Die System-Prompts, die die Engine bekommen hat (je Lauf).
  final List<String> systemPrompts = <String>[];

  /// Die Gespräche, die die Engine bekommen hat (je Lauf).
  final List<List<SanctuaryChatNachricht>> gespraeche =
      <List<SanctuaryChatNachricht>>[];

  /// Wie oft die Engine um eine Antwort gebeten wurde.
  int _laeufe = 0;

  /// Wurde die Erzeugung angehalten?
  bool gestoppt = false;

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
    systemPrompts.add(systemPrompt);
    gespraeche.add(List<SanctuaryChatNachricht>.from(verlauf));
    final lauf = _laeufe;
    _laeufe++;
    if (antworten.isNotEmpty) {
      final stuecke =
          antworten[lauf < antworten.length ? lauf : antworten.length - 1];
      for (final stueck in stuecke) {
        yield stueck;
      }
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
    dienst.modelle.add(modell('gemma.gguf'));
  });

  /// Die Ersetzungen für jeden Aufbau (Dienst, Einstellungen, Engine).
  List<Override> erzeugen(_FakeEngine engine) => <Override>[
    localStorageProvider.overrideWithValue(_Speicher()),
    sanctuaryModellServiceProvider.overrideWithValue(dienst),
    sanctuaryEngineProvider.overrideWithValue(engine),
  ];

  /// Baut den Chat-Screen auf.
  Future<ProviderContainer> baueScreen(
    WidgetTester tester, {
    _FakeEngine? engine,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer(
      overrides: erzeugen(engine ?? _FakeEngine()),
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: KiChatScreen()),
      ),
    );
    await tester.pump();
    return container;
  }

  /// Baut das Auswahl-Blatt der Kopfzeile auf (die Rollen-Auswahl,
  /// NUTZERWUNSCH 20.12.2026: "der 'Gespräch vorbereiten'-Screen
  /// ENTFÄLLT komplett" - die Auswahl lebt im Blatt).
  Future<ProviderContainer> baueBlatt(
    WidgetTester tester, {
    _FakeEngine? engine,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer(
      overrides: erzeugen(engine ?? _FakeEngine()),
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SanctuaryAuswahlSheet())),
      ),
    );
    await tester.pump();
    return container;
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

  /// Schreibt den Text und startet die Reflexion über die Senden-Taste
  /// (NUTZERWUNSCH 19.12.2026: "wie im normalen Chat").
  ///
  /// DER WEG: In Schritten pumpen (wie in ki_chat_screen_test) - die
  /// Erzeugung läuft als Strom, und ein einzelner Sprung ließe Teile
  /// davon liegen.
  Future<void> reflexion(WidgetTester tester, String text) async {
    await schreibe(tester, text);
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Die Blase zu einer Nachricht (Text und Absender).
  SanctuaryChatBlase blase(WidgetTester tester, String text) {
    return tester.widget<SanctuaryChatBlase>(
      find.byWidgetPredicate(
        (w) => w is SanctuaryChatBlase && w.text == text,
        description: 'Blase zu "$text"',
      ),
    );
  }

  /// Steht die Blase auf ihrer Seite (eigene Nachrichten rechts)?
  AlignmentGeometry blaseSeite(WidgetTester tester, String text) {
    return tester
        .widget<Align>(
          find.descendant(
            of: find.byWidgetPredicate(
              (w) => w is SanctuaryChatBlase && w.text == text,
              description: 'Blase zu "$text"',
            ),
            matching: find.byType(Align),
          ),
        )
        .alignment;
  }

  /// Der Absender-Name über einer Blase (z. B. "Du").
  Finder absenderZu(WidgetTester tester, String text, String name) {
    return find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is SanctuaryChatBlase && w.text == text,
        description: 'Blase zu "$text"',
      ),
      matching: find.text(name),
    );
  }

  group('Der Verlauf als Blasen', () {
    testWidgets('eigene Nachrichten stehen rechts, die der KI links', (
      tester,
    ) async {
      final engine = _FakeEngine(
        antworten: <List<String>>[
          <String>['Das klingt schwer.'],
        ],
      );
      await baueScreen(tester, engine: engine);

      await reflexion(tester, 'Mir geht es schlecht.');

      // DIE EIGENE NACHRICHT: eine Blase, rechts und dunkel - mit "Du"
      // als Absender (NUTZERWUNSCH 20.12.2026).
      final eigene = blase(tester, 'Mir geht es schlecht.');
      expect(eigene.istNutzer, isTrue);
      expect(
        blaseSeite(tester, 'Mir geht es schlecht.'),
        Alignment.centerRight,
      );
      expect(
        absenderZu(
          tester,
          'Mir geht es schlecht.',
          L10n.tWithoutContext('sanctuary.absenderDu'),
        ),
        findsOneWidget,
        reason: 'Die eigene Seite heißt "Du".',
      );

      // DIE ANTWORT steht in der Karte (die jüngste Antwort) - mit dem
      // MODELL als Absender (NUTZERWUNSCH 20.12.2026: "das MODELL ALS
      // ABSENDER").
      expect(find.text('Das klingt schwer.'), findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('Das klingt schwer.'),
            matching: find.byType(Card),
          ),
          matching: find.text('gemma'),
        ),
        findsOneWidget,
        reason: 'Die Antwort zeigt das Modell als Person über der Blase.',
      );
      // DIE AKTIONEN (NUTZERWUNSCH 21.12.2026): statt "Antwort
      // verwerfen" gibt es kleine Symbole links unten an der Antwort -
      // Kopieren, Neu generieren, Löschen.
      expect(find.byTooltip('Antwort kopieren'), findsOneWidget);
      expect(find.byTooltip('Neu generieren'), findsOneWidget);
      expect(find.byTooltip('Antwort löschen'), findsOneWidget);
    });

    testWidgets('das Gespräch wächst zu einem Blasen-Verlauf', (tester) async {
      // DER WEG: Zwei Runden - erst in der ZWEITEN ist die erste
      // Antwort des Modells zur Blase geworden (die Karte zeigt immer
      // die jüngste Antwort).
      final engine = _FakeEngine(
        antworten: <List<String>>[
          <String>['Erste Antwort.'],
          <String>['Zweite Antwort.'],
        ],
      );
      await baueScreen(tester, engine: engine);

      await reflexion(tester, 'Mir geht es schlecht.');
      await reflexion(tester, 'Und was nun?');

      // DER VERLAUF: u1, k1, u2 als Blasen - die zweite Antwort steht
      // in der Karte.
      expect(find.byType(SanctuaryChatBlase), findsNWidgets(3));
      expect(blase(tester, 'Mir geht es schlecht.').istNutzer, isTrue);
      expect(blase(tester, 'Erste Antwort.').istNutzer, isFalse);
      expect(blaseSeite(tester, 'Erste Antwort.'), Alignment.centerLeft);
      expect(
        blase(tester, 'Erste Antwort.').absender,
        'gemma',
        reason:
            'Die KI-Blase zeigt das Modell als Absender - beim '
            'Modellwechsel mitten im Gespräch bleibt jede Blase beim '
            'Modell, das sie geschrieben hat.',
      );
      expect(blase(tester, 'Und was nun?').istNutzer, isTrue);
      expect(find.text('Zweite Antwort.'), findsOneWidget);
    });

    testWidgets('solange die KI schreibt, sagt eine Blase links Bescheid', (
      tester,
    ) async {
      await baueScreen(tester, engine: _FakeEngine(haeltOffen: true));

      await schreibe(tester, 'Hallo?');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      // DER SCHREIB-ZUSTAND: die Engine hält die Antwort offen (noch
      // kommen keine Worte) - die Blase links sagt, dass geschrieben
      // wird.
      expect(
        find.text(L10n.tWithoutContext('sanctuary.kiSchreibt')),
        findsOneWidget,
      );

      // Am Ende abbrechen - sonst hinge die Erzeugung noch offen.
      // (NUTZERWUNSCH 19.12.2026: die Senden-Taste wird während des
      // Laufs zum Abbruch-Knopf.)
      await tester.tap(find.byIcon(Icons.stop));
      await tester.pump();
    });

    testWidgets('das Löschen nimmt die Antwort, das Gespräch bleibt', (
      tester,
    ) async {
      final engine = _FakeEngine(
        antworten: <List<String>>[
          <String>['Das klingt schwer.'],
        ],
      );
      await baueScreen(tester, engine: engine);

      await reflexion(tester, 'Mir geht es schlecht.');
      // DER MÜLLEIMER (NUTZERWUNSCH 21.12.2026): "LöSCHEN (Mueleimer)"
      // ersetzt "Antwort verwerfen".
      await tester.tap(find.byTooltip('Antwort löschen'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Das klingt schwer.'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w is SanctuaryChatBlase && w.text == 'Mir geht es schlecht.',
          description: 'Blase zu "Mir geht es schlecht."',
        ),
        findsOneWidget,
        reason: 'Verworfen wird die ANTWORT - das Gespräch bleibt.',
      );
    });
  });

  group('Die Rollen-Auswahl', () {
    testWidgets('die Rollen stehen mit ihren Erläuterungen bereit', (
      tester,
    ) async {
      // NUTZERWUNSCH (18.12.2026): "Es soll kurz erläutert werden
      // wofür die Rollen sind." Die Auswahl lebt im Blatt der
      // Kopfzeile (nicht mehr im Gespräch).
      await baueBlatt(tester);

      expect(find.text('Wobei soll ich helfen?'), findsOneWidget);
      expect(find.text('Unterhalten'), findsOneWidget);
      expect(find.text('Unterstützung'), findsOneWidget);
      expect(find.text('Nachdenken'), findsOneWidget);
      // Und JEDE sagt, wann man sie nimmt.
      expect(find.textContaining('plaudern und ablenken'), findsOneWidget);
      expect(find.textContaining('auf dem Herzen liegt'), findsOneWidget);
      expect(find.textContaining('gründlich durchdenken'), findsOneWidget);
    });

    testWidgets('eine andere Rolle lässt sich wählen und bleibt gewählt', (
      tester,
    ) async {
      final container = await baueBlatt(tester);

      // VORHER: die ruhige Standardrolle.
      expect(
        container.read(sanctuaryInferenzProvider).rolle,
        sanctuaryStandardRolle,
      );

      await tester.tap(find.text('Nachdenken'));
      await tester.pump();

      expect(
        container.read(sanctuaryInferenzProvider).rolle,
        SanctuaryGespraechsrolle.nachdenken,
        reason:
            'Die Wahl liegt im Provider-Zustand - sie bleibt während '
            'der Sitzung gewählt.',
      );
      final karte = tester.widget<SanctuaryRolleKarte>(
        find.ancestor(
          of: find.text('Nachdenken'),
          matching: find.byType(SanctuaryRolleKarte),
        ),
      );
      expect(karte.gewaehlt, isTrue);
    });

    testWidgets('der Chat zeigt die Rolle als Hinweis, die Auswahl lebt '
        'im Blatt', (tester) async {
      await baueScreen(tester);
      // ERST NACH DER AUSWAHL stehen die Werte in der Kopfzeile (am
      // Anfang zeigt sie den Platzhalter "Modell und Rolle wählen",
      // NUTZERWUNSCH 21.12.2026).
      await oeffneBlatt(tester);
      await tester.tap(find.text('gemma'));
      await tester.pumpAndSettle();
      // DAS BLATT SCHLIESSEN (ein Tipp auf die Abdeckung darüber).
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // DIE KOPFZEILE nennt die gewählte Rolle (der Anfangsstand ist
      // die ruhige Standardrolle).
      expect(
        find.text(
          L10n.tf(
            tester.element(find.byType(KiChatScreen)),
            'sanctuary.rolleAktiv',
            {'rolle': L10n.tWithoutContext('sanctuary.rolleUnterstuetzung')},
          ),
        ),
        findsOneWidget,
        reason: 'Der Chat zeigt, WIE die KI antwortet.',
      );

      // ABER KEINE AUSWAHL DIREKT IM CHAT (NUTZERWUNSCH 20.12.2026):
      // keine Auswahl-Chips, keine Rollen-Karten - die Auswahl
      // passiert im Blatt der Kopfzeile.
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.byType(SanctuaryRolleKarte), findsNothing);
      expect(find.text('Wobei soll ich helfen?'), findsNothing);

      await oeffneBlatt(tester);

      expect(
        find.byType(SanctuaryRolleKarte),
        findsNWidgets(3),
        reason: 'Im Blatt stehen die drei Rollen mit ihren Erläuterungen.',
      );
      expect(find.text('Wobei soll ich helfen?'), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('sanctuary.rolleTitel')),
        findsOneWidget,
      );
    });

    testWidgets('die gewählte Rolle geht als System-Prompt mit', (
      tester,
    ) async {
      final engine = _FakeEngine(
        antworten: <List<String>>[
          <String>['Passt.'],
        ],
      );
      await baueScreen(tester, engine: engine);

      // Die Auswahl selbst lebt im Blatt (siehe oben) - hier zählt der
      // Weg in den Prompt: die gewählte Rolle wird als System-Prompt
      // mitgeschickt.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(KiChatScreen)),
      );
      container
          .read(sanctuaryInferenzProvider.notifier)
          .rolleWaehlen(SanctuaryGespraechsrolle.unterhalten);
      await tester.pump();
      await reflexion(tester, 'Erzähl mal was Nettes.');

      expect(engine.systemPrompts, hasLength(1));
      final prompt = engine.systemPrompts.single.replaceAll(
        RegExp(r'\s+'),
        ' ',
      );
      expect(
        prompt,
        contains(
          'Sage niemals etwas Negatives, Verletzendes oder '
          'Gefährliches.',
        ),
        reason:
            'Die Sicherheitszeile muss in JEDEM System-Prompt stehen - '
            'sie ist der gemeinsame Teil der Präambel.',
      );
      expect(
        prompt,
        contains('leichtes, freundliches Gespräch'),
        reason: 'Der Text der gewählten Rolle geht mit.',
      );
    });

    testWidgets('das Gespräch geht als Nachrichten mit ihren Rollen', (
      tester,
    ) async {
      final engine = _FakeEngine(
        antworten: <List<String>>[
          <String>['Erste Antwort.'],
          <String>['Zweite Antwort.'],
        ],
      );
      await baueScreen(tester, engine: engine);

      await reflexion(tester, 'Mir geht es schlecht.');
      await reflexion(tester, 'Und was nun?');

      expect(engine.gespraeche, hasLength(2));
      // DIE ZWEITE RUNDE: das Modell sieht das ganze Gespräch.
      expect(engine.gespraeche[1], hasLength(3));
      expect(engine.gespraeche[1][0].text, 'Mir geht es schlecht.');
      expect(engine.gespraeche[1][0].rolle, SanctuaryChatRolle.nutzer);
      expect(engine.gespraeche[1][1].text, 'Erste Antwort.');
      expect(engine.gespraeche[1][1].rolle, SanctuaryChatRolle.ki);
      expect(engine.gespraeche[1][2].text, 'Und was nun?');
      expect(engine.gespraeche[1][2].rolle, SanctuaryChatRolle.nutzer);
    });
  });

  group('Der System-Prompt', () {
    test('jede Rolle enthält die Sicherheitszeile', () {
      for (final rolle in SanctuaryGespraechsrolle.values) {
        final prompt = sanctuarySystemPromptFuer(rolle)
            .replaceAll(RegExp(r'\s+'), ' ');
        expect(
          prompt,
          contains(
            'Sage niemals etwas Negatives, Verletzendes oder '
            'Gefährliches.',
          ),
          reason:
              'Die Rolle $rolle muss die gemeinsame Sicherheitszeile '
              'tragen.',
        );
        expect(prompt, contains('Notruf 112'));
        expect(prompt, contains('keine Diagnosen'));
      }
    });

    test('die Rollen unterscheiden sich in ihrem kurzen Text', () {
      final texte = SanctuaryGespraechsrolle.values
          .map(sanctuarySystemPromptFuer)
          .toSet();
      expect(
        texte,
        hasLength(SanctuaryGespraechsrolle.values.length),
        reason:
            'Jede Rolle hat ihren eigenen Text - sonst gäbe es nur '
            'einen Prompt.',
      );
    });

    test('die Präambel steht in jedem Prompt und ist dieselbe', () {
      for (final rolle in SanctuaryGespraechsrolle.values) {
        expect(
          sanctuarySystemPromptFuer(rolle),
          startsWith(sanctuaryPromptPraeambel),
          reason: 'Die Sicherheitsregeln stehen VORN und unverändert.',
        );
      }
    });
  });
}
