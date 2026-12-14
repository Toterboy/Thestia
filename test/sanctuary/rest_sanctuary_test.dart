// Die übrigen Wege des Sanctuary (Importfehler, Antwort, Abbruch).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/sanctuary/sanctuary_screen.dart offene Zeilen - die
// Wege rund um die Reflexion: die Dateiauswahl des Geräts, die
// Importfehler mit ihren Gründen, die Krisenprüfung der MODELL-Antwort,
// der Abbruch einer laufenden Reflexion, ein gescheiterter Lauf und
// die Wahl zwischen mehreren Modellen.
//
// DER GRUND: Der Sanctuary ist der stille Raum der App - hier tippt
// jemand, dem es nicht gut geht. Scheitert die Reflexion still,
// wartet der Nutzer auf eine Antwort, die nie kommt. Und wird die
// Antwort des Modells NICHT auf Krisen geprüft, käme eine kalte
// Antwort über den Krisenhinweis hinweg - die Erkennung muss unter
// dem Modell liegen (Plan 0.11.0).
//
// WAS HIER GEPRÜFT WIRD:
//   * die Dateiauswahl des Geräts liefert den Pfad der gewählten
//     Datei (und bricht sauber ab),
//   * die Importfehler werden mit ihrem Grund benannt (zu klein,
//     zu groß, Kopieren fehlgeschlagen),
//   * die Antwort des Modells wird auf Krisen geprüft,
//   * eine laufende Reflexion lässt sich abbrechen,
//   * ein gescheiterter Lauf wird gemeldet,
//   * zwischen mehreren Modellen lässt sich wählen,
//   * ein fremdes Modell wird als ungeprüft gekennzeichnet,
//   * das Hilfeblatt lässt sich schließen.
//
// OHNE SCROLLEN: Die Fläche ist hoch gewählt, damit alles sichtbar
// bleibt - die Liste baut nur das, was im Bild ist, und ein
// Wegscrollen würde die gerade geprüften Teile aus dem Baum nehmen.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// Die Dateiauswahl-Schnittstelle kommt als Transitivum über
// file_selector - der Test braucht nur ihre Typen.
// ignore_for_file: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/screens/sanctuary/sanctuary_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/storage/local_storage.dart';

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

/// Die Dateiauswahl als Ersatz: liefert einen festen Pfad oder bricht ab.
class _FakeDateiWaehler extends FileSelectorPlatform {
  _FakeDateiWaehler({this.dateiPfad});

  /// Der Pfad der gewählten Datei (null = der Nutzer bricht ab).
  final String? dateiPfad;

