// Die Migration der Signal-Metadaten und das Merken des eigenen
// Identitätsschlüssels (nachgezogen am 29.11.2026).
//
// ANLASS (29.11.2026): Die Coverage-Messung zeigte für
// lib/services/chat/encryption_service.dart 51 offene Zeilen - darunter
// die einmalige Migration der Metadaten.
//
// DER WEG: Die Registrierungs-ID, der PreKey-Cursor und der aktive
// Signed-PreKey lagen früher zweckentfremdet in der Identitäts-Box. Sie
// wurden in die eigene Meta-Box verschoben, damit bestehende
// Installationen ihren Stand nicht verlieren.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein alter Stand (die Metadaten in der Identitäts-Box) landet in
//     der Meta-Box und wird dort benutzt - die Registrierungs-ID bleibt
//     also erhalten (sonst wäre der eigene Schlüssel unbrauchbar),
//   * der eigene Identitätsschlüssel überlebt einen Neustart (er wird
//     nicht neu erzeugt),
//   * die Migration läuft nur einmal (der alte Eintrag verschwindet aus
//     der Identitäts-Box).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

import 'package:thestia/models/signal/signal_key_models.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/storage/secure_hive.dart';

import '../support/plugin_mocks.dart';

void main() {
  late Directory temp;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    mockKeystore();
    Hive.registerAdapter(SignalIdentityKeyPairAdapterAdapter());
    Hive.registerAdapter(SignalPreKeyRecordAdapterAdapter());
    Hive.registerAdapter(SignalSignedPreKeyRecordAdapterAdapter());
    Hive.registerAdapter(SignalSessionRecordAdapterAdapter());
    Hive.registerAdapter(SignalSenderKeyRecordAdapterAdapter());
    Hive.registerAdapter(EncryptedMessageAdapterAdapter());
    Hive.registerAdapter(SignalIdentityKeyStoreAdapterAdapter());
  });

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('thesia_migration');
    Hive.init(temp.path);
  });

  tearDown(() async {
    await Hive.close();
    if (temp.existsSync()) {
      await temp.delete(recursive: true);
    }
  });

  /// Baut einen fertigen Dienst.
  Future<EncryptionService> dienst(String? userId) async {
    final service = EncryptionService();
    service.localUserId = userId;
    await service.initialize();
    return service;
  }

  group('Die Migration der alten Metadaten', () {
    test('der alte Stand wandert in die Meta-Box', () async {
      // DER WEG: Der alte Zustand wird nachgebaut - die Metadaten
      // liegen in der Identitäts-Box (dort standen sie früher).
      final identityBox = await SecureHive.instance
          .openBox<SignalIdentityKeyPairAdapter>('signal_identity');
      // DER ALTE STAND: der Identitätsschlüssel (wie er in der alten
      // App in dieser Box lag) und die Metadaten daneben.
      final alterSchluessel = generateIdentityKeyPair();
      await identityBox.put(
        'identity',
        SignalIdentityKeyPairAdapter(
          identityKeyPairJson: base64Encode(alterSchluessel.serialize()),
        ),
      );
      await identityBox.put(
        'registration_id',
        SignalIdentityKeyPairAdapter(identityKeyPairJson: '4242'),
      );
      await identityBox.put(
        'prekey_cursor',
        SignalIdentityKeyPairAdapter(identityKeyPairJson: '42'),
      );
      await identityBox.close();

      // DER ZWISCHENCHECK: Der alte Eintrag muss wirklich in der Box
      // liegen (sonst prüft der Test ins Leere).
      final gegenprobe = await SecureHive.instance
          .openBox<SignalIdentityKeyPairAdapter>('signal_identity');
      expect(
        gegenprobe.get('registration_id')?.identityKeyPairJson,
        '4242',
        reason: 'Der alte Eintrag muss in der Identitäts-Box liegen.',
      );
      await gegenprobe.close();

      await dienst('ich');

      // Die Meta-Box enthält jetzt die Werte.
      final metaBox = await SecureHive.instance.openBox<String>('signal_meta');
      expect(
        metaBox.get('registration_id'),
        '4242',
        reason:
            'Die Registrierungs-ID muss erhalten bleiben - geht sie '
            'verloren, ist der eigene Schlüssel unbrauchbar.',
      );
      expect(metaBox.get('prekey_cursor'), '42');

      // Und der alte Eintrag ist aus der Identitäts-Box verschwunden.
      final identityBox2 = await SecureHive.instance
          .openBox<SignalIdentityKeyPairAdapter>('signal_identity');
      expect(
        identityBox2.get('registration_id'),
        isNull,
        reason:
            'Der alte Eintrag muss verschwinden - sonst wandert er bei '
            'jedem Start erneut.',
      );
      await identityBox2.close();
    });

    test('ein frischer Start legt die Metadaten selbst an', () async {
      await dienst('ich');

      final metaBox = await SecureHive.instance.openBox<String>('signal_meta');
      expect(
        metaBox.get('registration_id'),
        isNotNull,
        reason: 'Ohne alten Stand wird eine Registrierungs-ID erzeugt.',
      );
      // DER PREKEY-CURSOR: Der wandert erst, wenn ein PreKey
      // herausgegeben wird (der Cursor steht dann in der Meta-Box).
      expect(
        metaBox.get('prekey_cursor'),
        anyOf(isNull, '0'),
        reason:
            'Ohne herausgegebenen PreKey bleibt der Cursor bei null - '
            'er wird erst beim Export geschrieben.',
      );
    });
  });

  group('Der eigene Identitätsschlüssel', () {
    test('er überlebt einen Neustart', () async {
      final erster = await dienst('ich');
      final schluessel = erster.identityKeyPair.getPublicKey().serialize();

      // Der Dienst wird neu geöffnet (wie nach einem App-Neustart).
      await Hive.close();
      Hive.init(temp.path);
      final zweiter = await dienst('ich');

      expect(
        zweiter.identityKeyPair.getPublicKey().serialize(),
        schluessel,
        reason:
            'Der eigene Identitätsschlüssel darf nicht neu erzeugt werden - '
            'sonst wäre der ganze Chat unlesbar.',
      );
    });

    test('der PreKey-Cursor wandert weiter', () async {
      final service = await dienst('ich');

      final metaBox = await SecureHive.instance.openBox<String>('signal_meta');
      final vorher = int.tryParse(metaBox.get('prekey_cursor') ?? '') ?? 0;

      final bundle = await service.exportPreKeyBundle();

      expect(bundle, isNotNull);
      final nachher = int.tryParse(metaBox.get('prekey_cursor') ?? '') ?? 0;
      expect(
        nachher,
        greaterThan(vorher),
        reason: 'Der Cursor wandert mit den verbrauchten PreKeys.',
      );
    });
  });
}
