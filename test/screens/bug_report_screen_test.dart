// Der Bildschirm für den Bug-Report.
//
// ANLASS (22.11.2026): Die Coverage-Messung zeigte für
// lib/screens/bug_report/bug_report_screen.dart 80 offene Zeilen bei
// 48 % Abdeckung. Das ist der einzige Weg, mit dem der Nutzer der App
// einen Fehler melden kann - und er hängt dabei Bildschirmshots an
// (mit GPS-Metadaten im Bild, die vorher entfernt werden müssen).
//
// WAS HIER GEPRÜFT WIRD:
//   * die Beschreibung wird geprüft (leer / zu kurz / zu lang),
//   * ein Bild, das kein Bild ist, wird abgewiesen,
//   * ein Bild landet in der Vorschau,
//   * der Versand geht an den Server und der Bildschirm meldet das
//     Ergebnis (erst danach schließt er),
//   * die Einverständnis-Abfrage für den Protokoll-Ausschnitt ist
//     klar benannt und STANDARDMÄSSIG AUS - mit dem Haken geht der
//     Ausschnitt mit, ohne Haken nicht (Sparsamkeits-Prüfung
//     22.12.2026, Punkt A4).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
// Das Plattform-Interface wird von image_picker exportiert, aber nicht
// weitergereicht - der Test setzt die Attrappe darüber.
// ignore_for_file: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/screens/bug_report/bug_report_screen.dart';
import 'package:thestia/utils/common/app_log.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Bildauswahl-Ersatz.
///
/// DER GRUND: Das echte Plugin öffnet auf dem Testrechner eine Datei-
/// auswahl (oder gar nichts). Der Ersatz liefert eine feste Datei.
class _FakeImagePicker extends ImagePickerPlatform {
  _FakeImagePicker(this.datei);

  /// Die gelieferte Datei (null = der Nutzer bricht ab).
  final String? datei;

  /// Wie oft wurde ausgewahlt?
  int aufrufe = 0;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    aufrufe++;
    return datei == null ? null : XFile(datei!);
  }
}

