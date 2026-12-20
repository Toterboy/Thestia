// Die Grenzfälle des Datenimports und das Zusammenspiel mit der
// E2E-Wiederherstellung (Datenschutz -> "Deine Daten" / "Deine Chats
// verschlüsseln").
//
// ANLASS (20.12.2026, NUTZERWUNSCH): "Überprüfe bitte noch die
// Funktionstüchtigkeit von der Backupeinspielung." Neben dem Rundlauf
// (daten_rundlauf_test.dart) müssen die ABLEITUNGEN sauber sein: kein
// halber Zustand, klare Meldungen, dokumentiertes Verhalten beim
// Import in ein besetztes Profil - und keine Interferenz zwischen den
// BEIDEN Wiederherstellungswegen.
//
// BEFUND (20.12.2026): Der alte Import schrieb die Blöcke nacheinander.
// Ein kaputter Block hinten ließ die Blöcke davor bereits überschrieben
// zurück ("halber Zustand"). Jetzt wird erst ALLES geprüft und dann
// erst geschrieben - diese Tests sind der Beweis.
//
// WAS HIER GEPRÜFT WIRD:
//   * kaputtes JSON -> klare Meldung, nichts geändert,
//   * ein halb kaputter Import schreibt NICHTS (Profile-Block bleibt
//     unangetastet, obwohl er gültig ist),
//   * fremdes/leeres JSON -> eigene klare Meldung ("keine Thestia-
//     Daten"), nichts geändert,
//   * Import in ein besetztes Profil: die Datei gewinnt (Profil wird
//     GANZ ersetzt, Einstellungen nur zu den genannten Feldern),
//   * Zusammenspiel: Daten importieren + E2E wiederherstellen in
//     beiden Reihenfolgen - kein Weg tastet den anderen an.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_mood.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/profile/mood_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/screens/privacy/privacy_screen.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/server/mood_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/plugin_mocks.dart';

/// Der Speicher im RAM.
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

/// Der sichere Profilspeicher im RAM.
class _Keystore extends SecureProfileStore {
  String? _inhalt;

  @override
  Future<String?> read() async => _inhalt;

  @override
  Future<void> write(String value) async {
    _inhalt = value;
  }

  @override
  Future<void> delete() async {
    _inhalt = null;
  }
}

/// Der Stimmungs-Dienst als Attrappe (der Echte braucht den Server).
class _FakeMoodService extends MoodService {
  final List<Mood> gesetzt = <Mood>[];

  @override
  Future<Mood?> getTodayMood() async => null;

  @override
  Future<void> setMood(Mood mood) async {
    gesetzt.add(mood);
  }
}

/// Der Verschlüsselungs-Dienst als Attrappe: zeichnet die
/// Wiederherstellung auf, ohne die echte Krypto zu brauchen.
class _Verschluesselung extends EncryptionService {
  String? code;
  String? passwort;

  @override
  Future<String?> createEncryptedBackup(String password) async =>
      'TEST_BACKUP_CODE';

  @override
  Future<void> restoreFromBackup(String backupBase64, String password) async {
    code = backupBase64;
    passwort = password;
  }
}

/// Der PreKey-Dienst als Attrappe: merkt sich die Veröffentlichung.
class _PreKeys extends PreKeyService {
  _PreKeys() : super(EncryptionService());

  bool veroeffentlicht = false;

