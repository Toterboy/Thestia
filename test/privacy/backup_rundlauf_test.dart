// Der Rundlauf der E2E-Identität durch das verschlüsselte Backup
// (Datenschutz -> "Deine Chats verschlüsseln").
//
// ANLASS (20.12.2026, NUTZERWUNSCH): "Überprüfe bitte noch die
// Funktionstüchtigkeit von der Backupeinspielung." Geprüft wird nicht,
// ob ES Tests gibt, sondern ob der Rundlauf in sich stimmt - mit der
// echten Krypto und echten Hive-Boxen in einem Temp-Verzeichnis.
//
// DER GRUND DER GLEICHEITS-PRÜFUNGEN: Ein Test, der nur "kein Fehler"
// misst, wäre auch bei einer Wiederherstellung mit dem FALSCHEN
// Schlüssel grün. Deshalb wird hier überall verglichen: der
// wiederhergestellte Schlüssel muss ZEICHENGLEICH mit dem alten sein
// (identityKeyPublicBase64), der Fingerprint/Safety-Number ebenso, und
// die Signatur des Signed-PreKeys muss mit dem WIEDERHERGESTELLTEN
// Schlüssel bestehen (das prüft der Sitzungsaufbau der Gegenseite).
//
// WAS HIER GEPRÜFT WIRD:
//   * Rundlauf: Identität A -> Backup-Code -> ZERSTÖRTE/ersetzte
//     Installation (Identität B) -> Einspielen -> DIESELBE Identität
//     (Schlüssel, Fingerprint, Registrierungsnummer) + frische PreKeys,
//   * nach der Wiederherstellung bleiben bestehende Chats lesbar
//     (weiterer Nachrichtenaustausch mit der alten Gegenseite),
//   * nach der Wiederherstellung sind neue Chats wieder möglich
//     (Sitzungsaufbau = Signaturprüfung mit dem alten Schlüssel),
//   * Negativ: falsches Passwort, gekürzter Backup-Code -> abgewiesen,
//     die Identität bleibt unangetastet (kein halber Zustand),
//   * das Wiederherstellen mit einer ANDEREN Identität überschreibt
//     diese korrekt (Gleichheits-Messung, nicht nur "kein Fehler"),
//   * Zusammenspiel: Datenimport + E2E-Wiederherstellung in beiden
//     Reihenfolgen stören sich nicht.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/models/signal/signal_key_models.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/storage/backup_crypto.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/plugin_mocks.dart';

/// Ein Signal-Protokoll-Teilnehmer im Arbeitsspeicher - die Gegenseite.
///
/// Dasselbe Muster wie in test/chat/dienste_verschluesselung_test.dart:
/// eine echte Gegenseite, damit Nachrichten wirklich fließen.
class _Teilnehmer {
  _Teilnehmer(this.id) {
    final keys = Curve.generateKeyPair();
    _keys = keys;
    identityKeyPair = IdentityKeyPair(
      IdentityKey(keys.publicKey),
      keys.privateKey,
    );
    store = InMemorySignalProtocolStore(identityKeyPair, 31337);
  }

  final String id;
  late final dynamic _keys;
  late final IdentityKeyPair identityKeyPair;
  late final InMemorySignalProtocolStore store;
  late final dynamic _preKey;
  late final dynamic _signedPreKey;

  Future<void> init() async {
    final preKey = Curve.generateKeyPair();
    final signedPreKey = Curve.generateKeyPair();
    await store.preKeyStore.storePreKey(1, PreKeyRecord(1, preKey));
    await store.signedPreKeyStore.storeSignedPreKey(
      1,
      SignedPreKeyRecord(
        1,
        Int64(0),
        signedPreKey,
        Curve.calculateSignature(
          _keys.privateKey,
          signedPreKey.publicKey.serialize(),
        ),
      ),
    );
    _preKey = preKey;
    _signedPreKey = signedPreKey;
  }

  /// Der öffentliche Identitätsschlüssel als Base64 (für Fingerprints).
  String get identitaetB64 =>
      base64Encode(identityKeyPair.getPublicKey().serialize());

