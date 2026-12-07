// Die Ablage des Absturz-Journals ist verschlüsselt (07.12.2026).
//
// BETREIBERWUNSCH: "Alle Daten sollen überall verschlüsselt sein und
// auch die Speicherung soll verschlüsselt stattfinden."
//
// WAS HIER GEPRÜFT WIRD:
//   * der Absturz-Bericht landet im verschlüsselten Speicher,
//   * in den Klartext-Shared-Preferences steht nichts mehr,
//   * ein alter Klartext-Wert wird einmalig mitgenommen (Migration),
//   * clear() räumt beides auf.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/services/server/crash_journal.dart';
import 'package:thestia/services/storage/local_storage.dart';

import '../support/plugin_mocks.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    // Der Keystore-Speicher braucht den Plugin-Mock.
    mockKeystore();
  });

  test('der Absturz-Bericht liegt verschlüsselt', () async {
    await CrashJournal.capture(Exception('Etwas ist schiefgegangen'), null);

    // Im Klartext steht nichts mehr ...
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('last_crash_json'), isNull);
    expect(prefs.getString('last_crash_json_stack'), isNull);

    // ... aber lesbar ist der Bericht weiterhin (verschlüsselt).
    final gelesen = await CrashJournal.readLastCrash();
    expect(gelesen, contains('Etwas ist schiefgegangen'));

    await CrashJournal.clear();
  });

  test('ein alter Klartext-Wert wird einmalig mitgenommen', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('last_crash_json', 'Alter Klartext');

    final gelesen = await CrashJournal.readLastCrash();
    expect(gelesen, 'Alter Klartext');
    expect(
      prefs.getString('last_crash_json'),
      isNull,
      reason: 'Die Migration räumt den Klartext ab.',
    );

    await CrashJournal.clear();
  });

  test('clear() räumt auf', () async {
    await CrashJournal.capture(Exception('Weg damit'), null);
    await CrashJournal.clear();
    expect(await CrashJournal.readLastCrash(), isNull);
  });

  test('der Verschlüsselte Speicher ist der Pfad', () async {
    // Der Nachweis: dieselbe Ablage wie überall sonst (Keystore).
    await CrashJournal.capture(Exception('Weg damit'), null);
    final storage = SecurePreferencesStorage();
    expect(await storage.getString('last_crash_json'), isNotNull);
    await CrashJournal.clear();
  });
}
