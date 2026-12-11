// Die übrigen Wege des Bug-Reports (Bilder, Versand, GitHub-Link).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/bug_report/bug_report_screen.dart offene Zeilen - die
// Bildprüfung (JPEG-Signatur, PNG in einer .jpg-Datei), der Abbruch
// bei kaputten Bildern, das Entfernen eines Bildes, der Versand mit
// Bildern und die drei Ausgänge des GitHub-Links.
//
// DER GRUND: Das ist der WEG, über den Nutzer Fehler melden - wer ihn
// braucht, ist schon frustriert. Ein Bild, das stillschweigend nicht
// angehängt wird, frustriert doppelt (der Report ist unvollständig
// und niemand weiß es). Und die Meldung muss ehrlich sagen, ob sie
// rausgegangen ist - "gesendet" bei einem Fehlschlag wäre gelogen.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein angehängtes Bild lässt sich wieder entfernen,
//   * die Kamera wird geöffnet,
//   * ein JPEG wird angenommen (Signatur geprüft),
//   * eine PNG-Datei mit .jpg-Endung wird erkannt,
//   * ein kaputtes Bild wird abgewiesen (nicht still angehängt),
//   * der Versand geht mit Bildern raus (base64 im Auftrag),
//   * eine abgelehnte Meldung und ein Fehler werden gemeldet,
//   * der GitHub-Link meldet seine drei Ausgänge (offen, ohne
//     Browser, Fehler).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
// Das Plattform-Interface wird von image_picker exportiert, aber nicht
// weitergereicht - der Test setzt die Attrappe darüber.
// ignore_for_file: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;
// Die Schnittstelle kommt als Transitivum über url_launcher.
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/screens/bug_report/bug_report_screen.dart';
import 'package:thestia/services/profile/brevo_bug_report_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Die Bildauswahl als Ersatz: liefert eine feste Datei und merkt sich
/// die Quelle (Galerie oder Kamera).
class _FakeImagePicker extends ImagePickerPlatform {
  _FakeImagePicker(this.datei);

  /// Die gelieferte Datei (null = der Nutzer bricht ab).
  final String? datei;

  /// Wie oft wurde ausgewahlt - und aus welcher Quelle?
  final List<String> quellen = <String>[];

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    quellen.add('$source');
    return datei == null ? null : XFile(datei!);
  }
}

/// Der Link-Öffner als Ersatz: merkt sich die Adresse und kann
/// scheitern (so wie am Gerät, wenn kein Browser da ist).
class _FakeLauncher extends UrlLauncherPlatform {
  _FakeLauncher({this.klappt = true, this.wirft = false});

  /// Meldet die Plattform Erfolg?
  final bool klappt;

  /// Wirft der Öffnen einen Fehler?
  final bool wirft;

  /// Die geöffneten Adressen.
  final List<String> adressen = <String>[];

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    adressen.add(url);
    if (wirft) throw Exception('Kein Browser da.');
    return klappt;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    // Die übrigen Mitglieder (z. B. der Link-Verteiler) braucht dieser
    // Test nicht - sie bleiben ein No-Operation.
    return null;
  }
}

/// Ein Meldedienst, der beim Senden wirft.
///
/// DER WEG: Der echte Dienst fängt seine Fehler selbst ab - der
/// Fehlerfall des BILDSCHIRMS ist damit nur über einen Dienst
/// erreichbar, der unerwartet wirft (z. B. ein Plattform-Fehler vor
/// dem Versand).
class _KaputterMeldedienst implements BrevoBugReportService {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    throw StateError('Der Versand ist unerwartet gescheitert.');
  }
}

