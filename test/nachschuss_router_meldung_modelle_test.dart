// Das Melde-Modell (UserReport): Kopie und JSON-Schreibweise.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/models/verification/report_models.dart 13 offene Zeilen - genau
// die Felder, die erst nach der Prüfung dazukommen (Status, Notiz der
// Moderation, Auflösungsdatum) und der komplette JSON-Körper.
//
// DER GRUND: Die Admin-Seite liest Meldungen als JSON vom Server. Ein
// Schreibfehler hier bedeutet, dass die Moderations-Notiz oder das
// Auflösungsdatum beim Rückschreiben verloren geht - niemand sieht
// dann, dass eine Meldung schon bearbeitet wurde.
//
// WAS HIER GEPRÜFT WIRD:
//   * copyWith übernimmt alle Felder, die nach der Prüfung kommen,
//   * copyWith ohne Angabe lässt die alten Werte stehen,
//   * toJson trägt jeden Wert an seinen Platz (und lässt Leerwerte
//     als Leerstring bzw. null stehen).
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/models/verification/report_models.dart';

void main() {
  /// Eine Meldung im Ausgangszustand ("pending").
  UserReport meldung() => UserReport(
    id: 'meldung-1',
    reporterId: 'melder',
    reportedUserId: 'gemeldet',
    type: ReportType.harassment,
    description: 'Beleidigungen im Chat',
    createdAt: DateTime(2026, 11, 30, 14, 30),
  );

  group('Die Kopie der Meldung', () {
    test('nimmt Status, Notiz und Auflösungsdatum an', () {
      // DER WEG: Genau diese drei Werte kommen erst NACH der Prüfung
      // dazu - und genau sie waren unbedeckt.
      final bearbeitet = meldung().copyWith(
        status: 'action_taken',
        moderatorNote: 'Konto gewarnt',
        resolvedAt: DateTime(2026, 12, 1, 9, 15),
      );

      expect(bearbeitet.status, 'action_taken');
      expect(bearbeitet.moderatorNote, 'Konto gewarnt');
      expect(bearbeitet.resolvedAt, DateTime(2026, 12, 1, 9, 15));
      // Die übrigen Angaben bleiben unverändert.
      expect(bearbeitet.id, 'meldung-1');
      expect(bearbeitet.type, ReportType.harassment);
      expect(
        bearbeitet.description,
        'Beleidigungen im Chat',
        reason: 'Eine Kopie darf keine Angabe verlieren.',
      );
    });

    test('ohne Angaben lässt alles wie es war', () {
      final original = meldung()
        ..status = 'reviewed'
        ..moderatorNote = 'Geprüft'
        ..resolvedAt = DateTime(2026, 12, 1);

      final kopie = original.copyWith();

      expect(kopie.status, 'reviewed');
      expect(kopie.moderatorNote, 'Geprüft');
      expect(kopie.resolvedAt, DateTime(2026, 12, 1));
      expect(kopie.reporterId, 'melder');
      expect(kopie.reportedUserId, 'gemeldet');
      expect(kopie.createdAt, DateTime(2026, 11, 30, 14, 30));
    });
  });

  group('Die JSON-Fassung', () {
    test('trägt alle Felder an ihren Platz', () {
      final jetzt = DateTime(2026, 12, 1, 10, 5);
      final karte = meldung()
          .copyWith(
            status: 'reviewed',
            moderatorNote: 'Geprüft',
            resolvedAt: jetzt,
          )
          .toJson();

      expect(karte['id'], 'meldung-1');
      expect(karte['reporterId'], 'melder');
      expect(karte['reportedUserId'], 'gemeldet');
      // DER AUFZEICHNER: Der Server bekommt das ANZEIGELABEL, nicht
      // den internen Schlüssel - sonst steht in der Admin-Liste ein
      // technischer Name.
      expect(karte['type'], ReportType.harassment.label);
      expect(karte['description'], 'Beleidigungen im Chat');
      expect(karte['createdAt'], '2026-11-30T14:30:00.000');
      expect(karte['status'], 'reviewed');
      expect(karte['moderatorNote'], 'Geprüft');
      expect(karte['resolvedAt'], jetzt.toIso8601String());
    });

    test('leere Werte bleiben leer statt undicht', () {
      final karte = meldung().toJson();

      expect(
        karte['description'],
        'Beleidigungen im Chat',
        reason: 'Die Beschreibung steht dabei - sie fehlt sonst im Log.',
      );
      // Noch nichts aufgelöst: null sagen, nicht "irgendetwas".
      expect(karte['resolvedAt'], isNull);
      // Ohne Notiz der Moderation kommt der Leerstring (der Server
      // erwartet einen String, kein null).
      expect(karte['moderatorNote'], '');
      expect(karte['status'], 'pending');
    });
  });
}
