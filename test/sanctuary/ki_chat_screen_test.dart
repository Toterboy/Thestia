// Der KI-Reflexions-Chat - der eigene Bildschirm (NUTZERWUNSCH
// 18.12.2026: "Außerdem soll der KI-Chat ein eigenes Fenster/Screen
// sein.").
//
// WAS HIER GEPRÜFT WIRD:
//   * die Eingabe wie im Personen-Chat: Textfeld MIT Senden-Taste
//     rechts darin ("'Reflexion starten' unten - der soll nicht mehr da
//     sein") und die eigene Tastatur der App (SecureComposer),
//   * die FUSSZEILE ist die knappe Zeile "KI kann Fehler machen"
//     ('sanctuary.bannerKurz', REDESIGN 20.12.2026) - der lange
//     Banner-Text und "Was beschäftigt dich?" sind weg, und die Zusage
//     "bleibt auf diesem Gerät" steht im Chat NIE mehr (die Vorgabe ist
//     jetzt Inkognito, siehe sanctuary_inkognito.dart),
//   * oben rechts sitzt die Datenschutz-Vorgabe: erst das
//     Inkognito-Symbol (Inkognito an = wird nicht gespeichert), dann
//     der Hilfe-Knopf "Hilfe" - sichtbar nur, solange kein
//     Krisenhinweis da ist,
//   * das Schreiben blendet den Krisenhinweis mit den Notfallkontakten
//     ein - und der Hinweis lässt sich wegtippen,
//   * der Knopf in der Kopfzeile zeigt die Notfallkontakte (und das
//     Blatt lässt sich schließen),
//   * die Reflexion: ohne Modell startet nichts, das Modell lädt beim
//     Senden AUTOMATISCH (sichtbar als "Das Modell wird geladen …"),
//     die Antwort kommt Token für Token, ein Abbruch hält an, ein
//     gescheiterter Lauf wird gemeldet, die Antwort lässt sich
//     verwerfen,
//   * die ANTWORT des Modells wird auf Krisen geprüft (die Erkennung
//     liegt unter dem Modell, Plan 0.11.0),
//   * der KI-Regler aus den Einstellungen schaltet die Extras ab (und
//     an) - sichtbar begründet, nie still verschwunden,
//   * der Lade-Merker: nach einem Absturz beim Laden wagt "Trotzdem
//     versuchen" genau einen neuen Versuch - nie eine Endlosschleife.
//
// WAS HIER NICHT MEHR STEHT (REDESIGN 20.12.2026): die Statuszeile
// "Modell: geladen/entladen" und der Knopf "Modell entladen" sind aus
// dem Chat verschwunden - ihre Tests wohnen in ki_chat_modell_test.dart.
// Kopfzeile mit Modell und Rolle steht in ki_chat_kopf_test.dart, die
// Blasen samt Absender in ki_chat_verlauf_test.dart.
//
// DER WEG: Die Engine ist nachgebaut - auf dem Testrechner läuft kein
// llama.cpp (die native Bibliothek gibt es nur im Android-Build). Die
// Modelle sind vor dem Aufbau importiert (der Import selbst ist
// Modell-Verwaltung und bleibt im Sanctuary-Test geprüft).
//
// OHNE SCROLLEN: Die Fläche ist hoch gewählt, damit alles sichtbar
// bleibt - die Liste baut nur das, was im Bild ist.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/screens/sanctuary/ki_chat_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/chat/secure_composer.dart';
import 'package:thestia/widgets/chat/secure_keyboard.dart';
import 'package:thestia/widgets/profile/ai_badge.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_chat_blase.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_hinweise.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_inkognito.dart';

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
  _FakeEngine({
    this.stuecke = const <String>[],
    this.wirft = false,
    this.haeltOffen = true,
    this.unfallPfad,
    this.stirbtBeimLaden = false,
  });

  /// Die Token, die die Engine liefert.
  final List<String> stuecke;

  /// Wirft die Erzeugung einen Fehler?
  final bool wirft;

  /// Hält die Erzeugung offen (eine laufende Reflexion).
  ///
  /// DER WEG: Nur wer offen bleibt, zeigt den Abbruch-Knopf. Für die
  /// Prüfung der ANTWORT muss die Erzeugung dagegen zu Ende gehen -
  /// die Krisenprüfung der Antwort läuft erst nach dem letzten Token.
  final bool haeltOffen;

  /// Die offene Erzeugung (für [haeltOffen]).
  final StreamController<String> offen = StreamController<String>.broadcast();

  /// Wurde ein Modell geladen?
  bool geladen = false;

  /// Die Pfade, die geladen wurden (in der Reihenfolge).
  final List<String> geladenePfade = <String>[];

  /// Wurde die Erzeugung angehalten? (Audit 4, K2)
  bool gestoppt = false;

  /// Wurde das Modell wieder freigegeben? (Audit 4, H1)
  bool freigegeben = false;

  /// Der gemeldete Lade-Unfall (null = keiner).
  String? unfallPfad;

  /// Gilt die Sperre für den Unfall noch (derselbe Build)?
  bool unfallGesperrt = true;

  /// Simuliert den ERNEUTEN Absturz beim Laden: die Engine wirft die
  /// Verweigerung und legt den Merker wieder ab (wie nach einem
  /// echten Absturz, der den Merker zurücklässt).
  bool stirbtBeimLaden;

  /// Wie oft [laden] gerufen wurde (der Endlos-Loop-Prüfer).
  int ladeVersuche = 0;

  /// Die Pfade, die über "Trotzdem versuchen" freigegeben wurden.
  final List<String> sperreFreigegeben = <String>[];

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
    ladeVersuche++;
    if (stirbtBeimLaden) {
      // DER ERNEUTE ABSTURZ: wie im echten Leben bleibt der Merker
      // liegen - und die Sperre gilt wieder.
      unfallPfad = pfad;
      throw const SanctuaryEngineFehler(
        'lade_unfall',
        'Der letzte Ladeversuch hat die App beendet.',
      );
    }
    if (unfallGesperrt && unfallPfad != null) {
      // DIE VERWEIGERUNG: die echte Engine wirft, bevor sie lädt.
      throw const SanctuaryEngineFehler(
        'lade_unfall',
        'Der letzte Ladeversuch hat die App beendet.',
      );
    }
    geladen = true;
    geladenePfade.add(pfad);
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
    istGeladen = false;
    geladenerPfad = null;
  }

  @override
  Future<void> entladen() => aufraeumen();

  @override
  Future<String?> ladeUnfall() async => unfallPfad;

  @override
  Future<bool> ladeUnfallGesperrt(String pfad) async => unfallGesperrt;

  @override
  Future<void> ladeUnfallLoesen(String pfad) async {
    sperreFreigegeben.add(pfad);
    unfallPfad = null;
  }
}

