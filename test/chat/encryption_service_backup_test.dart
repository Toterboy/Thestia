// Der Weg vom Identitäts-Key zum verschlüsselten Backup und zurück.
//
// ANLASS (30.11.2026): Die Coverage-Messung zeigte für
// lib/services/chat/encryption_service.dart 48 offene Zeilen. Der
// Rueckweg (`restoreFromBackup`) war überhaupt nicht getestet - und
// obwohl er Text aus einer externen Quelle (eingegebenes Backup) liest,
// nutzte er rohe Casts statt der defensiven JSON-Leser.
//
// DER WEG: Jeder Test beginnt mit einer frischen Installation (die
// Hive-Boxen werden geleert). So ist der alte Identity-Key wirklich
// weg, und die Wiederherstellung muss ihn aus dem Backup holen.
//
// WAS HIER GEPRÜFT WIRD:
//   * das Backup enthält die Identität und die Registrierungsnummer,
//   * ohne initialisierten Dienst gibt es kein Backup,
//   * die Wiederherstellung stellt denselben Identity-Key her,
//   * ein falsches Passwort lässt die vorhandene Identität unberührt,
//   * ein Backup mit falschen Feldtypen wird kontrolliert abgelehnt
//     (kein TypeError, keine halb geschriebene Identität).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:thestia/models/signal/signal_key_models.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/storage/backup_crypto.dart';

import '../support/plugin_mocks.dart';

