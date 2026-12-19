// Die E2E-Identität (Chatschlüssel) unter Datenschutz & Account.
//
// UMZUG (NUTZERWUNSCH 19.12.2026): "Vielleicht sollte das mit E2E
// Identität auch zu Datenschutz und Account unter/oberhalb von Deine
// Daten irgendwie da." Die Funktion "Backup erstellen"/"Backup
// wiederherstellen" ist deshalb von den Einstellungen UMGEZOGEN - die
// Einstellungen behalten nichts davon.
//
// WAS HIER GEPRÜFT WIRD:
//   * positiv: auf dem Datenschutz-Screen stehen Backup erstellen und
//     Backup wiederherstellen mit ihren Erklärtexten,
//   * negativ: in den Einstellungen steht nichts davon mehr,
//   * die Reihenfolge im Quelltext: die E2E-Karte steht im
//     Account-Bereich, unter "Deine Daten",
//   * die Abläufe selbst (Prüfgehalt aus settings_screen_test,
//     settings_screen_zustaende_test und einstellellungen_screen_wege_
//     test, hierher verschoben): der Dialog fragt nach dem Passwort und
//     weist kurze oder verschiedene Passwörter ab, der Code wird
//     angezeigt und lässt sich kopieren, ein Scheitern wird gemeldet,
//     das Wiederherstellen fragt erst nach, bricht sauber ab und
//     meldet Erfolg wie Fehlschlag.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/screens/privacy/privacy_screen.dart';
import 'package:thestia/screens/settings/settings_screen.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/plugin_mocks.dart';
import '../support/quelltext.dart';

/// Der Speicher im RAM - die Einstellungen werden daraus gelesen.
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

/// Der Keystore ohne Plugin.
class _Keystore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

/// Der Verschlüsselungs-Dienst für den Test.
///
/// DER GRUND: Der echte Dienst braucht die verschlüsselten Hive-Boxen.
/// Für die Oberfläche zählt: wird das Backup wirklich erstellt (und
/// der Code angezeigt) - und was passiert bei einem Fehlschlag?
class _Verschluesselung extends EncryptionService {
  _Verschluesselung({this.scheitert = false});

  /// Liefert der Dienst keinen Code (der Fehlerfall)?
  bool scheitert;

  /// Die beim Wiederherstellen übergebenen Angaben (zur Kontrolle).
  String? code;
  String? passwort;

  @override
  Future<String?> createEncryptedBackup(String password) async {
    if (scheitert) return null;
    return 'TEST_BACKUP_CODE_1234';
  }

  @override
  Future<void> restoreFromBackup(String backupBase64, String password) async {
    code = backupBase64;
    passwort = password;
    if (scheitert) throw Exception('Das Backup ist unlesbar.');
  }
}

