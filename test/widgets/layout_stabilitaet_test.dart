// LAGE-STABILITÄT: ein MESS-TEST gegen das "Geruckel" (NUTZERBEFUND
// 18.12.2026).
//
// DER BEFUND: "Wenn man eines auswählt sind ganz kurz alle drei
// Optionen in einer Reihe, bis sie dann wieder in zwei Reihen sind.
// Bitte dieses Geruckel fixen (gibt es manchmal auch an anderen
// Stellen, z.B. Transit Spark wo man sich selbst beschreibt,
// verschieben sich die Felder auch). Generell gibt es in der App
// öfters für ganz kurz etwas angezeigt und dann ist es schnell weg
// (z.B. die Vervollständigung des Profils beim App-Start ist sie ganz
// kurz zu sehen)."
//
// WAS HIER GEPRÜFT WIRD: nicht "es sieht gut aus", sondern ZAHLEN.
// Vor und nach jeder Zustandsänderung werden die POSITIONEN und
// GRÖSSEN der betroffenen Elemente gemessen. Ein Sprung größer als
// 0,5 px ist ein Fehler - mit lesbaren Ausgaben ("X ist um 12,0 px
// nach unten gewandert").
//
// WARUM DAS GEGEN DIE ALTE AUSFÜHRUNG ROT IST:
//   * Die alten Rollen-Chips wuchsen beim Auswählen um ihren Haken -
//     der Wrap brach um, die Reihe wurde zu zwei Reihen (genau der
//     Befund). Gemessen in "Rollen" und bewiesen in der Gegenprobe
//     "der alte Chip-Aufbau".
//   * Die alte Transit-Auswahl schob den Text zur Farbwahl als neues
//     Element dazwischen - das Raster darunter sprang nach unten
//     (gemessen in "Farbwahl").
//   * Die alten Wert-Chips der Transit-Auswahl wuchsen wie die
//     Rollen-Chips um ihren Haken (gemessen in "Wert-Chips").
//   * Die alte Fortschritts-Karte rechnete im ersten Frame mit einem
//     leeren Profil und blitzte auf (gemessen in "Profil-Hinweis").
// Dass die MESSUNG selbst hinsieht, beweisen die Gegenproben am Ende
// der Datei: der alte Chip-Aufbau UND ein absichtlich verschobenes
// Element müssen gemeldet werden.
//
// ACHTUNG ANIMATIONEN: vor jedem Messen läuft pumpAndSettle - gemessen
// wird die ENDLAGE. Und nach jedem Vergleich wird erneut gepumpt und
// noch einmal gemessen: nichts darf nachschwingen (ein Geruckel lebt
// auch von Nachzittern).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/habitude_level.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/models/transit/transit_models.dart';
import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/screens/swipe/transit_radar_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/widgets/home/profil_fortschritt_karte.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_auswahl_sheet.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_rollen.dart';

/// Eine gemessene Lage: Position (dx, dy) und Größe.
typedef Lage = ({double dx, double dy, double breite, double hoehe});

/// Misst die Lage aller Ziele und liefert sie als Karte.
///
/// DER WEG: ein Finder je Element - gemessen wird sein Rechteck auf
/// dem Bildschirm. Über die Namen in der Karte sagt ein Fehlfall
//  später, WELCHES Element gesprungen ist.
Map<String, Lage> missLage(WidgetTester tester, Map<String, Finder> ziele) {
  final lagen = <String, Lage>{};
  for (final eintrag in ziele.entries) {
    final kasten = tester.getRect(eintrag.value);
    lagen[eintrag.key] = (
      dx: kasten.left,
      dy: kasten.top,
      breite: kasten.width,
      hoehe: kasten.height,
    );
  }
  return lagen;
}

