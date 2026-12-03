// Das Versand-Budget der Chat-Bilder und Sprachnachrichten.
//
// ANLASS (03.12.2026, Betreiber-Liste Punkt 4: "Bilder in Chats laden
// nicht richtig"): Die Gegenseite verwirft jede E2E-Hülle über 512 KB
// (base64 des verschlüsselten Bildes + Überkopf + JSON). Ein
// 2048-px-Foto liegt locker darüber - der Empfänger verwarf es STILL,
// der Absender sah seine Vorschau. Aus der Nutzersicht: das Bild lädt
// beim Partner nicht.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Schätzung der Hülle ist konservativ und die Umkehrung passt,
//   * ein passendes Bild kommt unverändert zurück (kein zweites
//     Re-Encodieren),
//   * ein zu großes Bild wird verkleinert und passt DANACH sicher,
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
      // Die Sprachnachricht-Rechnung daraus: rund unter einer Minute
      // bei 64 kbit/s - genug für normale Sprachnachrichten.
      final sekunden = grenzwert * 8 ~/ 64000;
      expect(sekunden, inInclusiveRange(40, 55));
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

    test('ein zu großes Bild wird verkleinert und passt danach', () async {
      final gross = rausBild(300, 200);
      // Die Hälfte der eigenen Schätzung als Grenze: sicher zu groß.
      final grenze = schatzeChatHuelleBytes(gross.length) ~/ 2;
      expect(
        passtInChatBudget(gross.length, maxEnvelopeBytes: grenze),
        isFalse,
      );

      final raus = await passeBildInChatBudget(gross, maxEnvelopeBytes: grenze);

      expect(raus, isNotNull, reason: 'Das Bild muss irgendwie passbar sein.');
      expect(raus!.length, lessThan(gross.length));
      expect(
        passtInChatBudget(raus.length, maxEnvelopeBytes: grenze),
        isTrue,
        reason:
            'Danach passt es GARANTIERT - sonst würde die Gegenseite es '
            'weiterhin still verwerfen.',
      );
      // Und es ist noch ein echtes Bild (JPEG-Signatur).
      expect(raus[0], 0xFF);
      expect(raus[1], 0xD8);
    });

    test('eine unmögliche Grenze liefert null statt eines Verlusts', () async {
      final klein = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 8, height: 8), quality: 80),
      );

      final raus = await passeBildInChatBudget(klein, maxEnvelopeBytes: 400);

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
      final quelle = File(
        'lib/screens/chat/parts/chatbilder.dart',
      ).readAsStringSync();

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

    test('Sprachnachrichten prüfen dasselbe Budget', () {
      final quelle = File(
        'lib/screens/chat/parts/chatsprache.dart',
      ).readAsStringSync();

      expect(quelle, contains('passtInChatBudget('));
      expect(
        quelle,
        contains('chat.voiceTooLong'),
        reason:
            'Eine zu lange Sprachnachricht muss eine Meldung bekommen - '
            'still verwerfen ist der Fehler, den es nicht mehr gibt.',
      );
      // DER WECHSEL: erst prüfen, dann senden (der erste Treffer für
      // sendBinary steht im Kommentar oben - deshalb der volle Aufruf).
      expect(
        quelle.indexOf('passtInChatBudget('),
        lessThan(quelle.indexOf('await _p2p?.sendBinary(')),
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
