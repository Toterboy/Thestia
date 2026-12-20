// Die Attrappen für den BLE-Scan des Transit-Spark-Funks.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/transit/transit_ble_service.dart offene Zeilen rund um
// das SCANNEN: die Scan-Ereignisse selbst, die Token-Erkennung im
// Hersteller-Feld und die gepulste Scan-Fensterung. Ohne Attrappe ist
// all das auf dem Testrechner nicht erreichbar - es gibt kein
// Bluetooth.
//
// DER WEG: Die Dienst-Tests legen EINE Plattform-Attrappe über
// flutter_blue_plus (mit einem STEUERBAREN Ereignis-Strom für
// Scan-Ergebnisse) und EINE Kanal-Attrappe für das native Advertising
// ('thestia/transit_ble'). Damit läuft der Weg durch den echten Dienst
// bis zur Token-Erkennung - nur das Funkgerät fehlt.
//
// WICHTIG: Diese Datei gehört NUR zu den Tests. Die App ändert sich
// dadurch nicht.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thestia/services/transit/transit_ble_service.dart';

export 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart'
    show FlutterBluePlusPlatform;

import '../support/ble_mocks.dart';

/// Die Hersteller-ID, die der Scan filtert (0xFFFF).
const int herstellerId = 0xFFFF;

/// Der Kanal des nativen Advertising (der Ersatz zählt die Starts).
bool kanalErlaubt = true;
bool kanalWirft = false;
bool kanalStopWirft = false;
int werbeStarts = 0;

/// Die Tokens aller Werbe-Starts in Reihenfolge.
///
/// DER GRUND: Damit lässt sich die Token-Rotation BELEGEN - beim
/// Blockieren (Punkt 4) muss der eigene Ephemeral-Token sofort ein
/// anderer sein. Ein Zähler allein sagt "neu gestartet", nicht
/// "anderes Token".
final List<String> werbeTokens = <String>[];

/// Beantwortet die Aufrufe des nativen Advertising-Kanals.
///
/// [kanalErlaubt]=false meldet "Gerät lehnt ab" (statt eines Fehlers),
/// [kanalWirft]=true lässt den Aufruf selbst scheitern, [kanalStopWirft]=true
/// lässt das Stoppen scheitern.
void mockTransitKanal() {
  kanalErlaubt = true;
  kanalWirft = false;
  kanalStopWirft = false;
  werbeStarts = 0;
  werbeTokens.clear();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(transitBleKanal, (anfrage) async {
        switch (anfrage.method) {
          case 'startAdvertise':
            werbeStarts++;
            final argumente = anfrage.arguments;
            if (argumente is Map) {
              werbeTokens.add('${argumente['token']}');
            }
            if (kanalWirft) {
              throw PlatformException(code: 'ADVERTISE_FAILED', message: 'x');
            }
            return kanalErlaubt;
          case 'stopAdvertise':
            if (kanalStopWirft) {
              throw PlatformException(code: 'STOP_FAILED', message: 'x');
            }
            return null;
        }
        return null;
      });
}

/// Nimmt die Kanal-Attrappe wieder aus dem Spiel.
void unmockTransitKanal() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(transitBleKanal, null);
}

