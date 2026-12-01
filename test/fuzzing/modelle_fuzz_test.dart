// Fuzzing der Modelle, die noch nicht durch den Fuzzer gingen.
//
// ANLASS (30.11.2026): Der Fuzzer (22.11.2026) deckte Profil,
// Funkenliste, Chat-Nachricht, Dating-Hour-Sitzung, Quiz und die
// Peer-Hülle ab - aber nicht die Modelle, die der Server später
// dazu lieferte: Treffpunkt-Absicht, Sync-Date, Jugendschutz-Status,
// Transit-Funken und die Dating-Hour-Planung. Genau diese kommen
// aber wie die anderen aus fremder Hand.
//
// DER ORACLE: Kein Parser darf werfen - egal, was der Server
// schickt. Jeder Test nennt den Seed und die Eingabe im Fehlerbericht.
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/models/dating_hour/dating_hour_models.dart';
import 'package:thestia/models/dating_hour/meet_intent.dart';
import 'package:thestia/models/dating_hour/sync_date.dart';
import 'package:thestia/models/transit/transit_models.dart';
import 'package:thestia/models/verification/guardian_status.dart';
import 'package:thestia/services/chat/relay_service.dart';

import 'fuzz_harness.dart';

void main() {
  /// Die Seeds der Läufe.
  ///
  /// WARUM MEHRERE: Der Seed bestimmt, welche Mutationen vorkommen.
  /// Mit einem einzigen Seed findet man oft nur eine der Fehlerklassen.
  const seeds = <int>[1, 7, 42, 1337, 20261122, 99991];

  /// Der Korpus: realistische Payloads, wie der Server sie schickt.
  final meetIntentSeed = <String, Object?>{
    'id': 42,
    'sessionId': 1001,
    'partnerId': 'a1b2c3d4-e5f6-7890-abcd-ef1234567890',
    'locationName': 'Café Central',
    'locationLat': 52.52,
    'locationLng': 13.405,
    'startsAt': '2026-11-28T18:00:00Z',
    'endsAt': '2026-11-28T21:00:00Z',
  };

  final syncDateSeed = <String, Object?>{
    'id': 7,
    'matchId': 3,
    'idee': 'kochDuell',
    'startsAt': '2026-11-28T20:00:00Z',
    'dauerMinuten': 90,
    'erinnerungGesendet': true,
  };

  final guardianSeed = <String, Object?>{
    'status': 'pending',
    'guardianEmail': 'eltern@example.org',
    'verifiedAt': null,
    'minorBirthYear': 2012,
  };

  final transitSparkSeed = <String, Object?>{
    'found': true,
    'peerId': 'b2c3d4e5-f6a7-8901-bcde-f12345678901',
    'sessionId': 55,
    'matchId': 9,
    'name': 'Mira',
  };

  final transitCandidateSeed = <String, Object?>{
    'description': 'Blauer Regenschirm',
    'proximity': 'nah',
    'ageRange': '25-30',
  };

  final preferencesSeed = <String, Object?>{
    'suchradiusKm': 25,
    'alterMin': 22,
    'alterMax': 35,
    'aktiv': true,
  };

  final eventSeed = <String, Object?>{
    'id': 3,
    'startsAt': '2026-11-28T20:00:00Z',
    'endsAt': '2026-11-28T22:00:00Z',
    'thema': 'Kochduell',
  };

  final relaySeed = <String, Object?>{
    'id': 12345,
    'senderId': 'c3d4e5f6-a7b8-9012-cdef-123456789012',
    'text': 'Hallo!',
    'kind': 'text',
    'createdAt': '2026-11-28T18:30:00Z',
    'msgType': 3,
    'ciphertext': 'AAAA',
  };

  /// Prüft einen Parser gegen mutierte Korpus-Varianten.
  ///
  /// Der Parser darf bei KEINER Eingabe werfen - das ist das Oracle.
  void pruefeParser(
    String name,
    Object? seed,
    void Function(Map<String, dynamic>) parser,
  ) {
    for (final seedWert in seeds) {
      test('$name wirft nie (Seed $seedWert)', () {
        final fuzz = Fuzz(seedWert);
        for (var i = 0; i < Fuzz.durchlaeufe; i++) {
          final eingabe = fuzz.korpusVariante(seed, 1 + i % 4);
          final bericht =
              'Seed $seedWert, Lauf $i, Eingabe: ${jsonText(eingabe)}';
          if (eingabe is! Map) {
            // Ein Nicht-Map kommt als String/JSON an - der Aufrufer
            // dekodiert selbst. Wir testen hier nur Map-Eingaben.
            continue;
          }
          final map = <String, dynamic>{
            for (final e in eingabe.entries) e.key.toString(): e.value,
          };
          try {
            parser(map);
          } catch (e) {
            fail('$name warf bei $bericht: $e');
          }
        }
      });
    }
  }

  group('Der Treffen-Wunsch ueberlebt jede Eingabe', () {
    pruefeParser('MeetIntent.fromJson', meetIntentSeed, MeetIntent.fromJson);
    test('fromJson mit voellig fremden Feldern wirft nie', () {
      final fuzz = Fuzz(20261122);
      for (var i = 0; i < Fuzz.durchlaeufe; i++) {
        final map = fuzz.zufaelligesObjekt();
        try {
          MeetIntent.fromJson(map);
        } catch (e) {
          fail('MeetIntent.fromJson warf bei fremden Feldern: $e');
        }
      }
    });
  });

  group('Das Sync-Date ueberlebt jede Eingabe', () {
    pruefeParser('SyncDate.fromJson', syncDateSeed, SyncDate.fromJson);
    test('die Ideen-Erkennung wirft nie', () {
      final fuzz = Fuzz(42);
      for (var i = 0; i < Fuzz.durchlaeufe; i++) {
        final wert = fuzz.choice(fuzz.boeseWerte());
        try {
          SyncDateIdee.ausWert(wert is String ? wert : null);
        } catch (e) {
          fail('SyncDateIdee.ausWert warf bei "$wert": $e');
        }
      }
    });
  });

  group('Der Jugendschutz-Status ueberlebt jede Eingabe', () {
    pruefeParser(
      'GuardianStatus.fromJson',
      guardianSeed,
      GuardianStatus.fromJson,
    );
  });

  group('Der Transit-Funken ueberlebt jede Eingabe', () {
    pruefeParser(
      'TransitSparkResult.fromJson',
      transitSparkSeed,
      TransitSparkResult.fromJson,
    );
    pruefeParser(
      'TransitCandidate.fromJson',
      transitCandidateSeed,
      TransitCandidate.fromJson,
    );
  });

  group('Die Dating-Hour-Planung ueberlebt jede Eingabe', () {
    pruefeParser(
      'DatingHourPreferences.fromJson',
      preferencesSeed,
      DatingHourPreferences.fromJson,
    );
    pruefeParser(
      'DatingHourEvent.fromJson',
      eventSeed,
      DatingHourEvent.fromJson,
    );
  });

  group('Die Relay-Zeile ueberlebt jede Eingabe', () {
    pruefeParser('RelayMessage.fromJson', relaySeed, RelayMessage.fromJson);
  });
}