/// Die Unterschiede zweier Messungen - jeder Sprung größer als
/// [toleranz] px als lesbare Zeile.
///
/// NUTZERWUNSCH: im Fehlfall soll man sehen, was passiert ist ("X ist
/// um 12 px nach unten gewandert") - keine Zahlenfriedhöfe.
List<String> lageProbleme(
  Map<String, Lage> vorher,
  Map<String, Lage> nachher, {
  double toleranz = 0.5,
}) {
  String zahl(double wert) =>
      wert.abs().toStringAsFixed(1).replaceAll('.', ',');
  final probleme = <String>[];
  for (final name in vorher.keys) {
    final a = vorher[name]!;
    final b = nachher[name];
    if (b == null) {
      probleme.add('$name fehlt nach der Änderung');
      continue;
    }
    final dx = b.dx - a.dx;
    final dy = b.dy - a.dy;
    if (dx.abs() > toleranz) {
      probleme.add(
        '$name ist um ${zahl(dx)} px ${dx > 0 ? 'nach rechts' : 'nach links'} gewandert',
      );
    }
    if (dy.abs() > toleranz) {
      probleme.add(
        '$name ist um ${zahl(dy)} px ${dy > 0 ? 'nach unten' : 'nach oben'} gewandert',
      );
    }
    final db = b.breite - a.breite;
    if (db.abs() > toleranz) {
      probleme.add(
        '$name ist um ${zahl(db)} px ${db > 0 ? 'breiter' : 'schmaler'} geworden',
      );
    }
    final dh = b.hoehe - a.hoehe;
    if (dh.abs() > toleranz) {
      probleme.add(
        '$name ist um ${zahl(dh)} px ${dh > 0 ? 'höher' : 'niedriger'} geworden',
      );
    }
  }
  return probleme;
}

/// Misst die Lage - NACH dem Settle und einem weiteren Pump.
///
/// NUTZERWUNSCH: "ausgerechnet die KURZEN Übergänge sind das
/// Geruckel" - deshalb wird die Endlage gemessen und zusätzlich
/// geprüft, dass nichts weiter nachschwingt (siehe die zweite Messung
/// in den Tests).
Future<Map<String, Lage>> missStabil(
  WidgetTester tester,
  Map<String, Finder> ziele,
) async {
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 400));
  return missLage(tester, ziele);
}

/// Die Hauptprüfung: vorher und nachher müssen dieselbe Lage haben.
void erwarteGleicheLage(
  Map<String, Lage> vorher,
  Map<String, Lage> nachher, {
  required String anlass,
}) {
  expect(
    lageProbleme(vorher, nachher),
    isEmpty,
    reason: 'Geruckel $anlass:\n${lageProbleme(vorher, nachher).join('\n')}',
  );
}

/// Prüft zusätzlich: nach einem erneuten Pump bewegt sich nichts mehr
/// (kein Nachschwingen).
Future<void> erwarteOhneNachschwingen(
  WidgetTester tester,
  Map<String, Lage> stand,
  Map<String, Finder> ziele, {
  required String anlass,
}) async {
  await tester.pump(const Duration(milliseconds: 600));
  erwarteGleicheLage(
    stand,
    await missStabil(tester, ziele),
    anlass: '$anlass (nach erneutem Pumpen)',
  );
}

/// Die Karte zu einer Rolle (Name + Erläuterung).
Finder rolleKarte(String name) => find.ancestor(
  of: find.text(name),
  matching: find.byType(SanctuaryRolleKarte),
);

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
SanctuaryModell _modell(String name) => SanctuaryModell(
  pfad: '/geraet/sanctuary/$name',
  groesseBytes: 2048 * 1024,
  importiertAm: DateTime(2026, 11, 28),
);

/// Der Keystore ohne Plugin - mit einer Bremse, damit das Laden des
/// Profils im Test WIRKLICH asynchron bleibt (sonst wäre der
/// Lade-Zustand schon vor dem ersten Frame wieder weg).
class _TraegeSecureStore extends SecureProfileStore {
  /// Solange unvollendet, ist das Profil noch "unterwegs".
  final Completer<void> frei = Completer<void>();

  /// Was nach dem Bremse-Lösen als Profil zurückkommt.
  String? inhalt;

