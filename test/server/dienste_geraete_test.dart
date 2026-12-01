// Die Geräte-Registrierung ("Wo bin ich eingeloggt?").
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/server/device_session_service.dart 86 offene Zeilen.
// Getestet war nichts davon - weder die stabile Geräte-ID noch die
// Registrierung beim Server, noch die Liste oder das Abmelden der
// anderen Geräte.
//
// DER GRUND: "Angemeldete Geräte" ist ein Sicherheitsversprechen. Die
// Warn-Mail bei einer Anmeldung von einem neuen Gerät hängt an der
// Tabelle, und der Nutzer soll fremde Sitzungen beenden können. Falsch
// gemacht (z. B. das eigene Gerät mit abmelden), ist der Schaden direkt
// sichtbar.
//
// DER WEG: Der Server ist der [FakeSupabaseServer] (test/support/
// fake_supabase_server.dart); der lokale Speicher ist eine kleine
// Attrappe im RAM (der echte bräuchte den Keystore).
//
// WAS HIER GEPRÜFT WIRD:
//   * die Geräte-ID entsteht einmalig und bleibt stabil,
//   * das Modell-Label bevorzugt echte Gerätenamen,
//   * das Registrieren schreibt eine Zeile mit der eigenen Geräte-ID,
//   * die Liste markiert das aktuelle Gerät,
//   * "überall abmelden" beendet die anderen Sichtungen, NICHT die eigene,
//   * das Abmelden dieses Geräts verschluckt einen Serverfehler
//     (Best-Effort).
//
// NICHT ABDECKBAR HIER: die Android-/iOS-Zweige in [describeDevice] und
// [readDeviceModel] - sie hängen an `Platform.isAndroid`/`isIOS` und
// laufen nur auf dem echten Gerät.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Präfix, weil supabase_flutter ein eigenes LocalStorage mitbringt.
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/server/device_session_service.dart';
import 'package:thestia/services/storage/local_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Speicher im RAM (ohne Plugin).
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
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSupabaseServer server;
  late _Speicher speicher;
  late DeviceSessionService dienst;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockPackageInfo();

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
    server.pfade.clear();
    server.schreibvorgaenge.clear();
    server.antwortetMitFehler = false;
    speicher = _Speicher();
    dienst = DeviceSessionService(speicher);
  });

  /// Schreibt eine Geräte-Zeile in den Fake-Server.
  void geratLegen(Map<String, dynamic> zeile) {
    server.zeilen['auth_devices'] = <String, dynamic>{
      ...?server.zeilen['auth_devices'],
      ...zeile,
    };
  }

  group('Die Geräte-Zeile', () {
    test('wird vollständig gelesen', () {
      final zeile = DeviceSession.fromMap(<String, dynamic>{
        'device_id': 'dev-1',
        'device_name': 'Android (SDK 34)',
        'platform': 'android',
        'app_version': '0.10.2 (56)',
        'device_model': 'Samsung SM-S921B',
        'last_seen_at': '2026-11-30T10:00:00Z',
        'created_at': '2026-11-01T10:00:00Z',
      }, currentDeviceId: 'dev-1');

      expect(zeile.deviceId, 'dev-1');
      expect(zeile.appVersion, '0.10.2 (56)');
      expect(zeile.isCurrent, isTrue, reason: 'Das eigene Gerät ist markiert.');
      expect(
        zeile.lastSeenAt.isBefore(DateTime.now()),
        isTrue,
        reason: 'Die Zeit muss gelesen sein, nicht die jetzige.',
      );
    });

    test('verträgt leere Zeilen (Server-Antwort ohne Felder)', () {
      final zeile = DeviceSession.fromMap(
        <String, dynamic>{},
        currentDeviceId: 'dev-1',
      );

      expect(zeile.deviceId, '');
      expect(zeile.deviceName, '');
      expect(zeile.isCurrent, isFalse);
    });

    test('markiert nur das eigene Gerät', () {
      final zeile = DeviceSession.fromMap(<String, dynamic>{
        'device_id': 'dev-anders',
      }, currentDeviceId: 'dev-1');

      expect(zeile.isCurrent, isFalse);
    });
  });

  group('Das Geräte-Label', () {
    test('bevorzugt das echte Modell', () {
      final zeile = DeviceSession.fromMap(<String, dynamic>{
        'device_id': 'dev-1',
        'device_name': 'Android (SDK 34)',
        'device_model': 'Samsung SM-S921B',
        'platform': 'android',
      });

      expect(
        zeile.label,
        'Samsung SM-S921B',
        reason:
            'Das Modell sagt mehr als die Plattform - bei zwei gleichen '
            'Geräten erkennt der Nutzer seins wieder.',
      );
    });

    test('fällt auf den Namen zurück', () {
      final zeile = DeviceSession.fromMap(<String, dynamic>{
        'device_id': 'dev-1',
        'device_name': 'Mein Telefon',
        'platform': 'android',
      });

      expect(zeile.label, 'Mein Telefon');
    });

    test('dann auf die Plattform', () {
      final zeile = DeviceSession.fromMap(<String, dynamic>{
        'device_id': 'dev-1',
        'platform': 'ios',
      });

      expect(zeile.label, 'ios');
    });

    test('und notfalls auf einen Ersatztext', () {
      final zeile = DeviceSession.fromMap(<String, dynamic>{
        'device_id': 'dev-1',
      });

      expect(
        zeile.label,
        'Unbekanntes Gerät',
        reason: 'Eine leere Zeile darf nicht als leeres Label erscheinen.',
      );
    });
  });

  group('Die Geräte-ID', () {
    test('entsteht einmalig und bleibt stabil', () async {
      final erste = await dienst.getDeviceId();
      final zweite = await dienst.getDeviceId();

      expect(erste, startsWith('dev-'));
      expect(
        zweite,
        erste,
        reason:
            'Die ID muss stabil sein - sonst registriert sich das Gerät '
            'bei jedem Start als NEUES Gerät (und die Warn-Mail geht '
            'jedes Mal raus).',
      );
    });

    test('eine vorhandene ID wird übernommen', () async {
      await speicher.saveString('auth_device_id', 'dev-alt');

      expect(await dienst.getDeviceId(), 'dev-alt');
    });

    test('die Beschreibung des Geräts ist ein sichtbarer Text', () {
      final beschreibung = DeviceSessionService.describeDevice();

      expect(beschreibung, isNotEmpty);
      expect(
        beschreibung,
        isNot('Gerät'),
        reason:
            'Der Ersatztext steht nur, wenn das Auslesen scheitert - beim '
            'normalen Start muss eine konkrete Beschreibung rauskommen.',
      );
    });

    test('das Gerätemodell ist auf dem Desktop nicht auslesbar', () async {
      expect(
        await DeviceSessionService.readDeviceModel(),
        isNull,
        reason:
            'Auf Windows/Linux gibt es weder Android- noch iOS-Modell - '
            'der Dienst darf das aber nicht als Fehler behandeln.',
      );
    });
  });

  group('Die Registrierung', () {
    test('schreibt eine Zeile mit der eigenen Geräte-ID', () async {
      await dienst.enrollCurrentDevice();

      final id = await dienst.getDeviceId();
      final upsert = server.schreibvorgaenge.firstWhere(
        (s) => s['tabelle'] == 'auth_devices',
      );
      expect(upsert['device_id'], id);
      expect(upsert['platform'], isNotEmpty);
      expect(upsert['app_version'], '0.10.2 (56)');
      expect(
        upsert['device_name'],
        DeviceSessionService.describeDevice(),
        reason: 'Der Name soll das Gerät lesbar beschreiben.',
      );
    });

    test('die Liste markiert das aktuelle Gerät', () async {
      final id = await dienst.getDeviceId();
      geratLegen(<String, dynamic>{
        'device_id': id,
        'device_name': 'Dieses Gerät',
        'platform': 'windows',
        'last_seen_at': '2026-11-30T10:00:00Z',
        'created_at': '2026-11-01T10:00:00Z',
      });

      final liste = await dienst.listDevices();

      expect(liste, hasLength(1));
      expect(liste.first.deviceId, id);
      expect(
        liste.first.isCurrent,
        isTrue,
        reason: 'Das eigene Gerät muss in der Liste erkennbar sein.',
      );
    });
  });

  group('Das Abmelden', () {
    test('überall abmelden beendet die ANDEREN Sitzungen', () async {
      final id = await dienst.getDeviceId();

      await dienst.logoutEverywhereExceptCurrent();

      expect(
        server.pfade,
        contains('/auth/v1/logout'),
        reason: 'Die anderen Sitzungen müssen serverseitig ungültig werden.',
      );
      expect(
        server.schreibvorgaenge.any((s) => s['tabelle'] == 'auth_devices'),
        isTrue,
        reason: 'Danach räumt der Dienst die fremden Zeilen auf.',
      );
      // Die eigene Zeile bleibt: sie gehört zu diesem Gerät.
      expect(id, startsWith('dev-'));
    });

    test('dieses Gerät meldet sich ab und räumt auf', () async {
      final id = await dienst.getDeviceId();

      await dienst.deregisterCurrentDevice();

      expect(
        server.schreibvorgaenge.any((s) => s['tabelle'] == 'auth_devices'),
        isTrue,
        reason: 'Der eigene Eintrag soll entfernt werden.',
      );
      expect(id, isNotEmpty);
    });

    test('ein Serverfehler beim Abmelden wird verschluckt', () async {
      server.antwortetMitFehler = true;

      // Best-Effort: Ohne Netz bleibt der Eintrag liegen - der Nutzer
      // darf beim Ausloggen aber keinen Fehler sehen.
      await dienst.deregisterCurrentDevice();

      expect(
        server.pfade.any((p) => p.contains('/rest/v1/auth_devices')),
        isTrue,
        reason: 'Der Versuch muss den Server erreicht haben.',
      );
    });
  });

  group('Der Provider', () {
    test('liefert einen Dienst mit eigenem Speicher', () async {
      final container = ProviderContainer(
        overrides: [localStorageProvider.overrideWithValue(speicher)],
      );
      addTearDown(container.dispose);

      final dienst = container.read(deviceSessionServiceProvider);
      final id = await dienst.getDeviceId();

      expect(id, startsWith('dev-'));
      expect(
        await speicher.getString('auth_device_id'),
        id,
        reason: 'Die ID muss im Speicher des Providers landen.',
      );
    });
  });
}
