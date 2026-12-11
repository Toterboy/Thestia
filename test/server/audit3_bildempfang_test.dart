// Regressionstest für Security-Audit Teil 3 (Datei-/Bild-Uploads).
//
// BEFUNDE, die hier festgehalten werden:
//
//   [MEDIUM] M-1: Der Chat-Empfang behandelte jedes Nicht-Audio als
//            image/jpeg ohne jede Prüfung, und die Vollbild-Ansicht
//            dekodierte ohne Auflösungsgrenze. Ein gematchter Partner
//            konnte die App mit einem Riesenbild abschießen
//            (Decompression-Bombe).
//   [MEDIUM] M-2: Nur der SENDER registrierte den Bild-Hash für die
//            spätere Meldung. Ein gepatchter Client ließ die
//            Registrierung weg - sein missbräuchliches Bild war damit
//            nicht mehr melden (report-image wies die Meldung ab).
//            Zusätzlich fand die Nachweissuche das Bild in beiden
//            Richtungen: der Absender konnte sein eigenes Bild "zurück"
//            an den Empfänger melden (Rahmung).
//
// Der Test ist statisch: er liest die betroffenen Dateien wie sie sind.
// Die Lücken waren Empfangs-/Serverpfade, die sich erst mit einem
// gepatchten Client ausnutzen lassen - statisch bleibt das Beweisbar.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Chat-Empfang: Bilder werden geprüft und gesäubert', () {
    late String chatp2p;

    setUpAll(() {
      chatp2p = File('lib/screens/chat/parts/chatp2p.dart').readAsStringSync();
    });

    test('der Empfang säubert jedes Bild vor der Anzeige', () {
      expect(
        chatp2p.contains('stripImageMetadata'),
        isTrue,
        reason:
            'Ohne Säuberung entscheidet der Absender über Magic Bytes, '
            'Pixelbudget und EXIF - eine Decompression-Bombe läuft durch.',
      );
    });

    test('der Empfang registriert den Bild-Hash mit', () {
      expect(
        chatp2p.contains('register_received_chat_image_hash'),
        isTrue,
        reason:
            'Ohne Empfänger-Registrierung macht ein gepatchter Sender '
            'sein Bild unmeldbar (report-image verlangt den Nachweis).',
      );
    });

    test('die Vollbild-Ansicht dekodiert nie ungedeckelt', () {
      final chatimage = File(
        'lib/screens/chat/parts/chatimage.dart',
      ).readAsStringSync();
      final cacheWidthZeile = chatimage
          .split('\n')
          .firstWhere(
            (zeile) => zeile.contains('cacheWidth'),
            orElse: () => '',
          );
      expect(
        cacheWidthZeile.isNotEmpty,
        isTrue,
        reason: 'cacheWidth muss gesetzt sein.',
      );
      expect(
        cacheWidthZeile.contains('null'),
        isFalse,
        reason:
            'cacheWidth null dekodiert die volle Auflösung - der '
            'Anzeige-Pfad braucht ein festes Deckel.',
      );
    });
  });

  group('report-image: der Nachweis braucht die richtige Richtung', () {
    late String quelle;

    setUpAll(() {
      quelle = File(
        'supabase/functions/report-image/index.ts',
      ).readAsStringSync();
    });

    test('der Gemeldete muss der Absender des Bildes sein', () {
      expect(
        quelle.contains('.eq("sender_id", reportedUserId)'),
        isTrue,
        reason:
            'Sonst meldet der Absender sein eigenes Bild "zurück" an den '
            'Empfänger und rahmt ihn.',
      );
      expect(
        quelle.contains('and(sender_id.eq.'),
        isFalse,
        reason: 'Die alte Paar-Suche ohne Richtung muss weg sein.',
      );
    });
  });

  group('Migration 240: Empfänger-Registrierung', () {
    late String migration;

    setUpAll(() {
      migration = File(
        'supabase/migrations/240_received_image_hash.sql',
      ).readAsStringSync();
    });

    test('die Funktion ist da und für Clients ausführbar', () {
      expect(migration.contains('register_received_chat_image_hash'), isTrue);
      expect(
        migration.contains('TO authenticated'),
        isTrue,
        reason: 'Der Empfang läuft im Client - ohne Grant keine Registrierung.',
      );
    });

    test('sie speichert die echte Richtung und nur den Hash', () {
      expect(
        migration.contains('VALUES (p_sender_id, auth.uid()'),
        isTrue,
        reason:
            'sender_id muss der Absender des Bildes sein, nicht der '
            'Registrierende - sonst zählt der Nachweis nichts.',
      );
    });
  });
}
