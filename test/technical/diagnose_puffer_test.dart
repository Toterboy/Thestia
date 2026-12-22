// Der Ringpuffer der internen Diagnose-Meldungen (Sparsamkeits-Prüfung
// 22.12.2026, Punkt A4: "Diagnose-Sackgasse nach der Sicherheits-Runde").
//
// WAS HIER GEPRÜFT WIRD:
//   * appLog füllt den Puffer - mit Zeitstempel pro Meldung,
//   * im Stumm-Modus (der im Test stellvertretend für den Release-
//     Fall steht) kommt nichts auf den Bildschirm, der Puffer füllt
//     sich trotzdem - sonst wäre ein Feldfehler doppelt unsichtbar,
//   * der Puffer rotiert: gehalten werden die letzten 200 Meldungen,
//   * zu alte Meldungen werden verworfen (Höchstdauer),
//   * die Meldungen liegen verschlüsselt und überleben einen Neustart,
//   * personenbezogene Angaben (E-Mail, Token) werden bereinigt,
//   * das Löschen (CrashJournal.clear) entfernt auch den Puffer,
//   * ein kaputter Speicher stört appLog nicht (gezählt statt geloggt).
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/services/server/crash_journal.dart';
import 'package:thestia/utils/common/app_log.dart';

import '../support/plugin_mocks.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Das CrashJournal schaut beim Aufräumen in den Klartext-Speicher
    // (Alt-Werte mitnehmen) - der braucht im Test seinen Ersatz.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
  });

  setUp(() async {
    // Eigener Keystore je Test - und der Puffer beginnt wie beim
    // App-Start (Arbeitsspeicher leer, Ablage leer).
    mockKeystore();
    await DiagnosePuffer.setzeZurueck();
  });

  group('DiagnosePuffer', () {
    test('appLog füllt den Puffer - mit Zeitstempel pro Meldung', () async {
      appLog('[TEST] eine Diagnose-Meldung');

      expect(DiagnosePuffer.anzahl, 1);
      final ausschnitt = await DiagnosePuffer.ausschnitt();
      expect(
        ausschnitt,
        contains('[TEST] eine Diagnose-Meldung'),
        reason:
            'Die Meldung darf nicht verloren gehen - das ist der '
            'ganze Zweck des Puffers.',
      );
      expect(
        RegExp(
          r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}  ',
          multiLine: true,
        ).hasMatch(ausschnitt),
        isTrue,
        reason:
            'Jede Meldung braucht ihren Zeitstempel - ohne ihn ist '
            'eine Abfolge von Fehlern nicht zuordnen.',
      );
    });

    test('im Stumm-Modus kommt nichts an, der Puffer füllt trotzdem', () async {
      final protokoll = <String>[];
      final vorher = debugPrint;
      debugPrint = (nachricht, {wrapWidth}) {
        if (nachricht != null) protokoll.add(nachricht);
      };
      addTearDown(() => debugPrint = vorher);

      // DER RELEASE-FALL: Die Ausgabe ist stumm (so testbar, wie
      // appLogStumm es beschreibt). Trotzdem muss die Meldung in den
      // Puffer - sonst bleibt ein Feldfehler im Release unsichtbar.
      appLogStumm = true;
      appLog('[TEST] nur im Puffer');
      appLogStumm = false;

      expect(protokoll, isEmpty, reason: 'Stumm heißt: keine Ausgabe.');
      final ausschnitt = await DiagnosePuffer.ausschnitt();
      expect(ausschnitt, contains('nur im Puffer'));
    });

    test('der Puffer rotiert - die ältesten Meldungen fallen raus', () async {
      for (var i = 0; i < 250; i++) {
        appLog('[TEST] Meldung $i');
      }

      expect(
        DiagnosePuffer.anzahl,
        DiagnosePuffer.maxZeilen,
        reason: 'Mehr als die Höchstzahl wird nicht gehalten.',
      );
      final zeilen = (await DiagnosePuffer.ausschnitt()).split('\n');
      expect(zeilen, hasLength(DiagnosePuffer.maxZeilen));
      expect(
        zeilen.first,
        contains('Meldung 50'),
        reason: 'Von 250 Meldungen sind die ersten 50 verdrängt worden.',
      );
      expect(zeilen.last, contains('Meldung 249'));
    });

    test('zu alte Meldungen werden verworfen', () async {
      final alt = DateTime.now()
          .subtract(const Duration(days: 30))
          .millisecondsSinceEpoch;
      final frisch = DateTime.now().millisecondsSinceEpoch;
      await DiagnosePuffer.setzeZurueck();
      keystoreInhalt['diagnose_puffer'] = jsonEncode([
        [alt, 'zu alt'],
        [frisch, 'frisch'],
      ]);

      final ausschnitt = await DiagnosePuffer.ausschnitt();

      expect(ausschnitt, contains('frisch'));
      expect(
        ausschnitt,
        isNot(contains('zu alt')),
        reason:
            'Die Höchstdauer begrenzt, wie lange Meldungen '
            'gespeichert bleiben - Altlasten gehören verworfen.',
      );
    });

    test('die Meldungen überleben einen Neustart', () async {
      appLog('[TEST] vor dem Neustart');
      await DiagnosePuffer.warteAufSpeichern();

      // DER NEUSTART: Die Ablage bleibt, der Arbeitsspeicher ist leer.
      await DiagnosePuffer.setzeZurueck();
      expect(DiagnosePuffer.anzahl, 0);
      expect(
        keystoreInhalt.containsKey('diagnose_puffer'),
        isTrue,
        reason:
            'Die Ablage muss den Bestand halten - ohne sie ist '
            'nach einem Neustart alles weg.',
      );

      final ausschnitt = await DiagnosePuffer.ausschnitt();
      expect(
        ausschnitt,
        contains('vor dem Neustart'),
        reason:
            'Genau dafür liegt der Puffer in der Ablage: die '
            'Meldungen des Vorgängerlaufs sollen dem Bug-Report noch '
            'zur Verfügung stehen.',
      );
    });

    test('E-Mail-Adressen und Token werden bereinigt', () async {
      appLog('[TEST] Anmeldung fehlgeschlagen fuer max@example.de');
      appLog('[TEST] Token: Bearer abcdefghijklmnopqrstuvwxyz123456');

      final ausschnitt = await DiagnosePuffer.ausschnitt();

      expect(ausschnitt, isNot(contains('max@example.de')));
      expect(ausschnitt, contains('<E-Mail entfernt>'));
      expect(
        ausschnitt,
        isNot(contains('abcdefghijklmnopqrstuvwxyz123456')),
        reason:
            'Die Puffer-Datei darf keine Zugangsdaten enthalten - '
            'dieselbe Regel wie beim CrashJournal.',
      );
    });

    test('das Löschen entfernt den Puffer', () async {
      appLog('[TEST] bleibt nicht liegen');
      await DiagnosePuffer.warteAufSpeichern();

      // DER LÖSCHWEG: CrashJournal.clear() hängt an Abmeldung und
      // Kontolöschung (auth_provider.dart) - der Puffer wird mitgezogen.
      await CrashJournal.clear();

      expect(DiagnosePuffer.anzahl, 0);
      expect(
        keystoreInhalt.containsKey('diagnose_puffer'),
        isFalse,
        reason:
            'Das Löschen der App-Daten muss auch die Ablage des '
            'Puffers leeren.',
      );
      expect(await DiagnosePuffer.ausschnitt(), isEmpty);
    });

    test('ein kaputter Speicher stört appLog nicht', () async {
      unmockPlugins();

      appLog('[TEST] geht trotzdem raus');
      await DiagnosePuffer.warteAufSpeichern();

      expect(
        DiagnosePuffer.stoerungen,
        greaterThan(0),
        reason:
            'Der Fehler wird gezählt - geloggt werden darf er '
            'nicht, sonst meldet der Puffer sich selbst und schreibt '
            'wieder (Endlosschleife im Fehlerkanal).',
      );
      expect(
        DiagnosePuffer.anzahl,
        1,
        reason: 'Auch ohne Ablage bleibt die Meldung im Ringpuffer.',
      );
    });
  });
}
