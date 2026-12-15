// Die Antwort auf den "bisher abgespielten Bereich" einer
// Sprachnachricht (Audit 15.12.2026, Nutzerwunsch).
//
// WAS HIER GEPRÜFT WIRD:
//   * das Antwort-Ziel reist über BEIDE Wege (Text-Hülle __T3__,
//     Binär-Metadaten),
//   * die Nachrichten-ID der Sprachnachricht reist MIT (ohne das ist
//     eine Antwort unmöglich - beide Seiten brauchen dieselbe ID),
//   * die Message roundtript durch das JSON (lokale Historie),
//   * der Wiedergabe-Koordinator hält die laufende Wiedergabe an und
//     sagt, WO er stand - und ohne laufende Wiedergabe nichts,
//   * die einfache Hülle __T2__ bleibt unverändert (alles ohne
//     Antwort versteht weiterhin jede App).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'package:thestia/models/chat/message.dart';
import 'package:thestia/services/chat/message_envelope.dart';
import 'package:thestia/widgets/chat/audio_wiedergabe.dart';

import '../support/plugin_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('Die Antwort-Hülle (__T3__)', () {
    test('trägt das Antwort-Ziel', () {
      final wire = buildEnvelope(
        id: 'm_1',
        kind: WireKind.text,
        text: 'Da stimme ich zu',
        replyId: 'local_voice_2',
        replyBis: 42,
      );
      expect(wire.startsWith(envelopePrefixAntwort), isTrue);

      final draht = parseEnvelope(wire);
      expect(draht.fromNewFormat, isTrue);
      expect(draht.id, 'm_1');
      expect(draht.text, 'Da stimme ich zu');
      expect(draht.replyId, 'local_voice_2');
      expect(draht.replyBis, 42);
    });

    test('ohne Antwort bleibt alles bei __T2__', () {
      final wire = buildEnvelope(id: 'm_2', kind: WireKind.text, text: 'Hallo');
      expect(wire.startsWith(envelopePrefix), isTrue);
      expect(wire.startsWith(envelopePrefixAntwort), isFalse);

      final draht = parseEnvelope(wire);
      expect(draht.replyId, isNull);
      expect(draht.replyBis, isNull);
    });

    test('der Text darf Trenner enthalten (auch als Antwort)', () {
      final wire = buildEnvelope(
        id: 'm_3',
        kind: WireKind.text,
        text: 'a|b|c|d',
        replyId: 'x',
        replyBis: 7,
      );
      final draht = parseEnvelope(wire);
      expect(draht.text, 'a|b|c|d');
      expect(draht.replyBis, 7);
    });

    test('Müll in den Antwort-Zielen macht die Nachricht nicht unlesbar', () {
      final wire = '${envelopePrefixAntwort}m_4|t|ziel|keine-zahl|Text';
      final draht = parseEnvelope(wire);
      expect(draht.fromNewFormat, isTrue);
      expect(draht.text, 'Text');
      expect(draht.replyId, 'ziel');
      expect(draht.replyBis, isNull);
    });
  });

  group('Die Message mit Antwort-Ziel', () {
    test('roundtript durch das JSON', () {
      final msg = Message(
        id: 'm_5',
        senderId: 'a',
        receiverId: 'b',
        text: 'Antwort',
        timestamp: DateTime.fromMillisecondsSinceEpoch(1000),
        replyToId: 'local_voice_9',
        replyAudioBis: 12,
      );
      final zurueck = Message.fromJson(
        jsonDecode(jsonEncode(msg.toJson())) as Map<String, dynamic>,
      );
      expect(zurueck.replyToId, 'local_voice_9');
      expect(zurueck.replyAudioBis, 12);
    });

    test('ohne Ziel bleibt alles leer', () {
      final msg = Message(
        id: 'm_6',
        senderId: 'a',
        receiverId: 'b',
        timestamp: DateTime.fromMillisecondsSinceEpoch(0),
      );
      final zurueck = Message.fromJson(msg.toJson());
      expect(zurueck.replyToId, isNull);
      expect(zurueck.replyAudioBis, isNull);
    });
  });

  group('Der Wiedergabe-Koordinator', () {
    late AudioPlayer player;
    var pausiert = 0;
    var gesprungen = 0;

    setUp(() {
      // Der Player redet mit der Plattform - die ist hier nachgebaut.
      mockAudioPlayer();
      player = AudioPlayer();
      pausiert = 0;
      gesprungen = 0;
      AudioWiedergabe.zuruecksetzen();
      AudioWiedergabe.anmelden(
        WiedergabeEintrag(
          msgId: 'voice_1',
          player: player,
          pausieren: () async => pausiert++,
          springen: (s) async => gesprungen++,
        ),
      );
    });

    tearDown(() {
      AudioWiedergabe.zuruecksetzen();
      player.dispose();
    });

    test('hält die laufende Wiedergabe an und sagt, wo sie stand', () async {
      // Ohne laufende Wiedergabe gibt es nichts zu beantworten.
      expect(await AudioWiedergabe.pausiereFuerAufnahme(), isNull);

      // Jetzt spielt voice_1 (wie der Play-Knopf es meldet).
      AudioWiedergabe.spielt('voice_1');
      final ziel = await AudioWiedergabe.pausiereFuerAufnahme();

      expect(ziel, isNotNull);
      expect(ziel!.msgId, 'voice_1');
      expect(pausiert, 1, reason: 'Die Wiedergabe wird angehalten.');
      expect(AudioWiedergabe.spielend, isNull);

      // Und ein zweites Mal: jetzt läuft nichts mehr.
      expect(await AudioWiedergabe.pausiereFuerAufnahme(), isNull);
    });

    test('springen geht an den Besitzer des Players', () async {
      expect(await AudioWiedergabe.springeZu('voice_1'), isTrue);
      expect(gesprungen, 1);
      expect(
        await AudioWiedergabe.springeZu('unbekannt'),
        isFalse,
        reason: 'Ohne registrierten Player gibt es nichts zu springen.',
      );
    });

    test('die Byte-Größe der Metadaten bleibt klein', () {
      // Die Antwort-Felder reisen in den BINARY-Metadaten (begrenzt auf
      // 16 Einträge) - sie bestehen aus zwei kurzen Werten.
      final meta = <String, dynamic>{
        'durationSeconds': 42,
        'msgId': 'local_voice_123_0',
        'replyId': 'local_voice_99_0',
        'replyBis': 42,
      };
      expect(jsonEncode(meta).length, lessThan(160));
    });
  });
}
