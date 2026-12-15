// Die Verschlüsselung - Schlüssel-Leben, Sitzungen, Backup.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/chat/encryption_service.dart 319 offene Zeilen. Getestet
// waren einzelne Fragmente (Bundle, Trust) - nicht aber der
// vollständige Nachrichtenaustausch, die persistente Wiederherstellung
// der Schlüssel nach einem Neustart, die Rotation der Signed-PreKeys,
// die Backup-Wege und die Fehlerpfade.
//
// DER GRUND: "Ende-zu-Ende-verschlüsselt" ist das Sicherheits-
// versprechen der App. Es zählt aber nur, wenn die Schlüssel das Gerät
// überleben (Neustart!), die Rotation alte Sitzungen nicht kaputt macht
// und ein wiederhergestelltes Backup wirklich dieselbe Identität ist.
// Sonst brechen Nachrichten still - oder eine fremde Identität wird
// still akzeptiert.
//
// DER WEG: Hive in einem Temp-Ordner, der Schlüssel im Keystore-Ersatz
// (test/support/plugin_mocks.dart). Die Gegenseite ist ein echter
// Signal-Protokoll-Teilnehmer im Arbeitsspeicher (Muster aus
// test/chat/signal_first_message_test.dart) - so werden echte
// Nachrichten in beiden Richtungen und BEIDEN Nachrichtentypen
// ausgetauscht.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Keystore scheitert der Start sichtbar (keine Funkstille),
//   * Identität, PreKeys und Signed-PreKeys überleben einen Neustart,
//   * Altbestand aus der Meta-Migration wird umgezogen,
//   * kaputte PreKey-/SignedPreKey-Einträge werden ersetzt, alte
//     SignedPreKeys rotieren, bleiben aber lesbar,
//   * aufeinanderfolgende Bundles liefern verschiedene Einmal-Schlüssel,
//   * echter Nachrichtenaustausch (PreKey- UND Sitzungsnachricht,
//     Text und Binär),
//   * ein untergeschobener Identity-Key wird abgewiesen (Safety-Number),
//   * die Vertrauens-Schalter greifen tatsächlich in encryptMessage,
//   * Backup erstellen, wiederherstellen, kaputte Backups abweisen,
//   * clearAllData und dispose räumen sauber ab.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

import 'package:thestia/models/signal/signal_key_models.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/storage/backup_crypto.dart';
import 'package:thestia/services/storage/secure_hive.dart';

import '../support/plugin_mocks.dart';

/// Ein Signal-Protokoll-Teilnehmer im Arbeitsspeicher - die Gegenseite.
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

  /// Verschlüsselt (Text oder Binär) an den Dienst.
  Future<CiphertextMessage> verschluessle(
    EncryptionService ziel,
    Uint8List daten,
  ) {
    final cipher = SessionCipher.fromStore(
      store,
      const SignalProtocolAddress('ich', 1),
    );
    return cipher.encrypt(daten);
  }

  /// Entschlüsselt eine Nachricht des Dienstes.
  Future<Uint8List> entschluessle(CiphertextMessage nachricht) {
    final cipher = SessionCipher.fromStore(
      store,
      const SignalProtocolAddress('ich', 1),
    );
    if (nachricht is PreKeySignalMessage) return cipher.decrypt(nachricht);
    return cipher.decryptFromSignal(nachricht as SignalMessage);
  }
}

/// Ein Nachrichtentyp, den der Dienst nicht kennt (Fremddaten).
class _FremderTyp implements CiphertextMessage {
  @override
  Uint8List serialize() => Uint8List.fromList(const <int>[1, 2, 3]);

  @override
  int getType() => 99;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;

  setUpAll(() async {
    Hive.registerAdapter(SignalIdentityKeyPairAdapterAdapter());
    Hive.registerAdapter(SignalPreKeyRecordAdapterAdapter());
    Hive.registerAdapter(SignalSignedPreKeyRecordAdapterAdapter());
    Hive.registerAdapter(SignalSessionRecordAdapterAdapter());
    Hive.registerAdapter(SignalSenderKeyRecordAdapterAdapter());
    Hive.registerAdapter(EncryptedMessageAdapterAdapter());
    Hive.registerAdapter(SignalIdentityKeyStoreAdapterAdapter());
  });