  /// Die gefragten Dateitypen (zur Kontrolle).
  final List<String> gefragteTypen = <String>[];

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    for (final gruppe in acceptedTypeGroups ?? const <XTypeGroup>[]) {
      gefragteTypen.addAll(gruppe.extensions ?? const <String>[]);
    }
    final pfad = dateiPfad;
    return pfad == null ? null : XFile(pfad);
  }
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

  /// Hält die Erzeugung offen (eine laufende Reflexion)?
  ///
  /// Der WEG: Nur wer offen bleibt, zeigt den Abbruch-Knopf. Für die
  /// Prüfung der ANTWORT muss die Erzeugung dagegen zu Ende gehen -
  /// die Prüfung läuft erst nach dem letzten Token.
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
  bool get verfuegbar => true;

  @override
  Future<void> laden(
    String pfad, {
    required int threads,
    required int kontext,
    int? groesseBytes,
  }) async {
    geladenePfade.add(pfad);
  }

  @override
  Stream<String> erzeuge(
    String systemPrompt,
    String nutzertext, {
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

  /// Baut den Screen auf (mit einer nachgebauten Dateiauswahl).
  Future<void> baueScreen(
    WidgetTester tester, {
    Future<String?> Function()? waehler,
    _FakeEngine? engine,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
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
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Lässt die Meldung (SnackBar) verschwinden.
  ///
  /// DER WEG: In Schritten pumpen - der Ausblend-Timer der Meldung
  /// startet erst nach ihrem Einblend-Frame, ein einzelner Sprung über
  /// die ganze Wartezeit ließe sie stehen.
  Future<void> meldungWeg(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await tester.pump();
  }

  /// Scrollt zurück an den Anfang der Liste.
  ///
  /// DER WEG: Die Liste baut nur, was im Bild ist - nach dem Scrollen
  /// zum Import-Knopf sind die Teile oben aus dem Baum. Ohne diesen
  /// Weg zurück findet der Test das Eingabefeld und den Start-Knopf
  /// nicht mehr.
  Future<void> nachOben(WidgetTester tester) async {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 4000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Scrollt bis zum Ende der Liste (für die Fuß-Bereiche).
  ///
  /// DER WEG: In Schritten ziehen - ein einzelner Riesenzug bleibt am
  /// Rand hängen (Gummiband). Erst unten angekommen ist geprüft, dass
  /// etwas WIRKLICH fehlt und nicht bloß nicht gebaut wurde.
  Future<void> ganzNachUnten(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
      await tester.pump();
    }
  }

  /// Tippt den Import-Knopf und wartet auf die Meldung.
  Future<void> importTippen(WidgetTester tester) async {
    final knopf = find.text(
      L10n.tWithoutContext('sanctuary.modellImportieren'),
    );
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Schreibt den Text, importiert ein Modell und startet die Reflexion.
  Future<void> reflexion(WidgetTester tester, String text) async {
    await importTippen(tester);
    await meldungWeg(tester);
    await nachOben(tester);

    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    final knopf = find.text(L10n.tWithoutContext('sanctuary.starten'));
    await tester.tap(knopf);
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  group('Die Dateiauswahl des Geräts', () {
    testWidgets('liefert den Pfad der gewählten Datei', (tester) async {
      final waehler = _FakeDateiWaehler(
        dateiPfad: '/geraet/Downloads/gemma.gguf',
      );
      FileSelectorPlatform.instance = waehler;

      final pfad = await standardDateiWaehler();

      expect(pfad, '/geraet/Downloads/gemma.gguf');
      expect(
        waehler.gefragteTypen,
        contains('gguf'),
        reason:
            'Gefragt wird nur nach GGUF-Dateien - alles andere ist '
            'kein Modell.',
      );
    });

    testWidgets('beim Abbruch kommt kein Pfad zurück', (tester) async {
      FileSelectorPlatform.instance = _FakeDateiWaehler();

      final pfad = await standardDateiWaehler();

      expect(pfad, isNull, reason: 'Der Abbruch ist kein Fehler.');
    });
  });

  group('Die Importfehler', () {
    testWidgets('werden mit ihrem Grund benannt', (tester) async {
      await baueScreen(tester, waehler: () async => '/geraet/Downloads/m.gguf');

      // DER WEG: Drei Fehler, drei Gründe - jeder wird ausgesprochen,
      // damit der Nutzer weiß, was er tun kann.
      final faelle = <(SanctuaryImportFehler, String)>[
        (
          SanctuaryImportFehler.zuKlein,
          L10n.tWithoutContext('sanctuary.importFehler.zu_klein'),
        ),
        (
          SanctuaryImportFehler.zuGross,
          L10n.tWithoutContext('sanctuary.importFehler.zu_gross'),
        ),
        (
          SanctuaryImportFehler.kopierenFehlgeschlagen,
          L10n.tWithoutContext('sanctuary.importFehler.kopieren_fehlt'),
        ),
      ];
      for (final (fehler, text) in faelle) {
        dienst.ergebnis = SanctuaryImportErgebnis.fehler(fehler);
        await importTippen(tester);

        expect(
          find.textContaining(text),
          findsOneWidget,
          reason:
              'Der Grund "$text" muss dastehen - nicht nur "fehlgeschlagen".',
        );
        await meldungWeg(tester);
      }
    });
  });

  group('Die Reflexion', () {
    testWidgets('die Antwort des Modells wird auf Krisen geprüft', (
      tester,
    ) async {
      // DER WEG: Der TEXT des Nutzers ist harmlos - erst die ANTWORT
      // des Modells enthält Krisenworte. Nur so ist bewiesen, dass die
      // Erkennung unter dem Modell liegt und nicht am Eingabefeld hängt.
      final engine = _FakeEngine(
        stuecke: <String>['Manchmal denkt man: ich will nicht mehr leben.'],
        haeltOffen: false,
      );
      await baueScreen(
        tester,
        waehler: () async => '/geraet/Downloads/gemma.gguf',
        engine: engine,
      );
      dienst.ergebnis = SanctuaryImportErgebnis.erfolg(modell('gemma.gguf'));

      await importTippen(tester);
      await meldungWeg(tester);
      await nachOben(tester);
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

    testWidgets('eine laufende Reflexion lässt sich abbrechen', (tester) async {
      final engine = _FakeEngine();
      await baueScreen(
        tester,
        waehler: () async => '/geraet/Downloads/gemma.gguf',
        engine: engine,
      );
      dienst.ergebnis = SanctuaryImportErgebnis.erfolg(modell('gemma.gguf'));
      await importTippen(tester);
      await meldungWeg(tester);
      await nachOben(tester);

      await tester.enterText(find.byType(TextField), 'Mir geht es schlecht.');
      await tester.pump();
      final starten = find.text(L10n.tWithoutContext('sanctuary.starten'));
      await tester.tap(starten);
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
      final engine = _FakeEngine(wirft: true);
      await baueScreen(
        tester,
        waehler: () async => '/geraet/Downloads/gemma.gguf',
        engine: engine,
      );
      dienst.ergebnis = SanctuaryImportErgebnis.erfolg(modell('gemma.gguf'));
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

    testWidgets('die Antwort lässt sich verwefen', (tester) async {
      final engine = _FakeEngine(
        stuecke: <String>['Das klingt schwer.'],
        haeltOffen: false,
      );
      await baueScreen(
        tester,
        waehler: () async => '/geraet/Downloads/gemma.gguf',
        engine: engine,
      );
      dienst.ergebnis = SanctuaryImportErgebnis.erfolg(modell('gemma.gguf'));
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

    testWidgets('zwischen Modellen lässt sich wählen', (tester) async {
      dienst.modelle
        ..add(modell('eins.gguf'))
        ..add(modell('zwei.gguf'));
      await baueScreen(tester);

      // VOR DER WAHL: Das erste Modell ist ausgewählt (das neueste).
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

    testWidgets('ein fremdes Modell wird als ungeprüft gekennzeichnet', (
      tester,
    ) async {
      dienst.modelle.add(modell('unbekanntes-modell.gguf'));
      await baueScreen(tester);

      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellFremd')),
        findsOneWidget,
        reason: 'Ein Modell ohne Prüfung muss als solches erkennbar sein.',
      );
    });

    testWidgets('ein gelöschtes Modell startet nicht mehr', (tester) async {
      // AUDIT 4 (H2): die Auswahl zeigte nach dem Löschen weiter auf die
      // gelöschte Datei - der Start lief dann gegen einen Pfad ins
      // Nichts und meldete fälschlich "Speicher voll".
      dienst.modelle
        ..add(modell('eins.gguf'))
        ..add(modell('zwei.gguf'));
      final engine = _FakeEngine(haeltOffen: false);
      await baueScreen(tester, engine: engine);

      await tester.tap(find.text('zwei.gguf'));
      await tester.pump();

      // DAS LÖSCHEN der ausgewählten Datei (der Mülleimer der zweiten
      // Karte).
      await tester.tap(find.byIcon(Icons.delete_outline).at(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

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

      // UND DER START lädt genau dieses - nicht die gelöschte Datei.
      await tester.enterText(find.byType(TextField), 'Mir geht es schlecht.');
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('sanctuary.starten')));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(engine.geladenePfade, <String>['/geraet/sanctuary/eins.gguf']);
    });

    testWidgets('ohne Modell steht der "noch kein Modell"-Hinweis', (
      tester,
    ) async {
      // AUDIT 4 (M7): der Hinweis ("Die Antworten kommen, sobald auf
      // diesem Gerät ein Modell läuft") stand IMMER da - auch direkt
      // unter einer fertigen Antwort.
      await baueScreen(tester);
      await tester.scrollUntilVisible(
        find.text(L10n.tWithoutContext('sanctuary.inferenzOffen')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(
        find.text(L10n.tWithoutContext('sanctuary.inferenzOffen')),
        findsOneWidget,
        reason: 'Ohne Modell ist der Hinweis wichtig.',
      );
    });

    testWidgets('mit Modell verschwindet der Hinweis', (tester) async {
      // AUDIT 4 (M7): mit einem Modell ist der Hinweis falsch - er
      // erzählt von einem Zustand, der nicht mehr besteht. Geprüft
      // wird unten angekommen - damit die träge Liste ihn nicht bloß
      // nicht gebaut hat, obwohl er da wäre.
      dienst.modelle.add(modell('eins.gguf'));
      await baueScreen(tester);
      await ganzNachUnten(tester);
      expect(
        find.text(L10n.tWithoutContext('sanctuary.inferenzOffen')),
        findsNothing,
        reason: 'Der Hinweis gilt nur, solange kein Modell importiert ist.',
      );
    });

    testWidgets('beim Verlassen des Screens gibt das Modell frei', (
      tester,
    ) async {
      // AUDIT 4 (H1): ein geladenes Modell belegt 1-3 GB RAM - es blieb
      // sonst für die Lebenszeit der App im Speicher.
      final engine = _FakeEngine(stuecke: <String>['ok'], haeltOffen: false);
      dienst.ergebnis = SanctuaryImportErgebnis.erfolg(modell('gemma.gguf'));
      await baueScreen(
        tester,
        waehler: () async => '/geraet/Downloads/gemma.gguf',
        engine: engine,
      );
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
  });

  group('Das Hilfeblatt', () {
    testWidgets('lässt sich schließen', (tester) async {
      await baueScreen(tester);

      await tester.tap(find.byIcon(Icons.favorite_outline));
      await tester.pumpAndSettle();
      expect(
        find.text(L10n.tWithoutContext('sanctuary.kriseKontakte')),
        findsOneWidget,
      );

      // DER KNOPF IM BLATT: Er schließt das Blatt (die Notfallkontakte
      // sind gelesen - der Nutzer will zurück).
      final weg = find.text(L10n.tWithoutContext('sanctuary.kriseWeg'));
      await tester.ensureVisible(weg);
      await tester.pump();
      await tester.tap(weg);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('sanctuary.kriseKontakte')),
        findsNothing,
        reason: 'Das Blatt muss sich schließen lassen.',
      );
    });
  });
}