/// Der BLE-Adapter im Test: eingeschaltet, mit steuerbaren
/// Scan-Ereignissen.
///
/// DER GRUND: Der Dienst lauscht über `FlutterBluePlus.scanResults` -
/// der Strom wird aus `onScanResponse` gespeist. Ohne diesen Haken kann
/// ein Test keine Sichtung melden, und die Token-Erkennung bliebe
/// ungetestet.
base class FakeBlePlattform extends FlutterBluePlusPlatform {
  FakeBlePlattform({this.adapterAn = true});

  /// Steht Bluetooth an?
  bool adapterAn;

  /// Soll der Scan-Start scheitern (z. B. kaputter Chip)?
  bool scanWirft = false;

  /// Soll der Scan-Stopp scheitern?
  bool stopScanWirft = false;

  /// Wie oft wurde ein Scan-Fenster gestartet/gestoppt?
  int scanStarts = 0;
  int scanStops = 0;

  final StreamController<BmScanResponse> scanEreignisse =
      StreamController<BmScanResponse>.broadcast();

  @override
  dynamic noSuchMethod(Invocation invocation) {
    throw UnsupportedError('Im Test nicht gebraucht: ${invocation.memberName}');
  }

  @override
  Future<bool> isSupported(BmIsSupportedRequest request) async => true;

  @override
  Future<BmBluetoothAdapterState> getAdapterState(
    BmBluetoothAdapterStateRequest request,
  ) async => BmBluetoothAdapterState(
    adapterState: adapterAn ? BmAdapterStateEnum.on : BmAdapterStateEnum.off,
  );

  /// Der Adapter-Zustand als Strom.
  ///
  /// DER GRUND: Das Plugin fragt `.first` auf gefilterten Strömen ab
  /// (z. B. "warte auf AUS"). Ein Strom, der nach einem Ereignis
  /// ENDET, lässt diese Warte-Futures als "Bad state: No element"
  /// scheitern - als unbehandelter Fehler mitten im Test. Deshalb
  /// meldet dieser Strom den Zustand und bleibt dann offen.
  @override
  Stream<BmBluetoothAdapterState> get onAdapterStateChanged async* {
    yield BmBluetoothAdapterState(
      adapterState: adapterAn ? BmAdapterStateEnum.on : BmAdapterStateEnum.off,
    );
    // Nie fertig: sonst fallen die Warte-Futures des Plugins auf.
    await Completer<void>().future;
  }

  /// Die Antwort auf "Bluetooth einschalten" - dieselbe Regel wie bei
  /// [onAdapterStateChanged]: melden und offen bleiben.
  @override
  Stream<BmTurnOnResponse> get onTurnOnResponse async* {
    yield BmTurnOnResponse(userAccepted: true);
    await Completer<void>().future;
  }

  @override
  Future<bool> startScan(BmScanSettings request) async {
    scanStarts++;
    if (scanWirft) throw Exception('Der Scan startet nicht.');
    return true;
  }

  @override
  Future<bool> stopScan(BmStopScanRequest request) async {
    scanStops++;
    if (stopScanWirft) throw Exception('Der Scan stoppt nicht.');
    return true;
  }

  /// Wie oft wurde "Bluetooth ein/aus" versucht?
  int einschaltVersuche = 0;

  /// Soll das Ausschalten scheitern (privilegiert auf neuen Geräten)?
  bool turnOffWirft = false;

  @override
  Future<bool> turnOn(BmTurnOnRequest request) async {
    einschaltVersuche++;
    // false = "Bluetooth war schon an". Nur dann wartet das Plugin
    // nicht auf den Adapter-Zustand-Strom - der im Widget-Test nie
    // weiterläuft und den Versuch endlos hängen ließe.
    return false;
  }

  @override
  Future<bool> turnOff(BmTurnOffRequest request) async {
    if (turnOffWirft) {
      // So sieht es auf neuen Android-Versionen aus: das direkte
      // Ausschalten ist privilegiert und die App kann nur in die
      // Einstellungen führen.
      throw UnsupportedError('Darf die App nicht.');
    }
    // false = "nichts geändert" - dann wartet das Plugin nicht auf ein
    // Ereignis, das nie kommt.
    return false;
  }

  @override
  Stream<BmScanResponse> get onScanResponse => scanEreignisse.stream;

  /// Meldet der App eine Sichtung (mit beliebigem Hersteller-Payload).
  ///
  /// [herstellerdaten] ersetzt das Hersteller-Feld komplett - so testet
  /// man fremde Geräte (falsche Hersteller-ID) gegen.
  void sendeSichtung(
    List<int> payload, {
    int rssi = -60,
    String id = 'AA:BB:CC:DD:EE:01',
    bool mitHersteller = true,
    Map<int, List<int>>? herstellerdaten,
  }) {
    scanEreignisse.add(
      BmScanResponse(
        advertisements: [
          BmScanAdvertisement(
            remoteId: DeviceIdentifier(id),
            platformName: 'fremd',
            advName: 'fremd',
            connectable: false,
            txPowerLevel: null,
            appearance: null,
            manufacturerData:
                herstellerdaten ??
                (mitHersteller
                    ? <int, List<int>>{herstellerId: payload}
                    : <int, List<int>>{}),
            serviceData: <Guid, List<int>>{},
            serviceUuids: <Guid>[],
            rssi: rssi,
          ),
        ],
        success: true,
        errorCode: 0,
        errorString: '',
      ),
    );
  }
}