  @override
  Future<String?> read() async {
    await frei.future;
    return inhalt;
  }

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

void main() {
  /// Die Ersetzungen für den Vorbereitungs-Bildschirm.
  List<Override> ersetzungen({List<SanctuaryModell>? modelle}) => <Override>[
    localStorageProvider.overrideWithValue(_Speicher()),
    sanctuaryModellServiceProvider.overrideWithValue(
      _FakeDienst(modelle ?? <SanctuaryModell>[]),
    ),
    sanctuaryEngineProvider.overrideWithValue(_FakeEngine()),
  ];

  /// Baut das Auswahl-Blatt der Chat-Kopfzeile (Modell und Rolle).
  ///
  /// NUTZERWUNSCH (20.12.2026): Der Vorbereitungs-Bildschirm ist
  /// entfallen - die Auswahl lebt jetzt im Blatt der Kopfzeile
  /// (SanctuaryAuswahlSheet), gemessen wird dieselbe Stabilität.
  Future<void> baueAuswahl(
    WidgetTester tester, {
    List<SanctuaryModell>? modelle,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: ersetzungen(modelle: modelle),
        child: const MaterialApp(home: Scaffold(body: SanctuaryAuswahlSheet())),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('Die Rollen-Auswahl springt nicht', () {
    testWidgets('drei Rollen und ihre Umgebung bleiben beim Auswählen', (
      tester,
    ) async {
      await baueAuswahl(tester);

      final ziele = <String, Finder>{
        'Titel': find.text('Wobei soll ich helfen?'),
        'Hinweis': find.textContaining('Die Rolle bestimmt'),
        'Rolle Unterhalten': rolleKarte('Unterhalten'),
        'Rolle Unterstützung': rolleKarte('Unterstützung'),
        'Rolle Nachdenken': rolleKarte('Nachdenken'),
        'Erläuterung Unterstützung': find.textContaining(
          'auf dem Herzen liegt',
        ),
        'Blatt-Titel': find.text('Modell und Rolle'),
      };
      final vorher = await missStabil(tester, ziele);

      // DIE ZUSTANDSÄNDERUNG: eine Rolle antippen.
      await tester.tap(find.text('Nachdenken'));
      final nachher = await missStabil(tester, ziele);

      erwarteGleicheLage(
        vorher,
        nachher,
        anlass: 'nach dem Antippen einer Rolle',
      );
      await erwarteOhneNachschwingen(
        tester,
        nachher,
        ziele,
        anlass: 'nach dem Antippen einer Rolle',
      );
    });
  });

  group('Die Modell-Zeilen springen nicht', () {
    testWidgets('die Zeilen und ihre Umgebung bleiben beim Auswählen', (
      tester,
    ) async {
      await baueAuswahl(
        tester,
        modelle: <SanctuaryModell>[_modell('eins.gguf'), _modell('zwei.gguf')],
      );

      // STABIL (NUTZERWUNSCH 20.12.2026): die Modell-Zeilen haben
      // einen festen Häkchen-Slot wie die Rollen-Karten - beim
      // Auswählen ändert sich nur die Farbe. (21.12.2026: die Zeile
      // zeigt den gekürzten Namen "eins", die Datei bleibt als kleine
      // Zusatzzeile - gemessen wird an dieser Zeile.)
      final ziele = <String, Finder>{
        'Zeile eins': find.ancestor(
          of: find.textContaining('eins.gguf'),
          matching: find.byType(Card),
        ),
        'Zeile zwei': find.ancestor(
          of: find.textContaining('zwei.gguf'),
          matching: find.byType(Card),
        ),
        'Wahlzeile': find.text('Modell für die Reflexion'),
        'Blatt-Titel': find.text('Modell und Rolle'),
      };
      final vorher = await missStabil(tester, ziele);

      // DIE ZUSTANDSÄNDERUNG: das andere Modell antippen (vorher
      // wuchs dabei der Haken des Chips, und der Wrap brach um).
      await tester.tap(find.textContaining('zwei.gguf'));
      final nachher = await missStabil(tester, ziele);

      erwarteGleicheLage(
        vorher,
        nachher,
        anlass: 'nach dem Antippen einer Modell-Zeile',
      );
      await erwarteOhneNachschwingen(
        tester,
        nachher,
        ziele,
        anlass: 'nach dem Antippen einer Modell-Zeile',
      );
    });
  });

  group('Die Transit-Auswahl ("Wie siehst du gerade aus?") springt nicht', () {
    /// Öffnet das Merkmals-Sheet (wie die App: über die öffentliche
    /// Zeigefunktion, siehe test/transit/transit_tag_values_test.dart).
    Future<void> oeffneSheet(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 4800);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    await showTransitTagPickerSheet(
                      context,
                      titleKey: 'transit.self.title',
                      hintKey: 'transit.self.hint',
                      requireSelection: false,
                    );
                  },
                  child: const Text('oeffnen'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('oeffnen'));
      await tester.pumpAndSettle();
    }

    testWidgets('Wert-Chips bleiben beim Auswählen an Ort und Stelle', (
      tester,
    ) async {
      await oeffneSheet(tester);

      // EIN MERKMAL MIT WERTELISTE (Haarlänge, Frisur, ...).
      final tag = TransitTag.catalog.firstWhere((t) => t.hasValues);
      final merkmal = L10n.tWithoutContext(tag.labelKey);
      final werte = [
        for (final wert in tag.availableValues.take(2))
          L10n.tWithoutContext('transit.value.$wert'),
      ];

      // Das Merkmal wählen - seine Werte erscheinen darunter (das ist
      // neuer Inhalt und darf wachsen).
      await tester.ensureVisible(find.text(merkmal));
      await tester.pumpAndSettle();
      await tester.tap(find.text(merkmal));
      await tester.pumpAndSettle();

      // ERST JETZT wird gemessen: sichtbar gemacht, damit vorher und
      // nachher dieselbe Scrolllage haben.
      await tester.ensureVisible(find.text(werte[0]));
      await tester.pumpAndSettle();

      final ziele = <String, Finder>{
        'Suchfeld': find.byType(TextField).first,
        'Zähler': find.textContaining(RegExp(r'^\d+ gewählt')),
        'Kategorie-Hinweis': find.textContaining('Je Kategorie'),
        'Wert 1': find.text(werte[0]),
        'Wert 2': find.text(werte[1]),
        'Senden-Knopf': find.text('Funken'),
      };
      final vorher = await missStabil(tester, ziele);

      // DIE ZUSTANDSÄNDERUNG: einen Wert antippen (vorher wuchs dabei
      // der Haken des Chips, und die Reihe darunter brach um).
      await tester.tap(find.text(werte[0]));
      final nachher = await missStabil(tester, ziele);

      erwarteGleicheLage(
        vorher,
        nachher,
        anlass: 'nach dem Antippen eines Wert-Chips',
      );
      await erwarteOhneNachschwingen(
        tester,
        nachher,
        ziele,
        anlass: 'nach dem Antippen eines Wert-Chips',
      );
    });

    testWidgets('die Farbwahl schiebt dem Raster nichts dazwischen', (
      tester,
    ) async {
      await oeffneSheet(tester);

      // EIN FARBIGES MERKMAL (Haarfarbe, ...).
      final tag = TransitTag.catalog.firstWhere((t) => t.colorizable);
      final merkmal = L10n.tWithoutContext(tag.labelKey);
      final farbe = tag.availableColors.first;
      final farbName = L10n.tWithoutContext(TransitTag.colorLabelKey(farbe));

      await tester.ensureVisible(find.text(merkmal));
      await tester.pumpAndSettle();
      await tester.tap(find.text(merkmal));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byTooltip(farbName));
      await tester.pumpAndSettle();

      // Der Zähler heißt "n gewählt" - die Farbwahl-Zeile darunter
      // ("Keine gewählt") hat eigenen Text und wird deshalb über ihr
      // Nachbar gemessen: das Raster UND alles darunter.
      final ziele = <String, Finder>{
        'Suchfeld': find.byType(TextField).first,
        'Zähler': find.textContaining(RegExp(r'^\d+ gewählt')),
        'Farbe im Raster': find.byTooltip(farbName),
        'Senden-Knopf': find.text('Funken'),
      };
      final vorher = await missStabil(tester, ziele);

      // DIE ZUSTANDSÄNDERUNG: eine Farbe antippen (vorher schob sich
      // dabei der Text der Farbwahl neu dazwischen, und alles
      // darunter - das Raster, das Notizfeld, der Knopf - sprang).
      await tester.tap(find.byTooltip(farbName));
      final nachher = await missStabil(tester, ziele);

      erwarteGleicheLage(
        vorher,
        nachher,
        anlass: 'nach dem Antippen einer Farbe',
      );
      await erwarteOhneNachschwingen(
        tester,
        nachher,
        ziele,
        anlass: 'nach dem Antippen einer Farbe',
      );
    });
  });

