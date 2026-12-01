// Die Dating-Hour-Modelle: Sitzungen, Präferenzen und Events aus
// Server-Zeilen.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/models/dating_hour/dating_hour_models.dart 32 offene Zeilen.
// Gerade [DatingHourSession.parse] - der einzige Weg, eine Sitzung aus
// einer fremden Server-Zeile zu bauen - war ungetestet, ebenso die
// Kopier-Methoden und die Ablehnungsnachricht. Falsche Werte hier
// blenden in jeden Dating-Hour-Bildschirm durch.
//
// DER WEG: reine Unit-Tests ohne Bildschirm. Die Modelle bekommen
// Karten, wie sie der Server liefert - und das Ergebnis wird auf
// Gleichheit geprüft.
//
// WAS HIER GEPRÜFT WIRD:
//   * [DatingHourSession.parse] übernimmt alle Felder einer gültigen
//     Zeile,
//   * die Kennzeichnung des automatischen Funkes kommt an,
//   * [DatingHourPreferences.copyWith] ändert nur die genannten Felder,
//   * ein zu langer Freitext wird für den Server gekürzt,
//   * [DatingHourEvent.copyWith] ändert nur die genannten Felder,
//   * die Ablehnungsnachricht ist nicht leer.
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/models/dating_hour/dating_hour_models.dart';

