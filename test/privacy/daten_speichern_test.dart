// Der direkte Speicherweg für den Datenexport.
//
// NUTZERBEFUND (19.12.2026): "Wenn ich die json haben will, kann ich
// sie nur teilen und sehe keine Option sie in meinen Dateien zu
// speichern. Zumindest nicht auf direktem Weg."
//
// WAS HIER GEPRÜFT WIRD:
//   * unter "Deine Daten" stehen ZWEI Wege: teilen (Bestandsweg) und
//     "Daten in Dateien speichern" (neu),
//   * das Speichern meldet den Dateinamen ("Datei gespeichert: ..."),
//   * Abbrechen im Speicherdialog des Geräts ist KEIN Fehler: keine
//     Fehlermeldung, keine Erfolgsmeldung,
//   * ein Scheitern wird gemeldet, ein fehlender Weg wird erklärt,
//   * der Speicherweg bekommt den echten Dateiinhalt (die JSON),
//   * der Dienst selbst (lib/services/storage/datei_speicher.dart):
//     Android-Kanal und Desktop-Speicherdialog mit Abbruch,
//     Fehlschlag und fehlendem Weg.
//
// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/screens/privacy/privacy_screen.dart';
import 'package:thestia/services/storage/datei_speicher.dart';
import 'package:thestia/services/storage/local_storage.dart';

import '../support/plugin_mocks.dart';

/// Der Speicher im RAM (der Export liest Profil und Einstellungen).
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

/// Der Speicherweg als Attrappe - mit aufgezeichneten Aufrufen.
///
/// DER GRUND: Der echte Weg öffnet System-Dialoge (Android:
/// ACTION_CREATE_DOCUMENT). Im Test entscheidet die Attrappe, was
/// passiert: gespeichert, abgebrochen, nicht möglich oder fehlgeschlagen.
class _FakeDateiSpeicher extends DateiSpeicher {
  _FakeDateiSpeicher({this.ergebnis});

  /// Das Ergebnis, das die Attrappe liefert.
  DateiSpeicherErgebnis? ergebnis;

  /// Die aufgezeichneten Aufrufe (Dateiname, Inhalt, Dialogname).
  final List<Map<String, String>> aufrufe = <Map<String, String>>[];

  @override
  Future<DateiSpeicherErgebnis> sichern({
    required String dateiname,
    required String inhalt,
    required String dialogName,
    String mimeType = 'application/json',
  }) async {
    aufrufe.add(<String, String>{
      'dateiname': dateiname,
      'inhalt': inhalt,
      'dialogName': dialogName,
    });
    return ergebnis ?? const DateiSpeicherErgebnis.abgebrochen();
  }
}

/// Der Speicherdialog des Geräts als Ersatz (Desktop).
///
/// DER GRUND: Der echte Dialog öffnet sich auf dem Gerät. Im Test
/// entscheidet die Attrappe: ein gewählter Pfad, ein Abbruch oder ein
/// "nicht implementiert" (so meldet es iOS).
class _FakeSpeicherDialog extends FileSelectorPlatform {
  _FakeSpeicherDialog({this.pfad, this.wirftUnimplemented = false});

  /// Der gewählte Pfad (null = der Nutzer bricht ab).
  final String? pfad;

  /// Soll der Dialog "nicht implementiert" melden (z. B. iOS)?
  final bool wirftUnimplemented;