  /// Das Bundle für den Aufbau der Gegenseite.
  PreKeyBundle bundle() => PreKeyBundle(
    31337,
    1,
    1,
    _preKey.publicKey,
    1,
    _signedPreKey.publicKey,
    Curve.calculateSignature(
      _keys.privateKey,
      _signedPreKey.publicKey.serialize(),
    ),
    identityKeyPair.getPublicKey(),
  );

  /// Baut die Sitzung zum Dienst auf (mit dessen Bundle).
  ///
  /// DAS IST DIE SIGNATURPRÜFUNG: [SessionBuilder.processPreKeyBundle]
  /// verifiziert die Signatur des Signed-PreKeys mit dem
  /// Identitätsschlüssel des Dienstes. Passt der wiederhergestellte
  /// Schlüssel NICHT zur Signatur, scheitert genau dieser Aufruf.
  Future<void> verbindeMit(EncryptionService ziel) async {
    final builder = SessionBuilder.fromSignalStore(
      store,
      const SignalProtocolAddress('ich', 1),
    );
    final daten = await ziel.exportPreKeyBundle();
    await builder.processPreKeyBundle(
      PreKeyBundle(
        daten['registrationId'] as int,
        1,
        daten['preKeyId'] as int,
        Curve.decodePoint(base64Decode(daten['preKeyPublic'] as String), 0),
        daten['signedPreKeyId'] as int,
        Curve.decodePoint(
          base64Decode(daten['signedPreKeyPublic'] as String),
          0,
        ),
        base64Decode(daten['signedPreKeySignature'] as String),
        IdentityKey.fromBytes(
          base64Decode(daten['identityKeyPublic'] as String),
          0,
        ),
      ),
    );
  }

  /// Verschlüsselt Text an den Dienst.
  Future<CiphertextMessage> verschluessle(EncryptionService ziel, String text) {
    final cipher = SessionCipher.fromStore(
      store,
      const SignalProtocolAddress('ich', 1),
    );
    return cipher.encrypt(Uint8List.fromList(utf8.encode(text)));
  }

  /// Entschlüsselt eine Nachricht des Dienstes.
  Future<String> entschluessle(CiphertextMessage nachricht) async {
    final cipher = SessionCipher.fromStore(
      store,
      const SignalProtocolAddress('ich', 1),
    );
    final roh = nachricht is PreKeySignalMessage
        ? await cipher.decrypt(nachricht)
        : await cipher.decryptFromSignal(nachricht as SignalMessage);
    return utf8.decode(roh);
  }
}

/// Der Speicher im RAM (für den Datenimport-Teil des Zusammenspiels).
class _RamSpeicher implements LocalStorage {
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

/// Der sichere Profilspeicher im RAM.
class _RamSicher extends SecureProfileStore {
  String? _inhalt;

  @override
  Future<String?> read() async => _inhalt;

  @override
  Future<void> write(String value) async {
    _inhalt = value;
  }

