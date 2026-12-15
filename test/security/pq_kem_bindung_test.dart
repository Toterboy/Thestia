// Die Bindung des ML-KEM-Schlüssels an die Identität (PQXDH-Prinzip).
//
// DER BEFUND (Audit 15.12.2026): Der pqKemKey reiste bisher ungebunden
// durch den Server - weder die Signatur des Signed-PreKey noch die
// Sicherheitsnummer deckten ihn ab. Ein kompromittierter Server konnte
// ihn still austauschen: die innere Signal-Schicht blieb sicher, die
// PQ-Ebene war aber nicht identitätsgebunden.
//
// DIE LÖSUNG: Der Identity-Key signiert den KEM-Öffentlichen
// (signaturNachricht in pq_schicht.dart), und die PQ-Ebene startet NUR
// bei gültiger Signatur. Genau das prüfen diese Tests:
//   * das Bundle trägt eine gültige Signatur über den KEM-Schlüssel,
//   * die Signatur ist domänentrennt (gilt NUR mit dem Präfix),
//   * ein GETAUSCHTER KEM-Schlüssel startet die PQ-Ebene NICHT,
//   * eine FEHLENDE Signatur startet die PQ-Ebene NICHT (alter Client),
//   * eine FREMDE Signatur startet die PQ-Ebene NICHT,
//   * in allen Ablehnungsfällen läuft der klassische Chat weiter.
//
// ANMERKUNG: Diese Tests laufen als NORMALE Tests - Hive braucht echte
// Datei-Arbeit (wie in encryption_service_session_test.dart).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

