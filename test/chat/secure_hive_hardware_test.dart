// Die Hardware-Bindung des Hive-Master-Schlüssels (Checkliste Punkt 3).
//
// WAS HIER GEPRÜFT WIRD:
//   * bei aktiver Bindung wird der Master-Schlüssel EINGEWICKELT und
//     die Software-Kopie gelöscht (sonst wäre die Bindung Zierde),
//   * die Boxen bleiben über Instanzen hinweg lesbar (Roundtrip),
//   * schlägt das Entpacken fehl, wird FAIL-CLOSED abgebrochen - nie
//     wird still ein neuer Schlüssel erzeugt (Datenverlust!),
//   * ohne Bindung bleibt alles wie es war (Software-Schlüssel),
//   * eine gelöste Bindung stellt den Software-Schlüssel her.
//
// Der Fake des HardwareKeystore ist bewusst simpel: geprüft wird die
// LOGIK von SecureHive, nicht die Krypto des Keystore (die liegt auf
// dem Gerät und ist im Gerätetest dokumentiert).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:thestia/services/storage/hardware_keystore.dart';
import 'package:thestia/services/storage/secure_hive.dart';
import 'package:thestia/utils/common/best_effort.dart';

/// In-Memory-Fake für den Keystore (wie in secure_hive_test.dart).
class _FakeSecureStorage extends FlutterSecureStorage {
  _FakeSecureStorage(this.store);

  final Map<String, String> store;

  @override
  Future<String?> read({
    required String key,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
    WebOptions? webOptions,
  }) async => store[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
    WebOptions? webOptions,
  }) async {
    store[key] = value ?? '';
  }

  @override
  Future<void> delete({
    required String key,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
    WebOptions? webOptions,
  }) async {
    store.remove(key);
  }
}

/// Fake für den hardware-gebundenen Schlüssel.
class _FakeHardware implements HardwareKeystore {
  final Map<String, Uint8List> schluessel = {};

  /// Wenn true, schlägt das Entpacken fehl (wie ein abgebrochener
  /// Biometrie-Dialog oder ein verlorener Schlüssel).
  bool kaputt = false;

  @override
  Future<String?> einwickeln(Uint8List klartext) async {
    if (kaputt) return null;
    schluessel['thesta_hw_master'] = Uint8List.fromList(klartext);
    return base64Encode(klartext); // Fake: "Einwickeln" = Merken.
  }

  @override
  Future<Uint8List?> auswickeln(String blob) async {
    if (kaputt) return null;
    return base64Decode(blob);
  }

  @override
  Future<bool> istHardwareGebunden() async => !kaputt;

  @override
  Future<bool> istVerfuegbar() async => true;

  @override
  Future<void> schluesselLoeschen() async {
    schluessel.clear();
  }
}

void main() {
  late Directory tempDir;
  late Map<String, String> keystore;
  late _FakeHardware hardware;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('secure_hive_hw');
    Hive.init(tempDir.path);
    keystore = {};
    hardware = _FakeHardware();
  });

  tearDown(() async {
    await Hive.close();
    await bestEffort('tempDir.delete', () async {
      await tempDir.delete(recursive: true);
    });
  });

  SecureHive mitBindung({bool an = true}) =>
      SecureHive(_FakeSecureStorage(keystore), hardware, () async => an);

  group('Die Hardware-Bindung des Master-Schlüssels', () {
    test('wickelt ein und LÖSCHT die Software-Kopie', () async {
      final hive = mitBindung();

      final box = await hive.openBox<String>('daten');
      await box.put('k', 'v');

      expect(
        keystore.containsKey('hive_encryption_key_hw'),
        isTrue,
        reason: 'Der eingewickelte Schlüssel liegt im Keystore.',
      );
      expect(
        keystore.containsKey('hive_encryption_key'),
        isFalse,
        reason:
            'Die Software-Kopie muss WEG sein - sonst bekäme ein '
            'Keystore-Ausleser den Schlüssel trotzdem.',
      );
    });

    test('die Box bleibt über Instanzen hinweg lesbar (Roundtrip)', () async {
      final erste = mitBindung();
      final box = await erste.openBox<String>('daten');
      await box.put('k', 'v');
      await Hive.close();

      // Neuer Start: der Blob muss wieder entpackt werden.
      final zweite = mitBindung();
      final wieder = await zweite.openBox<String>('daten');
      expect(wieder.get('k'), 'v');
    });

    test(
      'Entpacken fehlgeschlagen = FAIL-CLOSED, nie neuer Schlüssel',
      () async {
        final aufbau = mitBindung();
        final box = await aufbau.openBox<String>('daten');
        await box.put('k', 'v');
        await Hive.close();

        // Der Nutzer bricht die Abfrage ab (oder der Schlüssel ist weg).
        hardware.kaputt = true;
        final gesperrt = mitBindung();

        await expectLater(
          gesperrt.openBox<String>('daten'),
          throwsA(isA<StateError>()),
          reason:
              'Ohne entpackten Schlüssel darf NICHTS passieren - ein '
              'zurückgesetzter Schlüssel würde alle lokalen Daten '
              'still verlieren.',
        );
        expect(
          keystore.containsKey('hive_encryption_key'),
          isFalse,
          reason: 'Kein neuer Software-Schlüssel wurde nachgelegt.',
        );
      },
    );

    test('ohne Bindung bleibt alles wie es war', () async {
      final hive = mitBindung(an: false);

      final box = await hive.openBox<String>('daten');
      await box.put('k', 'v');

      expect(keystore.containsKey('hive_encryption_key'), isTrue);
      expect(keystore.containsKey('hive_encryption_key_hw'), isFalse);
    });

    test('eine gelöste Bindung stellt den Software-Schlüssel her', () async {
      final aufbau = mitBindung();
      final box = await aufbau.openBox<String>('daten');
      await box.put('k', 'v');
      await Hive.close();
      expect(keystore.containsKey('hive_encryption_key_hw'), isTrue);

      // Der Schalter wird abgewählt: beim nächsten Start fällt die
      // Bindung sauber zurück (Blob entpacken, Software-Kopie zurück).
      final geloest = mitBindung(an: false);
      final wieder = await geloest.openBox<String>('daten');
      expect(wieder.get('k'), 'v');
      expect(keystore.containsKey('hive_encryption_key'), isTrue);
      expect(keystore.containsKey('hive_encryption_key_hw'), isFalse);
      expect(hardware.schluessel, isEmpty);
    });
  });
}
