// Die Erklärungen der beiden Wege (NUTZERWUNSCH 19.12.2026).
//
// DER NUTZER: "Informiere bitte in der App bei beiden Wegen einfacher,
// was genau macht." Es gibt ZWEI verschiedene Sicherungs-Wege, die er
// verwechselt hat:
//   a. DATEN-EXPORT/-IMPORT ("Deine Daten"): Profil, Einstellungen,
//      Präferenzen und Stimmung als Datei - mitnehmbar in ein anderes
//      Konto. NICHT dabei: Fotos, Likes, Funken (und Chat-Nachrichten
//      nur bei eingeschaltetem lokalen Verlauf),
//   b. E2E-BACKUP ("Deine Chats verschlüsseln"): nur die Schlüssel der
//      Chats, nur für DASSELBE Konto (z. B. nach Neuinstallation).
//
// WAS HIER GEPRÜFT WIRD:
//   * die Erklär-Texte sind als L10n-Keys angelegt (Deutsch UND
//     Englisch),
//   * beide Erklärungen stehen auf dem Bildschirm und sind
//     unterscheidbar (jede nennt ihr eigenes Konto-Ziel),
//   * jede der fünf Aktionen hat einen eigenen Erklär-Untertitel,
//   * der Import sagt, in welches Konto die Daten kommen.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/screens/privacy/privacy_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';

import '../support/plugin_mocks.dart';