import 'package:thestia/models/signal/signal_key_models.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/pq_schicht.dart';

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
    temp = await Directory.systemTemp.createTemp('thestia_pq_bind');
    Hive.init(temp.path);
  });

  tearDown(() async {
    await Hive.close();
    if (temp.existsSync()) {
      await temp.delete(recursive: true);
    }
  });

  /// Baut einen fertigen Dienst.
  Future<EncryptionService> dienst(String userId) async {
    final service = EncryptionService();
    service.localUserId = userId;
    await service.initialize();
    return service;
  }

  /// Baut die Session zu einem Bundle (mit den PQ-Feldern).
  Future<void> baueSession(
    EncryptionService service,
    Map<String, dynamic> bundle,
    String peerId, {
    bool mitSig = true,
  }) async {
    await service.buildSession(
      peerId,
      bundle['identityKeyPublic'] as String,
      bundle['preKeyPublic'] as String,
      bundle['preKeyId'] as int,
      bundle['signedPreKeyPublic'] as String,
      bundle['signedPreKeyId'] as int,
      bundle['signedPreKeySignature'] as String,
      bundle['registrationId'] as int,
      recipientPqKemKeyB64: bundle['pqKemKey'] as String?,
      recipientPqKemSigB64: mitSig ? bundle['pqKemSig'] as String? : null,
    );
  }

  group('Die Bindung des KEM-Schlüssels an die Identität', () {
    test(
      'das Bundle trägt eine gültige Signatur über den KEM-Schlüssel',
      () async {
        final service = await dienst('ich');

        final bundle = await service.exportPreKeyBundle();

        final kem = base64Decode(bundle['pqKemKey'] as String);
        final sig = base64Decode(bundle['pqKemSig'] as String);
        expect(
          kem.length,
          PqSchicht.kemOeffentlichBytes,
          reason: 'ML-KEM-768: der Öffentliche ist 1184 Byte.',
        );
        expect(
          sig.length,
          64,
          reason: 'XEdDSA-Signatur über Curve25519: 64 Byte.',
        );

        final identitaet = IdentityKey.fromBytes(
          base64Decode(bundle['identityKeyPublic'] as String),
          0,
        );
        expect(
          Curve.verifySignature(
            identitaet.publicKey,
            PqSchicht.signaturNachricht(kem),
            sig,
          ),
          isTrue,
          reason:
              'Die Signatur muss mit dem Identity-Key des BUNDLES '
              'prüfbar sein - das ist die ganze Bindung.',
        );
      },
    );

    test('die Signatur ist domänentrennt (nur mit Präfix gültig)', () async {
      final service = await dienst('ich');

      final bundle = await service.exportPreKeyBundle();

      final kem = base64Decode(bundle['pqKemKey'] as String);
      final sig = base64Decode(bundle['pqKemSig'] as String);
      final identitaet = IdentityKey.fromBytes(
        base64Decode(bundle['identityKeyPublic'] as String),
        0,
      );
      expect(
        Curve.verifySignature(identitaet.publicKey, kem, sig),
        isFalse,
        reason:
            'Ohne das Präfix darf die Signatur NICHT bestehen - sonst '
            'wäre sie mit der des klassischen Signed-PreKey verwechselbar.',
      );
    });

    test('eine gültige Signatur startet die PQ-Ebene', () async {
      final service = await dienst('ich');
      final bundle = await service.exportPreKeyBundle();

      final empfaenger = await dienst('ich');
      await baueSession(empfaenger, bundle, 'peer');

      expect(
        empfaenger.pqAktiv('peer'),
        isTrue,
        reason:
            'Mit gültiger Signatur startet die PQ-Ebene - die Nachrichten '
            'laufen über ZWEI Verschlüsselungen.',
      );
    });

    test('ein GETAUSCHTER KEM-Schlüssel startet die PQ-Ebene nicht', () async {
      final service = await dienst('ich');
      final bundle = await service.exportPreKeyBundle();

      // Der Angreifer (z. B. der Server) tauscht den Öffentlichen aus -
      // die Signatur des ECHTEN Schlüssels bleibt dabei stehen.
      final original = base64Decode(bundle['pqKemKey'] as String);
      final getauscht = original.reversed.toList();
      bundle['pqKemKey'] = base64Encode(getauscht);

      final empfaenger = await dienst('ich');
      await baueSession(empfaenger, bundle, 'peer');

      expect(
        empfaenger.pqAktiv('peer'),
        isFalse,
        reason:
            'Der getauschte Schlüssel hat keine gültige Signatur - die '
            'PQ-Ebene darf NICHT starten (fail-closed).',
      );
      expect(
        await empfaenger.hasSession('peer'),
        isTrue,
        reason:
            'Der klassische Chat bleibt funktionsfähig - abgesichert ist '
            'er weiterhin über Signal.',
      );
    });

    test('eine FEHLENDE Signatur startet die PQ-Ebene nicht', () async {
      final service = await dienst('ich');
      final bundle = await service.exportPreKeyBundle();

      // Alter Client (Build 80): pqKemKey ohne pqKemSig.
      final empfaenger = await dienst('ich');
      await baueSession(empfaenger, bundle, 'peer', mitSig: false);

      expect(
        empfaenger.pqAktiv('peer'),
        isFalse,
        reason:
            'Ohne Signatur ist der Schlüssel nicht an die Identität '
            'gebunden - die PQ-Ebene startet bewusst nicht.',
      );
    });

    test('eine FREMDE Signatur startet die PQ-Ebene nicht', () async {
      final service = await dienst('ich');
      final bundle = await service.exportPreKeyBundle();

      // Jemand signiert den Schlüssel mit einem ANDEREN Schlüsselpaar.
      final fremd = Curve.generateKeyPair();
      final kem = base64Decode(bundle['pqKemKey'] as String);
      bundle['pqKemSig'] = base64Encode(
        Curve.calculateSignature(
          fremd.privateKey,
          PqSchicht.signaturNachricht(kem),
        ),
      );

      final empfaenger = await dienst('ich');
      await baueSession(empfaenger, bundle, 'peer');

      expect(
        empfaenger.pqAktiv('peer'),
        isFalse,
        reason:
            'Nur der Identity-Key des BUNDLES darf signieren - eine '
            'fremde Signatur ist kein Beweis.',
      );
    });

    test('eine KAPUTTE Signatur stürzt nicht ab, sie lehnt ab', () async {
      final service = await dienst('ich');
      final bundle = await service.exportPreKeyBundle();
      bundle['pqKemSig'] = 'kaputt-kein-base64!!';

      final empfaenger = await dienst('ich');
      await baueSession(empfaenger, bundle, 'peer');

      expect(empfaenger.pqAktiv('peer'), isFalse);
      expect(
        await empfaenger.hasSession('peer'),
        isTrue,
        reason: 'Auch hier läuft der klassische Chat weiter.',
      );
    });
  });
}
