import 'dart:async';

import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:thestia/services/transit/transit_encounter_service.dart';
import 'package:thestia/services/transit/transit_ble_privacy.dart';
import 'package:thestia/services/transit/transit_signal_glaettung.dart';
import 'package:thestia/utils/common/best_effort.dart';

/// Die Plattform-Prüfungen hinter der Berechtigungslogik des Dienstes.
///
/// DER GRUND (20.11.2026, gefunden von der Coverage-Messung): Auf dem
/// Testrechner (Linux/Windows) sind `Platform.isAndroid` und
/// `Platform.isIOS` immer false. Die komplette Berechtigungslogik - und
/// damit die Fehlergründe ('location_permission', 'bluetooth_scan',
/// 'bluetooth_connect' ...), die der Bildschirm dem Nutzer nennt - war
/// dadurch untestbar.
///
/// DER WEG: Der Test setzt hier eine Attrappe ein (Android 11 oder 12,
/// iOS). In der App bleibt es bei der echten Plattform.
@visibleForTesting
class TransitPlattform {
  /// Erlaubt dem Test, eine andere Plattform zu melden.
  TransitPlattform();

  /// Die aktive Plattform (in der App immer echt).
  static TransitPlattform instance = TransitPlattform();

  bool get istWeb => kIsWeb;

  bool get istAndroid => Platform.isAndroid;

  bool get istIOS => Platform.isIOS;

  /// Die Android-Version (API-Level) des Geräts.
  Future<int> androidSdkInt() async =>
      (await DeviceInfoPlugin().androidInfo).version.sdkInt;
}

/// BLE-Schicht für Transit Spark (Phase 1, v0.9.0).
///
/// Prinzip: Beide Geräte ADVERTISEN ihr ephemeres Token im
/// Hersteller-Feld (ID 0xFFFF = SIG-reserviert, Payload-Marker "WST1" +
/// Token-ASCII) und SCANNEN gleichzeitig die Umgebung. Sichtung =
/// fremdes Token in Reichweite (3-10 m).
///
/// Implementation:
///  - Advertising über den NATIVEN Platform-Channel "thestia/transit_ble"
///    (MainActivity.kt) - bewusst kein Plugin: flutter_ble_peripheral
///    kompilierte mit unserem Kotlin-Setup nicht. Scanning läuft über
///    flutter_blue_plus.
///
/// Datenschutz: Nur zufällige Tokens, keine Geräte-Adresse/Name-Übernahme,
/// kein Standort. Tokens rotieren pro Aktivierung.
///
/// HINWEIS (v1): Vordergrund-Betrieb (Radarscreen offen) - Hintergrund-
/// Scanning und iOS-spezifische Einschränkungen folgen in 0.9.x.
class TransitBleService {
  TransitBleService._();
  static final TransitBleService instance = TransitBleService._();

  static const MethodChannel _channel = MethodChannel('thestia/transit_ble');

  StreamSubscription<List<ScanResult>>? _scanSub;

  bool _advertising = false;
  bool _scanning = false;
  String? _currentToken;

  bool get isActive => _advertising || _scanning;

  /// Der eigene Token, der gerade per BLE gesendet wird.
  ///
  /// BEFUND (07.11.2026, Betreiber): "Beide Geräte suchen eine Person
  /// bei Transit Spark ... aber gibt keinen Funken." Die Ursache war
  /// nicht das Senden, sondern das FEHLEN dieses Tokens beim Server:
  /// Das Signal enthielt nur die Tokens der gesehenen Geräte, und
  /// gesucht wurde mit genau diesen - zwei Personen, die nur einander
  /// sehen, haben disjunkte Mengen. Mit genau zwei Geräten war ein
  /// Match mathematisch unmöglich (Migration 185).
  ///
  /// Der Server braucht den eigenen Token, um zu prüfen: "HAT DER
  /// ANDERE MICH GESEHEN?" - denn der eigene Token des anderen steht in
  /// dessen Sichtungsliste, wenn der andere mich gesehen hat.
  ///
  /// `null`, solange das Radar nicht läuft (dann gibt es auch nichts
  /// zu vergleichen).
  String? get currentToken => _currentToken;

