// Das Versand-Budget der Chat-Bilder und Sprachnachrichten.
//
// ANLASS (03.12.2026, Betreiber-Liste Punkt 4: "Bilder in Chats laden
// nicht richtig"): Die Gegenseite verwirft jede E2E-Hülle über 512 KB -
// ein 2048-px-Foto liegt locker darüber, der Empfänger verwarf es
// STILL. DIE LÖSUNG: große Nachrichten werden geteilt
// (nachrichtenteilung.dart) - die 512-KB-Grenze gilt nur noch pro
// Rahmen. DIE NACHLAGE DES BETREIBERS am selben Tag: "Sprachnachrichten,
// Nachrichten und Bilder sollen nicht limitiert werden (zumindest nicht
// so schnell - viel später)." DESHALB ist die einzige verbliebene
// Nachrichten-Grenze [maxChatNachrichtBytes] (20 MB).
//
// WAS HIER GEPRÜFT WIRD:
//   * die Schätzung EINES Rahmens ist konservativ und die Umkehrung
//     passt (das ist der Baustein der Teilung),
//   * die weite Nachrichten-Grenze (20 MB) und die Sprach-Minuten-Rechnung,
//   * ein passendes Bild kommt unverändert zurück (kein zweites
//     Re-Encodieren),
//   * erst jenseits der 20 MB wird verkleinert - und dann sicher,
//   * eine unmögliche Grenze liefert null statt eines stillen Verlusts,
//   * beide Sendewege (Bild, Sprache) hängen am Budget.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:thestia/services/chat/signal_envelope.dart';
import 'package:thestia/utils/chat/exif_stripper.dart';

/// Ein schlecht komprimierbares JPEG (Rauschen) - die Härtefall-Größe.
Uint8List rausBild(int breite, int hoehe, {int qualitaet = 95}) {
  final zufall = Random(7);
  final bild = img.Image(width: breite, height: hoehe);
  for (var y = 0; y < hoehe; y++) {
    for (var x = 0; x < breite; x++) {
      bild.setPixelRgba(
        x,
        y,
        zufall.nextInt(256),
        zufall.nextInt(256),
        zufall.nextInt(256),
        255,
      );
    }
  }
  return Uint8List.fromList(img.encodeJpg(bild, quality: qualitaet));
}

