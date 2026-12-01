// Die Hive-Adapter der Verifikations-Modelle (Meldungen, Moderation).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/models/verification/report_models.g.dart 35 offene Zeilen und für
// photo_moderation_models.g.dart 26 - die generierten Lese-Wege (read)
// und die Gleichheits-Regeln der Adapter. Was geschrieben wird, war
// getestet, was GELESEN wird nicht: eine kaputte Ablage würde erst in
// der Admin-Sichtung auffallen, wenn gemeldete Nutzer plötzlich
// verschwinden.
//
// DER WEG: Die Modelle gehen durch eine echte Hive-Box (Temp-Ordner).
// Beim erneuten Öffnen liest Hive JEDES Objekt über adapter.read()
// wieder ein - genau der ungetestete Weg. Danach: ein Roundtrip für
// jeden Feld-Zustand und für JEDE Enum-Stufe (die generierten switch-
// Anweisungen haben pro Wert eine eigene Zeile).
//
// WAS HIER GEPRÜFT WIRD:
//   * eine Meldung und eine Bild-Flagge überstehen Speichern und
//     Lesen vollständig - auch mit leeren optionalen Feldern,
//   * jeder Meldungs-Typ, jeder Moderations-Typ und jeder Status
//     übersteht die Ablage (auch die neuesten Werte "Kindeswohl" und
//     "gelöscht" - die kamen später dazu und haben eigene Fälle),
//   * Adapter mit derselben Nummer sind gleich (und andere nicht) -
//     Hive erkennt daran, ob ein Adapter schon registriert ist.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:thestia/models/verification/photo_moderation_models.dart';
import 'package:thestia/models/verification/report_models.dart';