  setUp(() async {
    mockKeystore();
    temp = await Directory.systemTemp.createTemp('thesia_verschluesselung');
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

  /// Baut die Sitzung mit einem Bundle (die Gegenseite).
  Future<void> baueSession(
    EncryptionService service,
    PreKeyBundle bundle,
  ) async {
    await service.buildSession(
      'partner-1',
      base64Encode(bundle.getIdentityKey().serialize()),
      base64Encode(bundle.getPreKey()!.serialize()),
      bundle.getPreKeyId()!,
      base64Encode(bundle.getSignedPreKey()!.serialize()),
      bundle.getSignedPreKeyId(),
      base64Encode(bundle.getSignedPreKeySignature()!),
      bundle.getRegistrationId(),
    );
  }

  group('Der Start', () {
    test('ohne Keystore scheitert der Start sichtbar', () async {
      // DER WEG: Der Keystore-Ersatz wird abgehängt. Das Öffnen der
      // Boxen muss dann SOFORT fehlschlagen - nicht ewig hängen.
      unmockPlugins();
      final service = EncryptionService();

      await expectLater(service.initialize(), throwsA(anything));
      await expectLater(service.initialized, throwsA(anything));
      expect(
        service.bereit,
        isFalse,
        reason: 'Ohne Boxen ist der Dienst nicht benutzbar.',
      );
    });

    test('ein zweiter Start wirft, lässt den Dienst aber intakt', () async {
      final service = await dienst();
      final identitaet = service.identityKeyPublicBase64;

      await expectLater(service.initialize(), throwsA(anything));

      expect(
        service.identityKeyPublicBase64,
        identitaet,
        reason: 'Der Fehlschlag darf die vorhandene Identität nicht antasten.',
      );
      expect(service.bereit, isTrue);
    });

    test('bereit meldet den Zustand', () async {
      final service = EncryptionService();

      expect(service.bereit, isFalse, reason: 'Noch sind keine Boxen offen.');

      await service.initialize();

      expect(service.bereit, isTrue);
    });

    test('die Schlüssel werden einmalig erzeugt', () async {
      final service = await dienst();

      expect(service.identityKeyPair, isNotNull);
      expect(
        base64Decode(service.identityKeyPublicBase64),
        hasLength(33),
        reason: 'Der öffentliche Identity-Key ist ein Curve25519-Punkt.',
      );
      expect(
        await service.availablePreKeyCount,
        100,
        reason: 'Der Vorrat an Einmal-Schlüsseln muss voll sein.',
      );
      expect(await service.getCurrentSignedPreKey(), isNotNull);
      expect(service.initialized, completes);
    });

    test(
      'die Einmal-Schlüssel kommen aus dem Cursor, nicht immer derselbe',
      () async {
        final service = await dienst();

        final erste = await service.getUnusedPreKey();
        final zweite = await service.getUnusedPreKey();

        expect(erste, isNotNull);
        expect(
          zweite!.id,
          isNot(erste!.id),
          reason:
              'Aufeinanderfolgende Bundles müssen VERSCHIEDENE Einmal-'
              'Schlüssel tragen - sonst bekommt jeder denselben.',
        );
      },
    );
  });

  group('Der Neustart', () {
    test('Identität und PreKeys überleben', () async {
      final erste = await dienst();
      final identitaet = erste.identityKeyPublicBase64;
      final bundle = await erste.exportPreKeyBundle();
      final signedId = bundle['signedPreKeyId'];
      await erste.dispose();

      final zweite = await dienst();

      expect(
        zweite.identityKeyPublicBase64,
        identitaet,
        reason:
            'Nach dem Neustart muss DIESELBE Identität dastehen - sonst '
            'erkennen sich die Geräte nicht wieder.',
      );
      expect(await zweite.availablePreKeyCount, 100);
      // Die alten Signed-PreKeys bleiben lesbar (für Sitzungen, die sie
      // aus einem älteren Bundle kennen).
      final box = Hive.box<SignalSignedPreKeyRecordAdapter>(
        'signal_signed_prekeys',
      );
      expect(
        box.keys,
        contains('$signedId'),
        reason:
            'Der alte Signed-PreKey darf nicht verschwinden - sonst sind '
            'laufende Sitzungen unlesbar.',
      );
    });

    test('die alte Metadaten-Ablage wird umgezogen', () async {
      // DER WEG: Die Metadaten lagen früher in der Identitäts-Box.
      // Sie werden beim ersten Start in die eigene Box verschoben.
      final ersatz = generateIdentityKeyPair();
      final identitaetsBox = await SecureHive.instance
          .openBox<SignalIdentityKeyPairAdapter>('signal_identity');
      await identitaetsBox.put(
        'identity',
        SignalIdentityKeyPairAdapter(
          identityKeyPairJson: base64Encode(ersatz.serialize()),
        ),
      );
      await identitaetsBox.put(
        'registration_id',
        SignalIdentityKeyPairAdapter(identityKeyPairJson: '4242'),
      );
      await identitaetsBox.close();

      final service = await dienst();
      expect(service.bereit, isTrue);

      final meta = await SecureHive.instance.openBox<String>('signal_meta');
      expect(
        meta.get('registration_id'),
        '4242',
        reason: 'Der Altbestand darf beim Umzug nicht verloren gehen.',
      );
      final wieder = await SecureHive.instance
          .openBox<SignalIdentityKeyPairAdapter>('signal_identity');
      expect(wieder.get('registration_id'), isNull);
      // Die gespeicherte Identität bleibt - und ihre Registrierungsnummer.
      expect(
        service.identityKeyPublicBase64,
        base64Encode(ersatz.getPublicKey().serialize()),
      );
      expect(
        (await service.exportPreKeyBundle())['registrationId'],
        4242,
        reason: 'Die umgezogene Registrierungsnummer muss benutzt werden.',
      );
    });

    test('kaputte PreKeys werden neu erzeugt', () async {
      final box = await SecureHive.instance.openBox<SignalPreKeyRecordAdapter>(
        'signal_prekeys',
      );
      await box.put(
        '5',
        SignalPreKeyRecordAdapter(keyId: 5, keyPairJson: 'kaputt'),
      );
      await box.close();

      final service = await dienst();

      expect(
        await service.availablePreKeyCount,
        100,
        reason:
            'Ein beschädigter Eintrag darf den Vorrat nicht mindern - er '
            'wird neu erzeugt.',
      );
    });

    test(
      'der Restore erneuert den Signed-PreKey und behält den alten',
      () async {
        final service = await dienst('ich');
        final backup = (await service.createEncryptedBackup('geheim'))!;
        final altId = (await service.getCurrentSignedPreKey())!.id;

        // Der Restore läuft auf dem LAUFENDEN Dienst - genau der Fall der
        // App (der Knopf in den Einstellungen benutzt die offene Instanz).
        await service.restoreFromBackup(backup, 'geheim');

        final box = Hive.box<SignalSignedPreKeyRecordAdapter>(
          'signal_signed_prekeys',
        );
        expect(
          (await service.getCurrentSignedPreKey())!.id,
          isNot(altId),
          reason:
              'Beim Wiederherstellen der Schlüssel entsteht ein frischer '
              'Signed-PreKey (der alte gilt für neue Bundles nicht mehr).',
        );
        expect(
          box.keys,
          contains('$altId'),
          reason:
              'Der alte Schlüssel bleibt aber LESBAR - sonst wären '
              'laufende Sitzungen plötzlich unlesbar.',
        );
      },
    );

    test('ein abgelaufener Signed-PreKey wird ersetzt', () async {
      final service = await dienst('ich');
      final backup = (await service.createEncryptedBackup('geheim'))!;
      final altId = (await service.getCurrentSignedPreKey())!.id;
      // Der Eintrag wird auf "vor 91 Tagen" zurückdatiert.
      final box = Hive.box<SignalSignedPreKeyRecordAdapter>(
        'signal_signed_prekeys',
      );
      final alt = box.get('$altId')!;
      await box.put(
        '$altId',
        SignalSignedPreKeyRecordAdapter(
          keyId: alt.keyId,
          keyPairJson: alt.keyPairJson,
          signatureJson: alt.signatureJson,
          timestamp: DateTime.now()
              .subtract(const Duration(days: 91))
              .millisecondsSinceEpoch,
        ),
      );

      await service.restoreFromBackup(backup, 'geheim');

      expect(
        (await service.getCurrentSignedPreKey())!.id,
        altId + 1,
        reason:
            'Nach 90 Tagen rotiert der Schlüssel - der neue bekommt die '
            'nächste ID.',
      );
    });

    test('ein kaputter Signed-PreKey wird ersetzt', () async {
      final box = await SecureHive.instance
          .openBox<SignalSignedPreKeyRecordAdapter>('signal_signed_prekeys');
      await box.put(
        '1',
        SignalSignedPreKeyRecordAdapter(
          keyId: 1,
          keyPairJson: 'kaputt',
          signatureJson: 'kaputt',
          timestamp: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await box.close();
      final meta = await SecureHive.instance.openBox<String>('signal_meta');
      await meta.put('signed_prekey_active', '1');
      await meta.close();

      final service = await dienst();

      expect(
        (await service.getCurrentSignedPreKey())!.id,
        2,
        reason: 'Der beschädigte Schlüssel wird ersetzt, nicht behalten.',
      );
    });

    test('kaputte Alt-SignedPreKeys werden beim Start verworfen', () async {
      final erste = await dienst();
      await erste.dispose();
      final box = await SecureHive.instance
          .openBox<SignalSignedPreKeyRecordAdapter>('signal_signed_prekeys');
      await box.put(
        '99',
        SignalSignedPreKeyRecordAdapter(
          keyId: 99,
          keyPairJson: 'kaputt',
          signatureJson: 'kaputt',
          timestamp: 0,
        ),
      );
      await box.close();

      final zweite = await dienst();

      final wieder = await SecureHive.instance
          .openBox<SignalSignedPreKeyRecordAdapter>('signal_signed_prekeys');
      expect(
        wieder.get('99'),
        isNull,
        reason:
            'Alte SignedPreKeys werden für laufende Sitzungen gebraucht - '
            'beschädigte aber nicht.',
      );
      expect(zweite.bereit, isTrue);
    });
  });

  group('Das Bundle', () {
    test('trägt alle öffentlichen Schlüssel', () async {
      final service = await dienst();

      final bundle = await service.exportPreKeyBundle();

      expect(bundle['identityKeyPublic'], isNotNull);
      expect(bundle['preKeyPublic'], isNotNull);
      expect(bundle['signedPreKeyPublic'], isNotNull);
      expect(bundle['signedPreKeySignature'], isNotNull);
      expect(bundle['registrationId'], isA<int>());
    });

    test('liefert bei jedem Aufruf einen anderen Einmal-Schlüssel', () async {
      final service = await dienst();

      final erstes = await service.exportPreKeyBundle();
      final zweites = await service.exportPreKeyBundle();

      expect(
        zweites['preKeyId'],
        isNot(erstes['preKeyId']),
        reason:
            'Derselbe Einmal-Schlüssel an zwei Peers wäre ein Bruch des '
            'Signal-Protokolls.',
      );
    });
  });

  group('Die Sitzung', () {
    test('echter Austausch in beiden Nachrichtentypen', () async {
      final service = await dienst('ich');
      final partner = _Teilnehmer('partner-1');
      await partner.init();

      // 1) Die Gegenseite kennt das Bundle des Dienstes und meldet sich -
      //    ihre ERSTE Nachricht trägt den PreKey mit.
      await partner.verbindeMit(service);
      final erste = await partner.verschluessle(
        service,
        Uint8List.fromList(utf8.encode('Hallo')),
      );
      expect(
        erste.getType(),
        CiphertextMessage.prekeyType,
        reason: 'Die erste Nachricht muss den PreKey tragen.',
      );
      expect(
        await service.decryptMessage('partner-1', erste),
        'Hallo',
        reason:
            'Die PreKey-Nachricht muss OHNE eigene Sitzung lesbar sein - '
            'die Sitzung entsteht aus ihr.',
      );

      // 2) Die Antwort des Dienstes braucht keinen PreKey mehr.
      final antwort = await service.encryptMessage('partner-1', 'Antwort');
      expect(antwort.getType(), CiphertextMessage.whisperType);
      expect(utf8.decode(await partner.entschluessle(antwort)), 'Antwort');

      // 3) Und auch die Gegenseite sendet jetzt ohne PreKey.
      final dritte = await partner.verschluessle(
        service,
        Uint8List.fromList(utf8.encode('Dritte')),
      );
      expect(
        dritte.getType(),
        CiphertextMessage.whisperType,
        reason:
            'Nach der Antwort sind beide Seiten bestätigt - der PreKey '
            'darf nicht mehr mitschwingen.',
      );
      expect(await service.decryptMessage('partner-1', dritte), 'Dritte');

      expect(await service.hasSession('partner-1'), isTrue);
    });

    test('Binärdaten gehen in beide Richtungen', () async {
      final service = await dienst('ich');
      final partner = _Teilnehmer('partner-1');
      await partner.init();
      await partner.verbindeMit(service);
      final daten = Uint8List.fromList(<int>[7, 8, 9]);

      // Von der Gegenseite zum Dienst (PreKey-Nachricht) ...
      final prekeyPaket = await partner.verschluessle(service, daten);
      expect(await service.decryptBinary('partner-1', prekeyPaket), daten);

      // ... dann vom Dienst zur Gegenseite ...
      final verschluesselt = await service.encryptBinary('partner-1', daten);
      expect(
        await partner.entschluessle(verschluesselt),
        daten,
        reason: 'Bilder und Audio müssen unverändert ankommen.',
      );

      // ... und zurück als reine Sitzungsnachricht.
      final sitzungsPaket = await partner.verschluessle(service, daten);
      expect(sitzungsPaket.getType(), CiphertextMessage.whisperType);
      expect(await service.decryptBinary('partner-1', sitzungsPaket), daten);
    });

    test('ein fremder Nachrichtentyp wird abgewiesen', () async {
      final service = await dienst('ich');

      await expectLater(
        service.decryptMessage('partner-1', _FremderTyp()),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        service.decryptBinary('partner-1', _FremderTyp()),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('ein untergeschobener Identity-Key wird abgewiesen', () async {
      final service = await dienst('ich');
      final partner = _Teilnehmer('partner-1');
      await partner.init();
      await baueSession(service, partner.bundle());

      // Ein kompromittierter Server schiebt ein EIGENES, in sich
      // stimmiges Bundle unter - nur die Identität ist eine andere.
      final fremd = Curve.generateKeyPair();
      final fremdPreKey = Curve.generateKeyPair();
      final fremdSigned = Curve.generateKeyPair();
      final falsch = PreKeyBundle(
        31337,
        1,
        1,
        fremdPreKey.publicKey,
        1,
        fremdSigned.publicKey,
        Curve.calculateSignature(
          fremd.privateKey,
          fremdSigned.publicKey.serialize(),
        ),
        IdentityKey(fremd.publicKey),
      );

      await expectLater(
        baueSession(service, falsch),
        throwsA(
          predicate<StateError>(
            (e) => e.message.contains('peer_identity_changed'),
            'eine StateError mit "peer_identity_changed"',
          ),
        ),
      );

      // Nach explizitem Zurücksetzen (Safety-Nummer verglichen!) geht es.
      await service.resetPeerTrust('partner-1');
      await baueSession(service, falsch);
      expect(
        await service.hasSession('partner-1'),
        isTrue,
        reason:
            'Der neue Schlüssel wird jetzt bewusst akzeptiert (TOFU) - '
            'aber erst nach der Entscheidung des Nutzers.',
      );
    });
  });

  group('Die Safety-Nummern', () {
    test('sind stabil und hängen nicht von der Reihenfolge ab', () {
      final a = Curve.generateKeyPair().publicKey.serialize();
      final b = Curve.generateKeyPair().publicKey.serialize();

      final vorwaerts = EncryptionService.computeSafetyNumber(a, b);
      final rueckwaerts = EncryptionService.computeSafetyNumber(b, a);

      expect(vorwaerts, isNotEmpty);
      expect(
        vorwaerts,
        rueckwaerts,
        reason:
            'Beide Geräte müssen dieselbe Zahl sehen - sonst ist der '
            'Vergleich sinnlos.',
      );
    });

    test('der Signal-Standard-Fingerprint ist aus Ziffern', () async {
      final service = await dienst('ich');
      final partner = _Teilnehmer('partner-1');
      await partner.init();

      final zahl = service.fingerprintSafetyNumber(
        'partner-1',
        base64Encode(partner.identityKeyPair.getPublicKey().serialize()),
      );

      expect(zahl.replaceAll(' ', ''), matches(RegExp(r'^\d+$')));
    });

    test('ohne gespeicherte Identität gibt es keine Nummer', () async {
      final service = await dienst('ich');

      expect(service.safetyNumberFor('unbekannt'), isNull);
    });

    test('mit Vertrauen gibt es eine Nummer (Standard und Rückfall)', () async {
      final service = await dienst('ich');
      final partner = _Teilnehmer('partner-1');
      await partner.init();
      await baueSession(service, partner.bundle());

      // Mit bekannter eigener User-ID: der Signal-Standard.
      service.localUserId = 'ich';
      final standard = service.safetyNumberFor('partner-1');
      expect(standard, isNotNull);

      // Ohne User-ID: das Legacy-Schema.
      service.localUserId = null;
      final legacy = service.safetyNumberFor('partner-1');
      expect(legacy, isNotNull);
    });

    test('ein kaputter Trust-Eintrag fällt auf "keins" zurück', () async {
      final service = await dienst('ich');
      final box = Hive.box<String>('signal_peer_trust');
      await box.put('partner-kaputt', 'kein JSON');

      expect(service.safetyNumberFor('partner-kaputt'), isNull);
      expect(service.isPeerIdentityVerified('partner-kaputt'), isFalse);
      expect(service.safetyHintShown('partner-kaputt'), isFalse);
    });
  });

  group('Die Vertrauens-Schalter', () {
    test('der Sicherheits-Hinweis wird einmal gemerkt', () async {
      final service = await dienst('ich');
      final partner = _Teilnehmer('partner-1');
      await partner.init();
      await baueSession(service, partner.bundle());

      expect(service.safetyHintShown('partner-1'), isFalse);
      await service.markSafetyHintShown('partner-1');
      expect(
        service.safetyHintShown('partner-1'),
        isTrue,
        reason: 'Der Hinweis wird je Kontakt EINMAL gezeigt - gemerkt.',
      );

      // Ohne bekannten Kontakt ist der Aufruf ein No-Op.
      await service.markSafetyHintShown('unbekannt');
    });

    test('die erzwungene Verifikation blockiert das Senden', () async {
      final service = await dienst('ich');
      final partner = _Teilnehmer('partner-1');
      await partner.init();
      await baueSession(service, partner.bundle());

      await service.setRequiresPeerVerification('partner-1', true);
      expect(service.requiresPeerVerification('partner-1'), isTrue);
      expect(service.isPeerIdentityVerified('partner-1'), isFalse);

      // Solange nicht bestätigt: KEIN Senden.
      await expectLater(
        service.encryptMessage('partner-1', 'Hallo'),
        throwsA(
          predicate<StateError>(
            (e) => e.message.contains('peer_unverified'),
            'eine StateError mit "peer_unverified"',
          ),
        ),
      );

      // Nach der Bestätigung (Safety-Nummer verglichen) geht es.
      await service.setPeerIdentityVerified('partner-1', true);
      expect(service.isPeerIdentityVerified('partner-1'), isTrue);
      service.assertPeerUsable('partner-1');
      expect(
        (await service.encryptMessage('partner-1', 'Hallo')).getType(),
        CiphertextMessage.prekeyType,
      );

      // Die Erzwingung bleibt auch nach dem Widerruf bestehen.
      await service.setPeerIdentityVerified('partner-1', false);
      expect(service.requiresPeerVerification('partner-1'), isTrue);
    });

    test('Schalter ohne bekannten Kontakt ändern nichts', () async {
      final service = await dienst('ich');

      await service.setRequiresPeerVerification('unbekannt', true);
      await service.setPeerIdentityVerified('unbekannt', true);

      expect(service.requiresPeerVerification('unbekannt'), isFalse);
      expect(service.isPeerIdentityVerified('unbekannt'), isFalse);
      service.assertPeerUsable('unbekannt');
    });
  });

  group('Löschen und Backup', () {
    test('clearAllData leert alles', () async {
      final service = await dienst('ich');
      final partner = _Teilnehmer('partner-1');
      await partner.init();
      await baueSession(service, partner.bundle());

      await service.clearAllData();

      expect(
        Hive.box<String>('signal_peer_trust').isEmpty,
        isTrue,
        reason: 'Auch das gespeicherte Vertrauen muss weg.',
      );
      expect(
        await service.createEncryptedBackup('pw'),
        isNull,
        reason: 'Ohne Identität gibt es nichts zu sichern.',
      );
    });

    test('das Backup stellt die Identität wieder her', () async {
      final erste = await dienst('ich');
      final identitaet = erste.identityKeyPublicBase64;
      final backup = await erste.createEncryptedBackup('geheim');
      expect(backup, isNotNull);
      await erste.clearAllData();

      // Der zweite Dienst wurde noch nie gestartet - der Restore muss
      // ihn selbst hochziehen und die Identität einspielen.
      final zweite = EncryptionService();
      await zweite.restoreFromBackup(backup!, 'geheim');

      expect(
        zweite.identityKeyPublicBase64,
        identitaet,
        reason:
            'Nach der Wiederherstellung muss DASSELBE Schlüsselpaar '
            'dastehen - sonst ist der Account weg.',
      );
    });

    test('kaputte Backups werden abgewiesen', () async {
      final service = await dienst('ich');
      final identitaet = base64Encode(service.identityKeyPair.serialize());
      final ziel = EncryptionService();

      // Kein Objekt.
      await expectLater(
        ziel.restoreFromBackup(await BackupCrypto.encrypt('[]', 'pw'), 'pw'),
        throwsA(isA<FormatException>()),
      );
      // Keine Identität.
      await expectLater(
        ziel.restoreFromBackup(
          await BackupCrypto.encrypt(
            jsonEncode(<String, dynamic>{'identity': ''}),
            'pw',
          ),
          'pw',
        ),
        throwsA(isA<FormatException>()),
      );
      // Identität kein gültiges Schlüsselpaar.
      await expectLater(
        ziel.restoreFromBackup(
          await BackupCrypto.encrypt(
            jsonEncode(<String, dynamic>{'identity': '###'}),
            'pw',
          ),
          'pw',
        ),
        throwsA(isA<FormatException>()),
      );
      // Registrierungsnummer kaputt.
      await expectLater(
        ziel.restoreFromBackup(
          await BackupCrypto.encrypt(
            jsonEncode(<String, dynamic>{
              'identity': identitaet,
              'registrationId': 'x',
            }),
            'pw',
          ),
          'pw',
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        ziel.bereit,
        isFalse,
        reason:
            'Nach abgewiesenen Backups darf kein halber Zustand '
            'zurückbleiben.',
      );
    });
  });

  group('Das Abbauen', () {
    test('dispose ohne Start ist kein Fehler', () async {
      final service = EncryptionService();

      await service.dispose();

      // Kein Wurf - der Aufrufer bekommt nicht den Folgefehler.
      expect(service.bereit, isFalse);
    });

    test('der Provider liefert den Dienst und baut ihn ab', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final service = container.read(encryptionServiceProvider);
      expect(service, isA<EncryptionService>());

      // Die Initialisierung läuft im Hintergrund - auf sie warten, sonst
      // räumt das Abbauen unter einem laufenden Start auf.
      for (var i = 0; i < 100 && !service.bereit; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(
        service.bereit,
        isTrue,
        reason: 'Der Provider startet den Dienst eigenständig.',
      );

      container.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(
        service.bereit,
        isFalse,
        reason: 'Beim Abbauen werden die Boxen geschlossen.',
      );
    });

    test('ein Startfehler wird vom Provider verschluckt', () async {
      // DER WEG: Die Box ist als falscher Typ offen - das Öffnen muss
      // fehlschlagen. Der Provider darf daraus KEINEN ungefangenen
      // Fehler machen (im Release wäre das ein Crash).
      await Hive.openBox<String>('signal_identity');
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final service = container.read(encryptionServiceProvider);
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(
        service.bereit,
        isFalse,
        reason: 'Der Start ist fehlgeschlagen - der Dienst ist nicht bereit.',
      );
    });
  });
}