void main() {
  group('Die Sitzung aus einer Server-Zeile', () {
    test('eine gültige Zeile wird vollständig übernommen', () {
      // DER WEG: Alle Felder befüllt - nur so ist sichtbar, dass jedes
      // ankommt (ein vertauschtes Feld wäre ein stummer Fehler).
      final sitzung = DatingHourSession.parse(<String, dynamic>{
        'id': 'session-9',
        'event_id': 'event-3',
        'user_a': 'user-a',
        'user_b': 'user-b',
        'started_at': '2026-12-01T20:00:00Z',
        'expires_at': '2026-12-01T20:05:00Z',
        'ended_at': '2026-12-01T20:04:00Z',
        'user_a_decision': 'accept',
        'user_b_decision': 'reject',
        'is_match': true,
        'auto_match_at': '2026-12-01T20:10:00Z',
        'auto_matched': true,
        'ended_by': 'user-a',
      });

      expect(sitzung, isNotNull);
      expect(sitzung!.id, 'session-9');
      expect(sitzung.eventId, 'event-3');
      expect(sitzung.userA, 'user-a');
      expect(sitzung.userB, 'user-b');
      expect(sitzung.startedAt.toUtc(), DateTime.utc(2026, 12, 1, 20));
      expect(sitzung.expiresAt.toUtc(), DateTime.utc(2026, 12, 1, 20, 5));
      expect(sitzung.endedAt, isNotNull);
      expect(sitzung.userADecision, 'accept');
      expect(sitzung.userBDecision, 'reject');
      expect(sitzung.isMatch, isTrue);
      expect(sitzung.autoMatchAt?.toUtc(), DateTime.utc(2026, 12, 1, 20, 10));
      expect(sitzung.endedBy, 'user-a');
    });

    test('der automatische Funke ist erkennbar', () {
      // WARUM: Die zweite Frist (Migration 177) hängt an dieser
      // Kennzeichnung - ohne sie würde der Bildschirm einen
      // automatischen Funke wie einen bestätigten behandeln.
      final sitzung = DatingHourSession.parse(<String, dynamic>{
        'id': 'session-9',
        'event_id': 'event-3',
        'user_a': 'user-a',
        'user_b': 'user-b',
        'started_at': '2026-12-01T20:00:00Z',
        'expires_at': '2026-12-01T20:05:00Z',
        'auto_matched': true,
      });

      expect(sitzung!.isAutoMatched, isTrue);
    });
  });

  group('Die Präferenzen', () {
    test('copyWith ändert nur die genannten Felder', () {
      const alt = DatingHourPreferences(
        ageMin: 25,
        ageMax: 40,
        genderPreference: 'women',
        preferredTrait: 'Humor',
        maxDistanceKm: 30,
        smoking: 'never',
      );

      final neu = alt.copyWith(ageMax: 45, genderPreference: 'men');

      expect(neu.ageMin, 25, reason: 'Unbenannte Felder müssen bleiben.');
      expect(neu.ageMax, 45);
      expect(neu.genderPreference, 'men');
      expect(neu.preferredTrait, 'Humor');
      expect(neu.maxDistanceKm, 30);
      expect(neu.smoking, 'never');

      // OHNE Angaben bleibt alles beim Alten - jeder Zweig der
      // Übernahme wird dabei einmal ausgeführt.
      final unveraendert = alt.copyWith();
      expect(unveraendert.ageMin, 25);
      expect(unveraendert.ageMax, 40);
      expect(unveraendert.genderPreference, 'women');
      expect(unveraendert.preferredTrait, 'Humor');
      expect(unveraendert.maxDistanceKm, 30);
      expect(unveraendert.smoking, 'never');
    });

    test('ein zu langer Freitext wird für den Server gekürzt', () {
      // WARUM: Die Datenbank begrenzt das Feld - ein ungekürzter Text
      // ließe den Beitritt scheitern, und der Nutzer bekäme nur einen
      // unverständlichen Fehler.
      const praef = DatingHourPreferences(
        ageMin: 18,
        ageMax: 99,
        genderPreference: 'all',
        preferredTrait:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
            'aaaaaaaaaaaaaaaaaa',
        maxDistanceKm: 50,
      );

      final json = praef.toJson();

      expect(
        (json['preferredTrait'] as String).length,
        50,
        reason: 'Der Freitext muss auf 50 Zeichen gekürzt werden.',
      );
    });

    test('die Gewohnheiten stehen nur dabei, wenn sie gesetzt sind', () {
      const ohne = DatingHourPreferences(
        ageMin: 18,
        ageMax: 99,
        genderPreference: 'all',
        preferredTrait: 'Humor',
        maxDistanceKm: 50,
      );
      const mit = DatingHourPreferences(
        ageMin: 18,
        ageMax: 99,
        genderPreference: 'all',
        preferredTrait: 'Humor',
        maxDistanceKm: 50,
        drugs: 'never',
      );

      expect(ohne.toJson().containsKey('drugs'), isFalse);
      expect(mit.toJson()['drugs'], 'never');
    });
  });

  group('Das Event', () {
    test('copyWith ändert nur die genannten Felder', () {
      final alt = DatingHourEvent(
        id: 'event-1',
        eventDate: DateTime(2026, 12, 5),
        dayOfWeek: 6,
        startHour: 20,
        startMinute: 0,
        endHour: 21,
        endMinute: 0,
        startsAt: DateTime(2026, 12, 5, 20),
        endsAt: DateTime(2026, 12, 5, 21),
        status: 'scheduled',
        activeParticipants: <String>['user-a'],
      );

      final neu = alt.copyWith(
        status: 'active',
        currentUserParticipating: true,
        activeParticipants: <String>['user-a', 'user-b'],
      );

      expect(neu.id, 'event-1');
      expect(neu.startHour, 20);
      expect(neu.status, 'active');
      expect(neu.currentUserParticipating, isTrue);
      expect(neu.activeParticipants, <String>['user-a', 'user-b']);

      // OHNE Angaben bleibt alles beim Alten - jeder Zweig der
      // Übernahme wird dabei einmal ausgeführt.
      final unveraendert = alt.copyWith();
      expect(unveraendert.status, 'scheduled');
      expect(unveraendert.currentUserParticipating, isFalse);
      expect(unveraendert.startsAt, DateTime(2026, 12, 5, 20));
    });
  });

  group('Die Ablehnungsnachricht', () {
    test('ist nie leer', () {
      // WARUM: Die Nachricht tröstet eine abgewiesene Person - eine
      // leere Meldung wäre die schlimmste aller Antworten.
      final text = RejectionMessages.getRandom();

      expect(text, isNotEmpty);
      expect(text, contains('!'));
    });
  });
}
