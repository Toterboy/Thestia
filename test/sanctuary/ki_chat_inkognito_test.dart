// Inkognito und Fußzeile im Reflexions-Chat (NUTZERWUNSCH 20.12.2026,
// überarbeitet 21.12.2026).
//
// DER NUTZERWUNSCH: "INKOGNITO OBEN RECHTS: 'Dieses Gespräch auf dem
// Gerät behalten' wird zum INKOGNITO-SYMBOL oben rechts im Chat.
// Drücken schaltet in den 'nicht gespeichert'-Modus um - der Modus MUSS
// grafisch sichtbar sein (Icon-Zustand, z. B. gefüllt/umrandet + kurzer
// Hinweis im Kopfbereich, Screenreader: klarer Zustand 'Dieses Gespräch
// wird gespeichert / wird nicht gespeichert'). WICHTIG: VORGABE IST
// 'NICHT SPEICHERN' (nichts wird ohne ausdrückliche Zustimmung
// gespeichert) - der Nutzer schaltet aktiv auf 'behalten'." Und:
// "FUSSZEILE KÜRZEN: 'KI kann Fehler machen' + kurzer Zusatz bleiben
// als EINE knappe Zeile … 'Dein Text bleibt auf diesem Gerät' wird
// ENTFERNT."
//
// NUTZERWUNSCH (21.12.2026): "Das Inkognito-Symbol 'Auge' weg ->
// GEIST. ZWEI Zustände, DEUTLICH unterscheidbar: gefüllter Geist =
// Inkognito an (wird nicht gespeichert), nur Kontur/leicht = normal
// (wird gespeichert)." Und: "Die Textzeile 'Inkognito an/aus ...' in
// der Kopfzeile ENTFERNEN (der Geist-Button deckt es ab -
// selbsterklaerend)."
//
// WAS HIER GEPRÜFT WIRD:
//   * die Vorgabe ist "wird nicht gespeichert" (Inkognito an, der
//     Geist ist GEFÜLLT, kein Rahmen? doch - siehe
//     ki_chat_geist_test.dart),
//   * ein Druck schaltet auf "wird gespeichert" und zurück (Geist nur
//     Kontur, Zustand weiter klar benannt - auch für Screenreader),
//   * die Textzeile in der Kopfzeile ist WEG (der Knopf trägt den
//     Zustand selbst),
//   * ohne Behalten wird beim Verlassen NICHTS gespeichert, mit
//     Behalten bleibt das Gespräch (wie gewünscht),
//   * die Fußzeile ist EINE knappe Zeile - "bleibt auf diesem Gerät"
//     kommt darin nicht mehr vor.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/providers/sanctuary/sanctuary_gespraeche_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/screens/sanctuary/ki_chat_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_inkognito.dart';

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

/// Die nachgebaute Engine (ohne llama.cpp).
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
    bool denkstufe = false,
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
  @override
  Future<List<SanctuaryModell>> importierteModelle() async => <SanctuaryModell>[
    SanctuaryModell(
      pfad: '/geraet/sanctuary/gemma-4-e2b-it-q4_k_m.gguf',
      groesseBytes: 2048 * 1024,
      importiertAm: DateTime(2026, 11, 28),
    ),
  ];

  @override
  Future<SanctuaryImportErgebnis> importieren(String pfad) async {
    return const SanctuaryImportErgebnis.fehler(
      SanctuaryImportFehler.dateiFehlt,
    );
  }

  @override
  Future<void> loeschen(String pfad) async {}
}

/// Der Speicher für die Gespräche (im Test eine Karte).
class _FakeGespraecheSpeicher implements SanctuaryGespraecheSpeicher {
  final Map<String, String> box = <String, String>{};

  @override
  Future<List<SanctuaryGespraech>> alle() async => <SanctuaryGespraech>[
    for (final roh in box.values)
      if (SanctuaryGespraech.ausJson(roh) != null)
        SanctuaryGespraech.ausJson(roh)!,
  ];

  @override
  Future<void> schreiben(SanctuaryGespraech gespraech) async {
    box[gespraech.id] = gespraech.alsJson;
  }

  @override
  Future<void> loeschen(String id) async => box.remove(id);

  @override
  Future<void> alleLoeschen() async => box.clear();
}

