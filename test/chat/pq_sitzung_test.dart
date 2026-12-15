// Die Verwaltung der Post-Quanten-Ebene (Audit 15.12.2026).
//
// WAS HIER GEPRÜFT WIRD:
//   * die Runde Alice <-> Bob: Kapseln, verpacken, öffnen,
//   * die KEM-Chiffre reist nur mit der ERSTEN Nachricht,
//   * ohne PQ-Eintrag bleibt alles klassisch (rückwärtskompatibel),
//   * gleichzeitige Sitzungseröffnung BEIDER Seiten funktioniert
//     (die GCM-Authentifizierung findet die passende Wurzel),
//   * eine Hülle ohne zugehörige Wurzel wird verworfen,
//   * das Löschen räumt die Ebene auf.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

import 'package:thestia/services/chat/pq_schicht.dart';
import 'package:thestia/services/chat/pq_sitzung.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('thesia_pq');
    Hive.init(temp.path);
  });

  tearDown(() async {
    await Hive.close();
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  /// Zwei Parteien mit eigenen Boxen.
  Future<(PqSitzung, PqSitzung)> zweiParteien() async {
    final a = PqSitzung(await Hive.openBox<String>('pq_a'));
    final b = PqSitzung(await Hive.openBox<String>('pq_b'));
    return (a, b);
  }

  /// Eine Test-Chiffre (so groß wie eine Signal-Chiffre darf sie nicht
  /// sein müssen - hier reicht irgendetwas Unterscheidbares).
  Uint8List nachricht(int fuellung) =>
      Uint8List.fromList(List<int>.filled(48, fuellung));

  group('Die Runde Alice <-> Bob', () {
    test('verpacken und öffnen roundtript', () async {
      final (alice, bob) = await zweiParteien();

      // Bob veröffentlicht seinen ML-KEM-Öffentlichen (wie im Bundle).
      final bobsKem = await bob.eigenerKem();
      await alice.sessionStarten('bob', base64Encode(bobsKem.oeffentlich));

      // Alice verpackt die erste Nachricht (mit KEM-Chiffre).
      final roh = nachricht(1);
      final verpackt = await alice.verpacken('bob', _AlsChiffre(roh));
      expect(verpackt, isNotNull, reason: 'Es gibt eine PQ-Ebene.');
      expect(
        PqSchicht.istHuelle(verpackt!.serialize()),
        isTrue,
        reason: 'Auf dem Draht liegt die Hülle.',
      );
      final erste = PqSchicht.zerlege(verpackt.serialize());
      expect(
        erste.kemCt,
        isNotNull,
        reason: 'Die ERSTE Nachricht trägt die KEM-Chiffre.',
      );

      // Bob öffnet - und hat danach dieselbe Wurzel.
      expect(await bob.oeffnen('alice', verpackt.serialize()), roh);

      // Die ZWEITE Nachricht reist ohne KEM-Chiffre (sie ist zu groß,
      // um sie mitzuschleppen, wenn die Wurzel einmal steht).
      final verpackt2 = await alice.verpacken('bob', _AlsChiffre(nachricht(2)));
      final zweite = PqSchicht.zerlege(verpackt2!.serialize());
      expect(zweite.kemCt, isNull);
      expect(await bob.oeffnen('alice', verpackt2.serialize()), nachricht(2));
    });

    test('ohne PQ-Eintrag bleibt alles klassisch', () async {
      final (alice, _) = await zweiParteien();

      final verpackt = await alice.verpacken('bob', _AlsChiffre(nachricht(3)));
      expect(
        verpackt,
        isNull,
        reason:
            'Ohne Wurzel wird nicht verpackt - alte Clients '
            'bekommen unveränderte Chiffren.',
      );

      // Und klassische Bytes gehen unverändert durch.
      final box = await Hive.openBox<String>('pq_c');
      final dritte = PqSitzung(box);
      expect(await dritte.oeffnen('x', nachricht(4)), nachricht(4));
    });

    test('gleichzeitige Eröffnung beider Seiten funktioniert', () async {
      // Beide schicken gleichzeitig ein Bundle und eröffnen eine
      // Sitzung - im Signal-Stack möglich, und beide haben RECHT.
      final (alice, bob) = await zweiParteien();
      final aKem = await alice.eigenerKem();
      final bKem = await bob.eigenerKem();
      await alice.sessionStarten('bob', base64Encode(bKem.oeffentlich));
      await bob.sessionStarten('alice', base64Encode(aKem.oeffentlich));

      // Alice -> Bob: ihre KEM-Chiffre reist mit, Bob leitet ihre
      // Wurzel ab (neben seiner eigenen).
      final vonAlice = await alice.verpacken('bob', _AlsChiffre(nachricht(5)));
      expect(await bob.oeffnen('alice', vonAlice!.serialize()), nachricht(5));

      // Bob -> Alice: beide teilen jetzt die Wurzel aus Alices
      // Kapselung - Bob verpackt darüber, Alice öffnet. Ob Bob seine
      // EIGENE KEM-Chiffre noch mitschickt, hängt von der Reihenfolge
      // ab (erste Nachricht einer Wurzel trägt sie) - wichtig ist die
      // Runde selbst.
      final vonBob = await bob.verpacken('alice', _AlsChiffre(nachricht(6)));
      expect(await alice.oeffnen('bob', vonBob!.serialize()), nachricht(6));
    });

    test('eine Hülle ohne zugehörige Wurzel wird verworfen', () async {
      final (alice, bob) = await zweiParteien();
      final bobsKem = await bob.eigenerKem();
      await alice.sessionStarten('bob', base64Encode(bobsKem.oeffentlich));
      await alice.verpacken('bob', _AlsChiffre(nachricht(7)));
      final zweite = await alice.verpacken('bob', _AlsChiffre(nachricht(8)));

      // Eine dritte Partei OHNE Wurzel zu Alice bekommt Alices zweite
      // Nachricht (ohne KEM-Chiffre) - und darf sie nicht öffnen. Die
      // GCM-Schicht darf nicht einfach umgangen werden.
      final box = await Hive.openBox<String>('pq_d');
      final mallory = PqSitzung(box);
      await expectLater(
        mallory.oeffnen('alice', zweite!.serialize()),
        throwsA(isA<PqSchichtFehler>()),
      );
    });

    test('das Löschen räumt die Ebene auf', () async {
      final (alice, bob) = await zweiParteien();
      final bobsKem = await bob.eigenerKem();
      await alice.sessionStarten('bob', base64Encode(bobsKem.oeffentlich));
      expect(
        await alice.verpacken('bob', _AlsChiffre(nachricht(9))),
        isNotNull,
      );

      await alice.loeschen('bob');
      expect(
        await alice.verpacken('bob', _AlsChiffre(nachricht(10))),
        isNull,
        reason: 'Nach dem Löschen läuft alles klassisch weiter.',
      );
    });
  });

  group('Das Rekey (PQ-Ratchet)', () {
    test('nach vielen Nachrichten wechselt die Wurzel', () async {
      final alice = PqSitzung(await Hive.openBox<String>('pq_a'), rekeyNach: 3);
      final bob = PqSitzung(await Hive.openBox<String>('pq_b'));
      final bobsKem = await bob.eigenerKem();
      await alice.sessionStarten('bob', base64Encode(bobsKem.oeffentlich));

      // Drei Nachrichten auf der ersten Wurzel - die KEM-Chiffre reist
      // nur mit der ersten.
      final erste = await alice.verpacken('bob', _AlsChiffre(nachricht(1)));
      final zweite = await alice.verpacken('bob', _AlsChiffre(nachricht(2)));
      final dritte = await alice.verpacken('bob', _AlsChiffre(nachricht(3)));
      expect(PqSchicht.zerlege(zweite!.serialize()).kemCt, isNull);
      expect(PqSchicht.zerlege(dritte!.serialize()).kemCt, isNull);

      // Die vierte stößt das Rekey an: neue Wurzel, KEM-Chiffre wieder
      // dabei.
      final vierte = await alice.verpacken('bob', _AlsChiffre(nachricht(4)));
      expect(
        PqSchicht.zerlege(vierte!.serialize()).kemCt,
        isNotNull,
        reason: 'Nach rekeyNach Nachrichten wird neu eingekapselt.',
      );

      // Bob folgt durchgehend - alle vier Nachrichten sind zu öffnen.
      for (final huelle in [erste, zweite, dritte, vierte]) {
        expect(await bob.oeffnen('alice', huelle!.serialize()), isNotNull);
      }
    });

    test('eine SPÄTE Nachricht der alten Wurzel geht nicht verloren', () async {
      final alice = PqSitzung(await Hive.openBox<String>('pq_a'), rekeyNach: 2);
      final bob = PqSitzung(await Hive.openBox<String>('pq_b'));
      final bobsKem = await bob.eigenerKem();
      await alice.sessionStarten('bob', base64Encode(bobsKem.oeffentlich));

      // Bob ist offline: er sieht nur die erste Nachricht (alte Wurzel).
      final a1 = await alice.verpacken('bob', _AlsChiffre(nachricht(1)));
      await bob.oeffnen('alice', a1!.serialize());
      await alice.verpacken('bob', _AlsChiffre(nachricht(2)));
      final a3 = await alice.verpacken('bob', _AlsChiffre(nachricht(3)));
      expect(
        PqSchicht.zerlege(a3!.serialize()).kemCt,
        isNotNull,
        reason: 'Das Rekey ist schon gelaufen, bevor Bob es sieht.',
      );

      // Bob antwortet weiter unter seiner ALTEN Wurzel - das darf
      // keine Fehler produzieren und muss bei Alice aufgehen.
      final b1 = await bob.verpacken('alice', _AlsChiffre(nachricht(20)));
      final geoeffnet = await alice.oeffnen('bob', b1!.serialize());
      expect(
        geoeffnet,
        nachricht(20),
        reason:
            'Die alte Wurzel bleibt bis zum bewiesenen Wechsel nutzbar - '
            'genau das ist der Unterschied zu einem naiven Ratchet.',
      );
    });

    test('die Runde läuft über mehrere Rekeys durch', () async {
      final alice = PqSitzung(await Hive.openBox<String>('pq_a'), rekeyNach: 2);
      final bob = PqSitzung(await Hive.openBox<String>('pq_b'));
      final bobsKem = await bob.eigenerKem();
      await alice.sessionStarten('bob', base64Encode(bobsKem.oeffentlich));

      for (var i = 0; i < 6; i++) {
        final a = await alice.verpacken('bob', _AlsChiffre(nachricht(i)));
        expect(await bob.oeffnen('alice', a!.serialize()), nachricht(i));

        final b = await bob.verpacken('alice', _AlsChiffre(nachricht(100 + i)));
        expect(await alice.oeffnen('bob', b!.serialize()), nachricht(100 + i));
      }
    });
  });
}

/// Eine Signal-Chiffre zum Testen (das Interface ist winzig).
class _AlsChiffre extends CiphertextMessage {
  _AlsChiffre(this.bytes);

  final Uint8List bytes;

  @override
  Uint8List serialize() => bytes;

  @override
  int getType() => CiphertextMessage.whisperType;
}