  /// Die vorgeschlagenen Dateinamen (zur Kontrolle).
  final List<String> vorschlaege = <String>[];

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    if (wirftUnimplemented) {
      throw UnimplementedError('getSaveLocation() ist nicht implementiert.');
    }
    vorschlaege.add(options.suggestedName ?? '');
    final ziel = pfad;
    return ziel == null ? null : FileSaveLocation(ziel);
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockZeitzone();
    // DER SUPABASE-CLIENT: Der Export liest auch die Stimmung - und der
    // Stimmungs-Dienst hängt am Client. Ohne ihn scheitert der Export
    // schon beim Bauen der Datei.
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
  });

  group('Die zwei Wege unter "Deine Daten"', () {
    /// Baut den Datenschutz-Screen mit dem gemockten Speicherweg.
    Future<_FakeDateiSpeicher> zeigeScreen(
      WidgetTester tester, {
      DateiSpeicherErgebnis? ergebnis,
    }) async {
      await tester.binding.setSurfaceSize(const Size(390, 3000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final speicher = _FakeDateiSpeicher(ergebnis: ergebnis);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStorageProvider.overrideWithValue(_Speicher()),
            dateiSpeicherProvider.overrideWithValue(speicher),
          ],
          child: const MaterialApp(home: PrivacyScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      return speicher;
    }

    /// Scrollt bis zum Ziel (die Liste baut nur, was im Bild ist).
    Future<void> scrolleZu(WidgetTester tester, Finder ziel) async {
      for (var i = 0; i < 60 && ziel.evaluate().isEmpty; i++) {
        await tester.timedDrag(
          find.byType(Scrollable).first,
          const Offset(0, -300),
          const Duration(milliseconds: 300),
        );
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    /// Pumpt eine feste Zahl von Frames (Meldungen brauchen etwas).
    Future<void> pumpFrames(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    /// Räumt eine sichtbare Meldung weg (sonst bleibt ein Timer übrig).
    Future<void> meldungWeg(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
    }

    /// Tippt in der Schutzfrage auf "Ohne Passwort fortfahren".
    Future<void> schutzOhnePasswort(WidgetTester tester) async {
      final ohne = find.text(L10n.tWithoutContext('privacy.exportPlainBtn'));
      expect(
        ohne,
        findsOneWidget,
        reason: 'Vor dem Schreiben fragt der Export nach dem Schutz.',
      );
      await tester.tap(ohne);
      await tester.pump();
      await pumpFrames(tester);
    }

    /// Tippt "Daten in Dateien speichern" und beantwortet die
    /// Schutzfrage mit "Ohne Passwort" (diese Fälle prüfen den
    /// Klartext-Weg - die Verschlüsselung hat eigene Fälle).
    Future<void> speichereInDateien(WidgetTester tester) async {
      final knopf = find.text(L10n.tWithoutContext('privacy.exportSave'));
      await scrolleZu(tester, knopf);
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await pumpFrames(tester);
      await schutzOhnePasswort(tester);
    }

    testWidgets('teilen und speichern stehen nebeneinander', (tester) async {
      await zeigeScreen(tester);

      await scrolleZu(
        tester,
        find.text(L10n.tWithoutContext('privacy.exportSave')),
      );

      // ZWEI WEGE für dieselbe Datei: der Bestandsweg (Teilen) und der
      // neue direkte Weg.
      expect(
        find.text(L10n.tWithoutContext('privacy.export')),
        findsOneWidget,
        reason:
            'Der Bestandsweg "Meine Daten exportieren" (Teilen) bleibt '
            'erhalten.',
      );
      expect(
        find.text(L10n.tWithoutContext('privacy.exportSave')),
        findsOneWidget,
        reason:
            'NUTZERBEFUND 19.12.2026: es muss einen direkten Weg geben, '
            'die Datei in den eigenen Dateien abzulegen.',
      );
    });

    testWidgets('das Speichern meldet den Dateinamen', (tester) async {
      await zeigeScreen(
        tester,
        ergebnis: const DateiSpeicherErgebnis.gespeichert(
          name: 'thestia_data_export.json',
        ),
      );
      await speichereInDateien(tester);

      expect(tester.takeException(), isNull);
      // Die Meldung ist "Datei gespeichert: {name}. ..." - gesucht wird
      // der Teil vor dem Platzhalter (der echte Name steht dahinter).
      final meldung = L10n.tWithoutContext('privacy.exportSaved');
      expect(
        find.textContaining(meldung.split('{name}').first.trim()),
        findsOneWidget,
        reason:
            'Der Erfolg muss gemeldet werden - und der Name sagt dem '
            'Nutzer, welche Datei gemeint ist.',
      );
      // Der Name steht in der Meldung.
      expect(find.textContaining('thestia_data_export.json'), findsWidgets);
      await meldungWeg(tester);
    });

    testWidgets('Abbrechen im Speicherdialog ist kein Fehler', (tester) async {
      await zeigeScreen(
        tester,
        ergebnis: const DateiSpeicherErgebnis.abgebrochen(),
      );
      await speichereInDateien(tester);

      expect(tester.takeException(), isNull);
      // KEIN roter Text, keine Fehlermeldung - und auch keine
      // Erfolgsmeldung (es wurde nichts gespeichert).
      expect(
        find.textContaining(L10n.tWithoutContext('privacy.exportSaveFailed')),
        findsNothing,
        reason:
            'Abbrechen ist eine erlaubte Entscheidung, kein Fehler '
            '(NUTZERWUNSCH 19.12.2026).',
      );
      expect(
        find.textContaining(L10n.tWithoutContext('privacy.exportFailed')),
        findsNothing,
      );
      expect(
        find.textContaining(
          L10n.tWithoutContext('privacy.exportSaved')
              .split('{name}')
              .first
              .trim(),
        ),
        findsNothing,
      );
    });

    testWidgets('ein Scheitern wird gemeldet', (tester) async {
      await zeigeScreen(
        tester,
        ergebnis: const DateiSpeicherErgebnis.fehlgeschlagen(),
      );
      await speichereInDateien(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining(L10n.tWithoutContext('privacy.exportSaveFailed')),
        findsOneWidget,
        reason:
            'Ein stilles Scheitern wäre das Schlimmste - der Nutzer '
            'würde denken, die Datei sei da.',
      );
      await meldungWeg(tester);
    });

    testWidgets('ohne direkten Weg sagt die App, was zu tun ist', (
      tester,
    ) async {
      await zeigeScreen(
        tester,
        ergebnis: const DateiSpeicherErgebnis.nichtMoeglich(),
      );
      await speichereInDateien(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining(
          L10n.tWithoutContext('privacy.exportSaveUnsupported'),
        ),
        findsOneWidget,
        reason:
            'Ohne direkten Weg muss die App den anderen Weg nennen - '
            'das Teilen-Menü kennt auf iOS "In Dateien sichern".',
      );
      await meldungWeg(tester);
    });

    testWidgets('der Speicherweg bekommt Dateiname und echten Inhalt', (
      tester,
    ) async {
      final speicher = await zeigeScreen(
        tester,
        ergebnis: const DateiSpeicherErgebnis.gespeichert(name: 'x.json'),
      );
      await speichereInDateien(tester);
      await meldungWeg(tester);

      expect(speicher.aufrufe, hasLength(1));
      final aufruf = speicher.aufrufe.single;
      expect(aufruf['dateiname'], 'thestia_data_export.json');
      expect(
        aufruf['inhalt'],
        contains('"app": "Thestia"'),
        reason: 'Gespeichert wird die echte Export-Datei, nicht etwas Leeres.',
      );
      expect(
        aufruf['inhalt'],
        contains('"profile"'),
        reason: 'Die Datei enthält das Profil (DSGVO Art. 20).',
      );
    });
  });

  group('Der Dienst DateiSpeicher', () {
    /// Der Plattform-Kanal zum Speichern (Android).
    const kanal = MethodChannel('thestia/datei_speicher');

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(kanal, null);
    });

    test('Android speichert über den Systemdialog', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(kanal, (anfrage) async {
            expect(anfrage.method, 'sichern');
            final daten = anfrage.arguments as Map<Object?, Object?>;
            expect(daten['name'], 'thestia_data_export.json');
            expect(daten['inhalt'], '{"app": "Thestia"}');
            return 'thestia_data_export (1).json';
          });

      final ergebnis = await DateiSpeicher().sichern(
        dateiname: 'thestia_data_export.json',
        inhalt: '{"app": "Thestia"}',
        dialogName: 'JSON-Dateien',
      );

      expect(ergebnis.art, DateiSpeicherArt.gespeichert);
      expect(ergebnis.name, 'thestia_data_export (1).json');
    });

    test('Abbruch auf Android ist kein Fehler', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      // Der Kanal antwortet mit null - der Nutzer hat abgebrochen.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(kanal, (anfrage) async => null);

      final ergebnis = await DateiSpeicher().sichern(
        dateiname: 'thestia_data_export.json',
        inhalt: '{}',
        dialogName: 'JSON-Dateien',
      );

      expect(ergebnis.art, DateiSpeicherArt.abgebrochen);
    });

    test('ein Fehler auf Android wird als Fehlschlag gemeldet', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(kanal, (anfrage) async {
            throw PlatformException(code: 'FEHLER');
          });

      final ergebnis = await DateiSpeicher().sichern(
        dateiname: 'thestia_data_export.json',
        inhalt: '{}',
        dialogName: 'JSON-Dateien',
      );

      expect(ergebnis.art, DateiSpeicherArt.fehlgeschlagen);
    });

    /// Der Speicherdialog des Geräts ist durch [_FakeSpeicherDialog]
    /// ersetzt (siehe oben am Dateianfang).

    test('der Desktop schreibt die Datei an den gewählten Ort', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final verzeichnis = await Directory.systemTemp.createTemp(
        'thestia_speichern',
      );
      addTearDown(() => verzeichnis.delete(recursive: true));
      final ziel = '${verzeichnis.path}${Platform.pathSeparator}export.json';
      final dialog = _FakeSpeicherDialog(pfad: ziel);
      FileSelectorPlatform.instance = dialog;

      final ergebnis = await DateiSpeicher().sichern(
        dateiname: 'thestia_data_export.json',
        inhalt: '{"app": "Thestia"}',
        dialogName: 'JSON-Dateien',
      );

      expect(ergebnis.art, DateiSpeicherArt.gespeichert);
      expect(ergebnis.name, 'export.json');
      expect(
        File(ziel).readAsStringSync(),
        '{"app": "Thestia"}',
        reason: 'Die Datei muss am gewählten Ort liegen.',
      );
      expect(dialog.vorschlaege, [
        'thestia_data_export.json',
      ], reason: 'Der Dialog bekommt den vorgeschlagenen Dateinamen.');
    });

    test('Abbruch im Desktop-Dialog ist kein Fehler', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      FileSelectorPlatform.instance = _FakeSpeicherDialog(pfad: null);

      final ergebnis = await DateiSpeicher().sichern(
        dateiname: 'thestia_data_export.json',
        inhalt: '{}',
        dialogName: 'JSON-Dateien',
      );

      expect(ergebnis.art, DateiSpeicherArt.abgebrochen);
    });

    test('ohne Speicherdialog heißt es "nicht möglich"', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      FileSelectorPlatform.instance = _FakeSpeicherDialog(
        wirftUnimplemented: true,
      );

      final ergebnis = await DateiSpeicher().sichern(
        dateiname: 'thestia_data_export.json',
        inhalt: '{}',
        dialogName: 'JSON-Dateien',
      );

      expect(ergebnis.art, DateiSpeicherArt.nichtMoeglich);
    });
  });
}
