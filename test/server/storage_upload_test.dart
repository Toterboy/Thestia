// Regressionstest für Security-Audit Teil 3, M-14 (Storage-MIME).
//
// BEFUND: Der avatars-Bucket vergleicht nur den vom CLIENT DEKLARIERTEN
// MIME-Type - ein gepatchter Client konnte beliebige Bytes als
// "image/jpeg" (Einspruchs-Bild) oder "audio/mp4" (Vorstellungs-Audio)
// ablegen. Nur bei Rohtext-Uploads kann der Server die Wahrheit prüfen
// (Avatar/Fotos sind verschlüsselte Blobs ohne Typbehauptung).
//
// DIE LÖSUNG (dreiteilig, deshalb drei Gruppen):
//   1. Die Edge Function `storage-upload` prüft die Magic Bytes und
//      leitet den Typ aus den BYTES ab.
//   2. Die Rohtext-Uploads des Clients laufen durch diese Funktion.
//   3. Die Migration 244 sperrt die Rohtext-Pfade für direkte
//      Client-Writes - an der Funktion führt kein Weg vorbei.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('storage-upload: der Server prüft den Inhalt', () {
    late String funktion;

    setUpAll(() {
      funktion = File('supabase/functions/storage-upload/index.ts')
          .readAsStringSync();
    });

    test('der Typ kommt aus den Magic Bytes, nicht aus der Behauptung', () {
      expect(funktion.contains('erkennBildtyp'), isTrue);
      expect(
        funktion.contains('istMp4'),
        isTrue,
        reason: 'Auch das Audio braucht einen Magic-Byte-Check (ftyp).',
      );
      expect(
        funktion.contains('"Inhalt entspricht nicht dem Dateityp"'),
        isTrue,
        reason: 'Was nicht zum Pfad passt, wird abgewiesen.',
      );
    });

    test('nur der eigene Ordner, nur die beiden Rohtext-Pfade', () {
      expect(funktion.contains('PFAD'), isTrue);
      expect(funktion.contains('appeals/'), isTrue);
      expect(funktion.contains('intro.m4a'), isTrue);
      expect(
        funktion.contains('pfad.startsWith'),
        isTrue,
        reason: 'Der Pfad muss in den Ordner des ANGEMELDETEN Nutzers.',
      );
    });

    test('Rate-Limit und Quota sind da', () {
      expect(funktion.contains('consume_rate_limit'), isTrue);
      expect(funktion.contains('MAX_OBJEKTE_PRO_ORDNER'), isTrue);
    });
  });

  group('der Client nutzt die prüfende Funktion', () {
    late String service;

    setUpAll(() {
      service = File('lib/services/server/supabase_storage_service.dart')
          .readAsStringSync();
    });

    test('Einspruchs-Bild und Intro-Audio gehen über storage-upload', () {
      expect(service.contains("'storage-upload'"), isTrue);
      expect(service.contains('_ladeRohdateiHoch'), isTrue);
    });

    test('die verschlüsselten Pfade bleiben direkte Uploads', () {
      // Avatar/Fotos sind AES-Blobs OHNE Typbehauptung - für sie ist
      // keine Inhaltsprüfung möglich und nötig.
      expect(service.contains('enc.cipher'), isTrue);
    });
  });

  group('Migration 244: die Rohtext-Pfade sind gesperrt', () {
    late String migration;

    setUpAll(() {
      migration = File('supabase/migrations/244_storage_raw_uploads_guard.sql')
          .readAsStringSync();
    });

    test(
      'direkte Client-Writes treffen nur noch die verschlüsselten Pfade',
      () {
        expect(
          migration.contains("name = auth.uid()::text || '/avatar.jpg'"),
          isTrue,
        );
        expect(
          migration.contains("name LIKE auth.uid()::text || '/photos/%'"),
          isTrue,
        );
        expect(migration.contains('FOR INSERT'), isTrue);
        expect(
          migration.contains('FOR UPDATE'),
          isTrue,
          reason:
              'Auch ein upsert auf einem Rohtext-Pfad darf nicht über die '
              'Update-Schiene hereinschlüpfen.',
        );
      },
    );
  });
}
