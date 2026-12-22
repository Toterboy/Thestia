// Der Teil 'PreKeys' des EncryptionService.
//
// DER WEG: encryption_service.dart war wieder über der Grenze von
// 1000 Zeilen (test/code_datei_groessen_test.dart). Die Verwaltung
// der PreKeys und SignedPreKeys ist ein eigenes Thema - die Logik
// liegt hier als Funktionen (Muster wie encryption_backup.dart:
// KEINE Extension, weil Extensions statisch dispatchen und
// Test-Attrappen dann still umgangen werden).
part of 'encryption_service.dart';

Future<void> speicherePreKeyPersistent(
  EncryptionService dienst,
  int keyId,
  PreKeyRecord record,
) async {
  await dienst._store!.storePreKey(keyId, record);
  await dienst._preKeysBox.put(
    keyId.toString(),
    SignalPreKeyRecordAdapter(
      keyId: keyId,
      keyPairJson: base64Encode(record.serialize()),
    ),
  );
}

/// Lädt persistierte PreKeys in den Store und füllt Lücken auf.
Future<void> ladeOderErzeugePreKeys(
  EncryptionService dienst, {
  int count = EncryptionService._preKeyCount,
}) async {
  var available = 0;
  for (var i = 0; i < count; i++) {
    final keyId = EncryptionService._firstPreKeyId + i;
    final persisted = dienst._preKeysBox.get(keyId.toString());
    if (persisted != null) {
      try {
        final record = PreKeyRecord.fromBuffer(
          base64Decode(persisted.keyPairJson),
        );
        await dienst._store!.storePreKey(keyId, record);
        available++;
        continue;
      } catch (_) {
        // Beschädigter Eintrag -> neu generieren.
        await dienst._preKeysBox.delete(keyId.toString());
      }
    }
    if (!(await dienst._store!.containsPreKey(keyId))) {
      final preKey = generatePreKeys(keyId, 1).first;
      await speicherePreKeyPersistent(dienst, keyId, preKey);
      available++;
    } else {
      available++;
    }
  }
  appLog('[EncryptionService] PreKeys verfügbar: $available');
}

/// Lädt den persistierten Signed PreKey bzw. rotiert ihn zeitbasiert
/// (Audit H-7/E-2 + E-3). Alte Signed PreKeys bleiben zur Entschlüsselung
/// bereits etablierter Sessions im Store.
Future<void> ladeOderRotiereSignedPreKey(EncryptionService dienst) async {
  final activeIdStr = dienst._metaBox.get(
    EncryptionService._signedPreKeyActiveKey,
  );
  final activeId = int.tryParse(activeIdStr ?? '');

  if (activeId != null) {
    final persisted = dienst._signedPreKeysBox.get(activeId.toString());
    if (persisted != null) {
      try {
        final record = SignedPreKeyRecord.fromSerialized(
          base64Decode(persisted.keyPairJson),
        );
        final age = DateTime.now().millisecondsSinceEpoch - persisted.timestamp;
        // Noch gültig UND im Store vorhanden -> übernehmen.
        if (Duration(milliseconds: age) <
                EncryptionService._signedPreKeyLifetime &&
            await dienst._store!.containsSignedPreKey(activeId)) {
          await dienst._store!.storeSignedPreKey(activeId, record);
          appLog('[EncryptionService] SignedPreKey $activeId geladen.');
          return;
        }
        // Abgelaufen oder nicht mehr im Store: unten neu rotieren.
      } catch (_) {
        await dienst._signedPreKeysBox.delete(activeId.toString());
      }
    }
  }

  // Neuen Signed PreKey erzeugen (Erstinstallation oder Rotation).
  final newId = (activeId ?? 0) + 1;
  final signedPreKey = generateSignedPreKey(dienst._identityKeyPair!, newId);
  await dienst._store!.storeSignedPreKey(newId, signedPreKey);
  await dienst._signedPreKeysBox.put(
    newId.toString(),
    SignalSignedPreKeyRecordAdapter(
      keyId: newId,
      keyPairJson: base64Encode(signedPreKey.serialize()),
      signatureJson: base64Encode(signedPreKey.signature),
      timestamp: DateTime.now().millisecondsSinceEpoch,
    ),
  );
  await dienst._metaBox.put(
    EncryptionService._signedPreKeyActiveKey,
    newId.toString(),
  );
  appLog('[EncryptionService] SignedPreKey $newId erzeugt (Rotation).');
}

/// Lädt ALLE persistierten SignedPreKeys aus der Box in den Store
/// (Neustart-Fix, siehe [_initializeInner]): Alte SignedPreKeys bleiben
/// zur Entschlüsselung von Sessions aufbewahrt, die Peers aus einem
/// älteren Bundle aufgebaut haben. Beschädigte Einträge werden gelöscht.
Future<void> ladeAlleSignedPreKeys(EncryptionService dienst) async {
  var loaded = 0;
  final deadKeys = <dynamic>[];
  for (final key in dienst._signedPreKeysBox.keys) {
    final persisted = dienst._signedPreKeysBox.get(key);
    if (persisted == null) continue;
    try {
      final record = SignedPreKeyRecord.fromSerialized(
        base64Decode(persisted.keyPairJson),
      );
      await dienst._store!.storeSignedPreKey(persisted.keyId, record);
      loaded++;
    } catch (_) {
      deadKeys.add(key);
    }
  }
  for (final key in deadKeys) {
    await dienst._signedPreKeysBox.delete(key);
  }
  appLog('[EncryptionService] SignedPreKeys geladen: $loaded');
}