/// Der Dienst-Ersatz (ohne echte Dateiarbeit).
class _FakeDienst extends SanctuaryModellService {
  /// Die Modelle, die der Screen sehen soll.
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

/// Ein importiertes Modell (für die Auswahl).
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

  /// Baut den Chat-Screen auf.
  Future<void> baueScreen(WidgetTester tester, {_FakeEngine? engine}) async {
    await tester.binding.setSurfaceSize(const Size(400, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(_Speicher()),
          sanctuaryModellServiceProvider.overrideWithValue(dienst),
          sanctuaryEngineProvider.overrideWithValue(engine ?? _FakeEngine()),
        ],
        child: const MaterialApp(home: KiChatScreen()),
      ),
    );
    await tester.pump();
  }

  /// Schreibt in das Eingabefeld des Chats.
  ///
  /// DER WEG: Das Feld der App ist gesperrt (die eigene Tastatur
  /// tippt darüber) - erst der Umschalter macht es zur
  /// System-Tastatur, in die der Test schreiben kann (wie in
  /// test/dating_hour/bereich_chat_test.dart).
  Future<void> schreibe(WidgetTester tester, String text) async {
    // Nur beim ersten Mal umschalten - danach tippt der Test schon in
    // die System-Tastatur (der Umschalter zeigt dann ein anderes
    // Symbol).
    final umschalter = find.byIcon(Icons.keyboard_outlined);
    if (umschalter.evaluate().isNotEmpty) {
      await tester.tap(umschalter);
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
  }

  /// Schreibt den Text und startet die Reflexion über die Senden-Taste.
  ///
  /// NUTZERWUNSCH (19.12.2026): "'Reflexion starten' unten - der soll
  /// nicht mehr da sein." - die Senden-Taste rechts im Eingabefeld
  /// startet (und hält während der Lauf an).
  ///
  /// DER WEG: In Schritten pumpen (wie in rest_sanctuary_test) - die
  /// Erzeugung läuft als Strom, und ein einzelner Sprung ließe Teile
  /// davon liegen.
  Future<void> reflexion(WidgetTester tester, String text) async {
    await schreibe(tester, text);
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  testWidgets('zeigt den kleinen Hinweis und die Chat-Eingabe', (tester) async {
    await baueScreen(tester);

    // DER KLEINE HINWEIS (NUTZERWUNSCH 19.12.2026): "Dieser Hinweis
    // mit 'KI kann Fehler machen', wenn man im Reflexionschat selbst
    // ist, kleiner irgendwo anzeigen." - als Fußzeile unter der
    // Eingabe, nicht mehr als große Karte über dem Gespräch. Der Text
    // ist die KURZE Fassung (REDESIGN 20.12.2026, 'sanctuary.bannerKurz').
    expect(find.byType(SanctuaryPflichtbanner), findsNothing);
    expect(
      find.descendant(
        of: find.byType(SanctuaryPflichtbannerKompakt),
        matching: find.textContaining('KI kann Fehler machen'),
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('KIs machen Fehler'),
      findsNothing,
      reason:
          'Der lange Banner-Text ist aus dem Chat verschwunden - die '
          'Fußzeile ist auf eine knappe Zeile geschrumpft.',
    );
    // "Und dieses 'Was beschäftigt dich ...' kann theoretisch auch weg."
    expect(find.text('Was beschäftigt dich?'), findsNothing);
    // KEINE WIEDERHOLUNGEN (NUTZERWUNSCH 19.12.2026): "Dieses
    // On-Device KI Badging. Das muss nicht unbedingt auf dem Screen
    // sein." Und: "außerdem haben wir jetzt Wiederholungen auf der
    // Seite." Das Badge ist weg, und die alte Zusage-Zeile "Dein Text
    // bleibt auf diesem Gerät" gibt es im Chat NIE mehr (REDESIGN
    // 20.12.2026): die Vorgabe ist jetzt "nicht speichern" (Inkognito
    // oben rechts), und wer behalten will, sagt es aktiv - eine
    // Speicher-Zusage hätte der Vorgabe widersprochen.
    expect(
      find.byType(AiBadge),
      findsNothing,
      reason: 'Die KI-Kennzeichnung ist im Chat eine Wiederholung.',
    );
    expect(
      find.textContaining('bleibt auf diesem Gerät'),
      findsNothing,
      reason:
          'Die Zusage "bleibt auf diesem Gerät" steht im Chat nie mehr '
          '- die Vorgabe ist Inkognito (wird nicht gespeichert).',
    );
    // DER KNOPF HEISST "HILFE" (NUTZERWUNSCH 19.12.2026): "Oben rechts
    // 'Hilfe anzeigen' kann einfach nur 'Hilfe' heißen, dann sieht es
    // cleaner aus."
    expect(
      L10n.tWithoutContext('sanctuary.kriseHilfeKnopf'),
      'Hilfe',
      reason: 'Der Knopf oben rechts heißt kurz "Hilfe".',
    );
    expect(
      find.text(L10n.tWithoutContext('sanctuary.kriseHilfeKnopf')),
      findsOneWidget,
    );
    // DIE EINGABE wie im Personen-Chat (NUTZERWUNSCH 19.12.2026):
    // Textfeld mit der Senden-Taste rechts darin - der Knopf
    // "Reflexion starten" ist weg.
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byIcon(Icons.send), findsOneWidget);
    expect(find.text('Reflexion starten'), findsNothing);
    // Und die eigene Tastatur der App ist da (ein Tippen auf das Feld
    // klappt sie auf).
    await tester.tap(find.byType(TextField));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byIcon(Icons.keyboard_hide_outlined), findsOneWidget);
  });

  testWidgets('die Fußzeile sitzt dicht an der Eingabe, nicht zu tief', (
    tester,
  ) async {
    // DIE SYSTEM-LEISTE (wie auf dem Gerät): ohne sie wäre der Befund
    // "zu niedrig, Luft dazwischen" im Test überhaupt nicht sichtbar -
    // in flutter_test sind die View-Padding sonst null.
    //
    // WICHTIG: Die FakeViewPadding-Werte sind PHYSIKALISCHE Pixel -
    // mit dem Test-DPR von 3 wären 24 also nur 8 logische Pixel. Deshalb
    // hier DPR 1, damit "24" auch 24 logische Pixel sind (die Höhe der
    // System-Leiste auf einem Gerät).
    tester.view.devicePixelRatio = 1.0;
    tester.view.viewPadding = const FakeViewPadding(bottom: 24);
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await baueScreen(tester);

    const systemLeiste = 24.0;
    final feld = tester.getRect(find.byType(TextField));
    final hinweis = tester.getRect(
      find.textContaining('KI kann Fehler machen'),
    );

    // WENIGER LUFT ZWISCHEN (NUTZERBEFUND 19.12.2026): "Also zwischen
    // der Sprechblase wo man reinschreiben kann und darunter ist noch
    // ein bisschen Luft." Vorher trennten 12 px Abstand PLUS die
    // System-Leiste die Eingabe von ihrem Hinweis.
    expect(
      hinweis.top - feld.bottom,
      lessThanOrEqualTo(8),
      reason:
          'Die KI-Fehler-Fußzeile rückt näher an die Eingabezeile '
          'heran (NUTZERBEFUND 19.12.2026).',
    );

    // UND NICHT ZU UNTEN (NUTZERBEFUND 19.12.2026): "ein kleines
    // bisschen weiter nach oben, weil es ein bisschen zu niedrig ist."
    // Der Hinweis bleibt KLAR über der System-Leiste.
    final hoehe = tester.getSize(find.byType(Scaffold)).height;
    expect(
      hinweis.bottom,
      lessThanOrEqualTo(hoehe - systemLeiste),
      reason:
          'Die Fußzeile liegt nicht mehr in der System-Leiste am '
          'unteren Rand.',
    );

    // UND SICHTBAR ÜBER DER TASTATUR: die eigene Tastatur klappt
    // unter der Fußzeile auf, der Hinweis bleibt lesbar. Die Tastatur
    // fährt animiert ein - deshalb mehrfach pumpen (der erste Frame
    // nach dem Tippen startet erst die Animation).
    await tester.tap(find.byType(TextField));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    final tastatur = tester.getRect(find.byType(SecureKeyboard));
    final hinweisOffen = tester.getRect(
      find.textContaining('KI kann Fehler machen'),
    );
    expect(
      hinweisOffen.bottom,
      lessThanOrEqualTo(tastatur.top),
      reason:
          'Der Hinweis bleibt sichtbar - er steht ÜBER der Tastatur, '
          'nicht dahinter.',
    );
  });

  testWidgets('das Schreiben blendet den Krisenhinweis ein', (tester) async {
    await baueScreen(tester);

    expect(find.text('Du bist nicht allein'), findsNothing);

    await schreibe(tester, 'Ich will nicht mehr leben.');
    await tester.pump();

    expect(find.text('Du bist nicht allein'), findsOneWidget);
    // Die Notfallkontakte stehen im Hinweis.
    expect(find.text('0800 111 0 111'), findsOneWidget);
    expect(find.text('116 123'), findsOneWidget);
    expect(find.text('112'), findsOneWidget);
    // DER HILFE-KNOPF TRITT ZURÜCK: solange der Krisenhinweis da ist,
    // bleibt die Hilfe-Fläche frei - die Notfallkontakte stehen schon
    // im Banner selbst (das eigene Herz-Symbol zählt hier nicht).
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byIcon(Icons.favorite_outline),
      ),
      findsNothing,
      reason:
          'Solange der Krisenhinweis da ist, steht kein Hilfeknopf daneben.',
    );
  });

  testWidgets('der Hinweis lässt sich wegtippen', (tester) async {
    await baueScreen(tester);

    await schreibe(tester, 'Ich will nicht mehr leben.');
    await tester.pump();
    expect(find.text('Du bist nicht allein'), findsOneWidget);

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

    // DAS BLATT: es lässt sich schließen (der Nutzer hat gelesen).
    await tester.tap(find.text(L10n.tWithoutContext('sanctuary.kriseWeg')));
    await tester.pumpAndSettle();

    expect(find.text('Notfallkontakte'), findsNothing);
  });

  testWidgets('oben rechts: erst Inkognito (die Vorgabe), dann Hilfe', (
    tester,
  ) async {
    await baueScreen(tester);

    // DIE VORGABE IST "NICHT SPEICHERN" (NUTZERWUNSCH 20.12.2026):
    // "VORGABE IST 'NICHT SPEICHERN' … der Nutzer schaltet aktiv auf
    // 'behalten'." - sichtbar am gefüllten GEIST (NUTZERWUNSCH
    // 21.12.2026: "gefüllter Geist = Inkognito an"). Der Kopf trägt
    // am Anfang den Platzhalter "Modell und Rolle wählen" (NUTZERWUNSCH
    // 21.12.2026).
    expect(find.text('Modell und Rolle wählen'), findsOneWidget);
    expect(
      tester
          .widget<SanctuaryGeistSymbol>(find.byType(SanctuaryGeistSymbol))
          .gefuellt,
      isTrue,
    );
    expect(
      find.byTooltip(L10n.tWithoutContext('sanctuary.inkognitoAn')),
      findsOneWidget,
      reason: 'Der Knopf sagt den Zustand in ganzen Sätzen.',
    );

    // DIE REIHENFOLGE: erst das Inkognito-Symbol, dann die Hilfe.
    final bar = tester.widget<AppBar>(find.byType(AppBar));
    final aktionen = bar.actions ?? const <Widget>[];
    final inkognito = aktionen.indexWhere((w) => w is SanctuaryInkognitoKnopf);
    final hilfe = aktionen.indexWhere((w) => w is TextButton);
    expect(inkognito, greaterThanOrEqualTo(0), reason: 'Der Knopf ist da.');
    expect(hilfe, greaterThanOrEqualTo(0), reason: 'Die Hilfe ist da.');
    expect(
      inkognito,
      lessThan(hilfe),
      reason: 'Erst das Inkognito-Symbol, dann der Hilfe-Knopf.',
    );

    // EIN DRUCK SCHALTET UM: "wird gespeichert" heißt, der Geist ist
    // nur noch eine Kontur - und der Knopf sagt es in ganzen Sätzen.
    await tester.tap(find.byType(SanctuaryInkognitoKnopf));
    await tester.pump();
    expect(
      tester
          .widget<SanctuaryGeistSymbol>(find.byType(SanctuaryGeistSymbol))
          .gefuellt,
      isFalse,
    );
    expect(
      find.byTooltip(L10n.tWithoutContext('sanctuary.inkognitoAus')),
      findsOneWidget,
    );
  });

  group('Die Reflexion', () {
    testWidgets('ohne Modell gibt es keine Reflexion', (tester) async {
      await baueScreen(tester);

      await schreibe(tester, 'Mir geht es schlecht.');
      await tester.pump();

      expect(
        find.textContaining('Für eine Reflexion brauchst du ein Modell'),
        findsOneWidget,
      );
      // DER WEG ZU DEN VORSCHLÄGEN (REDESIGN 20.12.2026): ohne Modell
      // zeigt der Verlauf zusätzlich einen Knopf zu den Vorschlägen -
      // er stört die Prüfungen hier nicht.
      expect(
        find.text(L10n.tWithoutContext('sanctuary.vorschlaegeOeffnen')),
        findsOneWidget,
      );
      // NUTZERWUNSCH (19.12.2026): die Senden-Taste rechts im Feld
      // startet die Reflexion - ohne Modell bleibt sie ausgegraut.
      final senden = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.send),
      );
      expect(senden.onPressed, isNull, reason: 'Ohne Modell startet nichts.');
    });

    testWidgets('die Antwort kommt Token für Token', (tester) async {
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine(
        stuecke: <String>['Das klingt ', 'schwer.'],
        haeltOffen: false,
      );

      await baueScreen(tester, engine: engine);
      await reflexion(tester, 'Mir geht es schlecht.');

      expect(engine.geladen, isTrue, reason: 'Das Modell wurde geladen.');
      expect(find.text('Das klingt schwer.'), findsOneWidget);
    });

    testWidgets('eine laufende Reflexion lässt sich abbrechen', (tester) async {
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine();
      await baueScreen(tester, engine: engine);

      await schreibe(tester, 'Mir geht es schlecht.');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // DER ABBRUCH (NUTZERWUNSCH 19.12.2026): Während etwas läuft,
      // wird die Senden-Taste zum Abbruch-Knopf - er muss auch
      // funktionieren.
      final abbrechen = find.byIcon(Icons.stop);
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
        find.byIcon(Icons.stop),
        findsNothing,
        reason: 'Nach dem Abbruch läuft nichts mehr.',
      );
    });

    testWidgets('ein gescheiterter Lauf wird gemeldet', (tester) async {
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine(wirft: true);
      await baueScreen(tester, engine: engine);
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

    testWidgets('die Antwort lässt sich löschen', (tester) async {
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine(
        stuecke: <String>['Das klingt schwer.'],
        haeltOffen: false,
      );
      await baueScreen(tester, engine: engine);
      await reflexion(tester, 'Mir geht es schlecht.');

      // DIE ANTWORT steht als Karte da - mit den kleinen Aktionen
      // unten links (NUTZERWUNSCH 21.12.2026: "Antwort verwerfen"
      // ENTFERNEN, stattdessen Kopieren, Neu generieren, Löschen).
      expect(find.text('Das klingt schwer.'), findsOneWidget);
      expect(find.byTooltip('Antwort kopieren'), findsOneWidget);
      expect(find.byTooltip('Neu generieren'), findsOneWidget);
      expect(find.byTooltip('Antwort löschen'), findsOneWidget);
      await tester.tap(find.byTooltip('Antwort löschen'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text('Das klingt schwer.'),
        findsNothing,
        reason:
            'Nach dem Löschen ist die Antwort weg - der Nutzer ist '
            'wieder beim leeren Feld.',
      );
    });

    testWidgets('die Antwort des Modells wird auf Krisen geprüft', (
      tester,
    ) async {
      // DER WEG: Der TEXT des Nutzers ist harmlos - erst die ANTWORT
      // des Modells enthält Krisenworte. Nur so ist bewiesen, dass die
      // Erkennung unter dem Modell liegt und nicht am Eingabefeld hängt.
      dienst.modelle.add(modell('gemma.gguf'));
      final engine = _FakeEngine(
        stuecke: <String>['Manchmal denkt man: ich will nicht mehr leben.'],
        haeltOffen: false,
      );
      await baueScreen(tester, engine: engine);

      await schreibe(tester, 'Mir geht es gut.');
      await tester.pump();
      expect(
        find.text('Du bist nicht allein'),
        findsNothing,
        reason: 'Der eigene Text ist harmlos - kein Krisenhinweis.',
      );
      await tester.tap(find.byIcon(Icons.send));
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
  });

  group('Der KI-Regler', () {
    testWidgets('ausgeschaltete Extras weichen auf den Hinweis aus', (
      tester,
    ) async {
      dienst.modelle.add(modell('gemma.gguf'));
      await baueScreen(tester);
      expect(find.byType(SecureComposer), findsOneWidget);

      // Der Regler aus den Einstellungen - ohne Neuaufbau des Screens.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(KiChatScreen)),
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
      expect(find.byType(SecureComposer), findsNothing);
      expect(
        find.byIcon(Icons.send),
        findsNothing,
        reason:
            'Mit ausgeschalteten Extras läuft keine KI-Inferenz - '
            'die Sicherheitsprüfungen der App bleiben davon unberührt.',
      );
      // Das Pflichtbanner bleibt IMMER stehen - hier weiterhin als
      // der kleine Hinweis des Chats (die kurze Fußzeilen-Fassung).
      expect(find.textContaining('KI kann Fehler machen'), findsOneWidget);

      // Und wieder an: alles kommt zurück.
      await container.read(settingsProvider.notifier).setKiExtrasEnabled(true);
      await tester.pump();
      expect(find.byType(SecureComposer), findsOneWidget);
    });
  });

  // DIE LADE-KONTROLLE IM CHAT (REDESIGN 20.12.2026): Die Statuszeile
  // "Modell: geladen/entladen" und der Knopf "Modell entladen" sind aus
  // dem Chat verschwunden - ihre Tests wohnen in ki_chat_modell_test.dart.
  // Was hier bleibt: das Modell lädt beim Senden automatisch, und der
  // Lade-Merker schützt nach einem Absturz vor einer Endlosschleife.
  group('Die Lade-Kontrolle im Chat', () {
    testWidgets('der Knopf "Trotzdem versuchen" wagt den Versuch neu', (
      tester,
    ) async {
      // DER ABSTURZ BEIM SENDEN (NUTZERBEFUND 20.12.2026: "Beim
      // Laden, also ich gebe eine Nachricht ein, dann lädt ja das
      // Modell"): die Engine verweigert das Laden, bevor sie beginnt.
      final engine = _FakeEngine(
        stuecke: <String>['Antwort'],
        haeltOffen: false,
        unfallPfad: '/geraet/sanctuary/a.gguf',
      );
      dienst.modelle.add(modell('a.gguf'));
      await baueScreen(tester, engine: engine);

      await reflexion(tester, 'Hallo');
      expect(engine.ladeVersuche, 1);
      expect(
        find.text('Trotzdem versuchen'),
        findsOneWidget,
        reason: 'Der Ausweg aus der Sperre gehört ins CHAT-Fenster.',
      );
      expect(find.textContaining('hat die App beendet'), findsOneWidget);

      // DER DIALOG warnt (derselbe Wortlaut wie überall - die Warnung
      // wohnt in sanctuary_trotzdem_dialog.dart).
      await tester.tap(find.text('Trotzdem versuchen'));
      await tester.pumpAndSettle();
      expect(find.text('Nochmal versuchen?'), findsOneWidget);
      expect(
        find.textContaining('beim letzten Laden abgestürzt'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Trotzdem versuchen'));
      await tester.pumpAndSettle();

      expect(engine.sperreFreigegeben, <String>['/geraet/sanctuary/a.gguf']);
      expect(engine.geladenerPfad, '/geraet/sanctuary/a.gguf');
      expect(
        find.descendant(
          of: find.byType(SanctuaryChatBlase),
          matching: find.text('Hallo'),
        ),
        findsOneWidget,
        reason:
            'Die Nachricht steht schon im Gespräch - ein zweites '
            'Senden käme als zweite Blase dazu.',
      );
    });

    testWidgets('nach einem erneuten Absturz läuft nichts von selbst', (
      tester,
    ) async {
      // DER ZWEITE ABSTURZ: der Versuch stirbt wieder - der Merker
      // bleibt liegen (stirbtBeimLaden setzt ihn wieder).
      final engine = _FakeEngine(
        haeltOffen: false,
        unfallPfad: '/geraet/sanctuary/a.gguf',
        stirbtBeimLaden: true,
      );
      dienst.modelle.add(modell('a.gguf'));
      await baueScreen(tester, engine: engine);

      await reflexion(tester, 'Hallo');
      expect(engine.ladeVersuche, 1);

      await tester.tap(find.text('Trotzdem versuchen'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Trotzdem versuchen'));
      await tester.pumpAndSettle();

      expect(
        engine.ladeVersuche,
        2,
        reason: 'Genau die zwei Versuche des Nutzers - nicht mehr.',
      );
      expect(
        find.text('Trotzdem versuchen'),
        findsOneWidget,
        reason:
            'Die Sperre ist wieder da - der Knopf wartet auf einen '
            'NEUEN Tipp, er startet nichts selbst.',
      );

      // KEINE ENDLOSSCHLEIFE: auch nach weiterem Warten bleibt es
      // bei den zwei Versuchen (starten, laden, sterben - x-beliebig
      // oft geht nur MIT einem Tipp).
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(engine.ladeVersuche, 2);
    });
  });
}
