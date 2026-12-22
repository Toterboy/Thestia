// Der Schutz des Datenexports (Sicherheits-Check Punkt 8).
//
// WAS HIER GEPRÜFT WIRD:
//   * MIT Passwort wird die Export-Datei verschlüsselt (AES-256-GCM,
//     Schlüssel aus dem Passwort - dieselbe Kryptographie wie das
//     E2E-Backup): der Behälter enthält die Daten nicht mehr lesbar,
//   * das Passwort wird beim Export zweimal abgefragt (Tippfehler),
//   * der Import öffnet einen verschlüsselten Behälter mit dem
//     Passwort - ein falsches Passwort wird gemeldet, ein richtiges
//     stellt die Daten wieder her,
//   * OHNE Passwort geht es wie bisher als lesbare JSON-Datei (die
//     Warnung steht in der Schutzfrage).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/screens/privacy/privacy_screen.dart';
import 'package:thestia/services/storage/backup_crypto.dart';
import 'package:thestia/services/storage/datei_speicher.dart';
import 'package:thestia/services/storage/local_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Speicher im RAM (der Screen braucht Profil und Einstellungen).
class _FakeLocalStorage implements LocalStorage {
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
class _FakeDateiSpeicher extends DateiSpeicher {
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
      'mimeType': mimeType,
    });
    return const DateiSpeicherErgebnis.gespeichert(name: 'x');
  }
}

