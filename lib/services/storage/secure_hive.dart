import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:thestia/services/storage/hardware_keystore.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage_namespaces.dart';
import 'package:thestia/utils/common/best_effort.dart';
import 'package:hive/hive.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Öffnet Hive-Boxen AES-256-verschlüsselt (Audit K6/M11).
///
/// Der Schlüssel (32 Bytes) wird einmalig mit [Random.secure] erzeugt und
/// im Keystore/Keychain (flutter_secure_storage) verwahrt. Damit sind
/// private Signal-Keys, Session-States, Chat-Metadaten, GPS-Daten und
/// Reports at-rest verschlüsselt – ein Auslesen der Hive-Dateien (gerootetes
/// Gerät, Android-Backup) reicht nicht mehr aus.
///
/// Migration: Bestehende unverschlüsselte Boxen (Stand vor diesem Fix)
/// werden beim ersten Öffnen gelesen, anschließend wird die Box gelöscht
/// und verschlüsselt neu geschrieben. Ist eine Box nicht mehr lesbar
/// (Schlüssel verloren), wird sie sicherheitshalber zurückgesetzt.
///
/// Testbarkeit: Der Keystore-Zugriff ist über den Konstruktor injizierbar
/// ([SecureHive] mit eigener [FlutterSecureStorage]-Subklasse); Tests nutzen
/// [SecureHive.forTesting].
class SecureHive {
  SecureHive([
    FlutterSecureStorage? secureStorage,
    this._hardware,
    this._bindungAktiv,
  ]) : _storage = secureStorage ?? const FlutterSecureStorage();

  /// App-weite Standardinstanz (Keystore/Keychain der Plattform).
  ///
  /// MIT Hardware-Bindung (15.12.2026, Sicherheits-Checkliste Punkt 3):
  /// sobald der Nutzer "App beim Öffnen entsperren" gewählt hat, wird
  /// der Master-Schlüssel an die Nutzer-Authentifizierung gebunden
  /// (HardwareKeystore). Die Aktivierung liest DENSELBEN Schalter wie
  /// die Einstellung (appLockEinstellungKey).
  static final SecureHive instance = SecureHive(
    null,
    kIsWeb ? null : MethodChannelHardwareKeystore(),
    _appLockSchalterLesen,
  );

  /// Instanz mit explizitem Storage-Backend (für Tests).
  @visibleForTesting
  SecureHive.forTesting(FlutterSecureStorage secureStorage)
    : _storage = secureStorage,
      _hardware = null,
      _bindungAktiv = null;

  /// Liest den Schalter "App beim Öffnen entsperren".
  ///
  /// Fällt bei Fehlern auf AUS zurück (fail-closed für den Komfort,
  /// nicht für die Sicherheit: ohne Schalter bleibt alles wie es war).
  static Future<bool> _appLockSchalterLesen() async {
    try {
      return await SecurePreferencesStorage().getBool(appLockEinstellungKey) ??
          false;
    } catch (fehler) {
      appLog('[SecureHive] App-Entsperren-Schalter unlesbar: $fehler');
      return false;
    }
  }

  static const String _keyName = 'hive_encryption_key';

  /// Der EINGEWICKELTE Master-Schlüssel (nur bei aktiver Bindung).
  static const String _keyNameHw = 'hive_encryption_key_hw';

  /// Meta-Box (verschlüsselt): registriert, welche Boxen von [SecureHive]
  /// AES-verschlüsselt angelegt wurden. Nötig, weil das Öffnen einer
  /// KLARTEXT-Box mit Cipher keine Exception wirft, sondern stillschweigend
  /// korrupte Werte liefert – der Marker ist der einzige zuverlässige
  /// Hinweis, ob eine Datei schon verschlüsselt ist.
  static const String _metaBoxName = 'secure_hive_meta';

  /// Laufende Box-Öffnungen je Name - Single-Flight gegen das
  /// Doppel-Öffnen (siehe [openBox]). Bewusst die ORIGINAL-Future:
  /// eine abgeleitete Kopie ohne Abwarten würde jeden Fehler als
  /// unbehandelt melden (BEFUND 19.12.2026, von dienste_p2p_test
  /// aufgedeckt).
  final Map<String, Future<Object?>> _oeffnungen = {};