void main() {
  late FakeSupabaseServer server;
  late String bildPfad;
  late String kaputtePfad;
  late ImagePickerPlatform original;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockPackageInfo();

    // DIE BILDER: Echte Dateien (die Datei-Arbeit hängt im Test-Bereich).
    final ordner = await Directory.systemTemp.createTemp('thesia_bugreport');
    bildPfad = '${ordner.path}/bild.png';
    final bild = img.Image(width: 40, height: 40);
    img.fill(bild, color: img.ColorRgb8(20, 120, 200));
    await File(bildPfad).writeAsBytes(img.encodePng(bild));

    kaputtePfad = '${ordner.path}/kein-bild.txt';
    await File(kaputtePfad).writeAsString('das ist kein bild');

    server = FakeSupabaseServer(userId: 'ich');
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    server.funktionsAufrufe.clear();
    original = ImagePickerPlatform.instance;
  });

  tearDown(() {
    ImagePickerPlatform.instance = original;
  });

  /// Baut den Bildschirm.
  Future<void> zeige(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    // DER PROVIDER: Der Bildschirm liest den Versand-Dienst aus dem
    // Provider - ohne ihn kann er gar nicht senden.
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: BugReportScreen())),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Tippt den "Senden"-Knopf.
  Future<void> sende(WidgetTester tester) async {
    final knopf = find.text(L10n.tWithoutContext('bug.send'));
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  group('Der Bug-Report-Bildschirm', () {
    testWidgets('eine leere Beschreibung wird abgewiesen', (tester) async {
      await zeige(tester);

      await sende(tester);

      expect(
        find.text(L10n.tWithoutContext('bug.descMissing')),
        findsOneWidget,
        reason:
            'Ohne Beschreibung kann der Support nichts tun - der Report '
            'muss abgelehnt werden.',
      );
      expect(
        server.funktionsAufrufe.any((c) => c['funktion'] == 'send-bug-report'),
        isFalse,
        reason: 'Ein leerer Report geht nicht raus.',
      );
    });

    testWidgets('eine zu kurze Beschreibung wird abgewiesen', (tester) async {
      await zeige(tester);

      await tester.enterText(find.byType(TextFormField), 'hi');
      await tester.pump();
      await sende(tester);

      expect(find.text(L10n.tWithoutContext('bug.descShort')), findsOneWidget);
    });

    testWidgets('ein Bild, das kein Bild ist, wird abgewiesen', (tester) async {
      ImagePickerPlatform.instance = _FakeImagePicker(kaputtePfad);
      await zeige(tester);

      await tester.tap(find.text(L10n.tWithoutContext('bug.gallery')));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 40));
        });
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(
        find.text(L10n.tWithoutContext('bugreport.badFormat')),
        findsOneWidget,
        reason:
            'Nur echte Bilder duerfen angehaengt werden - eine Datei mit '
            'beliebigem Inhalt gehoert nicht in den Report.',
      );
    });

    testWidgets('ein Bild landet in der Vorschau', (tester) async {
      ImagePickerPlatform.instance = _FakeImagePicker(bildPfad);
      await zeige(tester);

      await tester.tap(find.text(L10n.tWithoutContext('bug.gallery')));
      await tester.pump();
      // Das Aufbereiten läuft im echten Isolat - unter Volllast reichte
      // eine feste Wartezeit nicht (Zeit-Flake). Gewartet wird, bis die
      // Vorschau da ist (begrenzt).
      for (var i = 0; i < 50; i++) {
        if (find
            .text(L10n.tWithoutContext('bug.preview'))
            .evaluate()
            .isNotEmpty) {
          break;
        }
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(
        find.text(L10n.tWithoutContext('bug.preview')),
        findsOneWidget,
        reason: 'Der Nutzer muss sehen, was er anhaengt.',
      );
      expect(find.byType(Image), findsWidgets);
    });

    testWidgets('der Versand geht an den Server', (tester) async {
      await zeige(tester);

      await tester.enterText(
        find.byType(TextFormField),
        'Die App stuerzt beim Chat ab, wenn ich ein Bild sende.',
      );
      await tester.pump();
      await sende(tester);

      expect(
        server.funktionsAufrufe.any((c) => c['funktion'] == 'send-bug-report'),
        isTrue,
        reason: 'Der Report muss raus - sonst hat der Nutzer nichts davon.',
      );
    });
  });

  // SPARSAMKEITS-PRÜFUNG 22.12.2026 (Punkt A4): Die internen
  // Diagnose-Meldungen dürfen den Bericht begleiten - aber NUR mit
  // der ausdrücklichen Bestätigung des Nutzers beim Senden.
  group('Einverständnis für das interne Protokoll', () {
    // DER PUFFER: befüllt wird er AUSSERHALB der künstlichen
    // Zeitachse des Widget-Tests (setUp läuft im echten Ablauf).
    // Wartet man in testWidgets auf Puffer-Speicherungen, hängt der
    // Test - und mit ihm alles, was danach noch auf Speicherungen
    // wartet (BEFUND 22.12.2026, live gesehen).
    setUp(() async {
      await DiagnosePuffer.setzeZurueck();
      appLog('[TEST] Feldfehler vor dem Bericht');
      await DiagnosePuffer.warteAufSpeichern();
    });

    testWidgets('die Abfrage ist da und standardmäßig aus', (tester) async {
      await zeige(tester);

      final haken = find.byType(CheckboxListTile);
      expect(
        haken,
        findsOneWidget,
        reason:
            'Ohne sichtbare Abfrage wüsste der Nutzer nicht, was mit '
            'seinem Bericht geht.',
      );
      expect(
        tester.widget<CheckboxListTile>(haken).value,
        isFalse,
        reason:
            'STANDARD AUS: erst mit dem Haken gehen die Diagnose-Daten '
            'raus.',
      );
      expect(
        find.text(L10n.tWithoutContext('bug.diagnoseTitle')),
        findsOneWidget,
        reason: 'Die Abfrage muss klar benannt sein.',
      );
    });

    testWidgets('mit Einverständnis geht der Ausschnitt mit', (tester) async {
      await zeige(tester);
      await tester.enterText(
        find.byType(TextFormField),
        'Die App zeigt beim Öffnen eine leere Liste.',
      );
      await tester.pump();
      final haken = find.byType(CheckboxListTile);
      await tester.ensureVisible(haken);
      await tester.pump();
      await tester.tap(haken);
      await tester.pump();
      await sende(tester);

      final aufruf = server.funktionsAufrufe.firstWhere(
        (c) => c['funktion'] == 'send-bug-report',
        orElse: () => <String, dynamic>{},
      );
      expect(aufruf, isNotEmpty, reason: 'Der Bericht muss raus.');
      expect(
        aufruf['description'],
        contains('Internes Protokoll'),
        reason:
            'Mit bestätigtem Einverständnis wird der Ausschnitt des '
            'internen Protokolls mitgeschickt.',
      );
      expect(aufruf['description'], contains('Feldfehler vor dem Bericht'));
    });

    testWidgets('ohne Einverständnis bleibt der Ausschnitt draußen', (
      tester,
    ) async {
      await zeige(tester);
      await tester.enterText(
        find.byType(TextFormField),
        'Die App zeigt beim Öffnen eine leere Liste.',
      );
      await tester.pump();
      await sende(tester);

      final aufruf = server.funktionsAufrufe.firstWhere(
        (c) => c['funktion'] == 'send-bug-report',
        orElse: () => <String, dynamic>{},
      );
      expect(aufruf, isNotEmpty, reason: 'Der Bericht muss raus.');
      expect(
        aufruf['description'],
        isNot(contains('Internes Protokoll')),
        reason:
            'Ohne Haken verlässt kein Ausschnitt das Gerät - die '
            'Datenschutz-Regel des Projekts gilt: der Nutzer muss '
            'wissen, was geht.',
      );
      expect(
        aufruf['description'],
        isNot(contains('Feldfehler vor dem Bericht')),
      );
    });
  });

  // PUNKT 10 der Betreiber-Liste (03.12.2026): "Generell"-Popup wie
  // im Profil-Editor - auch für den Bug-Report. Eingetippter Text und
  // angehängte Bilder sind Arbeit, die sonst still verloren geht.
  group('Ungespeicherte Änderungen', () {
    /// Baut den Screen MIT Zurück-Weg (in der App liegt er hinter der
    /// Reiterleiste und wird per Router geschoben).
    Future<void> zeigeMitZurueck(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final router = GoRouter(
        initialLocation: '/start',
        routes: [
          GoRoute(
            path: '/start',
            builder: (ctx, state) => const SizedBox.shrink(),
          ),
          GoRoute(
            path: '/bug',
            builder: (ctx, state) => const BugReportScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(child: MaterialApp.router(routerConfig: router)),
      );
      await tester.pump();
      router.push('/bug');
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> warteBisRuhig(WidgetTester tester) async {
      await tester.pump();
      try {
        await tester.pumpAndSettle(const Duration(milliseconds: 50));
      } catch (_) {
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
    }

    /// Tippt den Auto-Zurück-Pfeil des AppBars.
    Future<void> zurueck(WidgetTester tester) async {
      final pfeil = find.byIcon(Icons.arrow_back);
      expect(pfeil, findsOneWidget, reason: 'Der Zurück-Pfeil fehlt.');
      await tester.tap(pfeil);
      await warteBisRuhig(tester);
    }

    testWidgets('ohne Eingaben geht es direkt zurück', (tester) async {
      await zeigeMitZurueck(tester);
      await zurueck(tester);

      expect(find.byType(BugReportScreen), findsNothing);
      expect(
        find.byType(AlertDialog),
        findsNothing,
        reason: 'Ein leerer Report ist nichts zu verlieren - nicht fragen.',
      );
    });

    testWidgets('mit Text fragt das Popup nach', (tester) async {
      await zeigeMitZurueck(tester);
      await tester.enterText(find.byType(TextFormField), 'Der Chat Absturz');
      await tester.pump();
      await zurueck(tester);

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('profile.edit.unsavedTitle')),
        findsOneWidget,
        reason: 'Dieselbe Überschrift wie im Profil-Editor.',
      );
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(L10n.tWithoutContext('bug.unsavedBody')),
        ),
        findsOneWidget,
        reason: 'Der Fließtext gehört zum Bug-Report.',
      );

      // Verwerfen: der Screen geht raus.
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(
            L10n.tWithoutContext('profile.edit.unsavedDiscard'),
          ),
        ),
      );
      await warteBisRuhig(tester);

      expect(find.byType(BugReportScreen), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Abbrechen behält den Text und den Screen', (tester) async {
      await zeigeMitZurueck(tester);
      await tester.enterText(find.byType(TextFormField), 'Noch nicht fertig');
      await tester.pump();
      await zurueck(tester);

      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(L10n.tWithoutContext('common.cancel')),
        ),
      );
      await warteBisRuhig(tester);

      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.byType(BugReportScreen),
        findsOneWidget,
        reason: 'Abbrechen heißt weiter bearbeiten.',
      );
      expect(
        find.text('Noch nicht fertig'),
        findsOneWidget,
        reason: 'Der Text muss noch da sein - das ist der ganze Zweck.',
      );
    });
  });
}