void main() {
  /// Baut den Chat mit dem Gesprächs-Speicher.
  ///
  /// DER WEG: eigener Container (UncontrolledProviderScope) - beim
  /// Verlassen des Chats muss der Gesprächs-Notifer weiterleben, damit
  /// der Abschluss geschrieben werden kann (wie in der App).
  Future<ProviderContainer> baueChat(
    WidgetTester tester, {
    required _FakeGespraecheSpeicher speicher,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(_Speicher()),
        sanctuaryModellServiceProvider.overrideWithValue(_FakeDienst()),
        sanctuaryEngineProvider.overrideWithValue(_FakeEngine()),
        sanctuaryGespraecheSpeicherProvider.overrideWithValue(speicher),
      ],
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

  /// Verlässt den Chat (das Gespräch wird abgeschlossen - der Container
  /// bleibt wie in der App bestehen).
  Future<void> verlasseChat(
    WidgetTester tester,
    ProviderContainer container,
  ) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SizedBox()),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  /// Schreibt und sendet eine Nachricht (die Engine antwortet nicht).
  Future<void> sende(WidgetTester tester, String text) async {
    final umschalter = find.byIcon(Icons.keyboard_outlined);
    if (umschalter.evaluate().isNotEmpty) {
      await tester.tap(umschalter);
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Ist der Geist gefüllt (Inkognito an = wird nicht gespeichert)?
  ///
  /// NUTZERWUNSCH (21.12.2026): "ZWEI Zustände, DEUTLICH
  /// unterscheidbar: gefüllter Geist = Inkognito an, nur Kontur =
  /// normal."
  bool geistGefuellt(WidgetTester tester) => tester
      .widget<SanctuaryGeistSymbol>(find.byType(SanctuaryGeistSymbol))
      .gefuellt;

  group('Die Vorgabe ist "nicht gespeichert"', () {
    testWidgets('Inkognito am Anfang AN: der Geist ist gefüllt', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await baueChat(tester, speicher: _FakeGespraecheSpeicher());

      // DER NUTZERWUNSCH: "VORGABE IST 'NICHT SPEICHERN'". Der Modus
      // ist grafisch sichtbar: der gefüllte Geist (Inkognito an).
      expect(geistGefuellt(tester), isTrue);
      expect(
        find.byTooltip('Inkognito an: Dieses Gespräch wird nicht gespeichert.'),
        findsOneWidget,
      );
      // FÜR SCREENREADER: der Zustand ist klar benannt (am Knopf).
      expect(
        find.bySemanticsLabel(
          'Inkognito an: Dieses Gespräch wird nicht gespeichert.',
        ),
        findsWidgets,
      );
      // DIE TEXTZEILE IST WEG (NUTZERWUNSCH 21.12.2026): "Die
      // Textzeile 'Inkognito an/aus ...' in der Kopfzeile ENTFERNEN
      // (der Geist-Button deckt es ab)." Sichtbar ist der Zustand nur
      // noch am Symbol (und als Beschreibung für Screenreader).
      expect(
        find.text('Inkognito an: Dieses Gespräch wird nicht gespeichert.'),
        findsNothing,
      );
      // Der Semantics-Handle geht am Ende des Tests zurück - sonst
      // meckert das Test-Gerüst über die offene Prüfung.
      semantics.dispose();
    });

    testWidgets('ein Druck schaltet auf "wird gespeichert" und zurück', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await baueChat(tester, speicher: _FakeGespraecheSpeicher());

      await tester.tap(find.byType(SanctuaryInkognitoKnopf));
      await tester.pump();

      // INKOGNITO AUS = das Gespräch wird bewusst behalten (der Geist
      // ist nur noch eine Kontur, der Zustand ist benannt).
      expect(geistGefuellt(tester), isFalse);
      expect(
        find.byTooltip(
          'Inkognito aus: Dieses Gespräch wird auf dem Gerät gespeichert.',
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          'Inkognito aus: Dieses Gespräch wird auf dem Gerät gespeichert.',
        ),
        findsWidgets,
      );
      expect(
        find.text(
          'Inkognito aus: Dieses Gespräch wird auf dem Gerät gespeichert.',
        ),
        findsNothing,
      );

      await tester.tap(find.byType(SanctuaryInkognitoKnopf));
      await tester.pump();

      // ZURÜCK geht es genauso (zweizuständig, wie im Nutzerwunsch
      // vorgeschlagen).
      expect(geistGefuellt(tester), isTrue);
      semantics.dispose();
    });
  });

  group('Die Vorgabe wirkt', () {
    testWidgets('ohne Behalten wird beim Verlassen nichts gespeichert', (
      tester,
    ) async {
      final speicher = _FakeGespraecheSpeicher();
      final container = await baueChat(tester, speicher: speicher);
      await sende(tester, 'Ein privater Gedanke');

      // Das Gespräch endet mit dem Bildschirm - die Vorgabe "nicht
      // speichern" gilt: nichts wird ohne ausdrückliche Zustimmung
      // gespeichert.
      await verlasseChat(tester, container);

      expect(speicher.box, isEmpty);
    });

    testWidgets('mit Behalten bleibt das Gespräch auf dem Gerät', (
      tester,
    ) async {
      final speicher = _FakeGespraecheSpeicher();
      final container = await baueChat(tester, speicher: speicher);
      await sende(tester, 'Ein Gedanke');
      await tester.tap(find.byType(SanctuaryInkognitoKnopf));
      await tester.pump();

      await verlasseChat(tester, container);

      expect(speicher.box, hasLength(1));
    });
  });

  group('Die Fußzeile', () {
    testWidgets('ist EINE knappe Zeile ohne "bleibt auf diesem Gerät"', (
      tester,
    ) async {
      await baueChat(tester, speicher: _FakeGespraecheSpeicher());

      // NUTZERWUNSCH (20.12.2026): "KI kann Fehler machen" + kurzer
      // Zusatz als EINE knappe Zeile, "Dein Text bleibt auf diesem
      // Gerät" wird ENTFERNT.
      expect(
        find.text('KI kann Fehler machen, kein Ersatz für Therapie.'),
        findsOneWidget,
      );
      expect(find.textContaining('bleibt auf diesem Gerät'), findsNothing);
      // Die lange Fassung steht im Chat NICHT mehr (sie lebt auf dem
      // Sanctuary als Pflichtbanner).
      expect(
        find.textContaining('Der Sanctuary ist eine Reflexionshilfe'),
        findsNothing,
      );
    });
  });
}
