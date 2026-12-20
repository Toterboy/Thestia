// Die gespeicherten Gespräche des Sanctuary (NUTZERWUNSCH 19.12.2026).
//
// DER NUTZERWUNSCH: "Man soll Chats erstellen können. Wenn ich ein
// Gespräch starte, soll es entweder nach dem Rausgehen gelöscht werden
// (oder das kann man am Anfang auswählen) oder es bleibt auf dem Gerät,
// bis man es selbst löscht. Wo man dann unter 'Chats' die Chats sehen
// kann."
//
// WAS HIER GEPRÜFT WIRD:
//   * die Wahl "Dieses Gespräch auf dem Gerät behalten" steht auf der
//     VORBEREITUNG, vor dem Knopf "Gespräch starten" (NUTZERWUNSCH
//     19.12.2026: "...das soll bevor man auf 'Gespräch starten' drückt,
//     einstellbar sein und dann halt auch individuell für den Chat"),
//   * MIT der Wahl überlebt das Gespräch das Verlassen (es landet auf
//     dem Gerät), OHNE sie wird nichts geschrieben,
//   * die Liste "Deine Gespräche" hat ihren EIGENEN Bildschirm
//     (NUTZERWUNSCH 19.12.2026: "...das nochmal unter einem extra
//     Menü/Schrägstrich Screen halt ist."), zeigt Titel und DATUM,
//     öffnet den Verlauf und löscht einzeln oder alle auf einmal.
//
// DER WEG: Der Speicher ist nachgebaut (im App-Betrieb liegt alles
// AES-verschlüsselt in SecureHive) - so ist der Ablauf ohne echte
// Dateiarbeit prüfbar.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/sanctuary/sanctuary_gespraeche_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/routing/sanctuary_routes.dart';
import 'package:thestia/screens/sanctuary/gespraeche_screen.dart';
import 'package:thestia/screens/sanctuary/ki_chat_screen.dart';
import 'package:thestia/screens/sanctuary/ki_vorbereitung_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/sanctuary/sanctuary_prompt.dart';
import 'package:thestia/services/storage/local_storage.dart';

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

/// Der Gesprächs-Speicher im RAM (im App-Betrieb: SecureHive).
class _FakeSpeicher implements SanctuaryGespraecheSpeicher {
  /// Die geschriebenen Gespräche (in der Reihenfolge des Schreibens).
  final List<SanctuaryGespraech> gespeichert = <SanctuaryGespraech>[];

  @override
  Future<List<SanctuaryGespraech>> alle() async =>
      List<SanctuaryGespraech>.from(gespeichert)
        ..sort((a, b) => b.geaendertAm.compareTo(a.geaendertAm));

  @override
  Future<void> schreiben(SanctuaryGespraech gespraech) async {
    gespeichert.removeWhere((g) => g.id == gespraech.id);
    gespeichert.add(gespraech);
  }

  @override
  Future<void> loeschen(String id) async {
    gespeichert.removeWhere((g) => g.id == id);
  }

  @override
  Future<void> alleLoeschen() async {
    gespeichert.clear();
  }
}

/// Die nachgebaute Engine (ohne llama.cpp).
class _FakeEngine implements SanctuaryEngine {
  /// Die Token, die die Engine liefert.
  final List<String> stuecke = const <String>['Das klingt schwer.'];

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
  }) async* {
    for (final stueck in stuecke) {
      yield stueck;
    }
  }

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

/// Ein importiertes Modell.
SanctuaryModell modell(String name) => SanctuaryModell(
  pfad: '/geraet/sanctuary/$name',
  groesseBytes: 2048 * 1024,
  importiertAm: DateTime(2026, 11, 28),
);