  group('Der Profil-Hinweis blitzt nicht auf', () {
    testWidgets('beim Laden steht gar nichts - und danach bleibt es', (
      tester,
    ) async {
      final speicher = _TraegeSecureStore();
      // BREIT GENUG: die Schrift des Tests (Ahem) ist kastenbreit -
      // auf einer schmalen Fläche würden die Textzeilen umbrechen, und
      // ein Umbruch MEHR wäre ein Höhenunterschied. Hier bleibt jede
      // Zeile einzeilig (Titel, Balken, "Es fehlt noch: ...").
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStorageProvider.overrideWithValue(_Speicher()),
            secureProfileStoreProvider.overrideWithValue(speicher),
            // Der Profil-Provider bleibt der ECHTE - nur sein Speicher
            // ist nachgebaut. Der echte meldet das Ende des Ladens
            // (profileGeladenProvider), und genau darauf wartet die
            // Fortschritts-Karte.
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: Column(
                children: [ProfilFortschrittKarte(), Text('MARKER')],
              ),
            ),
          ),
        ),
      );
      // NUR EIN FRAME: das Profil ist noch unterwegs (die Bremse im
      // Speicher hält das Laden offen).
      await tester.pump();

      // KEIN AUFBLITZEN (NUTZERBEFUND 19.12.2026): "Das mit dem
      // Vortschritt ... ploppt immer noch kurz auf und verschwindet
      // dann." Im ersten Frame darf weder die fertige Karte noch ein
      // Platzhalter stehen: die Karte DARF nach dem Laden fehlen (bei
      // vollständigem Profil), und was fehlen darf, darf vorher
      // überhaupt nichts zeigen - ein Lade-Platzhalter wäre selbst das
      // Aufblitzen.
      expect(
        find.textContaining('Dein Profil ist zu'),
        findsNothing,
        reason:
            'Der Hinweis blitzte beim App-Start mit einer falschen '
            'Zahl auf.',
      );
      expect(
        find.textContaining('Dein Profil wird geladen'),
        findsNothing,
        reason:
            'Auch ein Lade-Platzhalter poppt bei vollständigem Profil '
            'auf und verschwindet wieder - deshalb steht beim Laden '
            'gar nichts.',
      );

