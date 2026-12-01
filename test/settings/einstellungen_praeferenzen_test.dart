// Die Nutzer-Präferenzen: Filter, Geschlechter und der Server-Sync.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/providers/settings/user_preferences_provider.dart 34 offene
// Zeilen - die Vormerkung gescheiterter Server-Änderungen, der Rückfall
// auf den alten Klartext-Eintrag und die Mehrfachauswahl der Geschlechter.
//
// DER WEG: Der Notifier wird direkt gebaut (er braucht keinen Ref) mit
// einem Speicher, dessen Inhalt der Test setzt. Der Server ist der Fake -
// so lässt sich stellen, dass eine Änderung angenommen, verschoben oder
// verschluckt wird.
//
// WAS HIER GEPRÜFT WIRD:
//   * das alte Format der Geschlechts-Liste wird übernommen,
//   * eine vorgemerkte Änderung wird beim nächsten Start nachgeholt,
//   * ein kaputter Vormerk-Eintrag wird gelöscht statt zu blockieren,
//   * ein alter Klartext-Eintrag wird in den sicheren Speicher geholt,
//   * die Geschlechter lassen sich einzeln umschalten,
//   * die Server-Werte werden übernommen, das Bundesland geht an den
//     Server - und ein Ausfall wird vorgemerkt, nicht verworfen.
//
// WARUM DIE VORMERKUNG WICHTIG IST: Die Altersspanne existiert nur auf
// dem Server. Ohne Vormerkung wäre eine gescheiterte Änderung beim
// nächsten Start einfach weg gewesen.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/profile/gender.dart';
import 'package:thestia/providers/settings/user_preferences_provider.dart';
import 'package:thestia/services/storage/local_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Speicher im RAM - mit sichtbarem Inhalt für die Kontrolle.
class _MerkerSpeicher implements LocalStorage {
  _MerkerSpeicher([Map<String, String>? anfang]) {
    if (anfang != null) _daten.addAll(anfang);
  }

  final Map<String, String> _daten = <String, String>{};

  bool hat(String key) => _daten.containsKey(key);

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
  Future<void> saveInt(String key, int value) async =>
      _daten[key] = value.toString();

  @override
  Future<int?> getInt(String key) async =>
      _daten[key] == null ? null : int.tryParse(_daten[key]!);

