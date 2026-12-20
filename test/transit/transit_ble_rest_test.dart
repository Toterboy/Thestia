// Die Rest-Wege des Transit-BLE-Dienstes (Transit Spark).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/transit/transit_ble_service.dart 48 offene Zeilen: die
// Token-Erkennung im Hersteller-Feld (inkl. Marker-Suche), das
// gepulste Scannen, die Fehlerwege des Radios (Advertising wirft,
// Rotation scheitert, Scan-Fenster scheitern) und der Standort-Dienst-
// Check für Android 11.
//
// DER GRUND: Die Token-Erkennung ist die einzige Stelle, an der aus
// einem BLE-Paket eine "Sichtung" wird. Nimmt sie fremde Geräte mit
// (falsche Hersteller-ID, kaputter Marker), zählt die Anzeige
// Bluetooth-Geräte der Umgebung statt Thestia-Geräte - genau der
// BEFUND "Android 16 erkennt praktisch unendlich Thestia-Geräte".
// Und die Fehlerwege entscheiden, ob nach einem Absturz des nativen
// Advertising ein halb gestartetes Radio übrig bleibt (das dann
// stillschweigend sendet).
//
// WAS HIER GEPRÜFT WIRD:
//   * die echte Plattform-Naht fragt die Android-Version ab,
//   * Android 11 ohne eingeschalteten Standortdienst meldet den Grund,
//   * mit ausgeschaltetem Bluetooth meldet der Dienst 'bluetooth_off',
//   * der Standort-Dienst lässt sich abfragen,
//   * ein werfendes Advertising hinterlässt kein halb gestartetes
//     Radio,
//   * Rotation und Resume kommen mit Ablehnung und Fehlern zurecht,
//   * ein Fehler des Scan-Fensters stoppt das Radar nicht, das
//     gepulste Scannen startet die Fenster neu,
//   * die Token-Erkennung: nur EXAKT 20 Hexzeichen hinter dem Marker
//     sind ein Thestia-Token - alles andere (fremde Hersteller-ID,
//     kein Marker, zu kurz, nicht hexadezimal) wird verworfen,
//   * jedes Token wird nur EINMAL gemeldet,
//   * Suspend meldet einen Fehler nicht weiter, stoppen räumt auf.
//
// MIT ATTRAPPEN: Plattform-Attrappe mit steuerbaren Scan-Ereignissen
// (test/transit/transit_scan_hilfen.dart), Kanal-Attrappe für das
// native Advertising, Attrappen für Berechtigungen und Geolocator.
// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
// ignore: depend_on_referenced_packages
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:permission_handler_platform_interface/permission_handler_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/services/transit/transit_ble_service.dart';

import 'transit_scan_hilfen.dart';

/// Android 11 oder 13 - je nach Test.
///
/// [web]=true lässt die Berechtigungsprüfung sofort durchgehen (siehe
/// test/transit/transit_ble_berechtigungen_test.dart für die Wege).
class _FakePlattform extends TransitPlattform {
  _FakePlattform({this.sdk = 33, this.web = false});

  final int sdk;
  final bool web;

  @override
  bool get istWeb => web;

  @override
  bool get istAndroid => !web;

  @override
  bool get istIOS => false;

  @override
  Future<int> androidSdkInt() async => sdk;
}

/// Die Berechtigungen: alle erteilt.
class _FakeBerechtigungen extends PermissionHandlerPlatform {
  @override
  Future<PermissionStatus> checkPermissionStatus(Permission permission) async =>
      PermissionStatus.granted;

  @override
  Future<Map<Permission, PermissionStatus>> requestPermissions(
    List<Permission> permissions,
  ) async => {for (final p in permissions) p: PermissionStatus.granted};

  @override
  Future<bool> shouldShowRequestPermissionRationale(
    Permission permission,
  ) async => false;
}

/// Der Geolocator: der Standort-Dienst ist aus.
class _FakeGeolocator extends GeolocatorPlatform {
  bool dienstAn = false;
  int standortEinstellungen = 0;

  @override
  Future<bool> isLocationServiceEnabled() async => dienstAn;

  @override
  Future<bool> openLocationSettings() async {
    standortEinstellungen++;
    return true;
  }
}