      // DAS LADEN FERTIG MACHEN: die Bremse lösen.
      //
      // Das gespeicherte Profil ist FAST vollständig - es fehlt nur
      // die Musik. Die Zeile "Es fehlt noch: ..." bleibt damit
      // einzeilig.
      const fastVoll = UserProfile(
        id: 'test',
        name: 'Mara',
        bio: 'Hallo',
        photos: <String>['bild.jpg'],
        interests: <String>['musik'],
        introText: 'Hallo zusammen',
      );
      speicher.inhalt = jsonEncode(fastVoll.toJson());
      speicher.frei.complete();
      await tester.pumpAndSettle();

      // DANACH: die Karte ist da (mit dem echten Stand) ...
      expect(
        find.textContaining('Dein Profil ist zu'),
        findsOneWidget,
        reason: 'Nach dem Laden zeigt die Karte den echten Stand.',
      );
      // ... und sie BLEIBT liegen: ab ihrem Erscheinen bewegt sich
      // nichts mehr (kein Nachschwingen, kein zweites Umschalten).
      final ziele = <String, Finder>{'Marke': find.text('MARKER')};
      final stand = await missStabil(tester, ziele);
      await erwarteOhneNachschwingen(
        tester,
        stand,
        ziele,
        anlass: 'nach dem Erscheinen der Fortschritts-Karte',
      );
    });

    testWidgets('vollständiges Profil: die Karte erscheint überhaupt nie', (
      tester,
    ) async {
      // DAS IST DER BEFUND (NUTZERBEFUND 19.12.2026): "ploppt immer
      // noch kurz auf und verschwindet dann." Für ein Profil, das
      // vollständig ist, darf die Karte zu KEINEM Zeitpunkt da sein -
      // nicht als fertige Rechnung und nicht als Platzhalter.
      final speicher = _TraegeSecureStore();
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStorageProvider.overrideWithValue(_Speicher()),
            secureProfileStoreProvider.overrideWithValue(speicher),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: Column(
                children: [ProfilFortschrittKarte(), Text('MARKER')],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final ziele = <String, Finder>{'Marke': find.text('MARKER')};
      final vorher = missLage(tester, ziele);

      // ALLES AUSGEFÜLLT: Foto, Über mich, Interessen, Vorstellung,
      // Musik und Gewohnheiten.
      const vollstaendig = UserProfile(
        id: 'test',
        name: 'Mara',
        bio: 'Hallo',
        photos: <String>['bild.jpg'],
        interests: <String>['musik'],
        introText: 'Hallo zusammen',
        musicLiked: <String>['Jazz'],
        smoking: HabitudeLevel.never,
      );
      speicher.inhalt = jsonEncode(vollstaendig.toJson());
      speicher.frei.complete();
      final nachher = await missStabil(tester, ziele);

      expect(
        find.textContaining('Dein Profil'),
        findsNothing,
        reason:
            'Für ein vollständiges Profil darf die Karte nie sichtbar '
            'werden - auch nicht kurz.',
      );
      // Und weil nichts erscheint, rückt auch nichts darunter herum.
      erwarteGleicheLage(
        vorher,
        nachher,
        anlass: 'beim Laden eines vollständigen Profils',
      );
      await erwarteOhneNachschwingen(
        tester,
        nachher,
        ziele,
        anlass: 'beim Laden eines vollständigen Profils',
      );
    });
  });

  group('Gegenproben: die Messung sieht das Springen', () {
    testWidgets('der alte Chip-Aufbau wird als Sprung gemeldet', (
      tester,
    ) async {
      // DER AUFBAU VOR DEM FIX: ChoiceChips in einem Wrap, deren
      // Haken beim Auswählen die Breite ändert (genau der Befund
      // "alle drei Optionen in einer Reihe, bis sie dann wieder in
      // zwei Reihen sind"). Dieser Test MUSS die Bewegung melden -
      // sonst wäre die Messung oben eine Alibi-Prüfung.
      await tester.binding.setSurfaceSize(const Size(220, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const MaterialApp(home: _AlterChipAufbau()));
      await tester.pumpAndSettle();

      final ziele = <String, Finder>{
        'Chip eins': find.text('eins'),
        'Chip zwei': find.text('zwei'),
        'Chip drei': find.text('drei'),
      };
      final vorher = await missStabil(tester, ziele);
      await tester.tap(find.text('eins'));
      final nachher = await missStabil(tester, ziele);

      final probleme = lageProbleme(vorher, nachher);
      expect(
        probleme,
        isNotEmpty,
        reason:
            'Der alte Chip-Aufbau wächst beim Auswählen um seinen '
            'Haken - wenn die Messung das NICHT sieht, prüft sie '
            'nichts.',
      );
      expect(
        probleme.join('\n'),
        contains('px'),
        reason: 'Die Ausgabe soll lesbar sagen, was gewandert ist.',
      );
    });

    testWidgets('ein absichtlich verschobenes Element wird gemeldet', (
      tester,
    ) async {
      // DER GEGENBEWEIS MIT FESTEM WERT: ein Element wächst beim
      // Antippen um genau 12 px - alles darunter muss als "um 12,0 px
      // nach unten gewandert" gemeldet werden.
      await tester.binding.setSurfaceSize(const Size(400, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const MaterialApp(home: _VerschobenesElement()));
      await tester.pumpAndSettle();

      final ziele = <String, Finder>{'Marke': find.text('MARKER')};
      final vorher = await missStabil(tester, ziele);
      await tester.tap(find.text('springen lassen'));
      final nachher = await missStabil(tester, ziele);

      final probleme = lageProbleme(vorher, nachher);
      expect(probleme, hasLength(1), reason: probleme.join('\n'));
      expect(probleme.single, contains('12,0 px'));
      expect(probleme.single, contains('nach unten'));
    });
  });
}

/// Der Chip-Aufbau VOR dem Fix (Gegenprobe): die Haken der
/// ChoiceChips ändern beim Auswählen die Breite.
class _AlterChipAufbau extends StatefulWidget {
  const _AlterChipAufbau();

  @override
  State<_AlterChipAufbau> createState() => _AlterChipAufbauState();
}

class _AlterChipAufbauState extends State<_AlterChipAufbau> {
  String? gewaehlt;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final name in const ['eins', 'zwei', 'drei'])
            ChoiceChip(
              label: Text(name),
              selected: gewaehlt == name,
              onSelected: (_) => setState(() => gewaehlt = name),
            ),
        ],
      ),
    );
  }
}

/// Ein Element, das beim Antippen um genau 12 px wächst (Gegenprobe).
class _VerschobenesElement extends StatefulWidget {
  const _VerschobenesElement();

  @override
  State<_VerschobenesElement> createState() => _VerschobenesElementState();
}

class _VerschobenesElementState extends State<_VerschobenesElement> {
  bool gesprungen = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          ElevatedButton(
            onPressed: () => setState(() => gesprungen = true),
            child: const Text('springen lassen'),
          ),
          SizedBox(height: gesprungen ? 12 : 0),
          const Text('MARKER'),
        ],
      ),
    );
  }
}
