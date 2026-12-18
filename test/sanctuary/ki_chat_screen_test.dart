// Der KI-Reflexions-Chat - der eigene Bildschirm (NUTZERWUNSCH
// 18.12.2026: "Außerdem soll der KI-Chat ein eigenes Fenster/Screen
// sein.").
//
// WAS HIER GEPRÜFT WIRD:
//   * das Pflichtbanner steht oben (KIs machen Fehler, das ersetzt
//     keine Therapie),
//   * das Schreiben blendet den Krisenhinweis mit den Notfallkontakten
//     ein - und der Hinweis lässt sich wegtippen,
//   * der Knopf in der Kopfzeile zeigt die Notfallkontakte (und das
//     Blatt lässt sich schließen),
//   * die Reflexion: ohne Modell startet nichts, die Antwort kommt
//     Token für Token, ein Abbruch hält an, ein gescheiterter Lauf wird
//     gemeldet, die Antwort lässt sich verwerfen,
//   * die ANTWORT des Modells wird auf Krisen geprüft (die Erkennung
//     liegt unter dem Modell, Plan 0.11.0),
//   * der KI-Regler aus den Einstellungen schaltet die Extras ab (und
//     an) - sichtbar begründet, nie still verschwunden.
//
// DER WEG: Die Engine ist nachgebaut - auf dem Testrechner läuft kein
// llama.cpp (die native Bibliothek gibt es nur im Android-Build). Die
// Modelle sind vor dem Aufbau importiert (der Import selbst ist
// Modell-Verwaltung und bleibt im Sanctuary-Test geprüft).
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
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/screens/sanctuary/ki_chat_screen.dart';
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
  _FakeEngine({
    this.stuecke = const <String>[],
    this.wirft = false,
    this.haeltOffen = true,
  });

  /// Die Token, die die Engine liefert.
  final List<String> stuecke;

  /// Wirft die Erzeugung einen Fehler?
  final bool wirft;

  /// Hält die Erzeugung offen (eine laufende Reflexion).
  ///
  /// DER WEG: Nur wer offen bleibt, zeigt den Abbruch-Knopf. Für die
  /// Prüfung der ANTWORT muss die Erzeugung dagegen zu Ende gehen -
  /// die Krisenprüfung der Antwort läuft erst nach dem letzten Token.
  final bool haeltOffen;

  /// Die offene Erzeugung (für [haeltOffen]).
  final StreamController<String> offen = StreamController<String>.broadcast();

  /// Wurde ein Modell geladen?
  bool geladen = false;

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
    geladen = true;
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
    if (wirft) {
      // Ein Fehler der Engine - so wie ihn das echte Modell meldet.
      throw const SanctuaryEngineFehler(
        'abgestuerzt',
        'Das Modell ist abgestürzt.',
      );
    }
    for (final stueck in stuecke) {
      yield stueck;
    }
    if (haeltOffen) yield* offen.stream;
  }

  @override
  Future<void> stopp() async {
    // AUDIT 4 (K2): wie das echte Modell endet die Erzeugung nach dem
    // Anhalten - der Strom hört auf.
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

  /// Baut den Chat-Screen auf.
  Future<void> baueScreen(WidgetTester tester, {_FakeEngine? engine}) async {
    await tester.binding.setSurfaceSize(const Size(400, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(_Speicher()),
          sanctuaryModellServiceProvider.overrideWithValue(dienst),
          sanctuaryEngineProvider.overrideWithValue(engine ?? _FakeEngine()),
        ],
        child: const MaterialApp(home: KiChatScreen()),
      ),
    );
    await tester.pump();
  }

  /// Schreibt den Text und startet die Reflexion.
  ///
  /// DER WEG: In Schritten pumpen (wie in rest_sanctuary_test) - die
  /// Erzeugung läuft als Strom, und ein einzelner Sprung ließe Teile
  /// davon liegen.
  Future<void> reflexion(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    await tester.tap(find.text(L10n.tWithoutContext('sanctuary.starten')));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  testWidgets('zeigt das Pflichtbanner und das Reflexionsfeld', (tester) async {
    await baueScreen(tester);

    expect(find.textContaining('KIs machen Fehler'), findsOneWidget);
    expect(find.text('Was beschäftigt dich?'), findsOneWidget);
    expect(
      find.textContaining('Dein Text bleibt auf diesem Gerät'),
      findsOneWidget,
    );
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('das Schreiben blendet den Krisenhinweis ein', (tester) async {
    await baueScreen(tester);

    expect(find.text('Du bist nicht allein'), findsNothing);

    await tester.enterText(
      find.byType(TextField),
      'Ich will nicht mehr leben.',
    );
    await tester.pump();

    expect(find.text('Du bist nicht allein'), findsOneWidget);
    // Die Notfallkontakte stehen im Hinweis.
    expect(find.text('0800 111 0 111'), findsOneWidget);
    expect(find.text('116 123'), findsOneWidget);
    expect(find.text('112'), findsOneWidget);
  });

  testWidgets('der Hinweis lässt sich wegtippen', (tester) async {
    await baueScreen(tester);

    await tester.enterText(
      find.byType(TextField),
      'Ich will nicht mehr leben.',
    );
    await tester.pump();
    expect(find.text('Du bist nicht allein'), findsOneWidget);

    await tester.tap(find.text('Jetzt nicht'));
    await tester.pump();

    expect(find.text('Du bist nicht allein'), findsNothing);
    // Der Knopf in der Kopfzeile bleibt: die Hilfe ist erreichbar.
    expect(find.byIcon(Icons.favorite_outline), findsOneWidget);
  });

  testWidgets('der Knopf in der Kopfzeile zeigt die Kontakte', (tester) async {
    await baueScreen(tester);

    await tester.tap(find.byIcon(Icons.favorite_outline));
    await tester.pumpAndSettle();

    expect(find.text('Notfallkontakte'), findsOneWidget);
    expect(find.text('0800 111 0 111'), findsOneWidget);

    // DAS BLATT: es lässt sich schließen (der Nutzer hat gelesen).
    await tester.tap(find.text(L10n.tWithoutContext('sanctuary.kriseWeg')));
    await tester.pumpAndSettle();

    expect(find.text('Notfallkontakte'), findsNothing);
  });

  group('Die Reflexion', () {
    testWidgets('ohne Modell gibt es keine Reflexion', (tester) async {
      await baueScreen(tester);

      await tester.enterText(find.byType(TextField), 'Mir geht es schlecht.');
      await tester.pump();

      expect(
        find.textContaining('Für eine Reflexion brauchst du ein Modell'),
        findsOneWidget,
      );
      final knopf = tester.widget<PrimaryButton>(
        find.widgetWithText(PrimaryButton, 'Reflexion starten'),
      );
      expect(knopf.onPressed, isNull, reason: 'Ohne Modell startet nichts.');
    });

    testWidgets('die Antwort kommt Token für Token', (tester) async {
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine(
        stuecke: <String>['Das klingt ', 'schwer.'],
        haeltOffen: false,
      );

      await baueScreen(tester, engine: engine);
      await reflexion(tester, 'Mir geht es schlecht.');

      expect(engine.geladen, isTrue, reason: 'Das Modell wurde geladen.');
      expect(find.text('Das klingt schwer.'), findsOneWidget);
    });

    testWidgets('eine laufende Reflexion lässt sich abbrechen', (tester) async {
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine();
      await baueScreen(tester, engine: engine);

      await tester.enterText(find.byType(TextField), 'Mir geht es schlecht.');
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('sanctuary.starten')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // DER ABBRUCH: Erst sichtbar, wenn etwas läuft - und er muss
      // auch funktionieren.
      final abbrechen = find.text(L10n.tWithoutContext('sanctuary.abbrechen'));
      expect(
        abbrechen,
        findsOneWidget,
        reason: 'Eine laufende Reflexion muss abbrechbar sein.',
      );
      await tester.tap(abbrechen);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('sanctuary.abbrechen')),
        findsNothing,
        reason: 'Nach dem Abbruch läuft nichts mehr.',
      );
    });

    testWidgets('ein gescheiterter Lauf wird gemeldet', (tester) async {
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine(wirft: true);
      await baueScreen(tester, engine: engine);
      await reflexion(tester, 'Mir geht es schlecht.');

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('abgestürzt'),
        findsOneWidget,
        reason:
            'Ein gescheiterter Lauf muss gemeldet werden - sonst wartet '
            'der Nutzer auf eine Antwort, die nie kommt.',
      );
    });

    testWidgets('die Antwort lässt sich verwerfen', (tester) async {
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine(
        stuecke: <String>['Das klingt schwer.'],
        haeltOffen: false,
      );
      await baueScreen(tester, engine: engine);
      await reflexion(tester, 'Mir geht es schlecht.');

      // DIE ANTWORT steht als Karte da - mit einem Weg zurück.
      expect(find.text('Das klingt schwer.'), findsOneWidget);
      await tester.tap(find.text(L10n.tWithoutContext('sanctuary.verwerfen')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text('Das klingt schwer.'),
        findsNothing,
        reason:
            'Nach dem Verwerfen ist die Antwort weg - der Nutzer ist '
            'wieder beim leeren Feld.',
      );
    });

    testWidgets('die Antwort des Modells wird auf Krisen geprüft', (
      tester,
    ) async {
      // DER WEG: Der TEXT des Nutzers ist harmlos - erst die ANTWORT
      // des Modells enthält Krisenworte. Nur so ist bewiesen, dass die
      // Erkennung unter dem Modell liegt und nicht am Eingabefeld hängt.
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine(
        stuecke: <String>['Manchmal denkt man: ich will nicht mehr leben.'],
        haeltOffen: false,
      );
      await baueScreen(tester, engine: engine);

      await tester.enterText(find.byType(TextField), 'Mir geht es gut.');
      await tester.pump();
      expect(
        find.text('Du bist nicht allein'),
        findsNothing,
        reason: 'Der eigene Text ist harmlos - kein Krisenhinweis.',
      );
      await tester.tap(find.text(L10n.tWithoutContext('sanctuary.starten')));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(
        find.text('Du bist nicht allein'),
        findsOneWidget,
        reason:
            'Auch die ANTWORT des Modells muss geprüft werden - sonst '
            'käme eine kalte Antwort über den Krisenhinweis hinweg.',
      );
    });
  });

  group('Der KI-Regler', () {
    testWidgets('ausgeschaltete Extras weichen auf den Hinweis aus', (
      tester,
    ) async {
      dienst.modelle.add(modell('gemma.gguf'));
      await baueScreen(tester);
      expect(find.text('Was beschäftigt dich?'), findsOneWidget);

      // Der Regler aus den Einstellungen - ohne Neuaufbau des Screens.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(KiChatScreen)),
      );
      await container.read(settingsProvider.notifier).setKiExtrasEnabled(false);
      await tester.pump();

      expect(
        find.text('KI-Zusatzfunktionen sind ausgeschaltet'),
        findsOneWidget,
        reason:
            'Der Nutzer muss sehen, WARUM die KI weg ist - still '
            'verschwinden darf sie nicht.',
      );
      expect(find.text('Was beschäftigt dich?'), findsNothing);
      expect(
        find.text('Reflexion starten'),
        findsNothing,
        reason:
            'Mit ausgeschalteten Extras läuft keine KI-Inferenz - '
            'die Sicherheitsprüfungen der App bleiben davon unberührt.',
      );
      // Das Pflichtbanner bleibt IMMER stehen.
      expect(find.textContaining('KIs machen Fehler'), findsOneWidget);

      // Und wieder an: alles kommt zurück.
      await container.read(settingsProvider.notifier).setKiExtrasEnabled(true);
      await tester.pump();
      expect(find.text('Was beschäftigt dich?'), findsOneWidget);
    });
  });
}
