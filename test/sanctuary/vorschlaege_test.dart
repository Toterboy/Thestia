// Die vorgeschlagenen Modelle: prominent im Einstieg, ruhig auf dem
// eigenen Screen, mit dem klaren Weg "Gefällt mir -> herunterladen ->
// importieren" (NUTZERWUNSCH 20.12.2026).
//
// DER NUTZERWUNSCH: "Die Idee ist gut, aber es muss einfacher werden
// für Leute, die nicht im Thema sind." Und: "'Deine Modelle': solange
// KEIN Modell importiert ist, erscheinen die VORSCHLÄGE direkt dort
// (prominent, zum Entdecken) - mit einem klaren Weg 'Gefällt mir ->
// herunterladen -> importieren' (ein Ziel, wenige Schritte)." Und: "Die
// vorgeschlagenen Modelle bekommen einen EIGENEN Screen
// (zusammengefasster, ruhiger) - von 'Deine Modelle' bzw. dem
// Sanctuary aus erreichbar. Die Modell-Karten sollen Laien erklären
// (kurz, warm, ohne Technik-Kauderwelsch - die heutige Struktur
// 'Name/Kurzbeschreibung/Herkunft/Größe/Lizenz' darf bleiben, aber
// vereinfacht/ruhiger)."
//
// WAS HIER GEPRÜFT WIRD:
//   * bei leerer Modell-Liste stehen die Vorschläge direkt im
//     Sanctuary (prominent, mit den drei Schritten),
//   * der eigene Screen zeigt alle Modelle beider Stufen, ruhig
//     erklärt (Name, Kurzbeschreibung, Herkunft, Größe MIT
//     Quantisierung, Lizenz - ohne RAM-Kauderwelsch),
//   * der Weg "Gefällt mir -> herunterladen -> importieren" ist da und
//     der Import am Ende funktioniert (mit Meldung),
//   * der Screen ist vom Sanctuary aus erreichbar (Knopf "Vorschläge
//     ansehen").
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/screens/sanctuary/sanctuary_screen.dart';
import 'package:thestia/screens/sanctuary/vorschlaege_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_vorschlag_karte.dart';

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

/// Der Dienst-Ersatz: merkt sich den Import.
class _FakeDienst extends SanctuaryModellService {
  _FakeDienst({this.erfolg = false});

  /// Liefert der Import Erfolg?
  final bool erfolg;

  /// Die importierten Pfade.
  final List<String> importiert = <String>[];

  @override
  Future<List<SanctuaryModell>> importierteModelle() async =>
      <SanctuaryModell>[];

  @override
  Future<SanctuaryImportErgebnis> importieren(String pfad) async {
    importiert.add(pfad);
    if (!erfolg) {
      return const SanctuaryImportErgebnis.fehler(
        SanctuaryImportFehler.keinGguf,
      );
    }
    return SanctuaryImportErgebnis.erfolg(
      SanctuaryModell(
        pfad: pfad,
        groesseBytes: 1100 * 1024 * 1024,
        importiertAm: DateTime(2026, 12, 20),
      ),
    );
  }

  @override
  Future<void> loeschen(String pfad) async {}
}

/// Der Test-Weg für die Dateiauswahl (wie in rest_sanctuary_test).
Future<String?> _waehler() async => '/downloads/gemma-4-e2b-it-q4_k_m.gguf';

