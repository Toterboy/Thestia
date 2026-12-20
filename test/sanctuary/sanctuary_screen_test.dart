// Der Bildschirm des Sanctuary (Plan 0.11.0).
//
// WAS HIER GEPRÜFT WIRD:
//   * das Pflichtbanner steht oben (KIs machen Fehler, das ersetzt keine
//     Therapie),
//   * der Knopf "Reflexions-Chat öffnen" führt zum eigenen Chat-Screen
//     (NUTZERWUNSCH 18.12.2026: "Außerdem soll der KI-Chat ein eigenes
//     Fenster/Screen sein."),
//   * der Katalog nennt die empfohlenen Modelle mit ihren Angaben,
//   * der Import-Knopf bringt eine selbst gewählte Datei in die App,
//   * die importierten Modelle werden angezeigt und können gelöscht
//     werden,
//   * die KI-Kennzeichnung sitzt auf allem, was KI ist,
//   * der KI-Regler aus den Einstellungen schaltet die Extras ab (und
//     an) - sichtbar begründet, nie still verschwunden.
//
// DER DIENST IST ERSETZT: Das Kopieren der Datei ist echte Dateiarbeit
// - sie braucht echte Zeit und würde den Bildschirm-Test aufhalten.
// Sie ist im Dienst-Test geprüft (test/sanctuary/sanctuary_modell_test.dart)
// - hier zählt, was der Bildschirm daraus macht.
//
// DER CHAT IST WEG (UND DAFÜR EIN EIGENER TEST): Das Reflexionsfeld,
// die Krisenhinweise und die Antwort des Modells leben seit
// NUTZERWUNSCH 18.12.2026 in ki_chat_screen.dart - geprüft in
// test/sanctuary/ki_chat_screen_test.dart.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/routing/sanctuary_routes.dart';
import 'package:thestia/screens/sanctuary/ki_chat_screen.dart';
import 'package:thestia/screens/sanctuary/ki_vorbereitung_screen.dart';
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
///
/// DER WEG: Der Sanctuary-Bildschirm selbst redet nicht mit der Engine
/// (das tut der Chat-Screen) - sie liegt hier trotzdem bereit, damit
/// der Weg zum Chat mit der echten Route aufgebaut werden kann.
class _FakeEngine implements SanctuaryEngine {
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
  Future<String?> ladeUnfall() async => null;

  @override
  Future<bool> ladeUnfallGesperrt(String pfad) async => true;

  @override
  Future<void> ladeUnfallLoesen(String pfad) async {}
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

  /// Die Ersetzungen für jeden Aufbau (Dienst, Einstellungen, Engine).
  List<Override> erzeugen() => <Override>[
    localStorageProvider.overrideWithValue(_Speicher()),
    sanctuaryModellServiceProvider.overrideWithValue(dienst),
    sanctuaryEngineProvider.overrideWithValue(_FakeEngine()),
  ];

  /// Baut den Screen auf (mit einer nachgebauten Dateiauswahl).
  Future<void> baueScreen(
    WidgetTester tester, {
    Future<String?> Function()? waehler,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: erzeugen(),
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

    // Der Katalog nennt die Modelle mit ihren Angaben.
    await scrolleZu(tester, find.text('Vorgeschlagene Modelle'));
    expect(find.text('Vorgeschlagene Modelle'), findsOneWidget);
    // Die App lädt nichts selbst - das steht dabei.
    expect(find.textContaining('Die App lädt nichts herunter'), findsOneWidget);

    await scrolleZu(tester, find.text('Gemma 4 E2B'));
    expect(find.text('Gemma 4 E2B'), findsOneWidget);
    expect(find.text('Herkunft: Google (Hugging Face)'), findsWidgets);
  });

  testWidgets('die Modell-Karte zeigt die Größe MIT Quantisierung', (
    tester,
  ) async {
    // NUTZERWUNSCH (19.12.2026): "Die GRÖSSE: wenn sie da steht, muss
    // klar sein, dass sie MIT der Quantisierung gemeint ist (z. B.
    // Q4_K_M - die Quantisierung steht unten drunter). Lizenz: wichtige
    // Info, aber komprimieren." Und: "Da müssen nicht so viele Infos
    // hin."
    await baueScreen(tester);
    await scrolleZu(tester, find.text('Gemma 4 E2B'));

    // Größe mit der Quantisierung, für die die Zahl gilt.
    expect(find.text('Größe: ca. 1100 MB (Q4_K_M)'), findsOneWidget);
    // Name, Kurzbeschreibung, Herkunft und die Lizenz (eine Zeile).
    expect(find.text('Gemma 4 E2B'), findsOneWidget);
    expect(
      find.text('Kompakt und schnell - das Modell für die meisten Geräte.'),
      findsOneWidget,
    );
    expect(find.text('Herkunft: Google (Hugging Face)'), findsWidgets);
    expect(
      find.text('Lizenz: Apache-2.0 (vor dem Download prüfen)'),
      findsWidgets,
    );
    // WEG IST DER BALLAST: keine RAM-Zeile und keine lange Liste aller
    // Quantisierungen (siehe NUTZERWUNSCH "Plätze sparen"). Der
    // Stufen-Hinweis ("braucht mehr RAM und Speicher") darf bleiben -
    // er beschreibt die Geräte-Anforderung, nicht die Karte.
    expect(find.textContaining('RAM:'), findsNothing);
    expect(find.textContaining('Q5_K_M'), findsNothing);
  });