  // Eigener Namespace (secure_storage_namespaces.dart): die E2EE-Keys
  // dürfen nicht im selben Keystore-Alias liegen wie Auth-Tokens - sonst
  // löscht ein Dekrypt-Fehler hier beides.
  static const _androidOptions = AndroidOptions(
    storageNamespace: SecureNamespaces.signals,
  );
  static const _iOSOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
    accountName: SecureNamespaces.signals,
  );

  final FlutterSecureStorage _storage;

  /// Der hardware-gebundene Schlüssel (optional, Android).
  final HardwareKeystore? _hardware;

  /// Liefert true, wenn die Bindung gelten soll (Schalter "App beim
  /// Öffnen entsperren" - dieselbe Einstellung wie das UI-Tor).
  final Future<bool> Function()? _bindungAktiv;

  HiveAesCipher? _cachedCipher;

  /// Liefert den Cipher (Key aus dem Keystore) oder `null`,
  /// wenn keine sichere Speicherung verfügbar ist (z. B. Web).
  ///
  /// MIT HARDWARE-BINDUNG (15.12.2026): ist die Bindung aktiv, liegt
  /// der Master-Schlüssel NICHT mehr im Klartext im Keystore, sondern
  /// eingewickelt im hardware-gebundenen Schlüssel (AndroidKeyStore,
  /// Nutzer-Authentifizierung pro Nutzung). FAIL-CLOSED: kann der
  /// Blob nicht entpackt werden (Nutzer abgebrochen, Schlüssel
  /// verloren), wird HIER abgebrochen - es wird KEIN neuer Schlüssel
  /// erzeugt und keine Box zurückgesetzt (das wäre stiller
  /// Datenverlust).
  Future<HiveAesCipher?> _cipher() async {
    // WEB (Härtung, ehrlich benannt): Es gibt dort keinen Keystore -
    // flutter_secure_storage fällt auf den WebStorage zurück, und ein
    // dort abgelegter Schlüssel schützt die Boxen genauso wenig wie gar
    // keiner. Die Boxen liegen auf Web also unverschlüsselt im
    // Speicher des Browsers. Echter Schutz braucht einen Schlüssel aus
    // einem Nutzergeheimnis (Passwort/PIN) - der würde aber eine
    // Eingabe nach jedem Browserstart erzwingen und bestehende Daten
    // unlesbar machen. Bewusst nicht erzwungen, im Bericht als offener
    // Punkt mit Entwurf dokumentiert.
    if (kIsWeb) return null;
    if (_cachedCipher != null) return _cachedCipher;

    final hardware = _hardware;
    if (hardware != null) {
      final aktiv = await (_bindungAktiv?.call() ?? Future.value(false));
      if (aktiv) {
        final bytes = await _hardwareSchluessel(hardware);
        _cachedCipher = HiveAesCipher(bytes);
        return _cachedCipher;
      }
      // Bindung aus, aber noch ein Blob da (Schalter gerade abgewählt):
      // sauber zurück auf den Software-Schlüssel wechseln.
      await _hardwareBindungLoesen(hardware);
    }

    final bytes = await _softwareSchluessel();
    _cachedCipher = HiveAesCipher(bytes);
    return _cachedCipher;
  }

  /// Der Master-Schlüssel aus dem hardware-gebundenen Schlüssel.
  ///
  /// Beim ersten Mal wird der vorhandene Software-Schlüssel
  /// EINGEWICKELT und die Software-Kopie GELÖSCHT - sonst wäre die
  /// Bindung nur Zierde (wer den Keystore liest, bekäme den Schlüssel
  /// trotzdem). Wer die Bindung einschaltet, braucht deshalb ein
  /// Identitäts-Backup (dokumentiert in der Einstellung).
  Future<Uint8List> _hardwareSchluessel(HardwareKeystore hardware) async {
    final blob = await _storage.read(
      key: _keyNameHw,
      aOptions: _androidOptions,
      iOptions: _iOSOptions,
    );
    if (blob != null) {
      final klartext = await hardware.auswickeln(blob);
      if (klartext == null || klartext.length != 32) {
        // KEIN Zurückfallen auf einen neuen Schlüssel: solange ein
        // Blob existiert, ist er die Wahrheit. Sonst würden die
        // Boxen mit einem frischen Schlüssel "geöffnet" (nämlich
        // verworfen) - stiller Verlust aller lokalen Daten.
        throw StateError(
          'hardware_key_unusable: Der hardware-gebundene Schlüssel '
          'konnte nicht entpackt werden (Abbruch oder verloren). '
          'Ohne ihn bleiben die lokalen Daten gesperrt - bitte '
          'entsperren oder das Identitäts-Backup nutzen.',
        );
      }
      return klartext;
    }

    // Erste Einrichtung: Software-Schlüssel einwickeln, dann die
    // Software-Kopie löschen (siehe Kommentar oben).
    final bytes = await _softwareSchluessel();
    final gewickelt = await hardware.einwickeln(bytes);
    if (gewickelt == null) {
      appLog(
        '[SecureHive] Hardware-Bindung nicht hergestellt (Abbruch?) - '
        'der Software-Schlüssel bleibt vorerst aktiv.',
      );
      return bytes;
    }
    await _storage.write(
      key: _keyNameHw,
      value: gewickelt,
      aOptions: _androidOptions,
      iOptions: _iOSOptions,
    );
    await _storage.delete(
      key: _keyName,
      aOptions: _androidOptions,
      iOptions: _iOSOptions,
    );
    return bytes;
  }

  /// Löst eine bestehende Bindung (Schalter abgewählt): der Blob wird
  /// entpackt, als Software-Schlüssel zurückgeschrieben und samt
  /// hardware-gebundenem Schlüssel gelöscht.
  Future<void> _hardwareBindungLoesen(HardwareKeystore hardware) async {
    final blob = await _storage.read(
      key: _keyNameHw,
      aOptions: _androidOptions,
      iOptions: _iOSOptions,
    );
    if (blob == null) return;
    final klartext = await hardware.auswickeln(blob);
    if (klartext == null || klartext.length != 32) {
      throw StateError(
        'hardware_key_unusable: Die Bindung konnte nicht gelöst werden '
        '(Abbruch oder verloren). Ohne Entpacken gibt es keinen '
        'Software-Schlüssel zurück - bitte erneut entsperren.',
      );
    }
    await _storage.write(
      key: _keyName,
      value: _encodeKey(klartext),
      aOptions: _androidOptions,
      iOptions: _iOSOptions,
    );
    await _storage.delete(
      key: _keyNameHw,
      aOptions: _androidOptions,
      iOptions: _iOSOptions,
    );
    await hardware.schluesselLoeschen();
    appLog('[SecureHive] Hardware-Bindung gelöst, Software-Schlüssel aktiv.');
  }

  /// Der klassische Software-Schlüssel (wie vor der Bindung).
  Future<Uint8List> _softwareSchluessel() async {
    var b64 = await _storage.read(
      key: _keyName,
      aOptions: _androidOptions,
      iOptions: _iOSOptions,
    );

    var bytes = b64 != null ? _tryDecodeKey(b64) : null;
    if (bytes == null) {
      // Neuen 32-Byte-Schlüssel kryptografisch sicher erzeugen.
      final random = Random.secure();
      bytes = Uint8List.fromList(
        List<int>.generate(32, (_) => random.nextInt(256)),
      );
      b64 = _encodeKey(bytes);
      await _storage.write(
        key: _keyName,
        value: b64,
        aOptions: _androidOptions,
        iOptions: _iOSOptions,
      );
    }
    return bytes;
  }

  static Uint8List? _tryDecodeKey(String b64) {
    try {
      final decoded = base64Decode(b64);
      if (decoded.length != 32) return null;
      return Uint8List.fromList(decoded);
    } catch (_) {
      return null;
    }
  }

  static String _encodeKey(Uint8List bytes) => base64Encode(bytes);

  /// Öffnet (oder erstellt) eine AES-verschlüsselte Hive-Box.
  ///
  /// Ablauf:
  /// 1. Box existiert nicht ODER ist in der Meta-Box als verschlüsselt
  ///    registriert → direkt mit Cipher öffnen.
  /// 2. Box existiert ohne Registrierung (Klartext-Altbestand) → Inhalt
  ///    unverschlüsselt lesen, Box löschen, verschlüsselt neu anlegen.
  /// 3. Altbestand unlesbar (z. B. verschlüsselt mit verlorenem Schlüssel)
  ///    → sicher zurücksetzen (fail-closed).
  Future<Box<T>> openBox<T>(String name) async {
    if (Hive.isBoxOpen(name)) {
      return Hive.box<T>(name);
    }

    // SINGLE-FLIGHT: Gleichzeitige Öffnungen DIESER Box teilen sich eine
    // Future. OHNE das ist der Migrationspfad unten ein Rennlauf: zwei
    // nebeneinander laufende Öffnungen sehen unterschiedliche Meta-
    // Stände, die zweite löscht und legt die Box neu an, während die
    // erste noch liest (BEFUND 19.12.2026: PathNotFoundException beim
    // Box-Öffnen, in der CI unter Coverage-Verlangsamung aufgetreten).
    final laufend = _oeffnungen[name];
    if (laufend != null) {
      final box = await laufend;
      return box as Box<T>;
    }
    final future = _oeffneBox<T>(name);
    _oeffnungen[name] = future;
    try {
      return await future;
    } finally {
      _oeffnungen.remove(name);
    }
  }

  /// Die eigentliche Öffnung (nur über [openBox] aufrufen - dort sitzt
  /// der Single-Flight gegen das Doppel-Öffnen).
  Future<Box<T>> _oeffneBox<T>(String name) async {
    final cipher = await _cipher();
    if (cipher == null) {
      // Web/Fallback: unverschlüsselt (kein Keystore verfügbar).
      return Hive.openBox<T>(name);
    }

    Box<String> meta;
    try {
      meta = await Hive.openBox<String>(_metaBoxName, encryptionCipher: cipher);
    } catch (e) {
      // Meta-Box unlesbar (Schlüsselwechsel/-verlust): zurücksetzen. Alle
      // Datenboxen laufen dann durch den Migrations-/Reset-Pfad.
      if (kDebugMode) {
        appLog('[SecureHive] Meta-Box unlesbar, wird zurückgesetzt: $e');
      }
      await Hive.deleteBoxFromDisk(_metaBoxName);
      meta = await Hive.openBox<String>(_metaBoxName, encryptionCipher: cipher);
    }
    final registered = meta.get(name) == 'v1';
    final exists = await Hive.boxExists(name);

    if (!exists || registered) {
      try {
        final box = await Hive.openBox<T>(name, encryptionCipher: cipher);
        await meta.put(name, 'v1');
        return box;
      } catch (e) {
        if (kDebugMode) {
          appLog(
            '[SecureHive] Box "$name" nicht verschlüsselt öffnbar '
            '($e). Versuche Migration von Klartext-Altbestand.',
          );
        }
      }
    }

    // Altbestand unverschlüsselt lesen und in verschlüsselte Box migrieren.
    Map<dynamic, T> legacy = const {};
    try {
      final plain = await Hive.openBox<T>(name);
      legacy = Map.fromEntries(
        plain.keys.map((k) => MapEntry(k, plain.get(k) as T)),
      );
      await plain.close();
      await Hive.deleteBoxFromDisk(name);
    } catch (e) {
      // Box auch unverschlüsselt nicht lesbar (z. B. verschlüsselt mit
      // verlorenem Schlüssel) → sicher zurücksetzen (Datenverlust
      // akzeptiert: E2E-Keys dürfen niemals unverschlüsselt weiterverwendet
      // werden).
      if (kDebugMode) {
        appLog('[SecureHive] Box "$name" unlesbar, wird zurückgesetzt: $e');
      }
      await bestEffort('deleteBoxFromDisk', () async {
        await Hive.deleteBoxFromDisk(name);
      });
    }

    final box = await Hive.openBox<T>(name, encryptionCipher: cipher);
    legacy.forEach(box.put);
    if (legacy.isNotEmpty) await box.flush();
    await meta.put(name, 'v1');
    if (kDebugMode && legacy.isNotEmpty) {
      appLog(
        '[SecureHive] Box "$name" verschlüsselt migriert '
        '(${legacy.length} Einträge).',
      );
    }
    return box;
  }
}
