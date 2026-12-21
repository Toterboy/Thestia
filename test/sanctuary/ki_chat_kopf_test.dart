// Die Kopfzeile des Reflexions-Chats: Modell und Rolle, antippbar
// (NUTZERWUNSCH 20.12.2026).
//
// DER NUTZERWUNSCH: "Kopfzeile: nicht mehr 'Reflexions-Chat + Rolle'
// starr, sondern zeigt DAS GEWÄHLTE MODELL UND DIE ROLLE, und sie ist
// ANTIIPPBAR -> öffnet eine Auswahl (Modell wechseln: alle importierten
// Modelle; Rolle wechseln: die drei Rollen 'Unterhalten/Unterstützung/
// Nachdenken' mit ihren Erläuterungen)." Und: "MODELLWECHSEL IM
// GESPRÄCH: jederzeit möglich, wenn die KI gerade NICHT schreibt …
// Während eines laufenden Beitrags gesperrt (mit klarem Hinweis)." Und:
// "'Entladen' kommt in die Modell-Auswahl der Kopfzeile."
//
// WAS HIER GEPRÜFT WIRD:
//   * die Kopfzeile zeigt Modell und Rolle,
//   * Tippen öffnet die Auswahl (Blatt),
//   * das Blatt listet alle importierten Modelle und die drei Rollen
//     MIT ihren Erläuterungen,
//   * ein Wechsel beider wirkt sofort (Kopfzeile und Zustand),
//   * während die KI schreibt: Modellwechsel gesperrt mit klarem
//     Hinweis, die Rollen bleiben wählbar,
//   * "Modell entladen" steckt im Blatt und gibt frei (während eines
//     Laufs gesperrt, mit Hinweis).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/screens/sanctuary/ki_chat_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/sanctuary/sanctuary_prompt.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_auswahl_sheet.dart';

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
  _FakeEngine({this.haeltOffen = true});

  /// Hält die Erzeugung offen (eine laufende Reflexion).
  final bool haeltOffen;

  final StreamController<String> offen = StreamController<String>.broadcast();

  /// Wurde das Modell freigegeben? (das Entladen im Blatt)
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
    if (haeltOffen) yield* offen.stream;
  }

  @override
  Future<void> stopp() async {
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
  _FakeDienst(this.modelle);

  final List<SanctuaryModell> modelle;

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
  /// Baut den Chat mit zwei Modellen auf.
  Future<void> baueChat(
    WidgetTester tester, {
    required _FakeEngine engine,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(_Speicher()),
          sanctuaryModellServiceProvider.overrideWithValue(
            _FakeDienst(<SanctuaryModell>[
              modell('gemma-4-e2b-it-q4_k_m.gguf'),
              modell('zweites-modell.gguf'),
            ]),
          ),
          sanctuaryEngineProvider.overrideWithValue(engine),
        ],
        child: const MaterialApp(home: KiChatScreen()),
      ),
    );
    await tester.pump();
  }

  /// Öffnet das Auswahl-Blatt aus der Kopfzeile.
  ///
  /// DER WEG: über den Tooltip der Kopfzeile (ein eigener Fingerzeig -
  /// in der Kopfzeile stecken mehrere tippbare Elemente, die Kopfzeile
  /// selbst ist die mit dem Tooltip "Modell oder Rolle wechseln").
  ///
  /// GEBOUNDEN PUMPEN: während die KI schreibt, läuft ein
  /// Lade-Kreis - ein pumpAndSettle würde auf ihn ewig warten.
  Future<void> oeffneBlatt(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Modell oder Rolle wechseln'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(SanctuaryAuswahlSheet), findsOneWidget);
  }

  group('Die Kopfzeile zeigt Modell und Rolle', () {
    testWidgets('am Anfang steht der Platzhalter "Modell und Rolle wählen"', (
      tester,
    ) async {
      await baueChat(tester, engine: _FakeEngine());

      // NUTZERWUNSCH (21.12.2026): "AM CHAT-ANFANG (solange kein
      // Modell gewählt/kein Gespräch): die Kopfzeile zeigt 'Modell
      // wahlen und Rolle wahlen' (oder ähnlich) als Platzhalter -
      // erst nach der Auswahl stehen die Werte dort."
      expect(find.text('Modell und Rolle wählen'), findsOneWidget);
      expect(find.text('Tippen öffnet die Auswahl'), findsOneWidget);
      expect(find.text('Rolle: Unterstützung'), findsNothing);
    });

    testWidgets('das gewählte Modell und die Rolle stehen im Kopf', (
      tester,
    ) async {
      await baueChat(tester, engine: _FakeEngine());

      // ERST NACH DER AUSWAHL stehen die Werte dort (siehe oben).
      await oeffneBlatt(tester);
      await tester.tap(find.text('Gemma 4 E2B'));
      await tester.pumpAndSettle();

      // DER NUTZERWUNSCH: "zeigt DAS GEWÄHLTE MODELL UND DIE ROLLE".
      expect(find.text('Gemma 4 E2B'), findsWidgets);
      expect(find.text('Rolle: Unterstützung'), findsOneWidget);
    });

    testWidgets('Tippen öffnet die Auswahl (Modell und Rolle)', (tester) async {
      await baueChat(tester, engine: _FakeEngine());
      await oeffneBlatt(tester);

      expect(find.text('Modell und Rolle'), findsOneWidget);
      // Alle importierten Modelle sind wählbar (mit ihrem gekürzten
      // Namen, NUTZERWUNSCH 21.12.2026 - die Datei bleibt als kleine
      // Zusatzzeile sichtbar).
      expect(find.text('Gemma 4 E2B'), findsWidgets);
      expect(find.text('zweites-modell'), findsWidgets);
      expect(find.textContaining('zweites-modell.gguf'), findsWidgets);
      // Die drei Rollen MIT ihren Erläuterungen (NUTZERWUNSCH 20.12.2026:
      // "die drei Rollen 'Unterhalten/Unterstützung/Nachdenken' mit
      // ihren Erläuterungen").
      expect(find.text('Unterhalten'), findsOneWidget);
      expect(find.text('Unterstützung'), findsOneWidget);
      expect(find.text('Nachdenken'), findsOneWidget);
      expect(
        find.textContaining('einfach plaudern und ablenken'),
        findsOneWidget,
      );
      expect(find.textContaining('auf dem Herzen liegt'), findsOneWidget);
      expect(find.textContaining('gründlich durchdenken'), findsOneWidget);
    });
  });

  group('Das Wechseln wirkt sofort', () {
    testWidgets('eine andere Rolle erscheint in der Kopfzeile', (tester) async {
      await baueChat(tester, engine: _FakeEngine());
      // ZUERST DAS MODELL WÄHLEN: erst nach der Auswahl stehen die
      // Werte im Kopf (der Platzhalter siehe oben).
      await oeffneBlatt(tester);
      await tester.tap(find.text('Gemma 4 E2B'));
      await tester.pumpAndSettle();
      // DAS BLATT SCHLIESSEN (ein Tipp auf die Abdeckung darüber).
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await oeffneBlatt(tester);

      await tester.tap(find.text('Nachdenken'));
      await tester.pumpAndSettle();

      expect(find.text('Rolle: Nachdenken'), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(KiChatScreen)),
      );
      expect(
        container.read(sanctuaryInferenzProvider).rolle,
        SanctuaryGespraechsrolle.nachdenken,
      );
    });

    testWidgets('ein anderes Modell erscheint in der Kopfzeile', (
      tester,
    ) async {
      await baueChat(tester, engine: _FakeEngine());
      await oeffneBlatt(tester);

      await tester.tap(find.text('zweites-modell'));
      await tester.pumpAndSettle();

      // Die Kopfzeile zeigt jetzt das neue Modell (oben im Kopf).
      final kopf = find.descendant(
        of: find.byType(AppBar),
        matching: find.text('zweites-modell'),
      );
      expect(kopf, findsOneWidget);
    });
  });

  group('Während die KI schreibt', () {
    testWidgets('ist der Modellwechsel gesperrt - mit klarem Hinweis', (
      tester,
    ) async {
      final engine = _FakeEngine();
      await baueChat(tester, engine: engine);

      // EINE LAUFENDE REFLEXION: das Modell hält die Erzeugung offen.
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byType(TextField), 'Hallo');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();

      await oeffneBlatt(tester);

      // DER NUTZERWUNSCH: "Während eines laufenden Beitrags gesperrt
      // (mit klarem Hinweis)."
      expect(
        find.text(
          'Während die KI schreibt, kannst du das Modell nicht wechseln.',
        ),
        findsOneWidget,
      );
      // Das andere Modell lässt sich NICHT wählen.
      await tester.tap(find.text('zweites-modell'), warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(KiChatScreen)),
      );
      expect(container.read(gewaehltesModellProvider), isNull);
      // Das Entladen ist gesperrt, mit seinem Hinweis.
      expect(find.text('Modell entladen'), findsOneWidget);
      expect(
        find.text(
          'Während eine Reflexion läuft: erst abbrechen, dann entladen.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('bleiben die Rollen wählbar', (tester) async {
      final engine = _FakeEngine();
      await baueChat(tester, engine: engine);
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byType(TextField), 'Hallo');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();

      await oeffneBlatt(tester);
      await tester.tap(find.text('Unterhalten'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final container = ProviderScope.containerOf(
        tester.element(find.byType(KiChatScreen)),
      );
      expect(
        container.read(sanctuaryInferenzProvider).rolle,
        SanctuaryGespraechsrolle.unterhalten,
      );
    });

    testWidgets('nach dem Lauf ist der Modellwechsel wieder möglich', (
      tester,
    ) async {
      final engine = _FakeEngine(haeltOffen: false);
      await baueChat(tester, engine: engine);
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byType(TextField), 'Hallo');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump(const Duration(milliseconds: 100));
      }

      await oeffneBlatt(tester);
      expect(
        find.text(
          'Während die KI schreibt, kannst du das Modell nicht wechseln.',
        ),
        findsNothing,
      );
      await tester.tap(find.text('zweites-modell'));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(KiChatScreen)),
      );
      expect(
        container.read(gewaehltesModellProvider)?.pfad,
        contains('zweites'),
      );
    });
  });

  group('Das Entladen steckt in der Auswahl', () {
    testWidgets('das Blatt entlädt das Modell', (tester) async {
      final engine = _FakeEngine(haeltOffen: false);
      await baueChat(tester, engine: engine);
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(find.byType(TextField), 'Hallo');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(engine.istGeladen, isTrue);

      await oeffneBlatt(tester);
      // Das geladene Modell ist als "geladen" gekennzeichnet.
      expect(find.text('geladen'), findsOneWidget);
      await tester.tap(find.text('Modell entladen'));
      await tester.pumpAndSettle();

      expect(engine.freigegeben, isTrue);
      expect(engine.istGeladen, isFalse);
    });
  });
}
