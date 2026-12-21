// Die gemeinsamen Bausteine der KI-Chat-Tests (NUTZERWUNSCH 21.12.2026).
//
// DER WEG: Die Fälschungen (Speicher, Engine, Modell-Dienst) und der
// Aufbau des Chats leben hier EINMAL - die vier neuen Prüf-Dateien
// (Geist und Rahmen, Modell-Namen, Eingabe und Plus-Menü,
// Antwort-Aktionen) benutzen dieselben Wege. Eine Kopie je Datei wäre
// irgendwann vier leicht verschiedene Wahrheiten geworden.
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

/// Der schnelle Zwischenspeicher (Einstellungen und Modell-Namen).
class TestSpeicher implements LocalStorage {
  final Map<String, String> daten = <String, String>{};

  @override
  Future<void> saveString(String key, String value) async => daten[key] = value;

  @override
  Future<String?> getString(String key) async => daten[key];

  @override
  Future<void> saveBool(String key, bool value) async =>
      daten[key] = value.toString();

  @override
  Future<bool?> getBool(String key) async =>
      daten[key] == null ? null : daten[key] == 'true';

  @override
  Future<void> remove(String key) async => daten.remove(key);

  @override
  Future<void> saveInt(String key, int value) async =>
      daten[key] = value.toString();

  @override
  Future<int?> getInt(String key) async =>
      daten[key] == null ? null : int.tryParse(daten[key]!);
}

/// Die nachgebaute Engine (ohne llama.cpp).
///
/// [stuecke] werden am Stück geliefert. Danach bleibt die Erzeugung
/// über [offen] stehen (für das Live-Wachstum), solange [haeltOffen]
/// wahr ist - ein Abschluss über [beenden] schließt den Strom. Mit
/// [haeltOffen] falsch endet der Lauf nach den Stücken von selbst.
class TestEngine implements SanctuaryEngine {
  TestEngine({this.stuecke = const <String>[], this.haeltOffen = true});

  /// Die Stücke, die die Engine am Stück liefert.
  final List<String> stuecke;

  /// Hält die Erzeugung nach den Stücken offen (Live-Wachstum)?
  final bool haeltOffen;

  /// Die offene Erzeugung (das Live-Wachstum schickt hier hinein).
  final StreamController<String> offen = StreamController<String>.broadcast();

  /// Die Denkstufe jedes erzeuge-Aufrufs (in der Reihenfolge).
  final List<bool> denkstufen = <bool>[];

  /// Die Pfade jedes Lade-Aufrufs (in der Reihenfolge).
  final List<String> geladenePfade = <String>[];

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
    geladenePfade.add(pfad);
  }

  @override
  Stream<String> erzeuge(
    String systemPrompt,
    List<SanctuaryChatNachricht> verlauf, {
    int maxTokens = 384,
    double temperatur = 0.7,
    bool denkstufe = false,
  }) async* {
    denkstufen.add(denkstufe);
    for (final stueck in stuecke) {
      yield stueck;
    }
    if (haeltOffen) yield* offen.stream;
  }

  /// Beendet die laufende Erzeugung (das Stream-Ende).
  Future<void> beenden() async {
    if (!offen.isClosed) await offen.close();
  }

  @override
  Future<void> stopp() async {
    await beenden();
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
class TestDienst extends SanctuaryModellService {
  TestDienst(this.modelle);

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
SanctuaryModell testModell(String name) => SanctuaryModell(
  pfad: '/geraet/sanctuary/$name',
  groesseBytes: 2048 * 1024,
  importiertAm: DateTime(2026, 11, 28),
);

/// Der Speicher für die Gespräche (im Test eine Karte).
class TestGespraecheSpeicher implements SanctuaryGespraecheSpeicher {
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

/// Baut den Chat mit seinen Fälschungen und liefert den Container.
///
/// DER WEG: eigener Container (UncontrolledProviderScope) - der
/// Bildschirm und die Gesprächs-Verwaltung leben damit getrennt (wie
/// in der App beim Wechseln zwischen Bildschirmen).
Future<ProviderContainer> baueKiChat(
  WidgetTester tester, {
  List<SanctuaryModell>? modelle,
  TestEngine? engine,
  TestSpeicher? speicher,
  SanctuaryGespraecheSpeicher? gespraeche,
}) async {
  await tester.binding.setSurfaceSize(const Size(400, 2200));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final container = ProviderContainer(
    overrides: <Override>[
      localStorageProvider.overrideWithValue(speicher ?? TestSpeicher()),
      sanctuaryModellServiceProvider.overrideWithValue(
        TestDienst(
          modelle ??
              <SanctuaryModell>[testModell('gemma-4-e2b-it-q4_k_m.gguf')],
        ),
      ),
      sanctuaryEngineProvider.overrideWithValue(engine ?? TestEngine()),
      if (gespraeche != null)
        sanctuaryGespraecheSpeicherProvider.overrideWithValue(gespraeche),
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

/// Schreibt [text] in die Eingabe und sendet ihn.
///
/// Die eigene Tastatur wird zuerst zur System-Tastatur umgeschaltet
/// (wie in den älteren Tests) - dann tippt der Test direkt ins Feld.
Future<void> sendeText(WidgetTester tester, String text) async {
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
    await tester.pump(const Duration(milliseconds: 120));
  }
}

/// Öffnet das Plus-Menü in der Textblase.
Future<void> oeffnePlusMenue(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.add));
  await tester.pumpAndSettle();
}
