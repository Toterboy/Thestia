// Der Teil 'Backup' des EncryptionService.
//
// DER WEG: encryption_service.dart war ueber der Grenze von 1000
// Zeilen (test/code_datei_groessen_test.dart). Das Erzeugen und
// Wiederherstellen der verschluesselten Backups ist ein eigenes
// Thema - die Logik liegt hier als Funktionen, die Klasse haelt
// duenne Instanz-Methoden, die darauf delegieren.
//
// WARUM FUNKTIONEN UND KEINE EXTENSION (15.12.2026): Extensions
// dispatchen STATISCH - eine Test-Attrappe, die createEncryptedBackup
// ueberschreibt, wuerde damit still umgangen. Instanz-Methoden
// bleiben virtuell: die Attrappen der Tests wirken wieder.
//
// Der Test `code_datei_groessen_test` verhindert, dass die Hauptdatei
// wieder zu lang wird.
part of 'encryption_service.dart';

/// Erzeugt ein verschlüsseltes Backup der Identität (siehe
/// [EncryptionService.createEncryptedBackup]).
Future<String?> erzeugeBackup(EncryptionService dienst, String password) async {
  try {
    final identityB64 = dienst._identityBox
        .get(EncryptionService._identityKey)
        ?.identityKeyPairJson;
    if (identityB64 == null) return null;

    final backup = jsonEncode({
      'identity': identityB64,
      'registrationId': dienst._registrationId,
    });
    return await BackupCrypto.encrypt(backup, password);
  } catch (e) {
    debugPrint('[EncryptionService] Backup-Verschlüsselung fehlgeschlagen: $e');
    return null;
  }
}

/// Stellt ein verschlüsseltes Backup wieder her (siehe
/// [EncryptionService.restoreFromBackup]).
Future<void> stelleBackupWiederHer(
  EncryptionService dienst,
  String backupBase64,
  String password,
) async {
  final backupJson = await BackupCrypto.decrypt(backupBase64, password);
  final Object? dekodiert = jsonDecode(backupJson);
  if (dekodiert is! Map) {
    throw const FormatException('Backup enthält kein Objekt.');
  }
  final backup = Map<String, dynamic>.from(dekodiert);

  // Das Backup kommt aus einer Datei bzw. aus der Zwischenablage -
  // fremde Daten. Rohe Casts (`as String`, `as int`) würden hier einen
  // TypeError und könnten die Identität halb überschreiben. Erst
  // vollständig prüfen, dann schreiben.
  final identitaet = textOf(backup, const <String>['identity']);
  if (identitaet == null || identitaet.isEmpty) {
    throw const FormatException('Backup enthält keine Identität.');
  }
  try {
    // Nicht nur Base64 prüfen: der Schlüssel muss auch ein gültiges
    // Signal-Schlüsselpaar sein. Sonst wäre er zwar gespeichert, aber
    // beim nächsten Senden würde der Store - der Nutzer wüsste nicht
    // warum.
    IdentityKeyPair.fromSerialized(base64Decode(identitaet));
  } on Object catch (e) {
    throw FormatException('Backup-Identität ist ungültig: $e');
  }
  final registrierung = intOf(backup, const <String>['registrationId']);
  if (registrierung == null && backup.containsKey('registrationId')) {
    throw const FormatException('Registrierungsnummer im Backup ist ungültig.');
  }

  if (dienst._store == null) {
    // Noch nie initialisiert: erst die Boxen öffnen, sonst geht der
    // Schreibzugriff unten ins Leere (LateInitializationError).
    await dienst.initialize();
  }

  await dienst._identityBox.put(
    EncryptionService._identityKey,
    SignalIdentityKeyPairAdapter(identityKeyPairJson: identitaet),
  );
  if (registrierung != null) {
    dienst._registrationId = registrierung;
    await dienst._metaBox.put(
      EncryptionService._registrationIdKey,
      registrierung.toString(),
    );
  }
  // Boxen bleiben offen - nur Speicher/Store neu laden. Ein zweites
  // initialize() würde die late-Felder ein weiteres Mal zuweisen.
  await dienst._initializeNachBoxen();
}