/// Der Speicher im RAM (der Bildschirm liest Einstellungen).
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

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockZeitzone();
  });

  /// Die Keys der beiden Erklär-Wege und ihrer Aktionen.
  const erklaerKeys = <String>[
    // Der Daten-Weg (a).
    'privacy.dataWaysInfo',
    'privacy.exportSub',
    'privacy.exportSaveSub',
    'privacy.importSub',
    // Der E2E-Weg (b).
    'privacy.e2eSection',
    'privacy.e2eInfo',
    'privacy.backupCreateSub',
    'privacy.backupRestoreSub',
    // Die Aktionen selbst.
    'privacy.export',
    'privacy.exportSave',
    'privacy.import',
    'privacy.backupCreate',
    'privacy.backupRestore',
  ];

  group('Die Erklär-Texte als L10n-Keys', () {
    test('stehen auf Deutsch UND Englisch in den Textdateien', () {
      final quelle = File('lib/l10n/strings/datenschutz.dart')
          .readAsStringSync();
      final teile = quelle.split("'en':");
      expect(teile, hasLength(2), reason: 'Es gibt genau einen EN-Block.');
      final deBlock = teile.first;
      final enBlock = teile.last;
      for (final key in erklaerKeys) {
        expect(
          deBlock.contains("'$key':"),
          isTrue,
          reason: 'Der Key $key fehlt auf Deutsch.',
        );
        expect(
          enBlock.contains("'$key':"),
          isTrue,
          reason: 'Der Key $key fehlt auf Englisch.',
        );
      }
    });

    test('lösen sich zu echten Texten auf (keine nackten Keys)', () {
      for (final key in erklaerKeys) {
        final text = L10n.tWithoutContext(key);
        expect(
          text,
          isNot(key),
          reason: 'Der Key $key hat keinen Text hinter sich.',
        );
        expect(text.trim(), isNotEmpty);
      }
    });
  });

  group('Die Erklärungen auf dem Bildschirm', () {
    /// Baut den Datenschutz-Screen.
    Future<void> zeigeScreen(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 3000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [localStorageProvider.overrideWithValue(_Speicher())],
          child: const MaterialApp(home: PrivacyScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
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

    testWidgets('beide Wege werden einfach erklärt', (tester) async {
      await zeigeScreen(tester);
      await scrolleZu(
        tester,
        find.text(L10n.tWithoutContext('privacy.e2eInfo')),
      );

      // BEIDE Erklärungen stehen da ...
      final datenWeg = L10n.tWithoutContext('privacy.dataWaysInfo');
      final e2eWeg = L10n.tWithoutContext('privacy.e2eInfo');
      expect(find.text(datenWeg), findsOneWidget);
      expect(find.text(e2eWeg), findsOneWidget);

      // ... und sie sind UNTERSCHEIDBAR: jede nennt ihr eigenes Ziel.
      expect(datenWeg, isNot(e2eWeg));
      expect(
        datenWeg,
        contains('anderes Konto'),
        reason:
            'Der Daten-Weg ist für ein ANDERES Konto mitnehmbar '
            '(NUTZERWUNSCH 19.12.2026).',
      );
      expect(
        e2eWeg,
        contains('dasselbe Konto'),
        reason:
            'Das E2E-Backup gilt nur für DASSELBE Konto '
            '(NUTZERWUNSCH 19.12.2026).',
      );
    });

    testWidgets('der Daten-Weg sagt ehrlich, was mitkommt und was nicht', (
      tester,
    ) async {
      await zeigeScreen(tester);
      await scrolleZu(
        tester,
        find.text(L10n.tWithoutContext('privacy.e2eInfo')),
      );

      final datenWeg = L10n.tWithoutContext('privacy.dataWaysInfo');
      // WAS NICHT MITKOMMT: die Bilddateien selbst.
      expect(datenWeg, contains('Fotos'), reason: 'Fotos kommen nicht mit.');
      // WAS MITKOMMT: Likes und Funken - seit 20.12.2026 im
      // Server-Teil der Datei (vorher stand hier "kommen nicht mit",
      // das ist mit dem vollständigen Export nicht mehr wahr).
      expect(datenWeg, contains('Likes'));
      expect(datenWeg, contains('Funken'));
      expect(
        datenWeg,
        contains('server'),
        reason:
            'Likes und Funken stehen im Abschnitt "server" - die '
            'Erklärung muss den Server-Teil nennen (20.12.2026).',
      );
      // Die ehrliche Ausnahme: Chat-Nachrichten sind nur bei
      // eingeschaltetem lokalen Verlauf dabei.
      expect(
        datenWeg,
        contains('Chat-Nachrichten'),
        reason:
            'Auch die Chats gehören in die Erklärung - ehrlich mit der '
            'Bedingung (nur bei eingeschaltetem lokalen Verlauf).',
      );
    });

    testWidgets('jede Aktion hat ihren eigenen Erklär-Untertitel', (
      tester,
    ) async {
      await zeigeScreen(tester);
      await scrolleZu(
        tester,
        find.text(L10n.tWithoutContext('privacy.e2eInfo')),
      );

      // Die Untertitel stehen bei ihren Kacheln.
      for (final key in const <String>[
        'privacy.exportSub',
        'privacy.exportSaveSub',
        'privacy.importSub',
        'privacy.backupCreateSub',
        'privacy.backupRestoreSub',
      ]) {
        expect(
          find.text(L10n.tWithoutContext(key)),
          findsOneWidget,
          reason: 'Der Untertitel $key muss bei seiner Aktion stehen.',
        );
      }

      // Und sie sind nicht alle derselbe Text.
      final unterschriften = <String>{
        for (final key in const <String>[
          'privacy.exportSub',
          'privacy.exportSaveSub',
          'privacy.importSub',
          'privacy.backupCreateSub',
          'privacy.backupRestoreSub',
        ])
          L10n.tWithoutContext(key),
      };
      expect(
        unterschriften.length,
        5,
        reason: 'Jede Aktion sagt etwas Eigenes - keine Textbausteine 5x.',
      );
    });

    testWidgets('der Import sagt, in welches Konto die Daten kommen', (
      tester,
    ) async {
      await zeigeScreen(tester);
      await scrolleZu(
        tester,
        find.text(L10n.tWithoutContext('privacy.import')),
      );

      final eintrag = find.text(L10n.tWithoutContext('privacy.import'));
      await tester.ensureVisible(eintrag);
      await tester.pump();
      await tester.tap(eintrag);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Im Dialog steht es noch einmal: die Daten landen im
      // ANGELOGGTEN Konto (der Server-Schreibweg hängt am Login).
      expect(
        find.text(L10n.tWithoutContext('privacy.importBody')),
        findsOneWidget,
      );
      expect(
        L10n.tWithoutContext('privacy.importBody'),
        contains('angemeldet'),
        reason:
            'Der Import stellt das JEWEILS ANGELOGGTE Konto wieder her - '
            'das muss dastehen.',
      );
    });
  });
}