  @override
  Future<void> delete() async {
    _inhalt = null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const passwort = 'TEST_rundlauf_passwort_2026';

  setUpAll(() {
    Hive.registerAdapter(SignalIdentityKeyPairAdapterAdapter());
    Hive.registerAdapter(SignalPreKeyRecordAdapterAdapter());
    Hive.registerAdapter(SignalSignedPreKeyRecordAdapterAdapter());
    Hive.registerAdapter(SignalSessionRecordAdapterAdapter());
    Hive.registerAdapter(SignalSenderKeyRecordAdapterAdapter());
    Hive.registerAdapter(EncryptedMessageAdapterAdapter());
    Hive.registerAdapter(SignalIdentityKeyStoreAdapterAdapter());
  });

  late Directory temp;

  setUp(() async {
    mockKeystore();
    temp = await Directory.systemTemp.createTemp('thestia_rundlauf');
    Hive.init(temp.path);
  });

  tearDown(() async {
    await Hive.close();
    if (temp.existsSync()) {
      await temp.delete(recursive: true);
    }
  });

  /// Ein fertig gestarteter Dienst.
  Future<EncryptionService> dienst([String? userId]) async {
    final service = EncryptionService();
    service.localUserId = userId;
    await service.initialize();
    return service;
  }

  /// Alle Boxen weg - wie auf einem Gerät, das neu aufgesetzt wurde.
  Future<void> leereInstallation() async {
    await Hive.close();
    for (final name in <String>[
      'signal_identity',
      'signal_sessions',
      'signal_peer_trust',
      'signal_prekeys',
      'signal_signed_prekeys',
      'signal_identity_trust',
      'signal_meta',
      'signal_pq',
      'secure_hive_meta',
    ]) {
      await Hive.deleteBoxFromDisk(name);
    }
  }

  group('Der E2E-Rundlauf', () {
    test(
      'Identität -> Backup -> zerstörte Installation -> DIESSELBE Identität',
      () async {
        // AUFBAU: Identität A mit einem echten Gegenüber.
        final gegenueber = _Teilnehmer('partner-1');
        await gegenueber.init();
        final a = await dienst('ich');
        final identitaetA = a.identityKeyPublicBase64;
        final fingerprintA = a.fingerprintSafetyNumber(
          'partner-1',
          gegenueber.identitaetB64,
        );
        final registrierungA =
            (await a.exportPreKeyBundle())['registrationId'] as int;
        final blob = await a.createEncryptedBackup(passwort);
        expect(blob, isNotNull, reason: 'Ohne Identität kein Backup.');

        // ZERSTÖRUNG wie nach einer Neuinstallation: neue Boxen, eine
        // FRISCHE Identität B - die muss vorher anders sein, sonst wäre
        // der Vergleich am Ende kein Beweis.
        await leereInstallation();
        final frisch = await dienst('ich');
        expect(
          frisch.identityKeyPublicBase64,
          isNot(identitaetA),
          reason: 'Die frische Installation braucht wirklich neuen Key.',
        );

        await frisch.restoreFromBackup(blob!, passwort);

        expect(
          frisch.identityKeyPublicBase64,
          identitaetA,
          reason:
              'Nach dem Einspielen muss ZEICHENGLEICH derselbe Schlüssel '
              'dastehen - sonst sind alle alten Chats und Sicherheits-'
              'nummern hinfällig.',
        );
        expect(
          frisch.fingerprintSafetyNumber('partner-1', gegenueber.identitaetB64),
          fingerprintA,
          reason:
              'Der Fingerprint (Safety-Number) muss identisch sein - die '
              'Nutzer hätten ihn sonst neu vergleichen müssen.',
        );
        expect(
          (await frisch.exportPreKeyBundle())['registrationId'],
          registrierungA,
          reason:
              'Die Registrierungsnummer gehört zur Identität - weicht sie '
              'ab, baut die Gegenseite keine Session mehr auf.',
        );
        // FRISCHE PREKEYS: das Backup enthält keine Einmal-Schlüssel -
        // nach dem Einspielen muss der Vorrat wieder gefüllt sein.
        expect(
          await frisch.availablePreKeyCount,
          greaterThan(0),
          reason:
              'Ohne frische PreKeys könnten Partner keine Sessions '
              'mehr aufbauen.',
        );
        expect(await frisch.getUnusedPreKey(), isNotNull);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      'nach der Wiederherstellung bleiben bestehende Chats lesbar',
      () async {
        // AUFBAU: ein laufender Chat mit echtem Nachrichtenaustausch -
        // die Gegenseite meldet sich über das Bundle des Dienstes.
        final gegenueber = _Teilnehmer('partner-1');
        await gegenueber.init();
        final a = await dienst('ich');
        await gegenueber.verbindeMit(a);
        final erste = await gegenueber.verschluessle(a, 'Hallo A');
        expect(await a.decryptMessage('partner-1', erste), 'Hallo A');

        final blob = await a.createEncryptedBackup(passwort);

        // DER APP-FALL: die Wiederherstellung läuft auf dem LAUFENDEN
        // Dienst (der Knopf benutzt die offene Instanz).
        await a.restoreFromBackup(blob!, passwort);

        // DER BEWEIS: die alte Gegenseite schreibt weiter - und der
        // Dienst kann sie noch lesen.
        final zweite = await gegenueber.verschluessle(a, 'Geht es dir gut?');
        expect(
          await a.decryptMessage('partner-1', zweite),
          'Geht es dir gut?',
          reason:
              'Nach der Wiederherstellung müssen bestehende Chats lesbar '
              'bleiben - die Sitzung und die Identität müssen zusammen '
              'passen.',
        );
        // Und der Dienst kann antworten.
        final antwort = await a.encryptMessage('partner-1', 'Alles gut');
        expect(await gegenueber.entschluessle(antwort), 'Alles gut');
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test('nach der Wiederherstellung sind neue Chats wieder möglich '
        '(Signaturprüfung mit dem alten Schlüssel)', () async {
      final a = await dienst('ich');
      final identitaetA = a.identityKeyPublicBase64;
      final blob = await a.createEncryptedBackup(passwort);

      // ZERSTÖRUNG: frische Installation mit einer ANDEREN Identität.
      await leereInstallation();
      final frisch = await dienst('ich');
      await frisch.restoreFromBackup(blob!, passwort);

      // DER BEWEIS: ein NEUES Gegenüber baut eine Sitzung aus dem
      // Bundle des wiederhergestellten Dienstes. Das verifiziert die
      // Signatur des Signed-PreKeys mit dem wiederhergestellten
      // Identitätsschlüssel - bei einem falschen Schlüssel scheitert
      // genau das.
      final neuerPartner = _Teilnehmer('partner-2');
      await neuerPartner.init();
      await neuerPartner.verbindeMit(frisch);
      final hallo = await neuerPartner.verschluessle(frisch, 'Hallo!');
      expect(await frisch.decryptMessage('partner-2', hallo), 'Hallo!');
      final antwort = await frisch.encryptMessage('partner-2', 'Hallo zurück');
      expect(await neuerPartner.entschluessle(antwort), 'Hallo zurück');
      expect(frisch.identityKeyPublicBase64, identitaetA);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test(
      'ein falsches Passwort weist ab und lässt die Identität stehen',
      () async {
        final a = await dienst('ich');
        final blob = await a.createEncryptedBackup(passwort);
        await leereInstallation();
        final ziel = await dienst('ich');
        final identitaetVorher = ziel.identityKeyPublicBase64;

        await expectLater(
          ziel.restoreFromBackup(blob!, 'TEST_falsches_passwort'),
          throwsA(isA<InvalidBackupException>()),
          reason: 'Ein falsches Passwort muss am Auth-Tag scheitern.',
        );
        expect(
          ziel.identityKeyPublicBase64,
          identitaetVorher,
          reason:
              'Nach einem abgewiesenen Einspielen darf die Identität nicht '
              'halb überschrieben sein.',
        );
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      'ein gekürzter Backup-Code wird abgewiesen - ohne halben Zustand',
      () async {
        final a = await dienst('ich');
        final identitaetA = a.identityKeyPublicBase64;
        final blob = (await a.createEncryptedBackup(passwort))!;
        final gekuerzt = blob.substring(0, blob.length ~/ 2);

        // Fall 1: laufender Dienst - die Identität bleibt unangetastet.
        await expectLater(
          a.restoreFromBackup(gekuerzt, passwort),
          throwsA(anyOf(isA<FormatException>(), isA<InvalidBackupException>())),
          reason:
              'Ein kaputter Code muss kontrolliert abgewiesen werden - '
              'klar erkennbar, nicht still.',
        );
        expect(
          a.identityKeyPublicBase64,
          identitaetA,
          reason: 'Ein abgewiesener Code darf nichts verändern.',
        );

        // Fall 2: nie gestarteter Dienst - es bleibt KEIN halber Zustand
        // zurück (nicht "halb bereit").
        await leereInstallation();
        final ziel = EncryptionService();
        await expectLater(
          ziel.restoreFromBackup(gekuerzt, passwort),
          throwsA(anyOf(isA<FormatException>(), isA<InvalidBackupException>())),
        );
        expect(
          ziel.bereit,
          isFalse,
          reason:
              'Nach einem abgewiesenen Code darf kein halber Zustand '
              'zurückbleiben.',
        );
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test('das Wiederherstellen mit einer ANDEREN Identität überschreibt '
        'diese messbar', () async {
      // IDENTITÄT A: das Backup.
      final gegenueber = _Teilnehmer('partner-1');
      await gegenueber.init();
      final a = await dienst('ich');
      final identitaetA = a.identityKeyPublicBase64;
      final fingerprintA = a.fingerprintSafetyNumber(
        'partner-1',
        gegenueber.identitaetB64,
      );
      final blob = await a.createEncryptedBackup(passwort);

      // IDENTITÄT B: eine laufende, FREMDE Identität auf dem Gerät -
      // frische Boxen, sonst würde der Dienst die Identität A laden.
      await leereInstallation();
      final b = await dienst('ich');
      final identitaetB = b.identityKeyPublicBase64;
      final fingerprintB = b.fingerprintSafetyNumber(
        'partner-1',
        gegenueber.identitaetB64,
      );
      expect(identitaetB, isNot(identitaetA));
      expect(fingerprintB, isNot(fingerprintA));

      await b.restoreFromBackup(blob!, passwort);

      // DIE GLEICHEITS-MESSUNG: nicht "kein Fehler", sondern
      // zeichengleich der alte Schlüssel - und sicher nicht mehr der
      // fremde.
      expect(
        b.identityKeyPublicBase64,
        identitaetA,
        reason: 'Die wiederhergestellte Identität muss A sein.',
      );
      expect(
        b.identityKeyPublicBase64,
        isNot(identitaetB),
        reason: 'Die fremde Identität B muss ersetzt worden sein.',
      );
      expect(
        b.fingerprintSafetyNumber('partner-1', gegenueber.identitaetB64),
        fingerprintA,
      );
      expect(
        b.fingerprintSafetyNumber('partner-1', gegenueber.identitaetB64),
        isNot(fingerprintB),
      );
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('Zusammenspiel: Datenimport und E2E-Wiederherstellung', () {
    test(
      'beide Wege zusammen stören sich nicht (beide Reihenfolgen)',
      () async {
        final a = await dienst('ich');
        final identitaetA = a.identityKeyPublicBase64;
        final blob = (await a.createEncryptedBackup(passwort))!;
        final profilJson = <String, dynamic>{
          'id': 'import-1',
          'name': 'Importiert',
          'bio': 'Aus der Export-Datei',
          'photos': <String>['/bilder/eins.jpg'],
          'mood': 'happy',
        };

        // REIHENFOLGE 1: zuerst der Datenimport, dann das E2E-Backup.
        await leereInstallation();
        final speicher1 = _RamSpeicher();
        final sicher1 = _RamSicher();
        final profil1 = ProfileNotifier(speicher1, sicher1);
        await profil1.setProfile(UserProfile.fromJson(profilJson));
        final e2e1 = await dienst('ich');
        await e2e1.restoreFromBackup(blob, passwort);

        expect(
          e2e1.identityKeyPublicBase64,
          identitaetA,
          reason: 'Der Datenimport darf die E2E-Identität nicht anfassen.',
        );
        expect(profil1.state.name, 'Importiert');
        expect(profil1.state.bio, 'Aus der Export-Datei');
        expect(profil1.state.photos, <String>['/bilder/eins.jpg']);

        // REIHENFOLGE 2: zuerst das E2E-Backup, dann der Datenimport.
        await leereInstallation();
        final e2e2 = await dienst('ich');
        await e2e2.restoreFromBackup(blob, passwort);
        final speicher2 = _RamSpeicher();
        final sicher2 = _RamSicher();
        final profil2 = ProfileNotifier(speicher2, sicher2);
        await profil2.setProfile(UserProfile.fromJson(profilJson));

        expect(
          e2e2.identityKeyPublicBase64,
          identitaetA,
          reason:
              'Der Datenimport darf die wiederhergestellte Identität '
              'nicht überschreiben.',
        );
        expect(profil2.state.toJson(), profil1.state.toJson());
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });
}