  /// Maschinenlesbarer Grund des letzten Fehlschlags (für gezielte
  /// UI-Hinweise statt generischem "startFailed"):
  /// 'location_permission' | 'location_service' | 'bluetooth_scan' |
  /// 'bluetooth_connect' | 'bluetooth_advertise' | 'bluetooth_off' | null.
  String? lastError;

  /// Laufzeit-Berechtigungen fürs Radar (v0.9.0-Feedback: "Radar lässt
  /// sich auf Android 11 nicht starten"; v0.9.1: Standort-Dienst +
  /// ADVERTISE fehlten).
  ///
  ///  - Android <= 11: ACCESS_FINE_LOCATION ist PFLICHT für BLE-Scan
  ///    (Manifest hat sie, aber sie wurde NIE angefragt) - plus
  ///    BLUETOOTH/BLUETOOTH_ADMIN als Manifest-Permissions. Zusätzlich
  ///    muss der Standort-DIENST (GPS) eingeschaltet sein - sonst wirft
  ///    startScan still (v0.9.1-Fix: Geolocator-Check mit lastError
  ///    'location_service', die UI bietet "Standort einschalten" an).
  ///  - Android >= 12: BLUETOOTH_SCAN + BLUETOOTH_CONNECT +
  ///    BLUETOOTH_ADVERTISE als Laufzeit-Berechtigungen (ADVERTISE fehlte
  ///    bisher -> natives startAdvertising warf SecurityException, die
  ///    MainActivity still als false schluckte).
  Future<bool> _ensurePermissions() async {
    lastError = null;
    try {
      final plattform = TransitPlattform.instance;
      if (plattform.istWeb) return true;
      if (plattform.istIOS) {
        var bt = await Permission.bluetooth.status;
        if (!bt.isGranted) bt = await Permission.bluetooth.request();
        final ok = bt.isGranted || bt.isLimited;
        if (!ok) lastError = 'bluetooth_scan';
        return ok;
      }
      if (!plattform.istAndroid) return true;

      final api = await plattform.androidSdkInt();

      // AB ANDROID 12 (API 31) braucht der BLE-Scan KEINEN Standort.
      //
      // BEFUND (06.11.2026): Die App fragte den Standort auf JEDER
      // Android-Version an - auch dort, wo er nicht gebraucht wird. Das
      // ist zweierlei schlecht: Der Nutzer wird um eine Berechtigung
      // gebeten, die die App gar nicht nutzt (Google Play verlangt, nur
      // das anzufragen, was nötig ist), und der Standort-DIENST muss
      // eingeschaltet sein, obwohl Bluetooth genügt.
      //
      // Ab Android 12 reicht BLUETOOTH_SCAN mit `neverForLocation` -
      // der Scan liefert dann Ergebnisse ohne Standortbezug. Die App
      // leitet aus den Scan-Ergebnissen nichts Ortliches ab (sie
      // nutzt nur die Tokens), das ist genau die Voraussetzung für
      // `neverForLocation`.
      //
      // BIS ANDROID 11 (API 30) ist der genaue Standort für den
      // BLE-Scan Pflicht (ACCESS_FINE_LOCATION). Ohne ihn blockiert
      // Android den Scan still - das war der Grund, warum dort
      // "0 Geräte in Reichweite" gemeldet wurde.
      if (api <= 30) {
        var location = await Permission.locationWhenInUse.status;
        if (!location.isGranted) {
          location = await Permission.locationWhenInUse.request();
        }
        if (!location.isGranted) {
          lastError = 'location_permission';
          return false;
        }

        // Standort-DIENST (GPS) muss AN sein - sonst scheitert der
        // BLE-Scan (besonders Android 11) ohne klare Exception. Die App
        // kann den Dienst nicht selbst einschalten (Android verbietet
        // das), aber die UI kann per Geolocator.openLocationSettings()
        // dorthin führen.
        // Geolocator nicht verfügbar -> nicht blockieren.
        final dienstOk = await bestEffortOr(
          'Geolocator.isLocationServiceEnabled',
          () async => await Geolocator.isLocationServiceEnabled(),
          true,
        );
        if (!dienstOk) {
          lastError = 'location_service';
          return false;
        }
      }

      // Bluetooth AUS? (Fix "Bluetooth-Popup kam nicht"): Permissions
      // können vollständig erteilt sein und der Adapter trotzdem AUS
      // sein - dann schlägt Advertising mit 'advertise_failed' fehl und
      // der Screen bricht ab, ohne den Aktivieren-Dialog zu zeigen.
      // Adapter-Status nicht ablesbar -> nicht blockieren.
      final adapterOk = await bestEffortOr(
        'FlutterBluePlus.adapterState',
        () async {
          final adapterState = await FlutterBluePlus.adapterState.first;
          return adapterState == BluetoothAdapterState.on;
        },
        true,
      );
      if (!adapterOk) {
        lastError = 'bluetooth_off';
        return false;
      }

      if (api >= 31) {
        var scan = await Permission.bluetoothScan.status;
        if (!scan.isGranted) scan = await Permission.bluetoothScan.request();
        var connect = await Permission.bluetoothConnect.status;
        if (!connect.isGranted) {
          connect = await Permission.bluetoothConnect.request();
        }
        var advertise = await Permission.bluetoothAdvertise.status;
        if (!advertise.isGranted) {
          advertise = await Permission.bluetoothAdvertise.request();
        }
        if (!scan.isGranted) {
          lastError = 'bluetooth_scan';
          return false;
        }
        if (!connect.isGranted) {
          lastError = 'bluetooth_connect';
          return false;
        }
        if (!advertise.isGranted) {
          lastError = 'bluetooth_advertise';
          return false;
        }
      }
      return true;
    } catch (e) {
      debugPrint('[TransitBle] Berechtigungsprüfung fehlgeschlagen: $e');
      return true;
    }
  }