void main() {
  late FakeSupabaseServer server;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    mockKeystore();
    mockZeitzone();
    await mockPfadProvider();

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

  Future<ProviderContainer> zeigeScreen(
    WidgetTester tester, {
    required DateiSpeicher speicher,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(_FakeLocalStorage()),
        dateiSpeicherProvider.overrideWithValue(speicher),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PrivacyScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return container;
  }

  /// Macht [ziel] sichtbar und tippt darauf.
  Future<void> tippe(WidgetTester tester, String ziel) async {
    final knopf = find.text(L10n.tWithoutContext(ziel));
    if (knopf.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        knopf,
        320,
        scrollable: find.byType(Scrollable).first,
        maxScrolls: 40,
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Lässt die asynchronen Teile laufen (Server-Aufrufe, Behälter).
  Future<void> warte(WidgetTester tester, {int schritte = 12}) async {
    for (var i = 0; i < schritte; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Räumt eine sichtbare Meldung weg (wie in e2e_backup_test.dart) -
  /// eine hängende Meldung verdeckt sonst Knöpfe des nächsten Dialogs.
  Future<void> meldungWeg(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
  }

  group('die Verschlüsselung selbst', () {
    test('der Behälter trägt die Daten nicht mehr lesbar', () async {
      const klartext = '{"app": "Thestia", "secret": "hallo"}';
      final behaelter = await BackupCrypto.encrypt(
        klartext,
        'sicheres-passwort',
      );

      expect(behaelter, isNot(contains('Thestia')));
      expect(behaelter, isNot(contains('hallo')));

      final bytes = base64Decode(behaelter);
      expect(
        bytes.sublist(0, 4),
        BackupCrypto.v2Kopf,
        reason: 'Der Behälter trägt den Kopf des Formats V2.',
      );
    });

    test('mit dem Passwort kommen die Daten unverändert zurück', () async {
      const klartext = '{"app": "Thestia"}';
      final behaelter = await BackupCrypto.encrypt(
        klartext,
        'sicheres-passwort',
      );

      expect(
        await BackupCrypto.decrypt(behaelter, 'sicheres-passwort'),
        klartext,
      );
    });

    test('ein falsches Passwort wird abgewiesen', () async {
      final behaelter = await BackupCrypto.encrypt(
        '{"a":1}',
        'sicheres-passwort',
      );

      await expectLater(
        BackupCrypto.decrypt(behaelter, 'falsch'),
        throwsA(isA<InvalidBackupException>()),
      );
    });
  });

  group('der Export mit Passwort', () {
    testWidgets('schreibt einen verschlüsselten Behälter', (tester) async {
      final speicher = _FakeDateiSpeicher();
      await zeigeScreen(tester, speicher: speicher);

      await tippe(tester, 'privacy.exportSave');
      await warte(tester);

      // DIE SCHUTZFRAGE: mit Passwort.
      expect(
        find.text(L10n.tWithoutContext('privacy.exportProtectTitle')),
        findsOneWidget,
        reason: 'Vor dem Schreiben fragt der Export nach dem Schutz.',
      );
      expect(
        find.text(L10n.tWithoutContext('privacy.exportProtectBody')),
        findsOneWidget,
        reason: 'Die Warnung für den ungeschützten Weg steht im Dialog.',
      );
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'sicheres-passwort',
      );
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'sicheres-passwort',
      );
      await tester.pump();
      await tester.tap(
        find.text(L10n.tWithoutContext('privacy.exportProtectBtn')),
      );
      await warte(tester);

      expect(speicher.aufrufe, hasLength(1), reason: 'Gespeichert wurde.');
      final aufruf = speicher.aufrufe.single;
      expect(
        aufruf['dateiname'],
        'thestia_data_export.json.enc',
        reason: 'Die verschlüsselte Datei ist als solche benannt.',
      );
      final inhalt = aufruf['inhalt']!;
      expect(inhalt, isNot(contains('"app": "Thestia"')));
      // UND DER BEWEIS: mit dem Passwort ist alles wieder da.
      // (In echtem asynchronen Lauf: die Ableitung arbeitet mit
      // Null-Timern, die im Testbetrieb erst durch runAsync zünden.)
      final klartext = await tester.runAsync(
        () => BackupCrypto.decrypt(inhalt, 'sicheres-passwort'),
      );
      expect(klartext, contains('"app": "Thestia"'));
    });

    testWidgets('ein Tippfehler beim Passwort hält den Dialog offen', (
      tester,
    ) async {
      final speicher = _FakeDateiSpeicher();
      await zeigeScreen(tester, speicher: speicher);

      await tippe(tester, 'privacy.exportSave');
      await warte(tester);

      await tester.enterText(
        find.byType(TextFormField).at(0),
        'sicheres-passwort',
      );
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'anderes-passwort',
      );
      await tester.pump();
      await tester.tap(
        find.text(L10n.tWithoutContext('privacy.exportProtectBtn')),
      );
      await tester.pump();

      expect(
        find.text(L10n.tWithoutContext('privacy.exportProtectTitle')),
        findsOneWidget,
        reason: 'Ohne Übereinstimmung wird nichts geschrieben.',
      );
      expect(speicher.aufrufe, isEmpty);
    });

    testWidgets('ohne Passwort geht es als Klartext weiter', (tester) async {
      final speicher = _FakeDateiSpeicher();
      await zeigeScreen(tester, speicher: speicher);

      await tippe(tester, 'privacy.exportSave');
      await warte(tester);
      await tester.tap(
        find.text(L10n.tWithoutContext('privacy.exportPlainBtn')),
      );
      await warte(tester);

      expect(speicher.aufrufe, hasLength(1));
      expect(
        speicher.aufrufe.single['dateiname'],
        'thestia_data_export.json',
        reason: 'Der ausdrücklich gewählte Klartext-Weg bleibt erhalten.',
      );
      expect(speicher.aufrufe.single['inhalt'], contains('"app": "Thestia"'));
    });
  });

  group('der Import mit Passwort', () {
    testWidgets('öffnet den Behälter und stellt die Daten her', (tester) async {
      final container = await zeigeScreen(
        tester,
        speicher: _FakeDateiSpeicher(),
      );
      final klartext = jsonEncode(<String, dynamic>{
        'profile': <String, dynamic>{'id': 'x', 'name': 'Importiert'},
      });
      // Echte Kryptographie im echten asynchronen Lauf (runAsync) -
      // im Testbetrieb würden sonst die Null-Timer der Ableitung
      // nie zünden und der Test hängen.
      final behaelter = (await tester.runAsync(
        () => BackupCrypto.encrypt(klartext, 'sicheres-passwort'),
      ))!;

      await tippe(tester, 'privacy.import');
      await tester.enterText(find.byType(TextField), behaelter);
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('privacy.importApply')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // DIE PASSWORTFRAGE: ohne sie ist der Behälter nicht zu öffnen.
      expect(
        find.text(L10n.tWithoutContext('privacy.importDecryptTitle')),
        findsOneWidget,
      );

      // ERST DAS FALSCHE PASSWORT: das wird gemeldet, nichts geht kaputt.
      await tester.enterText(find.byType(TextField), 'falsch');
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('common.continue')));
      await warte(tester);
      expect(
        find.text(L10n.tWithoutContext('privacy.importDecryptFailed')),
        findsOneWidget,
        reason: 'Ein falsches Passwort muss gemeldet werden.',
      );
      expect(container.read(profileProvider).name, isNot('Importiert'));

      // Die Fehler-Meldung wegräumen: sie verdeckt sonst die Knöpfe
      // des nächsten Dialogs (im Test gesehen: der Tipp landete daneben
      // und der zweite Lauf passierte nichts).
      await meldungWeg(tester);

      // DANN DAS RICHTIGE: die Daten kommen zurück.
      await tippe(tester, 'privacy.import');
      await tester.enterText(find.byType(TextField), behaelter);
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('privacy.importApply')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(find.byType(TextField), 'sicheres-passwort');
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('common.continue')));
      await warte(tester);

      expect(
        find.text(L10n.tWithoutContext('privacy.importDone')),
        findsOneWidget,
      );
      expect(container.read(profileProvider).name, 'Importiert');
    });
  });
}