  testWidgets('der Knopf öffnet den Weg in den Reflexions-Chat', (
    tester,
  ) async {
    // HOCH GENUG: die Vorbereitung hat viel Inhalt (Rollen, Modelle,
    // Laden) - auf einer kleinen Fläche baut die träge Liste ihren
    // Fuß mit dem Start-Knopf gar nicht erst.
    await tester.binding.setSurfaceSize(const Size(400, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    // DER WEG: Über die ECHTEN Routen aufgebaut - geprüft wird damit
    // auch, dass die neuen Bildschirme am Router hängen (und nicht nur
    // als Widgets existieren).
    final router = GoRouter(
      initialLocation: AppRoutes.sanctuary,
      routes: sanctuaryRoutes(),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: erzeugen(),
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Reflexions-Chat öffnen'));
    await tester.pumpAndSettle();

    // NUTZERWUNSCH (18.12.2026): "Der eigentliche Chat mit der KI
    // soll nicht auf dem selben Screen sein wie die Einstellungen mit
    // der Rolle." Der Weg führt deshalb zuerst in die VORBEREITUNG.
    expect(
      find.byType(KiVorbereitungScreen),
      findsOneWidget,
      reason:
          'Der Knopf führt zuerst in die Vorbereitung (Rolle wählen, '
          'Modell laden) - nicht gleich ins Gespräch.',
    );
    await tester.tap(find.text('Gespräch starten'));
    await tester.pumpAndSettle();

    expect(
      find.byType(KiChatScreen),
      findsOneWidget,
      reason:
          'NUTZERWUNSCH (18.12.2026): der KI-Chat ist ein eigener '
          'Bildschirm - von der Vorbereitung führt der Weg dorthin.',
    );
    expect(find.text('Reflexions-Chat'), findsOneWidget);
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

  testWidgets('ein unerwarteter Importfehler wird mit seinem Grund gemeldet', (
    tester,
  ) async {
    // NUTZERBEFUND (18.12.2026): "Beim KI Modell import passiert
    // nichts. Es kommt auch keine Bestätigung oder so."
    //
    // URSACHE: der Weg hatte ein try/finally OHNE catch - die
    // Ausnahme der Dateiauswahl (hier "Speicher voll") wurde still
    // verschluckt, der Nutzer sah wirklich nichts. Jetzt endet auch
    // dieser Fall sichtbar: Meldung MIT Grund.
    await baueScreen(
      tester,
      waehler: () async {
        throw PlatformException(
          code: 'voll',
          message: 'Der Speicher ist voll.',
        );
      },
    );

    await tester.tap(find.text('Modell importieren'));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(
      find.textContaining('Der Import ist fehlgeschlagen'),
      findsOneWidget,
      reason:
          'Ein gescheiterter Import muss gemeldet werden - nie wieder '
          'stillschweigend nichts.',
    );
    expect(
      find.textContaining('Der Speicher ist voll.'),
      findsOneWidget,
      reason: 'Der Grund steht in der Meldung (der Platzhalter {grund}).',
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

  group('Die KI-Kennzeichnung und der KI-Regler', () {
    testWidgets('der Sanctuary trägt die KI-Kennzeichnung', (tester) async {
      await baueScreen(tester);

      expect(
        find.byType(AiBadge),
        findsWidgets,
        reason:
            'Alles, was KI ist, trägt das Badge - die Modelle und der '
            'Katalog. Auch die lokalen Modelle sind KI und müssen '
            'gekennzeichnet sein.',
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
      expect(find.text('Reflexions-Chat öffnen'), findsOneWidget);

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
      expect(find.text('Noch kein Modell importiert.'), findsNothing);
      expect(
        find.text('Reflexions-Chat öffnen'),
        findsNothing,
        reason:
            'Mit ausgeschalteten Extras läuft keine KI-Inferenz - '
            'die Sicherheitsprüfungen der App bleiben davon unberührt.',
      );

      // Und wieder an: alles kommt zurück.
      await container.read(settingsProvider.notifier).setKiExtrasEnabled(true);
      await tester.pump();
      expect(find.text('Modell importieren'), findsOneWidget);
      expect(find.text('Reflexions-Chat öffnen'), findsOneWidget);
      await meldungWeg(tester);
    });
  });
}