  /// Braucht der BLE-Scan auf diesem Gerät den Standort?
  ///
  /// BIS ANDROID 11 (API 30): ja. Dort ist der genaue Standort für den
  /// BLE-Scan Pflicht - ohne ihn blockiert Android den Scan still.
  /// AB ANDROID 12: nein. Dort reicht BLUETOOTH_SCAN mit
  /// `neverForLocation`; der Scan liefert Ergebnisse ohne Standortbezug.
  ///
  /// Die UI braucht das, um zu entscheiden, ob sie die Standort-
  /// Offenlegung zeigen muss (Google Play verlangt sie VOR der Anfrage
  /// einer empfindlichen Berechtigung).
  static Future<bool> brauchtStandort() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      return info.version.sdkInt <= 30;
    } catch (_) {
      // Im Zweifel: lieber nachfragen als nicht.
      return true;
    }
  }

  /// Ob der Standort-Dienst aktuell eingeschaltet ist (für UI-Hinweise).
  Future<bool> isLocationServiceEnabled() async {
    try {
      return await Geolocator.isLocationServiceEnabled();
    } catch (_) {
      return true;
    }
  }

  /// Startet Advertising (eigenes Token) + Scanning (fremde Tokens).
  /// [onEncounter] feuert pro gesichtetem fremden Token.
  Future<bool> start({
    required String token,
    required void Function(String token, int rssi) onEncounter,
  }) async {
    await stop();
    _currentToken = token;
    _onEncounter = onEncounter;
    // Neue Sitzung, neue Messung: die Verweildauer zählt ab jetzt.
    _glaettung.zuruecksetzen();

    // Laufzeit-Berechtigungen (Android 11 braucht STANDORT fürs Scanning,
    // Android 12+ braucht SCAN/CONNECT) - vorher kam der Start mit einer
    // unbegründeten Exception nicht zustande.
    if (!await _ensurePermissions()) {
      debugPrint(
        '[TransitBle] Berechtigungen verweigert - Radar startet '
        'nicht.',
      );
      return false;
    }

    // Defensive Längenprüfung: Ein zu langes Token würde nativ mit
    // ADVERTISE_FAILED_DATA_TOO_LARGE scheitern (stille Funkstille).
    if (!TransitEncounterService.blePayloadFits(token)) {
      debugPrint(
        '[TransitBle] Token zu lang für BLE-Paket - Radar startet '
        'nicht.',
      );
      lastError = 'advertise_failed';
      return false;
    }

    try {
      // --- Advertising (nativ, ECHTES Ergebnis via AdvertiseCallback) ---
      final ok = await _channel
          .invokeMethod<bool>('startAdvertise', {
            'token': token,
            // Jitter-Zyklus: die native Seite startet das Advertising nach
            // dieser Zeit neu. Ohne sie läuft LOW_LATENCY 45 min im
            // starren ~100-ms-Takt - ein Fingerprint.
            'cycleMs': TransitBlePrivacy.advertiseCycleDelay().inMilliseconds,
          })
          .timeout(const Duration(seconds: 10));
      _advertising = ok ?? false;
      if (!_advertising) {
        debugPrint('[TransitBle] Natives Advertising abgelehnt.');
        lastError = 'advertise_failed';
        await stop();
        return false;
      }

      // --- Scanning (fremde Tokens) ---
      //
      // withMsd filtert schon im Plattform-Callback auf unsere
      // Hersteller-ID: alles andere in der Luft (Uhren, Kopfhörer,
      // Beacons) erreicht die App gar nicht erst. Das war vorher die
      // Hauptlast und ein passiver Fremdverkehrs-Sniffer des Geräts.
      _startScanWindow();
      _schedulePulseNext();
      _scanning = true;
      return true;
    } catch (e) {
      debugPrint('[TransitBle] Start fehlgeschlagen: $e');
      await stop();
      return false;
    }
  }

  /// Rotiert das Token (beibehaltener Betrieb, z. B. alle 10 Minuten).
  ///
  /// [onEncounter] ist OPTIONAL: bleibt es weg, behält der Dienst den
  /// zuletzt übergebenen Begegnungs-Lauscher. Das braucht der
  /// Token-Abbruch beim Blockieren (Punkt 4) - er wechselt das Token,
  /// ohne den Begegnungs-Lauscher zu kennen.
  Future<void> rotateToken({
    required String newToken,
    void Function(String token, int rssi)? onEncounter,
  }) async {
    // Der neue Token wird IMMER gemerkt - auch wenn gerade kein Funk
    // läuft (App im Hintergrund). Sonst wäre nach dem Zurückkommen
    // ein älteres Token aktiv, obwohl die Rotation eigentlich lief.
    _currentToken = newToken;
    if (onEncounter != null) _onEncounter = onEncounter;
    if (!_advertising) return;
    try {
      final ok = await _channel
          .invokeMethod<bool>('startAdvertise', {
            'token': newToken,
            // Neuer Zyklus mit neuer Jitter-Dauer: der Restart fällt dann
            // nicht mit der Token-Rotation zusammen.
            'cycleMs': TransitBlePrivacy.advertiseCycleDelay().inMilliseconds,
          })
          .timeout(const Duration(seconds: 8));
      if (ok != true) {
        debugPrint('[TransitBle] Rotation fehlgeschlagen');
      }
    } catch (e) {
      debugPrint('[TransitBle] Rotate fehlgeschlagen: $e');
    }
  }

  /// Callback für Begegnungen; wird von den Impulsfenstern genutzt.
  void Function(String token, int rssi)? _onEncounter;

  /// Die Signal-Glättung (bewegter Mittelwert + Verweildauer +
  /// Ausreißer, Punkt 3 der Härtung "Transit-Schutz").
  ///
  /// Eine Begegnung entsteht NICHT aus einem einzigen Messpunkt: erst
  /// eine Signalfolge über [TransitSignalGlaettung.minVerweildauer] mit
  /// genug Messpunkten wird gewertet - und dann mit dem geglätteten
  /// Signal gemeldet, nicht mit dem rohen Einzelwert.
  final TransitSignalGlaettung _glaettung = TransitSignalGlaettung(
    uhr: () => TransitBleService.instance.messUhr(),
  );

  /// Die Mess-Uhr der Signal-Glättung (im Test austauschbar).
  ///
  /// DER GRUND: Die Verweildauer misst echte Zeit. Ein Test, der
  /// Signalverläufe spielt, darf die Zeit aber deterministisch
  /// vorrücken - sonst müsste er 20 Sekunden lang warten. Im Betrieb
  /// ist es immer [DateTime.now].
  @visibleForTesting
  DateTime Function() messUhr = DateTime.now;

  /// Timer für die Scan-Impulse (v0.9.2: gepulstes Scannen statt
  /// Dauerscan - siehe ROADMAP 0.9.0, dort war es behauptet, nicht gebaut).
  Timer? _pulseTimer;

  /// Startet ein Scan-Fenster.
  ///
  /// Der Plattform-Callback filtert schon auf unsere Hersteller-ID, es
  /// kommen also nur Thestia-Advertisements an.
  Future<void> _startScanWindow() async {
    try {
      await FlutterBluePlus.startScan(
        timeout: kScanPulseOn,
        withMsd: [MsdFilter(kThestiaManufacturerId)],
        continuousUpdates: true,
        oneByOne: false,
      );
      _scanSub = FlutterBluePlus.scanResults.listen(_onResults);
    } catch (e) {
      debugPrint('[TransitBle] Scan-Fenster start fehlgeschlagen: $e');
    }
  }

  /// Schließt das aktuelle Fenster und plant das nächste nach einer
  /// unregelmässigen Pause (Datenschutz + Akku, siehe ROADMAP 0.9.2).
  void _schedulePulseNext() {
    _pulseTimer?.cancel();
    _pulseTimer = Timer(TransitBlePrivacy.scanPulseOff(), () async {
      if (!_scanning) return;
      await _stopScanWindow();
      if (!_scanning) return;
      await _startScanWindow();
      if (!_scanning) return;
      _schedulePulseNext();
    });
  }

  Future<void> _stopScanWindow() async {
    try {
      await _scanSub?.cancel();
      _scanSub = null;
      await FlutterBluePlus.stopScan();
    } catch (e) {
      debugPrint('[TransitBle] Scan-Fenster stop fehlgeschlagen: $e');
    } finally {}
  }

  void _onResults(List<ScanResult> results) {
    for (final r in results) {
      final token = _extractToken(r);
      if (token == null || token == _currentToken) continue;
      // Jedes Token nur EINMAL melden.
      //
      // BEFUND (06.11.2026): Das Advertising läuft im ~100-ms-Takt. Jede
      // Advertisement fährte zu einem setState im Provider und zu einem
      // Schreibvorgang des Caches - bei 10 Signalen pro Sekunde ein
      // Bildschirm-Neuaufbau pro Signal. Das Token selbst ändert sich
      // nur alle 6-14 Minuten (Rotation), also reicht die Meldung beim
      // ersten Sichtkontakt.
      if (_gemeldeteTokens.contains(token)) continue;
      // SIGNAL-GLÄTTUNG (Punkt 3): Aus EINEM Messpunkt wird keine
      // Nähe. Erst eine Signalfolge über die Mindest-Verweildauer wird
      // gewertet - und dann mit dem geglätteten Signal gemeldet (der
      // Ausreißer-Peak eines Vorbeilaufenden ist damit nie die Nähe).
      final urteil = _glaettung.messen(token, r.rssi);
      if (urteil == null) continue;
      _gemeldeteTokens.add(token);
      _onEncounter?.call(token, urteil.geglaettet);
    }
  }

  /// Die bereits gemeldeten Tokens (Sitzung).
  ///
  /// Wird beim Stop geleert - ein neuer Radarlauf darf die gleichen
  /// Geräte wieder melden (die Zahl in der Anzeige ist dann wieder
  /// aktuell).
  final Set<String> _gemeldeteTokens = <String>{};

  /// Hält das Funk-Radio an, ohne die Sitzung zu beenden.
  ///
  /// AKKU + PRIVATSPHARE (03.11.2026): Das Advertising lief im
  /// Hintergrund weiter - der native Zyklus sendet bis zu 45 Minuten im
  /// ~100-ms-Takt (LOW_LATENCY). Der Kommentar am Dateianfang sagt
  /// "Vordergrund-Betrieb"; die Umsetzung war es nicht. Mit diesem
  /// Aufruf wird es wieder so.
  ///
  /// Der Token bleibt erhalten: beim Zurückkommen wird mit demselben
  /// Token weitergearbeitet (siehe [resume]).
  Future<void> suspend() async {
    if (!_advertising && !_scanning) return;
    _scanning = false;
    _pulseTimer?.cancel();
    _pulseTimer = null;
    try {
      await _stopScanWindow();
      await _channel.invokeMethod('stopAdvertise');
    } catch (e) {
      debugPrint('[TransitBle] Suspend fehlgeschlagen: $e');
    }
    _advertising = false;
    // _currentToken und _onEncounter bleiben erhalten - das ist der
    // Unterschied zu [stop].
  }

  /// Startet das Funk-Radio nach einem [suspend] wieder.
  ///
  /// [token] setzt einen neuen Token. Das ist der Normalfall: Nach dem
  /// Hintergrund muss ein FRISCHES Token gesendet werden. Wer das Gerät
  /// eine Stunde lang ausgeschaltet hatte, sendet nach dem Zurückkommen
  /// sonst wieder denselben Pseudonym-Token - genau die Kontinuität, die
  /// ein Beobachter sucht (ROADMAP, "BLE-Tracking-Härtung": "frische
  /// Token pro Advertising-Neustart").
  ///
  /// Gibt false zurück, wenn nicht gestartet werden konnte (z. B. weil
  /// die Bluetooth-Berechtigung inzwischen fehlt).
  Future<bool> resume({String? token}) async {
    token = token ?? _currentToken;
    if (token == null) return false;
    if (_advertising) return true;
    try {
      final ok = await _channel
          .invokeMethod<bool>('startAdvertise', {
            'token': token,
            'cycleMs': TransitBlePrivacy.advertiseCycleDelay().inMilliseconds,
          })
          .timeout(const Duration(seconds: 10));
      _advertising = ok ?? false;
      if (!_advertising) {
        debugPrint('[TransitBle] Resume abgelehnt.');
        return false;
      }
      // DER TOKEN: Das gesendete Token ist ab jetzt das aktuelle.
      //
      // BEFUND (24.11.2026): Vorher blieb `_currentToken` auf dem alten
      // Stand stehen. Der Server bekam über den Heartbeat das neue
      // Token - die App aber meldete weiter das alte. Nach dem Wechsel
      // in den Hintergrund sendete die App also ein frisches Token
      // über Funk, während der Weg, den der Server für "hat der
      // andere mich gesehen?" nutzt, noch den alten lieferte.
      _currentToken = token;
      _startScanWindow();
      _schedulePulseNext();
      _scanning = true;
      return true;
    } catch (e) {
      debugPrint('[TransitBle] Resume fehlgeschlagen: $e');
      return false;
    }
  }

  Future<void> stop() async {
    // _scanning VOR dem Abo-Kill setzen: sonst plant _schedulePulseNext
    // den nächsten Zyklus, der nach dem Stop wieder aufwacht.
    _scanning = false;
    _pulseTimer?.cancel();
    _pulseTimer = null;
    try {
      await _stopScanWindow();
      await _channel.invokeMethod('stopAdvertise');
    } catch (e) {
      debugPrint('[TransitBle] Stop fehlgeschlagen: $e');
    } finally {
      _scanSub = null;
      _advertising = false;
      _onEncounter = null;
      _currentToken = null;
      // Die gemeldeten Tokens gehören zur Sitzung: ein neuer Radarlauf
      // darf die gleichen Geräte wieder zählen.
      _gemeldeteTokens.clear();
      // Auch die Messverläufe gehören zur Sitzung (Verweildauer zählt
      // erst wieder ab dem nächsten Start).
      _glaettung.zuruecksetzen();
    }
  }

  /// Extrahiert das Thestia-Transit-Token aus einem Scan-Ergebnis
  /// (Hersteller-Feld kThestiaManufacturerId: Marker + Token).
  ///
  /// BEFUND (06.11.2026, Betreiber): "Android 16 erkennt praktisch
  /// unendlich Thestia-Geräte (Es gibt maximal 1 anderes). Es werden
  /// immer mehr (aktuell über 100 gefunden)."
  ///
  /// Die Ursache: Die Hersteller-ID 0xFFFF ist die reservierte
  /// SIG-Nummer - sie wird von vielen echten Geräten benutzt. Die alte
  /// Prüfung take nur die ersten vier Bytes ("WST1") und liest den Rest
  /// als Token. Auf Android 16 wird der Plattformfilter nicht
  /// zuverlässig angewandt, es kamen also viele fremde Geräte herein -
  /// und jedes erzeugte einen neuen "Token", der im Cache landete. Die
  /// Zahl "Thestia-Geräte in Reichweite" war damit eine Zahl über
  /// fremde Bluetooth-Geräte.
  ///
  /// DIE REGEL: Ein echtes Thestia-Token ist EXAKT 20 Hexzeichen
  /// (10 Byte, siehe [TransitEncounterService.generateToken]). Alles
  /// andere wird verworfen. Damit kann die Zahl nur noch echte
  /// Thestia-Geräte zählen.
  ///
  /// Der Marker wird GESUCHT und nicht nur an Position 0 geprüft:
  /// manche Android-Versionen liefern die Firmen-ID mit im Payload.
  String? _extractToken(ScanResult r) {
    try {
      final md = r.advertisementData.manufacturerData;
      if (md.isEmpty) return null;
      // Nur unser Hersteller-ID-Eintrag. Die Konstante ist dieselbe, die der
      // withMsd-Filter beim Scannen benutzt - beide müssen zusammenpassen,
      // sonst sieht der Scanner nichts (bzw. filtert zu viel weg).
      final entry = md[kThestiaManufacturerId];
      if (entry == null || entry.isEmpty) return null;
      final markerBytes = utf8.encode(TransitEncounterService.bleMarker);
      final markerPos = _findeMarker(entry, markerBytes);
      if (markerPos < 0) return null;
      // Danach muss das Token stehen - genau 20 Hexzeichen.
      final rest = entry.sublist(markerPos + markerBytes.length);
      if (rest.length < TransitEncounterService.tokenLaenge) return null;
      final token = utf8.decode(
        rest.sublist(0, TransitEncounterService.tokenLaenge),
      );
      if (!TransitEncounterService.isValidToken(token)) return null;
      return token;
    } catch (_) {
      return null;
    }
  }

  /// Die Position des Markers im Payload (-1 = nicht gefunden).
  static int _findeMarker(List<int> entry, List<int> marker) {
    if (entry.length < marker.length) return -1;
    for (var start = 0; start <= entry.length - marker.length; start++) {
      var passt = true;
      for (var i = 0; i < marker.length; i++) {
        if (entry[start + i] != marker[i]) {
          passt = false;
          break;
        }
      }
      if (passt) return start;
    }
    return -1;
  }
}