void main() {
  group('Die Schätzung der E2E-Hülle', () {
    test('wächst mit den Bytes und schätzt konservativ', () {
      // base64-Faktor 4/3 plus Überkopf: deutlich über den Rohdaten.
      expect(schatzeChatHuelleBytes(1000), greaterThan(1300));
      expect(
        schatzeChatHuelleBytes(300 * 1024),
        inInclusiveRange(400 * 1024, 420 * 1024),
        reason: '300 KB Bild werden durch base64 zu rund 410 KB Hülle.',
      );
      // Monoton: mehr Bytes heißt nie eine kleinere Schätzung.
      expect(
        schatzeChatHuelleBytes(200 * 1024),
        lessThan(schatzeChatHuelleBytes(201 * 1024)),
      );
    });

    test('die Grenze der Gegenseite wird exakt gespiegelt', () {
      // Knapp drunter passt es, knapp darüber nicht mehr.
      expect(passtInChatBudget(300 * 1024), isTrue);
      expect(passtInChatBudget(500 * 1024), isFalse);
      // Der Umkehrwert passt sicher ...
      final grenzwert = maxRohbytesFuerChatHuelle(maxSignalEnvelopeBytes);
      expect(grenzwert, greaterThan(0));
      expect(passtInChatBudget(grenzwert), isTrue);
      // ... und 64 Byte darüber ist die Hülle garantiert zu groß
      // (16 Byte Sicherheitsrand der Umkehrung).
      expect(
        schatzeChatHuelleBytes(grenzwert + 64),
        greaterThanOrEqualTo(maxSignalEnvelopeBytes),
      );
      // DIE TEILUNG startet weit vor der Rahmen-Grenze: jeder Rahmen
      // bleibt unter der Hälfte der Hülle (maxChunkRohbytes) - mit
      // Spielraum für Metadaten.
      expect(maxChunkRohbytes, lessThan(grenzwert));
      expect(passtInChatBudget(maxChunkRohbytes), isTrue);
      // Die NACHRICHTEN-Grenze liegt viel weiter weg (Betreiber:
      // "viel später"): 20 MB, rund 40 Minuten Sprache bei 64 kbit/s.
      expect(maxChatNachrichtBytes, 20 * 1024 * 1024);
      expect(maxChatNachrichtBytes, greaterThan(maxSignalEnvelopeBytes));
      expect(
        maxChatNachrichtBytes ~/ 8000 ~/ 60 ~/ 10 * 10,
        inInclusiveRange(30, 60),
      );
    });
  });

  group('Das Zwingen in das Budget', () {
    test('ein passendes Bild kommt unverändert zurück', () async {
      final klein = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 8, height: 8), quality: 80),
      );

      final raus = await passeBildInChatBudget(klein);

      expect(
        identical(raus, klein),
        isTrue,
        reason:
            'Der Normalfall darf weder neu codiert noch verkleinert '
            'werden - das wäre Akku- und Zeitverschwendung.',
      );
    });

    test('jenseits der Grenze wird verkleinert und passt danach', () async {
      final gross = rausBild(300, 200);
      // Die Hälfte der Rohgröße als Grenze: sicher zu groß. (In der
      // Wirklichkeit greift erst jenseits der 20 MB - hier wird die
      // Grenze klein gestellt, damit der Weg überhaupt durchlaufen wird.)
      final grenze = gross.length ~/ 2;
      expect(gross.length, greaterThan(grenze));

      final raus = await passeBildInChatBudget(gross, maxRohbytes: grenze);

      expect(raus, isNotNull, reason: 'Das Bild muss irgendwie passbar sein.');
      expect(raus!.length, lessThan(gross.length));
      expect(
        raus.length,
        lessThanOrEqualTo(grenze),
        reason: 'Danach passt es GARANTIERT unter die Nachrichten-Grenze.',
      );
      // Und es ist noch ein echtes Bild (JPEG-Signatur).
      expect(raus[0], 0xFF);
      expect(raus[1], 0xD8);
    });

    test('eine unmögliche Grenze liefert null statt eines Verlusts', () async {
      final klein = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 8, height: 8), quality: 80),
      );

      final raus = await passeBildInChatBudget(klein, maxRohbytes: 10);

      expect(
        raus,
        isNull,
        reason:
            'Ohne Chance besser gar nichts senden - der Aufrufer meldet '
            'es, statt ein Bild rauszulassen, das verworfen würde.',
      );
    });

    test('leere oder unmögliche Bytes kommen nicht in das Isolat', () async {
      expect(await passeBildInChatBudget(Uint8List(0)), isNull);
    });
  });

  group('Die Verkabelung im Chat', () {
    test('Bilder werden VOR dem Senden in das Budget gezwungen', () {
      final quelle = File('lib/screens/chat/parts/chatbilder.dart')
          .readAsStringSync();

      expect(
        quelle,
        contains('passeBildInChatBudget('),
        reason: 'Ohne den Aufruf bleibt der Fehler vom 03.12.2026 bestehen.',
      );
      // DER DIENST-HECK: ohne P2P war das Bild still verloren.
      expect(quelle, contains('P2P-Dienst nicht bereit'));
      // Die Reihenfolge: Budget ZUERST, dann senden.
      expect(
        quelle.indexOf('passeBildInChatBudget('),
        lessThan(quelle.indexOf('sendBinary(')),
        reason: 'Gesendet werden darf nur, was in die Hülle passt.',
      );
    });

    test('Sprachnachrichten hängen an der weiten Nachrichten-Grenze', () {
      final quelle = File('lib/screens/chat/parts/chatsprache.dart')
          .readAsStringSync();

      // Die frühe 512-KB-Kappung ist WEG (Betreiber: "nicht so schnell
      // limitiert") - übrig bleibt die 20-MB-Grenze der Nachricht.
      expect(quelle, contains('maxChatNachrichtBytes'));
      expect(
        quelle,
        isNot(contains('passtInChatBudget(')),
        reason:
            'Die Rahmen-Grenze darf die Sprachnachricht nicht mehr '
            'abwürgen - die Teilung übernimmt das.',
      );
      expect(
        quelle,
        contains('chat.voiceTooLong'),
        reason:
            'Erst jenseits der 20 MB gibt es eine Meldung - still '
            'verwerfen ist der Fehler, den es nicht mehr gibt.',
      );
      // ERST prüfen, DANN senden (der erste Treffer für sendBinary
      // steht im Kommentar - deshalb der volle Aufruf).
      //
      // BEFUND 20.12.2026: Der Versand wirft ohne P2P-Dienst jetzt in
      // den Fehler-Dialog (`p2p = _p2p`-Guard, "P2P-Dienst nicht
      // bereit") statt die Nachricht still zu verlieren - der Anker
      // heißt deshalb jetzt `await p2p.sendBinary(`. Der Prüfgehalt
      // bleibt: die Grenze wird VOR dem Senden geprüft.
      expect(quelle, contains('P2P-Dienst nicht bereit'));
      expect(
        quelle.indexOf('maxChatNachrichtBytes'),
        lessThan(quelle.indexOf('await p2p.sendBinary(')),
      );
    });

    test('beide Sprachen kennen den Hinweis zur Sprachnachricht', () {
      final quelle = File('lib/l10n/strings/chat.dart').readAsStringSync();
      expect(quelle, contains("'chat.voiceTooLong'"));
      // Einmal deutsch, einmal englisch.
      expect(
        RegExp("'chat.voiceTooLong'").allMatches(quelle).length,
        2,
        reason: 'Beide Sprachen brauchen den Text.',
      );
    });
  });
}