/// Der PreKey-Dienst für den Test.
///
/// DER GRUND: Nach der Wiederherstellung veröffentlicht die App frische
/// PreKeys - sonst könnten Partner keine Sessions mehr aufbauen. Ob das
/// passiert, zeichnet dieser Ersatz auf.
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
    // DER SUPABASE-CLIENT: Die Kacheln sind nur antippbar, wenn der
    // Client da ist (SupabaseService.isInitialized).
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
  });

  /// Baut einen der beiden Bildschirme.
  Future<void> zeige(
    WidgetTester tester, {
    required Widget screen,
    _Verschluesselung? verschluesselung,
    _PreKeys? preKeys,
  }) async {
    // GROSSER Bildschirm: beide Bildschirme sind lange Listen - mit
    // viel Höhe werden mehr Einträge auf einmal gebaut.
    await tester.binding.setSurfaceSize(const Size(390, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final storage = _Speicher();
    final secure = _Keystore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(storage),
          secureProfileStoreProvider.overrideWithValue(secure),
          encryptionServiceProvider.overrideWithValue(
            verschluesselung ?? _Verschluesselung(),
          ),
          preKeyServiceProvider.overrideWithValue(preKeys ?? _PreKeys()),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(storage, secure);
            notifier.setProfile(
              const UserProfile(id: 'ich', name: 'Lena', bio: ''),
            );
            return notifier;
          }),
        ],
        child: MaterialApp(theme: ThemeData(useMaterial3: true), home: screen),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Scrollt bis zum Ziel (die Listen bauen nur, was im Bild ist).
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

  /// Sucht das Ziel über die GANZE Liste (nicht nur das sichtbare
  /// Stück).
  ///
  /// DER GRUND: Eine ListView baut nur, was im Bild ist - was einmal
  /// vorbei gescrollt wurde, verschwindet wieder aus dem Baum. Ein
  /// "findsNothing" am Ende des Scrollens wäre deshalb ein schwacher
  /// Beweis. Hier wird Stufe für Stufe gesucht.
  Future<bool> irgendwoSichtbar(WidgetTester tester, Finder ziel) async {
    if (ziel.evaluate().isNotEmpty) return true;
    for (var i = 0; i < 40; i++) {
      await tester.timedDrag(
        find.byType(Scrollable).first,
        const Offset(0, -400),
        const Duration(milliseconds: 250),
      );
      await tester.pump(const Duration(milliseconds: 120));
      if (ziel.evaluate().isNotEmpty) return true;
    }
    return false;
  }

  /// Öffnet den Backup-Dialog (über das Symbol - der Text steht auch
  /// auf dem Knopf im Dialog selbst).
  Future<void> oeffneBackupDialog(WidgetTester tester) async {
    await scrolleZu(tester, find.byIcon(Icons.download_outlined));
    final knopf = find.byIcon(Icons.download_outlined);
    expect(knopf, findsOneWidget, reason: 'Der Backup-Knopf muss da sein.');
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await pumpFrames(tester);
  }

  /// Füllt das Passwort (zweimal) und bestätigt den Dialog.
  Future<void> backupErstellen(WidgetTester tester) async {
    await tester.enterText(
      find.byType(TextFormField).first,
      'ein-sehr-langes-passwort',
    );
    await tester.enterText(
      find.byType(TextFormField).last,
      'ein-sehr-langes-passwort',
    );
    await pumpFrames(tester);
    await tester.tap(
      find.widgetWithText(
        FilledButton,
        L10n.tWithoutContext('privacy.backupCreateBtn'),
      ),
    );
    await pumpFrames(tester);
  }

  /// Öffnet den Wiederherstellen-Dialog und bestätigt die Rückfrage.
  Future<void> oeffneWiederherstellung(WidgetTester tester) async {
    await scrolleZu(tester, find.byIcon(Icons.restore));
    final knopf = find.byIcon(Icons.restore);
    expect(
      knopf,
      findsOneWidget,
      reason: 'Der Wiederherstellen-Knopf muss da sein.',
    );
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

  group('Der Ort der E2E-Sicherung', () {
    testWidgets('unter Datenschutz & Account stehen beide Wege', (
      tester,
    ) async {
      await zeige(tester, screen: const PrivacyScreen());

      await scrolleZu(
        tester,
        find.text(L10n.tWithoutContext('privacy.backupRestore')),
      );

      // Die Überschrift des Bereichs und beide Kacheln.
      expect(
        find.text(L10n.tWithoutContext('privacy.e2eSection')),
        findsOneWidget,
        reason:
            'NUTZERWUNSCH 19.12.2026: die E2E-Identität hat einen eigenen '
            'Bereich unter Datenschutz & Account.',
      );
      expect(
        find.text(L10n.tWithoutContext('privacy.backupCreate')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('privacy.backupRestore')),
        findsOneWidget,
      );
      // Die Erklärtexte stehen dabei (jede Aktion sagt, was sie tut).
      expect(
        find.text(L10n.tWithoutContext('privacy.backupCreateSub')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('privacy.backupRestoreSub')),
        findsOneWidget,
      );
    });

    testWidgets('in den Einstellungen steht die E2E-Sicherung nicht mehr', (
      tester,
    ) async {
      await zeige(tester, screen: const SettingsScreen());

      // DER BEWEIS: über die GANZE Liste gesucht (nicht nur das
      // sichtbare Stück - siehe irgendwoSichtbar).
      expect(
        await irgendwoSichtbar(
          tester,
          find.text(L10n.tWithoutContext('privacy.backupCreate')),
        ),
        isFalse,
        reason:
            'UMZUG 19.12.2026: "Backup erstellen" lebt nur noch unter '
            'Datenschutz & Account.',
      );
      expect(
        await irgendwoSichtbar(
          tester,
          find.text(L10n.tWithoutContext('privacy.backupRestore')),
        ),
        isFalse,
      );
      expect(
        await irgendwoSichtbar(
          tester,
          find.text(L10n.tWithoutContext('privacy.e2eSection')),
        ),
        isFalse,
      );
      expect(
        await irgendwoSichtbar(tester, find.byIcon(Icons.download_outlined)),
        isFalse,
      );
      expect(
        await irgendwoSichtbar(tester, find.byIcon(Icons.restore)),
        isFalse,
      );
    });

    test(
      'im Quelltext steht die E2E-Karte unter "Deine Daten" und Account',
      () {
        // DER WEG: wie delete_entries_order_test - die Reihenfolge ergibt
        // sich aus dem Aufbau des Widgets, nicht aus einer Liste, die man
        // umsortieren könnte.
        final privacy = liesQuelltext(
          'lib/screens/privacy/privacy_screen.dart',
        );
        final daten = privacy.indexOf("'privacy.yourData'");
        final konto = privacy.indexOf("'privacy.accountSection'");
        final e2eKarte = privacy.indexOf("'privacy.e2eSection'");
        final e2eKnopf = privacy.indexOf("'privacy.backupCreate'");
        expect(daten, greaterThan(0));
        expect(konto, greaterThan(daten));
        expect(e2eKarte, greaterThan(konto));
        expect(
          e2eKnopf,
          greaterThan(konto),
          reason:
              'NUTZERWUNSCH 19.12.2026: die E2E-Identität kommt in den '
              'Bereich Account, in der Nähe von "Deine Daten".',
        );
      },
    );

    test('in den Einstellungs-Dateien steht nichts von der E2E-Sicherung', () {
      final settings = liesQuelltext(
        'lib/screens/settings/settings_screen.dart',
      );
      expect(settings.contains("'privacy.backupCreate'"), isFalse);
      expect(settings.contains("'privacy.backupRestore'"), isFalse);
      expect(settings.contains("'privacy.e2eSection'"), isFalse);
      expect(settings.contains("'privacy.backupCreateBtn'"), isFalse);
    });
  });

  group('Das Backup der Ende-zu-Ende-Identität', () {
    testWidgets('der Dialog fragt nach dem Passwort', (tester) async {
      await zeige(tester, screen: const PrivacyScreen());
      await oeffneBackupDialog(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('privacy.backupChoosePw')),
        findsOneWidget,
      );
      // Zwei Felder: Passwort und Wiederholung.
      expect(find.byType(TextFormField), findsNWidgets(2));
    });

    testWidgets('ein zu kurzes Passwort wird abgewiesen', (tester) async {
      await zeige(tester, screen: const PrivacyScreen());
      await oeffneBackupDialog(tester);

      await tester.enterText(find.byType(TextFormField).first, 'kurz');
      await tester.enterText(find.byType(TextFormField).last, 'kurz');
      await pumpFrames(tester);
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('privacy.backupCreateBtn'),
        ),
      );
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      // Der Dialog bleibt offen und sagt, was fehlt.
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('privacy.backupPwShort')),
        findsOneWidget,
        reason:
            'Ein zu kurzes Passwort wäre unbrauchbar - der Nutzer muss '
            'es wissen.',
      );
    });

    testWidgets('zwei verschiedene Passwörter werden abgewiesen', (
      tester,
    ) async {
      await zeige(tester, screen: const PrivacyScreen());
      await oeffneBackupDialog(tester);

      await tester.enterText(
        find.byType(TextFormField).first,
        'ein-sehr-langes-passwort',
      );
      await tester.enterText(
        find.byType(TextFormField).last,
        'ein-anderes-passwort',
      );
      await pumpFrames(tester);
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('privacy.backupCreateBtn'),
        ),
      );
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('privacy.backupPwMismatch')),
        findsOneWidget,
        reason:
            'Ein Tippfehler beim Wiederholen darf nicht still zu einem '
            'unbrauchbaren Backup führen.',
      );
    });

    testWidgets('ein gültiges Passwort zeigt den Backup-Code', (tester) async {
      await zeige(tester, screen: const PrivacyScreen());
      await oeffneBackupDialog(tester);
      await backupErstellen(tester);

      expect(tester.takeException(), isNull);
      // Der Code steht da - er ist das, was der Nutzer sichern muss.
      expect(find.text('TEST_BACKUP_CODE_1234'), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('privacy.backupCodeTitle')),
        findsOneWidget,
      );
    });

    testWidgets('der Backup-Code lässt sich kopieren', (tester) async {
      await zeige(tester, screen: const PrivacyScreen());
      await oeffneBackupDialog(tester);
      await backupErstellen(tester);

      // "Kopieren" - dann ist der Code in der Zwischenablage.
      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.copy')),
      );
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('privacy.backupCopied')),
        findsOneWidget,
        reason: 'Der Nutzer muss wissen, dass der Code kopiert wurde.',
      );
    });

    testWidgets('der Backup-Dialog lässt sich abbrechen', (tester) async {
      await zeige(tester, screen: const PrivacyScreen());
      await oeffneBackupDialog(tester);

      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.byType(AlertDialog),
        findsNothing,
        reason: 'Der Abbruch muss den Dialog schließen.',
      );
      expect(find.text('TEST_BACKUP_CODE_1234'), findsNothing);
    });

    testWidgets('scheitert das Backup, wird es gesagt', (tester) async {
      await zeige(
        tester,
        screen: const PrivacyScreen(),
        verschluesselung: _Verschluesselung(scheitert: true),
      );
      await oeffneBackupDialog(tester);
      await backupErstellen(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('privacy.backupCreateFailed')),
        findsOneWidget,
        reason:
            'Ein stilles Scheitern wäre das Schlimmste - der Nutzer '
            'würde denken, er hätte ein Backup, und hätte keines.',
      );
    });

    testWidgets('der Code-Dialog lässt sich schließen', (tester) async {
      await zeige(tester, screen: const PrivacyScreen());
      await oeffneBackupDialog(tester);
      await backupErstellen(tester);

      expect(find.text('TEST_BACKUP_CODE_1234'), findsOneWidget);
      await tester.tap(
        find.widgetWithText(FilledButton, L10n.tWithoutContext('common.done')),
      );
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text('TEST_BACKUP_CODE_1234'),
        findsNothing,
        reason: 'Der Dialog muss sich schließen lassen.',
      );
    });
  });

  group('Das Wiederherstellen der Identität', () {
    testWidgets('es fragt erst nach - und der Abbruch ändert nichts', (
      tester,
    ) async {
      final verschluesselung = _Verschluesselung();
      await zeige(
        tester,
        screen: const PrivacyScreen(),
        verschluesselung: verschluesselung,
      );
      await oeffneWiederherstellung(tester);

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        verschluesselung.code,
        isNull,
        reason:
            'Beim Abbruch darf die Identität NICHT überschrieben werden '
            '- sie ließe sich nicht zurückholen.',
      );
    });

    testWidgets('die Rückfrage sagt, dass die Identität überschrieben wird', (
      tester,
    ) async {
      await zeige(tester, screen: const PrivacyScreen());
      await scrolleZu(tester, find.byIcon(Icons.restore));
      await tester.ensureVisible(find.byIcon(Icons.restore));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.restore));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('privacy.restoreConfirmTitle')),
        findsOneWidget,
        reason:
            'Das Wiederherstellen überschreibt die Identität - der '
            'Nutzer muss vorher zustimmen.',
      );
      expect(
        find.text(L10n.tWithoutContext('privacy.restoreOverwrite')),
        findsOneWidget,
        reason: 'Die Rückfrage sagt deutlich, was überschrieben wird.',
      );
    });

    testWidgets('das Backup wird eingespielt und gemeldet', (tester) async {
      final verschluesselung = _Verschluesselung();
      final preKeys = _PreKeys();
      await zeige(
        tester,
        screen: const PrivacyScreen(),
        verschluesselung: verschluesselung,
        preKeys: preKeys,
      );
      await oeffneWiederherstellung(tester);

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

      expect(tester.takeException(), isNull);
      expect(verschluesselung.code, 'TEST_BACKUP_CODE');
      expect(verschluesselung.passwort, 'geheim');
      expect(
        preKeys.veroeffentlicht,
        isTrue,
        reason:
            'Ohne frische PreKeys könnten Partner keine verschlüsselten '
            'Sessions mehr aufbauen.',
      );
      expect(
        find.text(L10n.tWithoutContext('privacy.restored')),
        findsOneWidget,
        reason: 'Der Erfolg muss gemeldet werden.',
      );
      await meldungWeg(tester);
    });

    testWidgets('ein Scheitern wird gemeldet', (tester) async {
      final verschluesselung = _Verschluesselung()..scheitert = true;
      final preKeys = _PreKeys();
      await zeige(
        tester,
        screen: const PrivacyScreen(),
        verschluesselung: verschluesselung,
        preKeys: preKeys,
      );
      await oeffneWiederherstellung(tester);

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

      expect(
        find.text(L10n.tWithoutContext('privacy.restoreFailed')),
        findsOneWidget,
        reason:
            'Ein stilles Scheitern wäre das Schlimmste - der Nutzer '
            'würde denken, seine Identität sei wieder da.',
      );
      expect(
        preKeys.veroeffentlicht,
        isFalse,
        reason: 'Bei einem Fehlschlag gibt es nichts zu veröffentlichen.',
      );
      await meldungWeg(tester);
    });
  });
}