/// Der Payload eines echten Thestia-Pakets: Marker + Token.
///
/// [vorlauf] wird VOR den Marker gelegt - so testet man die Suche nach
/// dem Marker (manche Android-Versionen liefern die Hersteller-ID mit
/// im Payload).
List<int> funkPayload(String token, {String vorlauf = ''}) => <int>[
  ...utf8.encode(vorlauf),
  ...utf8.encode('WST1'),
  ...utf8.encode(token),
];

// ===========================================================================
// Die Signal-Glättung (Punkt 3): Fake-Zeit und Fake-Signalverläufe.
// ===========================================================================
//
// DER GRUND: Eine Begegnung entsteht jetzt erst nach einer
// Mindest-Verweildauer (20 s) mit mehreren Messpunkten - ein
// Einzelwert ist keine Nähe mehr. Ein Test müsste sonst 20 echte
// Sekunden warten. Stattdessen steckt er eine Fake-Uhr in die
// Messung: die Sichtungen laufen in Millisekunden durch, die
// VERWEILDAUER in deterministischer Fake-Zeit.

/// Die Fake-Mess-Uhr (Start: ein fester Morgen).
DateTime messJetzt = DateTime(2026, 5, 1, 8);

/// Steckt die Fake-Uhr in die Signal-Glättung des BLE-Dienstes.
void mockMessUhr() {
  messJetzt = DateTime(2026, 5, 1, 8);
  TransitBleService.instance.messUhr = () => messJetzt;
}

/// Nimmt die Fake-Uhr wieder heraus (echte Zeit).
void resetMessUhr() {
  TransitBleService.instance.messUhr = DateTime.now;
}

/// Rückt die Fake-Mess-Uhr vor.
void messUhrVorruecken([Duration d = const Duration(seconds: 10)]) {
  messJetzt = messJetzt.add(d);
}

/// Sendet eine Signalfolge, die als ECHTE Begegnung zählt: mehrere
/// Messpunkte über die Mindest-Verweildauer hinaus (die Fake-Uhr rückt
/// pro Messpunkt vor).
///
/// Erst so entsteht überhaupt eine Begegnung - genau das ist die
/// Regel aus Punkt 3 (keine Begegnung aus einem Messpunkt).
Future<void> sendeBegegnung(
  FakeBlePlattform funk,
  String token, {
  int rssi = -60,
  int messpunkte = 3,
  String id = 'AA:..:90',
  String vorlauf = '',
}) async {
  for (var i = 0; i < messpunkte; i++) {
    funk.sendeSichtung(
      funkPayload(token, vorlauf: vorlauf),
      rssi: rssi,
      id: id,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    messUhrVorruecken();
  }
  await Future<void>.delayed(const Duration(milliseconds: 50));
}

/// Der Geräte-Info-Ersatz (device_info_plus).
///
/// DER GRUND: `TransitPlattform.androidSdkInt` fragt die Android-
/// Version über das device_info-Plugin ab - im Test antwortet das
/// Plugin nicht. Die Antwort wird hier gestellt, damit auch der ECHTE
/// Aufrufweg (Zeilen 42/43 des Dienstes) läuft.
void mockGeraeteInfo({int sdkInt = 33}) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/device_info'),
        (anfrage) async {
          if (anfrage.method != 'getDeviceInfo') return null;
          return <String, dynamic>{
            'version': <String, dynamic>{
              'baseOS': '13',
              'sdkInt': sdkInt,
              'release': '13',
              'codename': 'REL',
              'incremental': '1',
              'previewSdkInt': 0,
              'securityPatch': '2026-01-01',
            },
            'board': 'test',
            'bootloader': 'test',
            'brand': 'test',
            'device': 'test',
            'display': 'test',
            'fingerprint': 'test',
            'hardware': 'test',
            'host': 'test',
            'id': 'test',
            'manufacturer': 'test',
            'model': 'test',
            'product': 'test',
            'name': 'test',
            'supported32BitAbis': <String>[],
            'supported64BitAbis': <String>[],
            'supportedAbis': <String>['arm64-v8a'],
            'tags': 'release-keys',
            'time': 0,
            'type': 'user',
            'isPhysicalDevice': true,
            'freeDiskSize': 0,
            'totalDiskSize': 0,
            'systemFeatures': <String>[],
            'isLowRamDevice': false,
            'physicalRamSize': 0,
            'availableRamSize': 0,
          };
        },
      );
}