void main() {
  late Directory ordner;
  int boxZaehler = 0;

  setUpAll(() async {
    ordner = await Directory.systemTemp.createTemp('modell_adapter_test');
    Hive.init(ordner.path);
    // DIE ADAPTER: Ohne Registrierung wirft Hive beim Speichern
    // ("unknown type") - genau wie in der App, wo der Start sie meldet.
    // Jeder Adapter bekommt seinen KONKRETEN Typ - eine Liste über
    // TypeAdapter<dynamic> würde ihn für JEDE Ablage zuständig machen.
    if (!Hive.isAdapterRegistered(ReportTypeAdapter().typeId)) {
      Hive.registerAdapter(ReportTypeAdapter());
    }
    if (!Hive.isAdapterRegistered(UserReportAdapter().typeId)) {
      Hive.registerAdapter(UserReportAdapter());
    }
    if (!Hive.isAdapterRegistered(PhotoModerationTypeAdapter().typeId)) {
      Hive.registerAdapter(PhotoModerationTypeAdapter());
    }
    if (!Hive.isAdapterRegistered(PhotoModerationStatusAdapter().typeId)) {
      Hive.registerAdapter(PhotoModerationStatusAdapter());
    }
    if (!Hive.isAdapterRegistered(PhotoModerationFlagAdapter().typeId)) {
      Hive.registerAdapter(PhotoModerationFlagAdapter());
    }
    if (!Hive.isAdapterRegistered(UserModerationRecordAdapter().typeId)) {
      Hive.registerAdapter(UserModerationRecordAdapter());
    }
  });

  tearDownAll(() async {
    await Hive.close();
    if (ordner.existsSync()) {
      ordner.deleteSync(recursive: true);
    }
  });

  /// Legt die Werte ab und liest sie über eine FRISCHE Box wieder ein.
  ///
  /// DER GRUND: Eine geöffnete Box merkt sich ihre Objekte im
  /// Speicher - ein get() direkt nach dem put() würde das Objekt
  /// zurückgeben, OHNE den Lese-Weg (adapter.read) zu benutzen. Erst
  /// das erneute Öffnen dekodiert jeden Eintrag neu - genau das
  /// passiert auch nach einem App-Neustart.
  Future<Box<dynamic>> ablageRunde(Map<String, dynamic> werte) async {
    final name = 'modell_ablage_${boxZaehler++}';
    final box = await Hive.openBox<dynamic>(name);
    for (final eintrag in werte.entries) {
      await box.put(eintrag.key, eintrag.value);
    }
    await box.close();
    return Hive.openBox<dynamic>(name);
  }

  group('Die Nutzer-Meldung (UserReport)', () {
    test(
      'eine Meldung mit allen Angaben uebersteht Speichern und Lesen',
      () async {
        // DER ZEITPUNKT: Auf ganze Millisekunden gerundet - die Ablage
        // speichert genau diese Genauigkeit, ein Bruchteil darunter wäre
        // ein sinnloser Unterschied.
        final erstellt = DateTime.fromMillisecondsSinceEpoch(1764508800000);
        final geloest = DateTime.fromMillisecondsSinceEpoch(1764595200000);

        final box = await ablageRunde(<String, dynamic>{
          'm1': UserReport(
            id: 'm1',
            reporterId: 'anzeige-1',
            reportedUserId: 'gemeldet-2',
            type: ReportType.wrongAge,
            description: 'Das Profil-Alter passt nicht zum Video.',
            createdAt: erstellt,
            status: 'action_taken',
            moderatorNote: 'Sperre verhängt.',
            resolvedAt: geloest,
          ),
        });

        final gemeldet = box.get('m1')! as UserReport;
        expect(gemeldet.id, 'm1');
        expect(gemeldet.reporterId, 'anzeige-1');
        expect(gemeldet.reportedUserId, 'gemeldet-2');
        expect(gemeldet.type, ReportType.wrongAge);
        expect(gemeldet.description, 'Das Profil-Alter passt nicht zum Video.');
        expect(gemeldet.createdAt, erstellt);
        expect(gemeldet.status, 'action_taken');
        expect(gemeldet.moderatorNote, 'Sperre verhängt.');
        expect(gemeldet.resolvedAt, geloest);
      },
    );

    test('eine Meldung ohne optionale Angaben behaelt ihre Leere', () async {
      // DIE LEERE: Fehlen Beschreibung, Notiz und Löschezeit, müssen
      // sie als LEER zurückkommen - eine erfundene Notiz wäre im
      // Admin-Bereich eine Falschbehauptung.
      final box = await ablageRunde(<String, dynamic>{
        'm2': UserReport(
          id: 'm2',
          reporterId: 'anzeige-3',
          reportedUserId: 'gemeldet-4',
          type: ReportType.spam,
          createdAt: DateTime.fromMillisecondsSinceEpoch(1764508800000),
        ),
      });

      final gemeldet = box.get('m2')! as UserReport;
      expect(gemeldet.description, isNull);
      expect(gemeldet.moderatorNote, isNull);
      expect(gemeldet.resolvedAt, isNull);
      expect(gemeldet.status, 'pending', reason: 'Neue Meldungen warten.');
    });

    test('jeder Meldungs-Typ uebersteht die Ablage', () async {
      // DIE TYPEN: Die generierte Lese-Anweisung hat pro Typ eine
      // eigene Stufe - ein einziger falsch gelesener Typ würde die
      // Meldung in die falsche Admin-Schieblade sortieren.
      final werte = <String, dynamic>{};
      for (final typ in ReportType.values) {
        werte['typ_${typ.name}'] = UserReport(
          id: 'id_${typ.name}',
          reporterId: 'a',
          reportedUserId: 'b',
          type: typ,
          createdAt: DateTime.fromMillisecondsSinceEpoch(1764508800000),
        );
      }
      // AUCH der neueste Typ (Kindeswohl, seit v0.10.0): Er kam nach
      // den alten dazu - gerade er darf nie in die falsche Schublade.
      expect(ReportType.values, contains(ReportType.childSafety));

      final box = await ablageRunde(werte);

      for (final typ in ReportType.values) {
        final gelesen = box.get('typ_${typ.name}')! as UserReport;
        expect(
          gelesen.type,
          typ,
          reason: 'Der Typ ${typ.name} muss unveraendert zurueckkommen.',
        );
      }
    });
  });

  group('Die Foto-Moderation', () {
    test(
      'eine Flagge mit allen Angaben uebersteht Speichern und Lesen',
      () async {
        // DIE NEUEN FÄLLE: "anderer Verstoß" und "gelöscht" sind die
        // jüngsten Stufen der beiden Aufzählungen - sie haben eigene
        // Zweige in den generierten Anweisungen und waren die letzten
        // offenen Zeilen.
        final erstellt = DateTime.fromMillisecondsSinceEpoch(1764508800000);
        final geloest = DateTime.fromMillisecondsSinceEpoch(1764595200000);

        final box = await ablageRunde(<String, dynamic>{
          'f1': PhotoModerationFlag(
            id: 'f1',
            userId: 'nutzer-1',
            photoUrl: 'https://example.supabase.co/foto.jpg',
            type: PhotoModerationType.otherViolation,
            status: PhotoModerationStatus.deleted,
            createdAt: erstellt,
            resolvedAt: geloest,
            resolvedBy: 'admin',
            details: 'Konfidenz 0.92',
          ),
        });

        final flagge = box.get('f1')! as PhotoModerationFlag;
        expect(flagge.id, 'f1');
        expect(flagge.userId, 'nutzer-1');
        expect(flagge.photoUrl, 'https://example.supabase.co/foto.jpg');
        expect(flagge.type, PhotoModerationType.otherViolation);
        expect(flagge.status, PhotoModerationStatus.deleted);
        expect(flagge.createdAt, erstellt);
        expect(flagge.resolvedAt, geloest);
        expect(flagge.resolvedBy, 'admin');
        expect(flagge.details, 'Konfidenz 0.92');
      },
    );

    test('eine offene Flagge behaelt ihre Leere', () async {
      final box = await ablageRunde(<String, dynamic>{
        'f2': PhotoModerationFlag(
          id: 'f2',
          userId: 'nutzer-2',
          photoUrl: 'bild.png',
          type: PhotoModerationType.faceMismatch,
          createdAt: DateTime.fromMillisecondsSinceEpoch(1764508800000),
        ),
      });

      final flagge = box.get('f2')! as PhotoModerationFlag;
      expect(flagge.status, PhotoModerationStatus.pending);
      expect(flagge.resolvedAt, isNull);
      expect(flagge.resolvedBy, isNull);
      expect(flagge.details, isNull);
    });

    test('jeder Typ und jeder Status uebersteht die Ablage', () async {
      final werte = <String, dynamic>{};
      for (final typ in PhotoModerationType.values) {
        werte['typ_${typ.name}'] = typ;
      }
      for (final status in PhotoModerationStatus.values) {
        werte['status_${status.name}'] = status;
      }

      final box = await ablageRunde(werte);

      for (final typ in PhotoModerationType.values) {
        expect(box.get('typ_${typ.name}'), typ);
      }
      for (final status in PhotoModerationStatus.values) {
        expect(box.get('status_${status.name}'), status);
      }
    });

    test('der Verwarnungs-Datensatz uebersteht Speichern und Lesen', () async {
      final gesperrt = DateTime.fromMillisecondsSinceEpoch(1764595200000);

      final box = await ablageRunde(<String, dynamic>{
        'r1': UserModerationRecord(
          userId: 'nutzer-3',
          faceMismatchWarnings: 2,
          isBanned: true,
          bannedAt: gesperrt,
          banReason: 'Wiederholte Verstoesse',
        ),
        'r2': UserModerationRecord(userId: 'nutzer-4'),
      });

      final datensatz = box.get('r1')! as UserModerationRecord;
      expect(datensatz.userId, 'nutzer-3');
      expect(datensatz.faceMismatchWarnings, 2);
      expect(datensatz.isBanned, isTrue);
      expect(datensatz.bannedAt, gesperrt);
      expect(datensatz.banReason, 'Wiederholte Verstoesse');

      final sauber = box.get('r2')! as UserModerationRecord;
      expect(sauber.faceMismatchWarnings, 0);
      expect(sauber.isBanned, isFalse);
      expect(sauber.bannedAt, isNull);
      expect(sauber.banReason, isNull);
    });
  });

  group('Die Adapter-Gleichheit', () {
    test('Adapter mit derselben Nummer sind austauschbar', () {
      // WARUM DAS GEPRÜFT WIRD: Hive gleicht Adapter über diese
      // Gleichheit ab ("schon registriert?"). Wären zwei Instanzen
      // nicht gleich, würde jede spätere Registrierung derselben
      // Nummer scheitern - oder eine fremde Nummer durchrutschen.
      final meldung1 = UserReportAdapter();
      final meldung2 = UserReportAdapter();
      expect(identical(meldung1, meldung2), isFalse);
      expect(meldung1 == meldung2, isTrue);
      expect(meldung1.hashCode, meldung2.hashCode);
      expect(meldung1 == meldung1, isTrue);

      final typ1 = ReportTypeAdapter();
      final typ2 = ReportTypeAdapter();
      expect(typ1 == typ2, isTrue);
      expect(typ1.hashCode, typ2.hashCode);
    });

    test('Adapter mit anderen Nummern sind ungleich', () {
      // Der Vergleich läuft über Object - genau so fragt Hive seine
      // Registry ab. Die Typen sind hier absichtlich VERSCHIEDEN: eine
      // Verwechslung würde fremde Daten in die falsche Tabelle legen.
      final Object meldung = UserReportAdapter();
      final Object meldungsTyp = ReportTypeAdapter();
      final Object flagge = PhotoModerationFlagAdapter();
      final Object datensatz = UserModerationRecordAdapter();
      final Object moderationsTyp = PhotoModerationTypeAdapter();
      final Object moderationsStatus = PhotoModerationStatusAdapter();

      expect(meldung == meldungsTyp, isFalse);
      expect(flagge == datensatz, isFalse);
      expect(moderationsTyp == moderationsStatus, isFalse);
    });

    test('die Moderations-Adapter sind untereinander gleich', () {
      for (final adapterPaar in <(TypeAdapter<dynamic>, TypeAdapter<dynamic>)>[
        (PhotoModerationFlagAdapter(), PhotoModerationFlagAdapter()),
        (UserModerationRecordAdapter(), UserModerationRecordAdapter()),
        (PhotoModerationTypeAdapter(), PhotoModerationTypeAdapter()),
        (PhotoModerationStatusAdapter(), PhotoModerationStatusAdapter()),
      ]) {
        expect(adapterPaar.$1 == adapterPaar.$2, isTrue);
        expect(adapterPaar.$1.hashCode, adapterPaar.$2.hashCode);
      }
    });
  });
}