  @override
  Future<void> publishOwnPreKeysFromStore() async {
    veroeffentlicht = true;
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
    // Hive in einen Temp-Ordner: der Chat-Dienst (im Provider des
    // Bildschirms) öffnet sonst ungefangene Boxen.
    await mockHive();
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

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    mockKeystore();
    mockZeitzone();
  });

  /// Baut den Datenschutz-Screen und liefert Container und Prüflinge.
  Future<
    ({
      ProviderContainer container,
      _Verschluesselung verschluesselung,
      _PreKeys preKeys,
      _FakeMoodService stimmung,
    })
  >
  zeigeScreen(
    WidgetTester tester, {
    required _Speicher speicher,
    required _Keystore sicher,
    _Verschluesselung? verschluesselung,
    _PreKeys? preKeys,
    _FakeMoodService? stimmung,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final e2e = verschluesselung ?? _Verschluesselung();
    final keys = preKeys ?? _PreKeys();
    final stimmungsDienst = stimmung ?? _FakeMoodService();
    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(speicher),
        secureProfileStoreProvider.overrideWithValue(sicher),
        chatServiceProvider.overrideWithValue(ChatService()),
        moodServiceProvider.overrideWithValue(stimmungsDienst),
        encryptionServiceProvider.overrideWithValue(e2e),
        preKeyServiceProvider.overrideWithValue(keys),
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
    return (
      container: container,
      verschluesselung: e2e,
      preKeys: keys,
      stimmung: stimmungsDienst,
    );
  }

  /// Scrollt bis zum Ziel (die Liste baut nur, was im Bild ist).
  ///
  /// ERST NACH UNTEN, DANACH NACH OBEN: nach der E2E-Wiederherstellung
  /// (weiter unten in der Liste) liegt "Daten importieren" WIEDER
  /// oberhalb - nur nach unten zu scrollen findet es dann nie.
  Future<void> scrolleZu(WidgetTester tester, Finder ziel) async {
    for (var i = 0; i < 60 && ziel.evaluate().isEmpty; i++) {
      await tester.timedDrag(
        find.byType(Scrollable).first,
        const Offset(0, -300),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
    for (var i = 0; i < 60 && ziel.evaluate().isEmpty; i++) {
      await tester.timedDrag(
        find.byType(Scrollable).first,
        const Offset(0, 300),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Pumpt eine feste Zahl von Frames (Dialoge brauchen etwas).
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

  /// Spielt [inhalt] über den Import-Dialog ein.
  Future<void> importInhalt(WidgetTester tester, String inhalt) async {
    final knopf = find.text(L10n.tWithoutContext('privacy.import'));
    await scrolleZu(tester, knopf);
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await pumpFrames(tester);
    await tester.enterText(find.byType(TextField), inhalt);
    await tester.pump();
    await tester.tap(find.text(L10n.tWithoutContext('privacy.importApply')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(seconds: 2));
  }

  /// Öffnet den Wiederherstellen-Dialog der E2E-Identität und bestätigt
  /// die Rückfrage (wie in e2e_backup_test.dart).
  Future<void> oeffneWiederherstellung(WidgetTester tester) async {
    await scrolleZu(tester, find.byIcon(Icons.restore));
    final knopf = find.byIcon(Icons.restore);
    expect(knopf, findsOneWidget, reason: 'Der Wiederherstellen-Knopf.');
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await pumpFrames(tester);
    await tester.tap(
      find.widgetWithText(
        FilledButton,
        L10n.tWithoutContext('common.continue'),
      ),
    );
    await pumpFrames(tester);
    expect(
      find.text(L10n.tWithoutContext('privacy.restoreEnterTitle')),
      findsOneWidget,
    );
  }

  /// Füllt den Wiederherstellen-Dialog (Code + Passwort) und spielt ein.
  Future<void> e2eEinspielen(WidgetTester tester) async {
    final felder = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(felder.first, 'TEST_BACKUP_CODE');
    await tester.enterText(felder.last, 'geheim');
    await pumpFrames(tester);
    await tester.tap(
      find.widgetWithText(
        FilledButton,
        L10n.tWithoutContext('privacy.restoreBtn'),
      ),
    );
    await pumpFrames(tester);
  }

  group('Die Ableitungen des Datenimports', () {
    testWidgets('kaputtes JSON wird abgewiesen - nichts geändert', (
      tester,
    ) async {
      final sicher = _Keystore();
      await sicher.write(
        jsonEncode(<String, dynamic>{'id': 'ich', 'name': 'Alt', 'bio': ''}),
      );
      final sicht = await zeigeScreen(
        tester,
        speicher: _Speicher(),
        sicher: sicher,
      );
      await sicht.container.read(profileProvider.notifier).ladeFertig;

      await importInhalt(tester, 'kein json {');

      expect(
        find.text(L10n.tWithoutContext('privacy.importInvalid')),
        findsOneWidget,
        reason: 'Der Nutzer muss sehen, dass seine Datei nicht passt.',
      );
      expect(sicht.container.read(profileProvider).name, 'Alt');
      await meldungWeg(tester);
    });

    testWidgets('ein halb kaputter Import schreibt NICHTS', (tester) async {
      // DER BEFUND: ein gültiger Profil-Block VOR einem kaputten
      // Block. Früher wurde das Profil schon überschrieben, dann
      // meldete der Import "fehlgeschlagen" - ein halber Zustand.
      final sicher = _Keystore();
      await sicher.write(
        jsonEncode(<String, dynamic>{'id': 'ich', 'name': 'Alt', 'bio': ''}),
      );
      final sicht = await zeigeScreen(
        tester,
        speicher: _Speicher(),
        sicher: sicher,
      );
      await sicht.container.read(profileProvider.notifier).ladeFertig;

      await importInhalt(
        tester,
        jsonEncode(<String, dynamic>{
          'profile': <String, dynamic>{'id': 'x', 'name': 'Neu', 'bio': 'Neu'},
          'preferences': <String, dynamic>{'distanceFilterMode': 'quatsch'},
        }),
      );

      expect(
        find.text(L10n.tWithoutContext('privacy.importFailed')),
        findsOneWidget,
        reason: 'Kaputte Angaben müssen gemeldet werden.',
      );
      expect(
        sicht.container.read(profileProvider).name,
        'Alt',
        reason:
            'Ein abgewiesener Import darf KEINEN Block überschrieben '
            'haben - erst prüfen, dann schreiben.',
      );
      expect(sicht.container.read(profileProvider).bio, '');
      await meldungWeg(tester);
    });

    testWidgets('ein kaputter Mood-Wert schreibt ebenfalls nichts', (
      tester,
    ) async {
      final sicher = _Keystore();
      await sicher.write(
        jsonEncode(<String, dynamic>{'id': 'ich', 'name': 'Alt', 'bio': ''}),
      );
      final sicht = await zeigeScreen(
        tester,
        speicher: _Speicher(),
        sicher: sicher,
      );
      await sicht.container.read(profileProvider.notifier).ladeFertig;

      await importInhalt(
        tester,
        jsonEncode(<String, dynamic>{
          'mood': 'quatsch',
          'profile': <String, dynamic>{'id': 'x', 'name': 'Neu', 'bio': ''},
        }),
      );

      expect(
        find.text(L10n.tWithoutContext('privacy.importFailed')),
        findsOneWidget,
        reason: 'Eine unbekannte Stimmung ist eine kaputte Datei.',
      );
      expect(sicht.container.read(profileProvider).name, 'Alt');
      await meldungWeg(tester);
    });

    testWidgets('fremdes oder leeres JSON meldet klar - nichts geändert', (
      tester,
    ) async {
      final sicher = _Keystore();
      await sicher.write(
        jsonEncode(<String, dynamic>{'id': 'ich', 'name': 'Alt', 'bio': ''}),
      );
      final sicht = await zeigeScreen(
        tester,
        speicher: _Speicher(),
        sicher: sicher,
      );
      await sicht.container.read(profileProvider.notifier).ladeFertig;

      // FREMD: gültiges JSON, aber keine Thestia-Daten.
      await importInhalt(tester, '{"hello": 1}');
      expect(
        find.text(L10n.tWithoutContext('privacy.importNoData')),
        findsOneWidget,
        reason:
            '"Erfolgreich importiert" wäre hier gelogen - die Datei '
            'enthält nichts Importierbares.',
      );
      await meldungWeg(tester);

      // LEER: gar nichts drin.
      await importInhalt(tester, '{}');
      expect(
        find.text(L10n.tWithoutContext('privacy.importNoData')),
        findsOneWidget,
      );
      expect(sicht.container.read(profileProvider).name, 'Alt');
      await meldungWeg(tester);
    });

    testWidgets('der Import in ein besetztes Profil: die Datei gewinnt', (
      tester,
    ) async {
      // DER ZUSTAND VORHER: ein belegtes Profil und belegte
      // Einstellungen.
      final sicher = _Keystore();
      await sicher.write(
        jsonEncode(<String, dynamic>{
          'id': 'ich',
          'name': 'Alt',
          'bio': 'Alte Biografie',
          'photos': <String>['/alt.jpg'],
        }),
      );
      final speicher = _Speicher();
      await speicher.saveString(
        'app_settings',
        jsonEncode(<String, dynamic>{'themeName': 'classic'}),
      );
      final sicht = await zeigeScreen(
        tester,
        speicher: speicher,
        sicher: sicher,
      );
      await sicht.container.read(profileProvider.notifier).ladeFertig;
      await sicht.container.read(settingsProvider.notifier).whenLoaded();
      expect(sicht.container.read(profileProvider).name, 'Alt');

      // WAS ÜBERSCHREIBT WAS (dokumentiertes Verhalten):
      //   * der Profil-Block ERSETZT das Profil GANZ - auch Felder, die
      //     die Datei nicht nennt (die alte Biografie verschwindet),
      //   * der Einstellungs-Block gewinnt nur für die GENANNTEN
      //     Felder - was die Datei nicht nennt, bleibt (themeName).
      await importInhalt(
        tester,
        jsonEncode(<String, dynamic>{
          'profile': <String, dynamic>{'id': 'neu', 'name': 'Neu'},
          'settings': <String, dynamic>{'useDarkMode': true},
        }),
      );
      await meldungWeg(tester);

      final profil = sicht.container.read(profileProvider);
      expect(profil.name, 'Neu');
      expect(profil.id, 'neu');
      expect(
        profil.bio,
        isEmpty,
        reason:
            'DOKUMENTIERT: der Profil-Block ersetzt das Profil ganz - '
            'nicht genannte Felder fallen auf ihre Vorgabewerte.',
      );
      expect(profil.photos, isEmpty);
      final einstellungen = sicht.container.read(settingsProvider);
      expect(einstellungen.useDarkMode, isTrue);
      expect(
        einstellungen.themeName,
        'classic',
        reason:
            'DOKUMENTIERT: die Einstellungen ändern nur, was die Datei '
            'nennt - der Rest bleibt.',
      );
    });
  });

  group('Zusammenspiel: Daten importieren und E2E wiederherstellen', () {
    testWidgets('Datenimport zuerst - der E2E-Weg bleibt unberührt', (
      tester,
    ) async {
      final verschluesselung = _Verschluesselung();
      final preKeys = _PreKeys();
      final sicher = _Keystore();
      final sicht = await zeigeScreen(
        tester,
        speicher: _Speicher(),
        sicher: sicher,
        verschluesselung: verschluesselung,
        preKeys: preKeys,
      );
      await sicht.container.read(profileProvider.notifier).ladeFertig;

      // 1) DATEN IMPORTIEREN.
      await importInhalt(
        tester,
        jsonEncode(<String, dynamic>{
          'profile': <String, dynamic>{'id': 'x', 'name': 'Importiert'},
        }),
      );
      await meldungWeg(tester);
      expect(sicht.container.read(profileProvider).name, 'Importiert');
      expect(
        verschluesselung.code,
        isNull,
        reason: 'Der Datenimport darf die E2E-Identität nicht anfassen.',
      );

      // 2) E2E WIEDERHERSTELLEN.
      await oeffneWiederherstellung(tester);
      await e2eEinspielen(tester);

      expect(verschluesselung.code, 'TEST_BACKUP_CODE');
      expect(verschluesselung.passwort, 'geheim');
      expect(
        preKeys.veroeffentlicht,
        isTrue,
        reason: 'Nach dem Einspielen müssen frische PreKeys raus.',
      );
      expect(
        sicht.container.read(profileProvider).name,
        'Importiert',
        reason:
            'Die E2E-Wiederherstellung darf die importierten Daten '
            'nicht antasten - sie sichert nur Schlüssel.',
      );
      await meldungWeg(tester);
    });

    testWidgets('E2E zuerst - der Datenimport bleibt unberührt', (
      tester,
    ) async {
      final verschluesselung = _Verschluesselung();
      final preKeys = _PreKeys();
      final sicher = _Keystore();
      final sicht = await zeigeScreen(
        tester,
        speicher: _Speicher(),
        sicher: sicher,
        verschluesselung: verschluesselung,
        preKeys: preKeys,
      );
      await sicht.container.read(profileProvider.notifier).ladeFertig;

      // 1) E2E WIEDERHERSTELLEN.
      await oeffneWiederherstellung(tester);
      await e2eEinspielen(tester);
      await meldungWeg(tester);
      expect(verschluesselung.code, 'TEST_BACKUP_CODE');

      // 2) DATEN IMPORTIEREN.
      final codeVorher = verschluesselung.code;
      await importInhalt(
        tester,
        jsonEncode(<String, dynamic>{
          'profile': <String, dynamic>{'id': 'x', 'name': 'Importiert'},
        }),
      );
      await meldungWeg(tester);

      expect(sicht.container.read(profileProvider).name, 'Importiert');
      expect(
        verschluesselung.code,
        codeVorher,
        reason:
            'Der Datenimport darf die wiederhergestellte E2E-Identität '
            'nicht ein zweites Mal anfassen (keine Interferenz).',
      );
      expect(
        preKeys.veroeffentlicht,
        isTrue,
        reason: 'Die Veröffentlichung der PreKeys bleibt erhalten.',
      );
    });
  });
}