void main() {
  late _FakeSpeicher speicher;
  late _FakeDienst dienst;

  setUp(() {
    speicher = _FakeSpeicher();
    dienst = _FakeDienst()..modelle.add(modell('gemma.gguf'));
  });

  List<Override> erzeugen() => <Override>[
    localStorageProvider.overrideWithValue(_Speicher()),
    sanctuaryModellServiceProvider.overrideWithValue(dienst),
    sanctuaryEngineProvider.overrideWithValue(_FakeEngine()),
    sanctuaryGespraecheSpeicherProvider.overrideWithValue(speicher),
  ];

  /// Ein Gesprächsstand (Nutzer und KI).
  List<SanctuaryChatNachricht> gespraech(String text) =>
      <SanctuaryChatNachricht>[
        SanctuaryChatNachricht.nutzer(text),
        const SanctuaryChatNachricht.ki('Das klingt schwer.'),
      ];

  group('Die Wahl "behalten"', () {
    test('mit der Wahl wird das Gespräch gespeichert', () async {
      final container = ProviderContainer(overrides: erzeugen());
      addTearDown(container.dispose);
      final notifier = container.read(sanctuaryGespraecheProvider.notifier);

      notifier.aufbewahrenWaehlen(true);
      await notifier.gespraechBeenden(
        nachrichten: gespraech('Mir geht es schlecht.'),
        rolle: SanctuaryGespraechsrolle.unterstuetzung,
      );

      expect(
        speicher.gespeichert,
        hasLength(1),
        reason: 'Die Wahl "behalten" schreibt das Gespräch auf das Gerät.',
      );
      expect(speicher.gespeichert.first.nachrichten, hasLength(2));
      expect(speicher.gespeichert.first.titel, 'Mir geht es schlecht.');
      // Und die Liste des Providers sieht es auch.
      expect(container.read(sanctuaryGespraecheProvider), hasLength(1));
    });

    test('ohne die Wahl wird nichts geschrieben', () async {
      final container = ProviderContainer(overrides: erzeugen());
      addTearDown(container.dispose);
      final notifier = container.read(sanctuaryGespraecheProvider.notifier);

      // Die VORGABE ist "nicht behalten" - der Nutzer hat nichts
      // ausgewählt ("nach dem Rausgehen gelöscht").
      await notifier.gespraechBeenden(
        nachrichten: gespraech('Mir geht es schlecht.'),
        rolle: SanctuaryGespraechsrolle.unterstuetzung,
      );

      expect(
        speicher.gespeichert,
        isEmpty,
        reason:
            'Ohne die Wahl endet das Gespräch mit dem Verlassen - es '
            'wird nie auf die Festplatte geschrieben.',
      );
    });

    test('die Wahl endet mit dem Gespräch', () async {
      final container = ProviderContainer(overrides: erzeugen());
      addTearDown(container.dispose);
      final notifier = container.read(sanctuaryGespraecheProvider.notifier);

      notifier.aufbewahrenWaehlen(true);
      await notifier.gespraechBeenden(
        nachrichten: gespraech('Erstes Gespräch.'),
        rolle: SanctuaryGespraechsrolle.unterstuetzung,
      );
      // Der NÄCHSTE Besuch beginnt mit der Vorgabe "nur diese
      // Sitzung" - die alte Wahl gilt nicht mehr.
      await notifier.gespraechBeenden(
        nachrichten: gespraech('Zweites Gespräch.'),
        rolle: SanctuaryGespraechsrolle.unterstuetzung,
      );

      expect(speicher.gespeichert, hasLength(1));
      expect(speicher.gespeichert.first.titel, 'Erstes Gespräch.');
    });
  });

  group('Löschen', () {
    test('einzeln und alle auf einmal', () async {
      final container = ProviderContainer(overrides: erzeugen());
      addTearDown(container.dispose);
      final notifier = container.read(sanctuaryGespraecheProvider.notifier);

      notifier.aufbewahrenWaehlen(true);
      await notifier.gespraechBeenden(
        nachrichten: gespraech('Eins.'),
        rolle: SanctuaryGespraechsrolle.unterstuetzung,
      );
      notifier.aufbewahrenWaehlen(true);
      await notifier.gespraechBeenden(
        nachrichten: gespraech('Zwei.'),
        rolle: SanctuaryGespraechsrolle.unterstuetzung,
      );
      expect(speicher.gespeichert, hasLength(2));

      // EINZELN.
      await notifier.loeschen(speicher.gespeichert.first.id);
      expect(speicher.gespeichert, hasLength(1));
      expect(container.read(sanctuaryGespraecheProvider), hasLength(1));

      // UND ALLE.
      await notifier.alleLoeschen();
      expect(speicher.gespeichert, isEmpty);
      expect(container.read(sanctuaryGespraecheProvider), isEmpty);
    });
  });

  group('Die Wahl "behalten" vor dem Start', () {
    /// Baut die Vorbereitung (dort steht die Wahl, NUTZERWUNSCH
    /// 19.12.2026: "...bevor man auf 'Gespräch starten' drückt") mit
    /// dem Weg in den Chat.
    Future<ProviderContainer> zeigeVorbereitung(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final container = ProviderContainer(overrides: erzeugen());
      addTearDown(container.dispose);
      final router = GoRouter(
        initialLocation: AppRoutes.kiVorbereitung,
        routes: sanctuaryRoutes(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byType(KiVorbereitungScreen),
        findsOneWidget,
        reason: 'Die Wahl lebt auf der Vorbereitung.',
      );
      return container;
    }

    /// Ein kurzes Gespräch (die Eingabe nutzt die eigene Tastatur -
    /// der Umschalter macht das Feld für den Test beschreibbar).
    Future<void> kurzesGespraech(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byType(TextField), 'Mir geht es schlecht.');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    testWidgets('steht VOR dem Knopf "Gespräch starten"', (tester) async {
      await zeigeVorbereitung(tester);

      // NUTZERWUNSCH (19.12.2026): "das mit dem, dass das Gespräch auf
      // dem Gerät bleibt, das soll bevor man auf 'Gespräch starten'
      // drückt, einstellbar sein und dann halt auch individuell für den
      // Chat." Die Frage steht auf der VORBEREITUNG, und zwar vor dem
      // Start-Knopf.
      final schalter = find.byType(SwitchListTile);
      expect(
        schalter,
        findsOneWidget,
        reason:
            'Die Wahl "auf dem Gerät behalten" gehört auf die '
            'Vorbereitung - vor dem Start.',
      );
      final schalterOben = tester.getTopLeft(schalter).dy;
      final startenOben = tester
          .getTopLeft(
            find.text(L10n.tWithoutContext('sanctuary.gespraechStarten')),
          )
          .dy;
      expect(
        schalterOben,
        lessThan(startenOben),
        reason: 'Die Wahl steht VOR dem Knopf "Gespräch starten".',
      );
      // Die VORGABE ist "nur diese Sitzung" (aus = nach dem Verlassen
      // gelöscht).
      expect(tester.widget<SwitchListTile>(schalter).value, isFalse);
    });

    testWidgets('mit der Wahl überlebt das Gespräch das Verlassen', (
      tester,
    ) async {
      final container = await zeigeVorbereitung(tester);

      // WAHL "BEHALTEN" - sie gilt für das Gespräch, das gleich
      // gestartet wird.
      await tester.tap(find.byType(SwitchListTile));
      await tester.pump();
      await tester.tap(
        find.text(L10n.tWithoutContext('sanctuary.gespraechStarten')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(KiChatScreen), findsOneWidget);
      // Die Frage gehört NICHT ins Gespräch (sie ist beantwortet) -
      // geprüft im Bildschirm selbst, die Vorbereitung bleibt im
      // Stapel darunter stehen.
      expect(
        find.descendant(
          of: find.byType(KiChatScreen),
          matching: find.byType(SwitchListTile),
        ),
        findsNothing,
      );

      await kurzesGespraech(tester);

      // VERLASSEN: der Bildschirm wird abgebaut - und das Gespräch
      // bleibt (NUTZERWUNSCH 19.12.2026).
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.pump();

      expect(
        speicher.gespeichert,
        hasLength(1),
        reason:
            'Die Wahl "behalten" muss das Gespräch auf das Gerät '
            'schreiben, wenn der Chat verlassen wird.',
      );
      expect(
        speicher.gespeichert.first.nachrichten.map((n) => n.text),
        contains('Mir geht es schlecht.'),
      );
      // Der nächste Besuch beginnt mit einem NEUEN Gespräch.
      expect(
        container.read(sanctuaryInferenzProvider).verlauf,
        isEmpty,
        reason: 'Das laufende Gespräch ist zu Ende - neu heißt neu.',
      );
    });

    testWidgets('ohne die Wahl wird nichts geschrieben', (tester) async {
      await zeigeVorbereitung(tester);

      // Die Wahl bleibt AUS - und damit ist auch das gestartete
      // Gespräch eines nur für diese Sitzung.
      await tester.tap(
        find.text(L10n.tWithoutContext('sanctuary.gespraechStarten')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await kurzesGespraech(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.pump();

      expect(
        speicher.gespeichert,
        isEmpty,
        reason:
            'Die Wahl gilt pro Gespräch: ohne sie endet das Gespräch '
            'mit dem Verlassen und wird nie geschrieben.',
      );
    });
  });

  group('Die Liste "Deine Gespräche"', () {
    /// Baut den eigenen Bildschirm der Gespräche - auf dem WEG dorthin
    /// (NUTZERWUNSCH 19.12.2026): vom Sanctuary über den Knopf "Deine
    /// Gespräche" auf den extra Screen ("...das nochmal unter einem
    /// extra Menü/Schrägstrich Screen halt ist.").
    Future<void> zeigeGespraeche(WidgetTester tester) async {
      // OHNE MODELLE: sonst hätte auch die Modell-Karte einen
      // Löschen-Knopf - geprüft wird hier die Gesprächs-Liste.
      dienst.modelle.clear();
      await tester.binding.setSurfaceSize(const Size(400, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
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
      await tester.pump(const Duration(milliseconds: 200));

      // DER KNOPF auf dem Sanctuary führt auf den eigenen Screen -
      // die Liste selbst wohnt nicht mehr im Sanctuary.
      expect(find.byType(SanctuaryGespraecheScreen), findsNothing);
      await tester.tap(
        find.text(L10n.tWithoutContext('sanctuary.gespraecheTitel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byType(SanctuaryGespraecheScreen),
        findsOneWidget,
        reason:
            'NUTZERWUNSCH 19.12.2026: "das nochmal unter einem extra '
            'Menü/Schrägstrich Screen halt ist."',
      );
    }

    /// Ein gespeichertes Gespräch (für die Liste).
    SanctuaryGespraech gespeichertesGespraech(String text) {
      return SanctuaryGespraech(
        id: 'id-$text',
        geaendertAm: DateTime(2026, 12, 19, 10),
        rolle: SanctuaryGespraechsrolle.nachdenken,
        nachrichten: gespraech(text),
      );
    }

    testWidgets('zeigt Titel und DATUM und löscht einzeln', (tester) async {
      await speicher.schreiben(gespeichertesGespraech('Über die Arbeit.'));
      await zeigeGespraeche(tester);

      expect(find.text('Über die Arbeit.'), findsOneWidget);
      // NUTZERWUNSCH (19.12.2026): "Es wäre gut, wenn da immer ein
      // Datum dann dran steht." - jede Karte trägt DATUM, mit
      // sprechender Benennung (für Screenreader).
      expect(
        find.textContaining('19.12.2026'),
        findsOneWidget,
        reason: 'Jeder Eintrag zeigt sein Datum deutlich.',
      );
      expect(
        find.textContaining('Zuletzt geschrieben'),
        findsOneWidget,
        reason: 'Das Datum ist benannt, keine nackte Zahl.',
      );

      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pump();
      await tester.pump();

      expect(
        find.text('Über die Arbeit.'),
        findsNothing,
        reason: 'Der Löschen-Knopf am Eintrag nimmt genau dieses Gespräch.',
      );
      expect(speicher.gespeichert, isEmpty);
      expect(
        find.text(L10n.tWithoutContext('sanctuary.gespraecheLeer')),
        findsOneWidget,
      );
    });

    testWidgets('löscht nach der Frage alle Gespräche', (tester) async {
      speicher
        ..schreiben(gespeichertesGespraech('Über die Arbeit.'))
        ..schreiben(gespeichertesGespraech('Über den Urlaub.'));
      await zeigeGespraeche(tester);

      await tester.tap(
        find.text(L10n.tWithoutContext('sanctuary.gespraecheAlleLoeschen')),
      );
      await tester.pumpAndSettle();
      // DIE FRAGE: mehrere Gespräche auf einmal zu löschen, fragt vorher
      // nach.
      expect(
        find.text(L10n.tWithoutContext('sanctuary.gespraecheAlleFrage')),
        findsOneWidget,
      );
      await tester.tap(
        find.text(L10n.tWithoutContext('sanctuary.gespraecheAlleJa')),
      );
      await tester.pumpAndSettle();

      expect(speicher.gespeichert, isEmpty);
      expect(find.text('Über die Arbeit.'), findsNothing);
      expect(find.text('Über den Urlaub.'), findsNothing);
    });

    testWidgets('ein Tipp öffnet den Chat mit dem Verlauf', (tester) async {
      await speicher.schreiben(gespeichertesGespraech('Über die Arbeit.'));
      await zeigeGespraeche(tester);

      await tester.tap(find.text('Über die Arbeit.'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // DER VERLAUF IST ZURÜCK (NUTZERWUNSCH 19.12.2026): "Tippen
      // öffnet den Chat mit dem Verlauf." Der Eintrag der Liste bleibt
      // unten im Stapel stehen - geprüft wird der Chat.
      expect(find.byType(KiChatScreen), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(KiChatScreen),
          matching: find.text('Über die Arbeit.'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(KiChatScreen),
          matching: find.text('Das klingt schwer.'),
        ),
        findsOneWidget,
      );
    });
  });
}
