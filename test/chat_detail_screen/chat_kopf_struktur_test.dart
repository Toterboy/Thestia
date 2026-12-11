// Tests für Punkt 3 (Betreiber-Runde 03.12.2026): Chat-Karten.
//
// ANLASS:
//   * "zu viele Popups" - syncDateKarte stand ZWEIMAL im Baum,
//   * "man kann die Buttons nicht drücken" - der Kopf hatte keinen
//     Deckel und die Nachrichtenliste bekam 0 Höhe,
//   * "das Ihr-wollt-euch-treffen-Popup lässt sich nicht schließen",
//   * "beim einen Gerät 'Schön, dass ihr euch getroffen habt' und beim
//     anderen noch 'Du möchtest dich treffen'" - die Provider laden
//     nur im Konstruktor.
//
// WAS HIER GEPRÜFT WIRD: die drei Strukturen im Quelltext. Das
// Verhalten der Karten selbst prüfen die eigenen Testdateien
// (sync_date_card_test, meet_intent_card_test).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final aufbau = File('lib/screens/chat/parts/chatdetailaufbau.dart')
      .readAsStringSync();
  final screen = File('lib/screens/chat/chat_detail_screen.dart')
      .readAsStringSync();

  group('Der Chat-Kopf', () {
    test('die Sync-Date-Karte steht genau einmal im Baum', () {
      final treffer = RegExp(
        r'^\s*syncDateKarte,\s*$',
        multiLine: true,
      ).allMatches(aufbau).length;
      expect(
        treffer,
        1,
        reason:
            'Zwei Instanzen hießen zwei sichtbare Karten, zwei ref.listen '
            'und zwei Sperren-Setzer (Betreiber: "zu viele Popups").',
      );
    });

    test('der Kopf hat einen Deckel und die Liste bleibt Expanded', () {
      expect(
        aufbau,
        contains('maxHeight: MediaQuery.sizeOf(context).height * 0.45'),
        reason:
            'Ohne Deckel wächst der Kopf über den Bildschirm, die '
            'Nachrichtenliste bekommt 0 Höhe und die unteren Buttons '
            '(z. B. "Wir haben uns getroffen") sind unerreichbar.',
      );
      expect(aufbau, contains('ConstrainedBox('));
      expect(
        aufbau,
        contains('SingleChildScrollView'),
        reason: 'Der Kopf muss selbst scrollbar sein.',
      );
      // Die Liste steht NACH dem geschlossenen Kopf-Block.
      final iSchluss = aufbau.indexOf(
        '],\n                  ),\n                ),\n              ),\n              Expanded(',
      );
      final iListen = aufbau.indexOf('child: messages.isEmpty');
      expect(iSchluss, greaterThan(0), reason: 'Kopf-Block fehlt.');
      expect(iListen, greaterThan(iSchluss));
    });

    test('der Chat holt die Treffen-Stände frisch (öffnen + Rückkehr)', () {
      expect(
        screen,
        contains('meetIntentProvider(widget.matchId).notifier).reload()'),
        reason: 'Ohne reload bleibt der alte Stand bis zum Neustart.',
      );
      expect(
        screen,
        contains('syncDateProvider(widget.matchId).notifier).reload()'),
      );
      // Beide Stellen: beim Öffnen (Post-Frame) und bei der Rückkehr
      // aus dem Hintergrund (resumed) - je zwei Aufrufe.
      final aufrufe = RegExp(r'\.notifier\)\.reload\(\)')
          .allMatches(screen)
          .length;
      expect(
        aufrufe,
        4,
        reason:
            'Je zwei Aufrufe an den beiden Stellen (initState und '
            'resumed) - sonst bleibt die Gegenseite asymmetrisch.',
      );
      final resumed = screen.indexOf('AppLifecycleState.resumed');
      final letzterAufruf = screen.lastIndexOf('.notifier).reload()');
      expect(
        letzterAufruf,
        greaterThan(resumed),
        reason: 'Auch die Rückkehr in den Chat muss neu laden.',
      );
    });
  });
}
