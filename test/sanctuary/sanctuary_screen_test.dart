// Der Bildschirm des Sanctuary (Plan 0.11.0).
//
// WAS HIER GEPRÜFT WIRD:
//   * das Pflichtbanner steht oben (KIs machen Fehler, das ersetzt keine
//     Therapie),
//   * der Katalog nennt die empfohlenen Modelle mit ihren Angaben,
//   * der Import-Knopf bringt eine selbst gewählte Datei in die App,
//   * die importierten Modelle werden angezeigt und können gelöscht
//     werden,
//   * das Schreiben im Reflexionsfeld blendet den Krisenhinweis mit den
//     Notfallkontakten ein - und der Hinweis lässt sich wegtippen.
//
// DER DIENST IST ERSETZT: Das Kopieren der Datei ist echte Dateiarbeit
// - sie braucht echte Zeit und würde den Bildschirm-Test aufhalten.
// Sie ist im Dienst-Test geprüft (test/sanctuary/sanctuary_modell_test.dart)
// - hier zählt, was der Bildschirm daraus macht.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/widgets/common/buttons.dart';

import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/screens/sanctuary/sanctuary_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/profile/ai_badge.dart';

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
  _FakeEngine({this.stuecke = const <String>[]});

  /// Die Token, die die Engine liefert.
  final List<String> stuecke;

  /// Wurde ein Modell geladen?
  bool geladen = false;

  /// Wurde die Erzeugung angehalten? (Audit 4, K2)
  bool gestoppt = false;

  /// Wurde das Modell wieder freigegeben? (Audit 4, H1)
  bool freigegeben = false;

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
  }

  @override
  Stream<String> erzeuge(
    String systemPrompt,
    String nutzertext, {
    int maxTokens = 384,
    double temperatur = 0.7,
  }) async* {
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

/// Der Dienst-Ersatz (ohne echte Dateiarbeit).
class _FakeDienst extends SanctuaryModellService {
  /// Das Ergebnis des nächsten Imports.
  SanctuaryImportErgebnis? ergebnis;

  /// Die Modelle, die der Bildschirm sehen soll.
  final List<SanctuaryModell> modelle = <SanctuaryModell>[];

  @override
  Future<List<SanctuaryModell>> importierteModelle() async =>
      List<SanctuaryModell>.from(modelle);

  @override
  Future<SanctuaryImportErgebnis> importieren(String pfad) async {
    final ergebnis = this.ergebnis;
    if (ergebnis == null) {
      return const SanctuaryImportErgebnis.fehler(
        SanctuaryImportFehler.dateiFehlt,
      );
    }
    if (ergebnis.ok) modelle.add(ergebnis.modell!);
    return ergebnis;
  }

  @override
  Future<void> loeschen(String pfad) async {
    modelle.removeWhere((m) => m.pfad == pfad);
  }
}

/// Ein importiertes Modell (für die Anzeige).
SanctuaryModell _modell(String name) => SanctuaryModell(
  pfad: '/geraet/sanctuary/$name',
  groesseBytes: 2048 * 1024,
  importiertAm: DateTime(2026, 11, 28),
);

void main() {
  late _FakeDienst dienst;

  setUp(() {
    dienst = _FakeDienst();
  });

  /// Baut den Screen auf (mit einer nachgebauten Dateiauswahl).
  Future<void> baueScreen(
    WidgetTester tester, {
    Future<String?> Function()? waehler,
    _FakeEngine? engine,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(_Speicher()),
          sanctuaryModellServiceProvider.overrideWithValue(dienst),
          sanctuaryEngineProvider.overrideWithValue(engine ?? _FakeEngine()),
        ],
        child: MaterialApp(home: SanctuaryScreen(dateiWaehler: waehler)),
      ),
    );
    await tester.pump();
  }

  /// Scrollt bis zum Ziel (der Katalog liegt weit unten).
  ///
  /// DER WEG: Das erste Scrollable ist die Liste (das Textfeld hat ein
  /// eigenes - das kommt später im Baum).
  Future<void> scrolleZu(WidgetTester tester, Finder ziel) async {
    await tester.scrollUntilVisible(
      ziel,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
  }

  /// Lässt die Meldung (SnackBar) verschwinden (ihr Timer würde sonst
  /// noch laufen, wenn der Test endet).
  Future<void> meldungWeg(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
  }

  testWidgets('zeigt das Pflichtbanner und den Katalog', (tester) async {
    await baueScreen(tester);

    expect(find.textContaining('KIs machen Fehler'), findsOneWidget);
    expect(find.text('Was beschäftigt dich?'), findsOneWidget);

    // Der Katalog nennt die Modelle mit ihren Angaben.
    await scrolleZu(tester, find.text('Empfohlene Modelle'));
    expect(find.text('Empfohlene Modelle'), findsOneWidget);
    // Die App lädt nichts selbst - das steht dabei.
    expect(find.textContaining('Die App lädt nichts herunter'), findsOneWidget);

    await scrolleZu(tester, find.text('Gemma 4 E2B'));
    expect(find.text('Gemma 4 E2B'), findsOneWidget);
    expect(find.text('Herkunft: Google (Hugging Face)'), findsWidgets);
    expect(find.text('RAM: 1500 MB'), findsOneWidget);
  });

  testWidgets('importiert eine selbst gewählte Datei', (tester) async {
    dienst.ergebnis = SanctuaryImportErgebnis.erfolg(
      _modell('gemma4e2b-q4.gguf'),
    );
    var aufrufe = 0;

    await baueScreen(
      tester,
      waehler: () async {
        aufrufe++;
        return '/geraet/Downloads/gemma4e2b-q4.gguf';
      },
    );

    expect(find.text('Noch kein Modell importiert.'), findsOneWidget);

    await tester.tap(find.text('Modell importieren'));
    await tester.pump();

    expect(aufrufe, 1, reason: 'Die Datei wird genau einmal gewählt.');
    await scrolleZu(tester, find.text('gemma4e2b-q4.gguf'));
    expect(find.text('gemma4e2b-q4.gguf'), findsOneWidget);
    expect(find.text('Noch kein Modell importiert.'), findsNothing);
    // Das Modell passt zu einer Empfehlung - das steht dabei.
    expect(find.text('Passt zu Gemma 4 E2B'), findsOneWidget);
    await meldungWeg(tester);
  });

  testWidgets('meldet einen abgewiesenen Import', (tester) async {
    dienst.ergebnis = const SanctuaryImportErgebnis.fehler(
      SanctuaryImportFehler.keinGguf,
    );

    await baueScreen(tester, waehler: () async => '/geraet/Downloads/bild.png');

    await tester.tap(find.text('Modell importieren'));
    await tester.pump();

    expect(
      find.textContaining('Das ist keine GGUF-Datei'),
      findsOneWidget,
      reason: 'Der Grund steht im Hinweis - nicht nur ein Fehlercode.',
    );
    await meldungWeg(tester);
  });

  testWidgets('ein importiertes Modell lässt sich löschen', (tester) async {
    dienst.ergebnis = SanctuaryImportErgebnis.erfolg(
      _modell('gemma4e2b-q4.gguf'),
    );

    await baueScreen(
      tester,
      waehler: () async => '/geraet/Downloads/gemma4e2b-q4.gguf',
    );
    await tester.tap(find.text('Modell importieren'));
    await tester.pump();
    await scrolleZu(tester, find.text('gemma4e2b-q4.gguf'));
    expect(find.text('gemma4e2b-q4.gguf'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();

    expect(find.text('gemma4e2b-q4.gguf'), findsNothing);
    expect(find.text('Noch kein Modell importiert.'), findsOneWidget);
    await meldungWeg(tester);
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
    await scrolleZu(tester, find.text('0800 111 0 111'));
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

    await scrolleZu(tester, find.text('Jetzt nicht'));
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
  });

  group('Die Reflexion', () {
    testWidgets('ohne Modell gibt es keine Reflexion', (tester) async {
      await baueScreen(tester);

      await tester.enterText(find.byType(TextField), 'Mir geht es schlecht.');
      await tester.pump();

      await scrolleZu(
        tester,
        find.textContaining('Für eine Reflexion brauchst du ein Modell'),
      );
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
      dienst.ergebnis = SanctuaryImportErgebnis.erfolg(
        _modell('gemma4e2b-q4.gguf'),
      );
      final engine = _FakeEngine(stuecke: <String>['Das klingt ', 'schwer.']);

      await baueScreen(
        tester,
        waehler: () async => '/geraet/Downloads/gemma4e2b-q4.gguf',
        engine: engine,
      );
      await tester.tap(find.text('Modell importieren'));
      await tester.pump();
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'Mir geht es schlecht.');
      await tester.pump();

      await tester.ensureVisible(find.text('Reflexion starten'));
      await tester.pump();
      await tester.tap(find.text('Reflexion starten'));
      await tester.pumpAndSettle();

      expect(engine.geladen, isTrue, reason: 'Das Modell wurde geladen.');
      expect(find.text('Das klingt schwer.'), findsOneWidget);
      await meldungWeg(tester);
    });
  });

  group('Die KI-Kennzeichnung und der KI-Regler', () {
    testWidgets('der Sanctuary trägt die KI-Kennzeichnung', (tester) async {
      await baueScreen(tester);

      expect(
        find.byType(AiBadge),
        findsWidgets,
        reason:
            'Alles, was KI ist, trägt das Badge - die Reflexion, die '
            'Modelle und der Katalog. Auch die lokalen Modelle sind '
            'KI und müssen gekennzeichnet sein.',
      );

      // Und die Kennzeichnung sagt auch, WO die KI läuft: hier
      // überall auf dem Gerät.
      await scrolleZu(tester, find.text('Deine Modelle'));
      expect(find.text('On-Device-KI'), findsWidgets);
    });

    testWidgets('ausgeschaltete Extras weichen auf den Hinweis aus', (
      tester,
    ) async {
      await baueScreen(tester);
      expect(find.text('Modell importieren'), findsOneWidget);

      // Der Regler aus den Einstellungen - ohne Neuaufbau des Screens.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SanctuaryScreen)),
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
      expect(find.text('Modell importieren'), findsNothing);
      expect(find.text('Was beschäftigt dich?'), findsNothing);
      expect(find.text('Noch kein Modell importiert.'), findsNothing);
      expect(
        find.text('Reflexion starten'),
        findsNothing,
        reason:
            'Mit ausgeschalteten Extras läuft keine KI-Inferenz - '
            'die Sicherheitsprüfungen der App bleiben davon unberührt.',
      );

      // Und wieder an: alles kommt zurück.
      await container.read(settingsProvider.notifier).setKiExtrasEnabled(true);
      await tester.pump();
      expect(find.text('Was beschäftigt dich?'), findsOneWidget);
      expect(find.text('Modell importieren'), findsOneWidget);
      await meldungWeg(tester);
    });
  });
}
