// Die übrigen Wege des Sanctuary (Dateiauswahl, Importfehler, fremde
// Modelle).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/sanctuary/sanctuary_screen.dart offene Zeilen - die
// Wege rund um den Import und die Anzeige.
//
// NUTZERWUNSCH (18.12.2026): "Außerdem soll der KI-Chat ein eigenes
// Fenster/Screen sein." Die Wege rund um die REFLEXION (Antwort,
// Abbruch, Modellwahl, Verwerfen, Freigabe beim Verlassen) sind
// deshalb in die Tests des eigenen Chat-Screens umgezogen:
// test/sanctuary/ki_chat_screen_test.dart und
// test/sanctuary/ki_chat_modell_test.dart. Hier bleibt die
// Modell-Verwaltung.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Dateiauswahl des Geräts liefert den Pfad der gewählten
//     Datei (und bricht sauber ab),
//   * die Importfehler werden mit ihrem Grund benannt (zu klein,
//     zu groß, Kopieren fehlgeschlagen),
//   * ein fremdes Modell wird als ungeprüft gekennzeichnet,
//   * der "noch kein Modell"-Hinweis gilt nur, solange keines da ist
//     (Audit 4, M7).
//
// OHNE SCROLLEN: Die Fläche ist hoch gewählt, damit alles sichtbar
// bleibt - die Liste baut nur das, was im Bild ist, und ein
// Wegscrollen würde die gerade geprüften Teile aus dem Baum nehmen.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// Die Dateiauswahl-Schnittstelle kommt als Transitivum über
// file_selector - der Test braucht nur ihre Typen.
// ignore_for_file: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/screens/sanctuary/sanctuary_screen.dart';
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
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(_Speicher()),
          sanctuaryModellServiceProvider.overrideWithValue(dienst),
        ],
        child: MaterialApp(home: SanctuaryScreen(dateiWaehler: waehler)),
      ),
    );
    await tester.pump();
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

  /// Tippt den Import-Knopf und wartet auf die Meldung.
  ///
  /// DER WEG (REDESIGN 20.12.2026): solange kein Modell importiert
  /// ist, tragen die Vorschlag-Karten den Weg zum Import (Schritt 3
  /// "Importieren") - der Knopf "Modell importieren" steht erst, wenn
  /// schon Modelle da sind.
  Future<void> importTippen(WidgetTester tester) async {
    final knopf = find
        .text(L10n.tWithoutContext('sanctuary.schrittImportieren'))
        .first;
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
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

  group('Die Modelle', () {
    testWidgets('ein fremdes Modell wird als Fremdmodell eingeordnet', (
      tester,
    ) async {
      dienst.modelle.add(modell('unbekanntes-modell.gguf'));
      await baueScreen(tester);

      // NUTZERWUNSCH (21.12.2026, I.4): "Die Einzelkarte darf
      // 'Fremdmodell' als Einordnung behalten, aber der Haftungssatz
      // muss als ALLGEMEINER Hinweis erscheinen (und nicht so tun, als
      // wäre Gemma geprüft)." Die Karte ordnet ein - der Hinweis zur
      // Prüfung gilt für ALLE Modelle.
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellFremdEinordnung')),
        findsOneWidget,
        reason: 'Ein Modell ohne Eintrag muss als Fremdmodell erkennbar sein.',
      );
      // Der alte Haftungssatz steht NICHT mehr auf der Einzelkarte.
      expect(
        find.text(L10n.tWithoutContext('sanctuary.modellFremd')),
        findsNothing,
        reason:
            'Die Haftungs-Aussage gilt für alle Modelle - sie darf die '
            'Einzelkarte nicht so tun lassen, als wären die Vorschläge '
            'geprüft.',
      );
      // Und der ALLGEMEINE Hinweis ist da.
      await tester.scrollUntilVisible(
        find.textContaining('Vorschläge sind Beispiele'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(
        find.text(L10n.tWithoutContext('sanctuary.vorschlaegeHaftung')),
        findsOneWidget,
        reason: 'Der Haftungssatz muss über dem ganzen Bereich stehen.',
      );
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
  });
}