void main() {
  final dienst = TransitBleService.instance;
  late FakeBlePlattform funk;
  late _FakeGeolocator geolocator;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    mockTransitKanal();
    funk = FakeBlePlattform();
    FlutterBluePlusPlatform.instance = funk;
    geolocator = _FakeGeolocator();
    GeolocatorPlatform.instance = geolocator;
    PermissionHandlerPlatform.instance = _FakeBerechtigungen();
    dienst.lastError = null;
  });

  tearDown(() async {
    await dienst.stop();
    await funk.scanEreignisse.close();
    unmockTransitKanal();
  });

  group('Die Plattform-Naht', () {
    test('die Android-Version wird wirklich abgefragt', () async {
      mockGeraeteInfo(sdkInt: 30);

      // DER WEG: der ECHTE Aufruf über device_info_plus - nur so läuft
      // auch die Zeile, die das Plugin anspricht.
      final version = await TransitPlattform().androidSdkInt();

      expect(
        version,
        30,
        reason:
            'Die Version kommt vom Gerät - von ihr hängt ab, ob der '
            'Standort für den BLE-Scan nötig ist.',
      );
    });

    test('ohne eingeschalteten Standortdienst meldet der Dienst den '
        'Grund', () async {
      // Android 11: dort braucht der BLE-Scan den genauen Standort.
      TransitPlattform.instance = _FakePlattform(sdk: 30);
      geolocator.dienstAn = false;

      final ok = await dienst.start(token: 'a' * 20, onEncounter: (_, _) {});

      expect(ok, isFalse);
      expect(
        dienst.lastError,
        'location_service',
        reason:
            'Ohne Standortdienst blockiert Android 11 den Scan still - '
            'der Nutzer braucht den Grund, sonst sieht er nur "0 Geräte".',
      );
    });

    test('mit ausgeschaltetem Bluetooth meldet der Dienst den Grund', () async {
      // WICHTIG: Dieser Test ist der EINZIGE, der bis zum Adapter-Check
      // kommt (die anderen gehen über die Web-Naht oder scheitern vorher).
      // Das Plugin merkt sich den Adapter-Zustand statisch - ein einmal
      // gemerktes "AUS" würde jeden späteren Start blockieren.
      TransitPlattform.instance = _FakePlattform(sdk: 33);
      funk.adapterAn = false;

      final ok = await dienst.start(token: 'a' * 20, onEncounter: (_, _) {});

      expect(ok, isFalse);
      expect(dienst.lastError, 'bluetooth_off');
    });

    test('der Standort-Dienst laesst sich abfragen', () async {
      geolocator.dienstAn = false;

      expect(
        await dienst.isLocationServiceEnabled(),
        isFalse,
        reason: 'Die UI fragt das ab, um Hinweise zu zeigen.',
      );

      geolocator.dienstAn = true;
      expect(await dienst.isLocationServiceEnabled(), isTrue);
    });
  });

  group('Die Fehlerwege des Radios', () {
    test('ein werfendes Advertising hinterlaesst kein halb gestartetes '
        'Radio', () async {
      TransitPlattform.instance = _FakePlattform(web: true);
      kanalWirft = true;

      final ok = await dienst.start(token: 'a' * 20, onEncounter: (_, _) {});

      expect(ok, isFalse);
      expect(
        dienst.isActive,
        isFalse,
        reason:
            'Nach dem Absturz darf kein Radio übrig bleiben, das '
            'stillschweigend weiterläuft.',
      );
    });

    test('eine abgelehnte Rotation meldet das neue Token trotzdem', () async {
      TransitPlattform.instance = _FakePlattform(web: true);
      await dienst.start(token: 'a' * 20, onEncounter: (_, _) {});
      kanalErlaubt = false;

      await dienst.rotateToken(newToken: 'b' * 20, onEncounter: (_, _) {});

      expect(
        dienst.currentToken,
        'b' * 20,
        reason:
            'Die Rotation darf nicht verloren gehen - sonst sendet '
            'die App wieder das alte Token.',
      );
    });

    test('ein Fehler bei der Rotation bleibt folgenlos', () async {
      TransitPlattform.instance = _FakePlattform(web: true);
      await dienst.start(token: 'a' * 20, onEncounter: (_, _) {});
      kanalWirft = true;

      await dienst.rotateToken(newToken: 'c' * 20, onEncounter: (_, _) {});

      expect(dienst.currentToken, 'c' * 20);
    });

    test('ein Fehler des Scan-Fensters stoppt das Radar nicht', () async {
      TransitPlattform.instance = _FakePlattform(web: true);
      funk.scanWirft = true;

      final ok = await dienst.start(token: 'a' * 20, onEncounter: (_, _) {});

      expect(
        ok,
        isTrue,
        reason:
            'Das Advertising läuft - ein kaputtes Scan-Fenster darf '
            'das Radar nicht abwürgen.',
      );
    });

    test(
      'ein Fehler beim Stoppen des Scan-Fensters bleibt folgenlos',
      () async {
        TransitPlattform.instance = _FakePlattform(web: true);
        funk.stopScanWirft = true;

        await dienst.start(token: 'a' * 20, onEncounter: (_, _) {});
        await dienst.stop();

        expect(
          dienst.isActive,
          isFalse,
          reason: 'Der Stopp muss auch mit einem kaputten Scan durchgehen.',
        );
      },
    );

    test('suspendieren meldet einen Fehler nicht weiter', () async {
      TransitPlattform.instance = _FakePlattform(web: true);
      await dienst.start(token: 'a' * 20, onEncounter: (_, _) {});
      kanalStopWirft = true;

      await dienst.suspend();

      expect(
        dienst.isActive,
        isFalse,
        reason:
            'Im Hintergrund schweigt das Radio - auch wenn das '
            'Ausschalten einen Fehler meldet.',
      );
    });

    test('ein abgelehntes Resume meldet false', () async {
      TransitPlattform.instance = _FakePlattform(web: true);
      await dienst.start(token: 'a' * 20, onEncounter: (_, _) {});
      await dienst.suspend();
      kanalErlaubt = false;

      expect(await dienst.resume(token: 'a' * 20), isFalse);
    });

    test('ein fehlerhaftes Resume meldet false', () async {
      TransitPlattform.instance = _FakePlattform(web: true);
      await dienst.start(token: 'a' * 20, onEncounter: (_, _) {});
      await dienst.suspend();
      kanalWirft = true;

      expect(await dienst.resume(token: 'a' * 20), isFalse);
    });
  });

  group('Das gepulste Scannen', () {
    test('das Scan-Fenster wird nach der Pause neu gestartet', () {
      // Die Berechtigungsprüfung geht hier sofort durch - geprüft wird
      // der Takt der Scan-Fenster, nicht der Berechtigungsweg.
      TransitPlattform.instance = _FakePlattform(web: true);
      // DER WEG: Das Scan-Fenster selbst startet absichtlich FEHL -
      // ein laufendes Plugin-Abo kann im Fake-Takt nicht abgebrochen
      // werden und ließe den Takt-Test nie fertig werden. Gezählt wird
      // der VERSUCH pro Fenster - und genau der Takt ist hier geprüft.
      funk.scanWirft = true;
      fakeAsync((async) {
        var gestartet = false;
        dienst
            .start(token: 'a' * 20, onEncounter: (_, _) {})
            .then((ok) => gestartet = ok);
        for (var i = 0; i < 30; i++) {
          async.flushMicrotasks();
          async.elapse(Duration.zero);
        }
        expect(gestartet, isTrue);
        expect(funk.scanStarts, 1);

        // Die Pause zwischen zwei Scan-Impulsen ist 8-20 s.
        async.elapse(const Duration(seconds: 25));
        for (var i = 0; i < 30; i++) {
          async.flushMicrotasks();
          async.elapse(Duration.zero);
        }

        // Und ein zweites Mal - sonst wäre es ein Einmal-Ereignis.
        async.elapse(const Duration(seconds: 25));
        for (var i = 0; i < 30; i++) {
          async.flushMicrotasks();
          async.elapse(Duration.zero);
        }
        expect(
          funk.scanStarts,
          greaterThanOrEqualTo(2),
          reason:
              'Nach der Pause muss das nächste Scan-Fenster kommen - '
              'sonst sieht der Nutzer nach 12 Sekunden keine Geräte '
              'mehr.',
        );
        async.elapse(const Duration(seconds: 25));
        for (var i = 0; i < 30; i++) {
          async.flushMicrotasks();
          async.elapse(Duration.zero);
        }
        expect(
          funk.scanStarts,
          greaterThanOrEqualTo(3),
          reason:
              'Der Takt muss sich wiederholen (Fenster, Pause, Fenster) '
              '- kein Dauerscan, aber auch kein einmaliger Start.',
        );
      });
    });
  });

  group('Die Token-Erkennung', () {
    // Die Signal-Glättung (Punkt 3) braucht Verweildauer - die läuft
    // in Fake-Zeit, damit der Test nicht 20 echte Sekunden wartet.
    setUp(mockMessUhr);
    tearDown(resetMessUhr);

    /// Startet das Radio und sammelt die gemeldeten Tokens.
    Future<List<({String token, int rssi})>> starteUndLausche() async {
      final sichtungen = <({String token, int rssi})>[];
      TransitPlattform.instance = _FakePlattform(web: true);
      await dienst.start(
        token: 'e' * 20,
        onEncounter: (token, rssi) =>
            sichtungen.add((token: token, rssi: rssi)),
      );
      // DER WEG: Das Scan-Fenster hängt asynchron am Start - erst
      // danach laufen die Sichtungen ein (der Strom des Ersatzes
      // verwirft Ereignisse ohne Lauscher).
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return sichtungen;
    }

    test('nur ein gueltiges Token hinter dem Marker wird gemeldet', () async {
      final sichtungen = await starteUndLausche();

      // Ohne Hersteller-Feld: kein Token (die Uhr des Nachbarn).
      funk.sendeSichtung(const <int>[], mitHersteller: false, id: 'AA:..:01');
      // Falsche Hersteller-ID: kein Token (der Kopfhörer).
      funk.sendeSichtung(
        const <int>[1, 2, 3],
        herstellerdaten: <int, List<int>>{
          0x004C: <int>[1, 2, 3],
        },
        id: 'AA:..:02',
      );
      // Ohne Marker: kein Token (fremdes Gerät mit unserer ID).
      funk.sendeSichtung(<int>[
        for (var i = 0; i < 16; i++) 0x59,
      ], id: 'AA:..:03');
      // Marker da, aber das Token ist zu kurz.
      funk.sendeSichtung(funkPayload('abc'), id: 'AA:..:04');
      // Marker da, aber kein Hexadezimal-Token.
      funk.sendeSichtung(funkPayload('z' * 20), id: 'AA:..:05');
      // Ein echtes Paket - mit Vorlauf, wie ihn manche Android-Versionen
      // liefern (die Marker-Suche muss dann trotzdem finden).
      //
      // SIGNAL-GLÄTTUNG (Punkt 3): Aus EINEM Messpunkt wird keine
      // Begegnung - die Signalfolge über die Verweildauer kommt von
      // [sendeBegegnung]. Die Meldung trägt das GEGLÄTTETE Signal:
      // drei Werte à -70 ergeben weiter -70 (rechnerisch prüfbar).
      await sendeBegegnung(
        funk,
        'f' * 20,
        rssi: -70,
        id: 'AA:..:06',
        vorlauf: 'XST1',
      );

      expect(
        sichtungen,
        hasLength(1),
        reason:
            'Nur ein EXAKT 20-zeiliges Hex-Token hinter dem Marker '
            'ist eine Sichtung - sonst zählt die Anzeige fremde '
            'Bluetooth-Geräte.',
      );
      expect(sichtungen.single.token, 'f' * 20);
      expect(sichtungen.single.rssi, -70);

      await dienst.stop();
    });

    test('jedes Token wird nur einmal gemeldet', () async {
      final sichtungen = await starteUndLausche();

      await sendeBegegnung(funk, '1' * 20, id: 'AA:..:11');
      expect(
        sichtungen,
        hasLength(1),
        reason:
            'Das Advertising läuft im Sekundentakt - jede Sichtung '
            'einmal zu zählen reicht.',
      );

      // Und dieselbe Signalfolge noch einmal: keine zweite Meldung.
      await sendeBegegnung(funk, '1' * 20, id: 'AA:..:11');
      expect(sichtungen, hasLength(1));

      // Das EIGENE Token ist keine Sichtung.
      await sendeBegegnung(funk, 'e' * 20, id: 'AA:..:12');
      expect(sichtungen, hasLength(1));

      await dienst.stop();
    });
  });
}