void main() {
  /// Baut einen der Bildschirme.
  Future<void> baue(
    WidgetTester tester, {
    required Widget screen,
    _FakeDienst? dienst,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(_Speicher()),
          sanctuaryModellServiceProvider.overrideWithValue(
            dienst ?? _FakeDienst(),
          ),
        ],
        child: MaterialApp(home: Scaffold(body: screen)),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  /// Scrollt, bis der Finder sichtbar ist (die Seiten sind lang).
  Future<void> scrolleZu(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 12; i++) {
      if (finder.evaluate().isNotEmpty) {
        await tester.ensureVisible(finder.first);
        await tester.pump();
        return;
      }
      await tester.drag(find.byType(ListView).first, const Offset(0, -400));
      await tester.pump();
    }
  }

  group('Die Vorschläge stehen direkt im Einstieg', () {
    testWidgets('solange kein Modell importiert ist, gibt es die '
        'VorschläGE prominent mit ihrem Weg', (tester) async {
      await baue(tester, screen: const SanctuaryScreen());

      // PROMINENT ZUM ENTDECKEN (NUTZERWUNSCH 20.12.2026): die
      // leichtesten Vorschläge stehen direkt in "Deine Modelle".
      await scrolleZu(tester, find.text('Gemma 4 E2B'));
      expect(find.text('Gemma 4 E2B'), findsOneWidget);
      expect(find.text('Spark-X2.5 1.7B'), findsOneWidget);
      // DER KLARE WEG: Gefällt mir -> herunterladen -> importieren.
      expect(find.text('Gefällt mir'), findsNWidgets(3));
      expect(find.text('Datei herunterladen'), findsNWidgets(3));
      expect(find.text('Importieren'), findsNWidgets(3));
      // UND DER ZUM ENTDECKEN: der eigene Screen ist einen Tipp
      // entfernt.
      expect(find.text('Vorschläge ansehen'), findsOneWidget);
    });

    testWidgets('der Knopf "Vorschläge ansehen" öffnet den eigenen Screen', (
      tester,
    ) async {
      // DER WEG: echte Route (wie in sanctuary_screen_test).
      await tester.binding.setSurfaceSize(const Size(400, 2600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final router = GoRouter(
        initialLocation: '/sanctuary',
        routes: sanctuaryTestRouten(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStorageProvider.overrideWithValue(_Speicher()),
            sanctuaryModellServiceProvider.overrideWithValue(_FakeDienst()),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      await tester.pump();
      await scrolleZu(tester, find.text('Vorschläge ansehen'));
      await tester.tap(find.text('Vorschläge ansehen'));
      await tester.pumpAndSettle();

      expect(find.byType(SanctuaryVorschlaegeScreen), findsOneWidget);
    });
  });

  group('Der eigene Screen der Vorschläge', () {
    testWidgets('erklärt jedes Modell ruhig für Laien', (tester) async {
      await baue(
        tester,
        screen: const SanctuaryVorschlaegeScreen(dateiWaehler: _waehler),
      );

      // BEIDE STUFEN (alle sechs Modelle).
      expect(find.text('Kompakt (für die meisten Geräte)'), findsOneWidget);
      expect(
        find.text('Gründlicher (braucht mehr RAM und Speicher)'),
        findsOneWidget,
      );
      for (final name in <String>[
        'Gemma 4 E2B',
        'Spark-X2.5 1.7B',
        'LFM3-VL-2B',
        'Qwen 3.5 4B',
        'Gemma 4 E4B',
        'Spark-X2.5 4B',
      ]) {
        expect(find.text(name), findsWidgets, reason: name);
      }
      // DIE STRUKTUR BLEIBT (NUTZERWUNSCH 20.12.2026): Name,
      // Kurzbeschreibung, Herkunft, Größe MIT Quantisierung, Lizenz.
      expect(
        find.text('Kompakt und schnell - das Modell für die meisten Geräte.'),
        findsWidgets,
      );
      expect(find.text('Herkunft: Google (Hugging Face)'), findsWidgets);
      // 1100 MB (Q4_K_M) teilen sich zwei Modelle (Gemma 4 E2B und
      // LFM3-VL-2B - beide Dateien rund 1,1 GB).
      expect(find.text('Größe: ca. 1100 MB (Q4_K_M)'), findsNWidgets(2));
      expect(
        find.text('Lizenz: Apache-2.0 (vor dem Download prüfen)'),
        findsWidgets,
      );
      // OHNE TECHNIK-KAUDERWELSCH: keine RAM-Zeile, keine
      // Quantisierungs-Liste.
      expect(find.textContaining('RAM:'), findsNothing);
      expect(find.textContaining('Q5_K_M'), findsNothing);
    });

    testWidgets('der Weg "Gefällt mir -> herunterladen -> importieren" ist da '
        'und der Import wirkt', (tester) async {
      final dienst = _FakeDienst(erfolg: true);
      await baue(
        tester,
        screen: const SanctuaryVorschlaegeScreen(dateiWaehler: _waehler),
        dienst: dienst,
      );

      // DIE DREI SCHRITTE je Karte (ein Ziel, wenige Schritte).
      await scrolleZu(tester, find.text('Gefällt mir'));
      expect(find.text('Gefällt mir'), findsNWidgets(6));
      expect(find.text('Datei herunterladen'), findsNWidgets(6));
      expect(find.text('Importieren'), findsNWidgets(6));

      // SCHRITT 1: "Gefällt mir" merkt sich das Modell (die Karte
      // springt dabei nicht - gemessen in layout_stabilitaet_test).
      // Sichtbar wird das gefüllte Herz.
      expect(find.byIcon(Icons.favorite_outline), findsNWidgets(6));
      await tester.tap(find.text('Gefällt mir').first);
      await tester.pump();
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      // SCHRITT 2: die Erklärung zum Herunterladen (die App lädt nichts
      // selbst).
      expect(
        find.textContaining('Lade die .gguf-Datei selbst herunter'),
        findsWidgets,
      );

      // SCHRITT 3: der Import am Ende - er lädt wirklich (über die
      // Datei-Auswahl des Geräts) und meldet sich.
      await tester.tap(find.text('Importieren').first);
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(dienst.importiert, <String>[
        '/downloads/gemma-4-e2b-it-q4_k_m.gguf',
      ]);
      expect(find.text('Das Modell ist importiert.'), findsOneWidget);
    });
  });

  group('Die ehrlichen Merkmale und die Markierung', () {
    testWidgets('jede Karte sagt ehrlich, was das Modell kann', (tester) async {
      await baue(
        tester,
        screen: const SanctuaryVorschlaegeScreen(dateiWaehler: _waehler),
      );
      await scrolleZu(tester, find.text('Nachdenken: nein'));

      // PUNKT F UND I.3 (NUTZERWUNSCH 21.12.2026): "Info
      // 'unterstützt Nachdenken ja/nein' auf den Vorschlags-Karten"
      // und "die Vorschlags-Karten sollen ehrlich sagen
      // 'Bild-Unterstützung: ja/nein - in der App folgt später'."
      //
      // BELEGT (Recherche 21.12.2026): LFM3-VL-2B denkt nach ("it
      // reasons step by step before it answers") und sieht Bilder
      // (VL = Vision-Language, dazu braucht es die mmproj-Datei);
      // Gemma 4 hat KEINEN Denk-Modus, sieht aber Bilder; Spark-X2.5
      // denkt, ist aber reines Text-Modell; Qwen 3.5 kann beides.
      expect(find.text('Nachdenken: ja'), findsNWidgets(4));
      expect(find.text('Nachdenken: nein'), findsNWidgets(2));
      expect(
        find.text(
          'Bild-Unterstützung: ja - die App kann heute noch keine '
          'Bilder (folgt mit v0.12)',
        ),
        findsNWidgets(4),
      );
      expect(
        find.text('Bild-Unterstützung: nein - nur Text'),
        findsNWidgets(2),
      );

      // UND DIE MMPROJ-LEHRE FLIESST IN DEN KATALOG (Punkt F): die
      // Karte von LFM3-VL-2B nennt die kleine Hilfsdatei, die Bilder
      // später brauchen.
      expect(find.textContaining('mmproj'), findsOneWidget);
    });

    testWidgets('der allgemeine Hinweis gilt für ALLE Modelle', (tester) async {
      await baue(
        tester,
        screen: const SanctuaryVorschlaegeScreen(dateiWaehler: _waehler),
      );
      await scrolleZu(tester, find.textContaining('Vorschläge sind Beispiele'));

      // PUNKT I.4 (NUTZERWUNSCH 21.12.2026): "DIE AUSSAGE GILT FÜR
      // ALLE Modelle (auch Gemma ist ungeprüft!)" - der Haftungssatz
      // steht als allgemeiner Hinweis über dem Bereich.
      expect(
        find.text(
          'Vorschläge sind Beispiele - die Modelle sind ungeprüft, ich '
          'kann nicht für ihr Verhalten garantieren.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('"Gefällt mir" markiert die Karte STARK erkennbar', (
      tester,
    ) async {
      await baue(
        tester,
        screen: const SanctuaryVorschlaegeScreen(dateiWaehler: _waehler),
      );
      await scrolleZu(tester, find.text('Gefällt mir'));

      /// Die Karte zur ersten Vorschlag-Karte.
      Card karte() => tester.widget<Card>(
        find
            .descendant(
              of: find.byType(SanctuaryVorschlagKarte).first,
              matching: find.byType(Card),
            )
            .first,
      );

      final thema = Theme.of(
        tester.element(find.byType(SanctuaryVorschlagKarte).first),
      );
      final vorher = karte();
      await tester.tap(find.text('Gefällt mir').first);
      await tester.pump();
      final nachher = karte();

      // PUNKT I.1 (NUTZERWUNSCH 21.12.2026): "aktuell nur Herz-
      // Färbung - ZU DEZENT. Stärker markieren (z.B. umrandete
      // Karte/Akzent-Hintergrund + Herz gefüllt), damit ich es
      // erkennen kann (Kontrast!)."
      //
      // ERKENNBARKEIT: gefülltes Herz PLUS Akzent-Rahmung PLUS
      // angedunkelter Hintergrund - drei Signale statt einem.
      expect(find.byIcon(Icons.favorite), findsOneWidget);

      final rahmen = nachher.shape as RoundedRectangleBorder;
      expect(
        rahmen.side.width,
        greaterThan(2),
        reason: 'Die gemerkte Karte bekommt eine fette Akzent-Rahmung.',
      );
      expect(
        rahmen.side.color,
        thema.colorScheme.primary,
        reason: 'Die Rahmung trägt die Akzentfarbe.',
      );
      expect(
        nachher.color,
        isNot(vorher.color),
        reason: 'Auch der Hintergrund ändert sich - das zweite Signal.',
      );

      // UND ZURÜCK: beim Abwählen verschwindet die Markierung wieder.
      await tester.tap(find.text('Gefällt mir').first);
      await tester.pump();
      final zurueck = karte();
      expect(
        (zurueck.shape as RoundedRectangleBorder).side.width,
        lessThan(2),
        reason: 'Ohne Merkzeichen bleibt die Karte unauffällig.',
      );
    });

    testWidgets('Gefällt-mir- und Import-Knopf sind kleiner geworden', (
      tester,
    ) async {
      await baue(
        tester,
        screen: const SanctuaryVorschlaegeScreen(dateiWaehler: _waehler),
      );
      await scrolleZu(tester, find.text('Gefällt mir'));

      // PUNKT I.2 (NUTZERWUNSCH 21.12.2026): "Importieren-Knopf UND
      // Gefällt-mir-Knopf kleiner (beide 'überdimensioniert')." Der
      // übliche Theme-Knopf ist 48+ hoch - die Karten-Knöpfe sind
      // gedrungener und bleiben über der Treffer-Untergrenze.
      final gefallt = tester.getSize(
        find.widgetWithText(OutlinedButton, 'Gefällt mir').first,
      );
      final importieren = tester.getSize(
        find.widgetWithText(FilledButton, 'Importieren').first,
      );
      expect(gefallt.height, lessThanOrEqualTo(44));
      expect(importieren.height, lessThanOrEqualTo(44));
      expect(gefallt.height, greaterThanOrEqualTo(36));
      expect(importieren.height, greaterThanOrEqualTo(36));
    });
  });
}

/// Die Routen für den Weg-Test (Sanctuary und Vorschläge).
List<RouteBase> sanctuaryTestRouten() => <RouteBase>[
  GoRoute(
    path: '/sanctuary',
    builder: (context, state) => const SanctuaryScreen(),
  ),
  GoRoute(
    path: '/sanctuary/vorschlaege',
    builder: (context, state) =>
        const SanctuaryVorschlaegeScreen(dateiWaehler: _waehler),
  ),
];