  @override
  Future<void> remove(String key) async => _daten.remove(key);
}

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Der Ersatz muss schon vor Supabase bereitstehen - der Client
    // legt seine Sitzung dort ab.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();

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
    SharedPreferences.setMockInitialValues(<String, Object>{});
    server.antwortetMitFehler = false;
    server.schreibvorgaenge.clear();
    server.zeilen.clear();
    server.pfade.clear();
  });

  /// Wartet, bis die gestarteten Hintergrund-Arbeiten durch sind.
  Future<void> warte() async {
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }

  group('Das alte Format', () {
    test('eine einzelne Auswahl wird zur Liste', () {
      final alt = UserPreferences.fromJson(<String, dynamic>{
        'genderPreference': 'female',
      });

      expect(alt.genderPreferences, <String>[
        'female',
      ], reason: 'Eine alte Auswahl darf nicht verloren gehen.');
    });

    test('"alle" wird zur Liste aller Geschlechter', () {
      final alle = UserPreferences.fromJson(<String, dynamic>{
        'genderPreference': 'all',
      });

      expect(alle.genderPreferences, List.of(kAllGenderValues));
    });

    test('die Liste wird direkt gelesen', () {
      final neu = UserPreferences.fromJson(<String, dynamic>{
        'genderPreferences': <String>['diverse'],
      });

      expect(neu.genderPreferences, <String>['diverse']);
    });
  });

  group('Die vorgemerkte Änderung', () {
    test('ohne Vormerkung wird nichts nachgeholt', () async {
      final speicher = _MerkerSpeicher();
      final notifier = UserPreferencesNotifier(speicher, null);
      addTearDown(notifier.dispose);
      await warte();

      expect(speicher.hat('user_preferences_pending_sync'), isFalse);
      expect(notifier.state.maxDistanceKm, 100);
    });

    test('eine vorgemerkte Änderung wird beim Start nachgeholt', () async {
      final speicher = _MerkerSpeicher(<String, String>{
        'user_preferences_pending_sync': jsonEncode(<String, dynamic>{
          'age_range_min': 25,
        }),
      });
      final notifier = UserPreferencesNotifier(speicher, null);
      addTearDown(notifier.dispose);
      await warte();

      expect(
        server.schreibvorgaenge.any(
          (s) => s['tabelle'] == 'profiles' && s['age_range_min'] == 25,
        ),
        isTrue,
        reason:
            'Die verschobene Änderung muss an den Server gehen - sonst '
            'ist die Altersspanne für immer verloren.',
      );
      expect(
        speicher.hat('user_preferences_pending_sync'),
        isFalse,
        reason: 'Nach der Annahme darf nichts mehr vorgemerkt sein.',
      );
    });

    test('ein kaputter Eintrag wird gelöscht statt zu blockieren', () async {
      final speicher = _MerkerSpeicher(<String, String>{
        'user_preferences_pending_sync': 'kaputt',
      });
      final notifier = UserPreferencesNotifier(speicher, null);
      addTearDown(notifier.dispose);
      await warte();

      expect(
        speicher.hat('user_preferences_pending_sync'),
        isFalse,
        reason:
            'Ein unlesbarer Eintrag darf den Start nicht blockieren - '
            'er wird verworfen.',
      );
    });
  });

  group('Der alte Klartext-Eintrag', () {
    test('er wird in den sicheren Speicher übernommen', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'user_preferences': jsonEncode(<String, dynamic>{
          'genderPreferences': <String>['diverse'],
          'maxDistanceKm': 42,
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      final speicher = _MerkerSpeicher();
      final notifier = UserPreferencesNotifier(speicher, prefs);
      addTearDown(notifier.dispose);
      await warte();

      expect(notifier.state.maxDistanceKm, 42);
      expect(notifier.state.genderPreferences, <String>['diverse']);
      expect(
        speicher.hat('user_preferences'),
        isTrue,
        reason: 'Der Stand muss sofort im sicheren Speicher liegen.',
      );
      expect(
        prefs.getString('user_preferences'),
        isNull,
        reason: 'Der Klartext-Eintrag muss danach entfernt sein.',
      );
    });
  });

  group('Die Geschlechter', () {
    test('einzelne lassen sich umschalten', () async {
      final notifier = UserPreferencesNotifier(_MerkerSpeicher(), null);
      addTearDown(notifier.dispose);

      await notifier.toggleGenderPreference('female');
      expect(notifier.state.genderPreferences, <String>['female']);

      await notifier.toggleGenderPreference('female');
      expect(
        notifier.state.genderPreferences,
        isEmpty,
        reason:
            'Eine leere Auswahl ist erlaubt - sie heißt "kein Filter", '
            'nicht "keiner".',
      );
    });
  });

  group('Der Server', () {
    test('die Werte werden übernommen', () async {
      final notifier = UserPreferencesNotifier(_MerkerSpeicher(), null);
      addTearDown(notifier.dispose);

      await notifier.applyServerValues(<String, dynamic>{
        'relationship_type': 'dating',
        'distance_filter_mode': 'state',
        'max_distance_km': 55,
        'preferred_state': 'Bayern',
        'gender_preferences': <String>['female'],
      });

      expect(notifier.state.relationshipType, RelationshipType.dating);
      expect(notifier.state.distanceFilterMode, DistanceFilterMode.state);
      expect(notifier.state.maxDistanceKm, 55);
      expect(notifier.state.preferredState, 'Bayern');
      expect(notifier.state.genderPreferences, <String>['female']);
    });

    test('das gewünschte Bundesland geht an den Server', () async {
      final notifier = UserPreferencesNotifier(_MerkerSpeicher(), null);
      addTearDown(notifier.dispose);
      await warte();

      final ok = await notifier.savePreferencesToServer(stateStr: 'Bayern');

      expect(ok, isTrue);
      expect(
        server.schreibvorgaenge.any(
          (s) => s['tabelle'] == 'profiles' && s['state'] == 'Bayern',
        ),
        isTrue,
        reason:
            'Der Radiusfilter läuft über "state" - ohne das Bundesland '
            'wäre der Filter nach Neuinstallation weg.',
      );
    });

    test('ein Ausfall wird vorgemerkt statt verworfen', () async {
      server.antwortetMitFehler = true;
      final speicher = _MerkerSpeicher();
      final notifier = UserPreferencesNotifier(speicher, null);
      addTearDown(notifier.dispose);
      await warte();

      final ok = await notifier.savePreferencesToServer();

      expect(ok, isFalse, reason: 'Der Aufrufer darf ein Scheitern erfahren.');
      expect(
        speicher.hat('user_preferences_pending_sync'),
        isTrue,
        reason:
            'Die Änderung geht nicht verloren - sie wird beim nächsten '
            'Start nachgeholt.',
      );
    });
  });
}