void main() {
  late FakeSupabaseServer server;
  late String bildPfad;
  late String jpgPfad;
  late String pngAlsJpgPfad;
  late String kaputtPfad;
  late String breitPfad;
  late ImagePickerPlatform originalPicker;
  late UrlLauncherPlatform originalLauncher;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockPackageInfo();

    // DIE BILDER: Echte Dateien (die Datei-Arbeit hängt im Test-Bereich).
    final ordner = await Directory.systemTemp.createTemp('thesia_bugrest');
    final bild = img.Image(width: 40, height: 40);
    img.fill(bild, color: img.ColorRgb8(20, 120, 200));

    bildPfad = '${ordner.path}/bild.png';
    await File(bildPfad).writeAsBytes(img.encodePng(bild));

    // EIN ECHTES JPEG: Die Datei muss dekodierbar sein - nur dann
    // hängt sie am Ende auch in der Vorschau.
    jpgPfad = '${ordner.path}/bild.jpg';
    await File(jpgPfad).writeAsBytes(img.encodeJpg(bild));

    // EINE PNG MIT .jpg-ENDENG: Die Signatur entscheidet, nicht der Name.
    pngAlsJpgPfad = '${ordner.path}/foto.jpg';
    await File(pngAlsJpgPfad).writeAsBytes(img.encodePng(bild));

    // EIN KAPUTTES BILD: PNG-Signatur, dahinter Müll - der Decoder
    // findet kein Bild.
    kaputtPfad = '${ordner.path}/kaputt.png';
    await File(kaputtPfad).writeAsBytes(<int>[
      0x89,
      0x50,
      0x4e,
      0x47,
      0x0d,
      0x0a,
      0x1a,
      0x0a,
      ...List<int>.filled(32, 0x42),
    ]);

    // EIN ZU BREITES BILD: 65535 Pixel breit, 1 hoch - beim Aufbereiten
    // bleibt eine Höhe von 0 Pixeln übrig und der Encoder wirft. Genau
    // das ist der fail-closed-Weg (Audit M-21).
    breitPfad = '${ordner.path}/breit.png';
    await File(
      breitPfad,
    ).writeAsBytes(img.encodePng(img.Image(width: 65535, height: 1)));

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
    server.funktionsAntworten.clear();
    server.fehlerAntworten.clear();
    server.antwortetMitFehler = false;
    originalPicker = ImagePickerPlatform.instance;
    originalLauncher = UrlLauncherPlatform.instance;
  });

  tearDown(() {
    ImagePickerPlatform.instance = originalPicker;
    UrlLauncherPlatform.instance = originalLauncher;
  });

  /// Baut den Bildschirm (mit optionalen Ersatz-Diensten).
  ///
  /// DER WEG: Der Bildschirm wird AUF eine Startseite gestapelt - so
  /// wie in der App. Sonst gibt es nach dem Abschluss (der Bildschirm
  /// schließt sich selbst) keine Seite mehr, auf der die Meldung
  /// erscheinen könnte.
  Future<void> zeige(
    WidgetTester tester, {
    List<Override> overrides = const <Override>[],
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) => const BugReportScreen(),
                  ),
                ),
                child: const Text('Melden'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Melden'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Lässt die asynchrone Bildarbeit laufen.
  Future<void> echteRunden(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Wartet, bis eine Meldung erscheint.
  ///
  /// DER WEG: Die Meldung bleibt nur wenige Sekunden stehen - gesucht
  /// wird also NACH jedem Schritt, nicht erst am Ende. Gepumpt wird
  /// dabei über das Zeitlimit des Versands hinaus (20 Sekunden).
  Future<void> warteAufMeldung(WidgetTester tester, String text) async {
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      await tester.pump(const Duration(milliseconds: 500));
      if (find.text(text).evaluate().isNotEmpty) return;
    }
    await tester.pump();
  }

  /// Hängt ein Bild über die Galerie an.
  Future<void> bildAnhaengen(WidgetTester tester, String pfad) async {
    ImagePickerPlatform.instance = _FakeImagePicker(pfad);
    await tester.tap(find.text(L10n.tWithoutContext('bug.gallery')));
    await tester.pump();
    await echteRunden(tester);
  }

  group('Die Bilder', () {
    testWidgets('ein angehängtes Bild lässt sich entfernen', (tester) async {
      await zeige(tester);
      await bildAnhaengen(tester, bildPfad);
      expect(find.text(L10n.tWithoutContext('bug.preview')), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('bug.preview')),
        findsNothing,
        reason:
            'Ein angehängtes Bild muss wieder weggehen - sonst bleibt '
            'ein ungewollter Screenshot im Report.',
      );
    });

    testWidgets('die Kamera wird geöffnet', (tester) async {
      final waehler = _FakeImagePicker(bildPfad);
      ImagePickerPlatform.instance = waehler;
      await zeige(tester);

      await tester.tap(find.text(L10n.tWithoutContext('bug.camera')));
      await tester.pump();
      await echteRunden(tester);

      expect(tester.takeException(), isNull);
      expect(
        waehler.quellen,
        contains('${ImageSource.camera}'),
        reason: 'Der Knopf muss die Kamera öffnen - nicht die Galerie.',
      );
    });

    testWidgets('ein JPEG wird angehängt', (tester) async {
      await zeige(tester);
      await bildAnhaengen(tester, jpgPfad);

      expect(find.text(L10n.tWithoutContext('bug.preview')), findsOneWidget);
    });

    testWidgets('eine PNG-Datei mit .jpg-Endung wird erkannt', (tester) async {
      await zeige(tester);
      await bildAnhaengen(tester, pngAlsJpgPfad);

      expect(
        find.text(L10n.tWithoutContext('bug.preview')),
        findsOneWidget,
        reason:
            'Die Signatur entscheidet über das Format - nicht die '
            'Endung des Dateinamens.',
      );
    });

    testWidgets('ein Bild ohne lesbaren Inhalt wird nicht aufbereitet', (
      tester,
    ) async {
      // DER WEG: Das breite Bild (65535 x 1) lässt sich dekodieren,
      // aber beim Aufbereiten bleibt eine Höhe von 0 Pixeln übrig - der
      // Encoder wirft und das Bild wird NICHT angehängt (Audit M-21:
      // fail-closed).
      await zeige(tester);
      await bildAnhaengen(tester, breitPfad);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('bugreport.prepareFailed')),
        findsOneWidget,
        reason:
            'Ein Bild, das sich nicht aufbereiten lässt, wird nicht '
            'angefügt - und das wird gesagt.',
      );
    });

    testWidgets('eine Datei ohne Bild wird abgewiesen und gemeldet', (
      tester,
    ) async {
      // BEFUND (Security-Audit Teil 3): Früher lieferte die Aufbereitung
      // bei nicht dekodierbaren Bytes LEERE Bytes - daraus wurde ein
      // leerer Anhang, die Vorschau meldete beim Zeichnen
      // "Invalid image data" und der Nutzer sah ein Rätsel. Jetzt ist
      // das fail-closed wie bei allen anderen Aufbereitungsfehlern:
      // nichts angehängt, und der Nutzer erfährt es.
      await zeige(tester);
      await bildAnhaengen(tester, kaputtPfad);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('bugreport.prepareFailed')),
        findsOneWidget,
        reason:
            'Eine Datei ohne dekodierbares Bild wird nicht angehängt - '
            'und das wird gesagt.',
      );
      expect(
        find.text(L10n.tWithoutContext('bug.preview')),
        findsNothing,
        reason: 'Kein leerer Anhang, der beim Zeichnen stürzt.',
      );
    });
  });

  group('Der Versand', () {
    testWidgets('geht mit Bildern raus', (tester) async {
      await zeige(tester);
      await bildAnhaengen(tester, bildPfad);

      await tester.enterText(
        find.byType(TextFormField),
        'Die App stürzt beim Start ab.',
      );
      await tester.pump();
      final knopf = find.text(L10n.tWithoutContext('bug.send'));
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await echteRunden(tester);

      expect(
        server.funktionsAufrufe.any((a) => a['funktion'] == 'send-bug-report'),
        isTrue,
        reason: 'Der Report muss raus.',
      );
      final auftrag = server.funktionsAufrufe.firstWhere(
        (a) => a['funktion'] == 'send-bug-report',
      );
      expect(
        (auftrag['images'] as List?) ?? const <dynamic>[],
        hasLength(1),
        reason: 'Das Bild geht als Anhang mit - base64-kodiert.',
      );
    });

    testWidgets('eine abgelehnte Meldung wird gesagt', (tester) async {
      // DER SERVER LEHNT AB (nicht zugestellt).
      server.fehlerAntworten['/functions/v1/send-bug-report'] = (
        status: 500,
        body: '{"error":"Kein Versand"}',
      );

      await zeige(tester);
      await tester.enterText(
        find.byType(TextFormField),
        'Die App stürzt beim Start ab.',
      );
      await tester.pump();
      final knopf = find.text(L10n.tWithoutContext('bug.send'));
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await warteAufMeldung(tester, L10n.tWithoutContext('bugreport.notSent'));

      expect(
        find.text(L10n.tWithoutContext('bugreport.notSent')),
        findsWidgets,
        reason:
            'Der Nutzer muss wissen, dass die Meldung NICHT '
            'angekommen ist.',
      );
    });

    testWidgets('ein Fehler beim Senden wird gemeldet', (tester) async {
      // DER DIENST WIRFT UNERWARTET (siehe _KaputterMeldedienst).
      await zeige(
        tester,
        overrides: [
          brevoBugReportServiceProvider.overrideWithValue(
            _KaputterMeldedienst(),
          ),
        ],
      );
      await tester.enterText(
        find.byType(TextFormField),
        'Die App stürzt beim Start ab.',
      );
      await tester.pump();

      final knopf = find.text(L10n.tWithoutContext('bug.send'));
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await echteRunden(tester);

      expect(
        find.text(L10n.tWithoutContext('bugreport.sendFailed')),
        findsOneWidget,
        reason:
            'Ein unerwarteter Fehler darf nicht still bleiben - der '
            'Nutzer muss wissen, dass nichts rausgegangen ist.',
      );
    });
  });

  group('Der GitHub-Link', () {
    const ziel = 'https://github.com/Toterboy/Thestia/issues';

    testWidgets('die Seite öffnet sich', (tester) async {
      final launcher = _FakeLauncher();
      UrlLauncherPlatform.instance = launcher;
      await zeige(tester);

      await tester.tap(find.text(L10n.tWithoutContext('bug.github')));
      await tester.pump();
      await echteRunden(tester);

      expect(tester.takeException(), isNull);
      expect(launcher.adressen, contains(ziel));
    });

    testWidgets('ohne Browser wird der Fehlschlag aufgefangen', (tester) async {
      final launcher = _FakeLauncher(klappt: false);
      UrlLauncherPlatform.instance = launcher;
      await zeige(tester);

      await tester.tap(find.text(L10n.tWithoutContext('bug.github')));
      await tester.pump();
      await echteRunden(tester);

      expect(tester.takeException(), isNull);
      expect(launcher.adressen, contains(ziel));
    });

    testWidgets('ein Fehler beim Öffnen wird aufgefangen', (tester) async {
      final launcher = _FakeLauncher(wirft: true);
      UrlLauncherPlatform.instance = launcher;
      await zeige(tester);

      await tester.tap(find.text(L10n.tWithoutContext('bug.github')));
      await tester.pump();
      await echteRunden(tester);

      expect(
        tester.takeException(),
        isNull,
        reason:
            'Ein Fehler beim Öffnen darf den Bildschirm nicht '
            'abstürzen lassen.',
      );
      expect(find.byType(BugReportScreen), findsOneWidget);
    });
  });
}