void main() {
  const passwort = 'TEST_backup_passwort_2026';

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Die Boxen sind AES-256-verschlüsselt - der Keystore muss ersetzt sein.
    mockKeystore();
    final verzeichnis = await Directory.systemTemp.createTemp('thestia_backup');
    Hive.init(verzeichnis.path);
    Hive.registerAdapter(SignalIdentityKeyPairAdapterAdapter());
    Hive.registerAdapter(SignalPreKeyRecordAdapterAdapter());
    Hive.registerAdapter(SignalSignedPreKeyRecordAdapterAdapter());
    Hive.registerAdapter(SignalSessionRecordAdapterAdapter());
    Hive.registerAdapter(SignalSenderKeyRecordAdapterAdapter());
    Hive.registerAdapter(EncryptedMessageAdapterAdapter());
    Hive.registerAdapter(SignalIdentityKeyStoreAdapterAdapter());
  });

  tearDownAll(() async {
    await Hive.close();
  });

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
      'secure_hive_meta',
    ]) {
      await Hive.deleteBoxFromDisk(name);
    }
  }

  /// Ein Dienst auf einer frischen Installation.
  Future<EncryptionService> frisch() async {
    await leereInstallation();
    final dienst = EncryptionService();
    await dienst.initialize();
    return dienst;
  }

  Future<Map<String, dynamic>> klartext(String blob) async =>
      jsonDecode(await BackupCrypto.decrypt(blob, passwort))
          as Map<String, dynamic>;

  group('Das verschluesselte Backup', () {
    test('enthaelt Identitaet und Registrierungsnummer', () async {
      final dienst = await frisch();
      final blob = await dienst.createEncryptedBackup(passwort);

      expect(blob, isNotNull);
      final inhalt = await klartext(blob!);
      expect(
        inhalt['identity'],
        isA<String>(),
        reason: 'Ohne Identitaet ist das Backup wertlos.',
      );
      expect(
        base64Decode(inhalt['identity'] as String),
        isNotEmpty,
        reason: 'Die Identitaet muss ein serialisiertes Schluesselpaar sein.',
      );
      expect(
        inhalt['registrationId'],
        await dienst.exportPreKeyBundle().then((b) => b['registrationId']),
        reason:
            'Die Registrierungsnummer gehoert zur Identitaet - weicht sie '
            'ab, baut die Gegenseite keine Session mehr auf.',
      );
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('vor der Initialisierung gibt es kein Backup', () async {
      // Kein initialize(): die Boxen und damit der Key fehlen.
      final blob = await EncryptionService().createEncryptedBackup(passwort);
      expect(blob, isNull);
    });

    test(
      'die Wiederherstellung bringt denselben Identity-Key zurueck',
      () async {
        final original = await frisch();
        final key = original.identityKeyPublicBase64;
        final blob = await original.createEncryptedBackup(passwort);

        final wiederhergestellt = await frisch();
        expect(
          wiederhergestellt.identityKeyPublicBase64,
          isNot(key),
          reason:
              'Die frische Installation muss wirklich einen neuen Key haben.',
        );

        await wiederhergestellt.restoreFromBackup(blob!, passwort);

        expect(
          wiederhergestellt.identityKeyPublicBase64,
          key,
          reason:
              'Nach dem Restore muss DERSELBE Key da sein - sonst sind alle '
              'bestehenden Kontakte nicht mehr lesbar.',
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'die Wiederherstellung funktioniert auch ohne vorherige Initialisierung',
      () async {
        final original = await frisch();
        final key = original.identityKeyPublicBase64;
        final blob = await original.createEncryptedBackup(passwort);

        await leereInstallation();
        final dienst = EncryptionService();
        await dienst.restoreFromBackup(blob!, passwort);

        expect(dienst.bereit, isTrue);
        expect(dienst.identityKeyPublicBase64, key);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'ein falsches Passwort laesst die vorhandene Identitaet stehen',
      () async {
        final original = await frisch();
        final blob = await original.createEncryptedBackup(passwort);
        final wiederhergestellt = await frisch();
        final keyVorher = wiederhergestellt.identityKeyPublicBase64;

        await expectLater(
          wiederhergestellt.restoreFromBackup(blob!, 'TEST_falsches_passwort'),
          throwsA(isA<Exception>()),
          reason: 'Ein Auth-Tag-Mismatch darf nie still durchgehen.',
        );
        expect(
          wiederhergestellt.identityKeyPublicBase64,
          keyVorher,
          reason:
              'Nach einem fehlgeschlagenen Restore darf die Identitaet nicht '
              'halb überschrieben sein.',
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'ein Backup mit falschen Feldtypen wird kontrolliert abgelehnt',
      () async {
        final dienst = await frisch();
        final keyVorher = dienst.identityKeyPublicBase64;
        // Gültig verschlüsselt, aber der Inhalt ist fremd: so etwas kann
        // z. B. eine ältere App-Version oder eine fremde Datei liefern.
        final kaputt = await BackupCrypto.encrypt(
          jsonEncode(<String, dynamic>{
            'identity': 4711,
            'registrationId': 'keine Zahl',
          }),
          passwort,
        );

        await expectLater(
          dienst.restoreFromBackup(kaputt, passwort),
          throwsA(isA<FormatException>()),
          reason:
              'Falsche Feldtypen muessen als Formatfehler kommen - kein '
              'TypeError, der irgendwo mittendrin die Identitaet halb '
              'überschreibt.',
        );
        expect(
          dienst.identityKeyPublicBase64,
          keyVorher,
          reason: 'Ein abgelehntes Backup darf nichts verändern.',
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test('ein Backup ohne gueltige Identitaet wird abgelehnt', () async {
      final dienst = await frisch();
      final keyVorher = dienst.identityKeyPublicBase64;
      final leer = await BackupCrypto.encrypt(
        jsonEncode(<String, dynamic>{'registrationId': 42}),
        passwort,
      );

      await expectLater(
        dienst.restoreFromBackup(leer, passwort),
        throwsA(isA<FormatException>()),
      );
      expect(dienst.identityKeyPublicBase64, keyVorher);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('ein ungueltiger Backup-Code wird abgelehnt', () async {
      final dienst = await frisch();
      await expectLater(
        dienst.restoreFromBackup('###kein base64###', passwort),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
