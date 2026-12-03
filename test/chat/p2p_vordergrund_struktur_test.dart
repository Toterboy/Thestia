// Punkt 9 der Betreiber-Liste (03.12.2026): "P2P auch bei nur
// Vordergrund-App" - die Verkabelung im Quelltext.
//
// ANLASS: Vorher hING die Verbindung am Chat-Screen: wer den Chat
// schloss, war sofort offline, obwohl die App offen blieb - die
// Warteschlange des Partners (Bilder, Sprache) und seine Direkt-
// Nachrichten warteten auf die nächste Chat-Öffnung. Und weil die
// Broadcast-Streams ohne Zuhörer still verwerfen, wäre eine bleibende
// Verbindung ohne Konsument sogar ein DATENVERLUST gewesen.
//
// WAS HIER GEPRÜFT WIRD: die drei Teile der neuen Architektur.
// Das Verhalten selbst prüfen die eigenen Testdateien
// (p2p_eingangspuffer_test, global_relay_inbox_test).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Der Chat-Screen', () {
    final screen = File(
      'lib/screens/chat/chat_detail_screen.dart',
    ).readAsStringSync();

    test('trennt beim Verlassen nur noch im HINTERGRUND', () {
      final iAussage = screen.indexOf('if (!appInForeground())');
      final iTrennen = screen.indexOf('_p2p?.disconnect();');
      expect(
        iAussage,
        greaterThan(0),
        reason:
            'Ohne die Bedingung wäre die Verbindung beim Chat-Schließen '
            'immer tot - genau der Befund vom 03.12.2026.',
      );
      expect(
        iTrennen,
        greaterThan(iAussage),
        reason:
            'Die Trennung muss HINTER der Vordergrund-Bedingung stehen, '
            'nicht davor.',
      );
    });

    test('holt die Puffer-Eingänge beim Öffnen ab', () {
      final aufbau = File(
        'lib/screens/chat/parts/chatp2p.dart',
      ).readAsStringSync();

      expect(
        aufbau,
        contains('_nehmeGepufferteEingaenge();'),
        reason: 'Ohne Abholung wären die gepufferten Eingänge verloren.',
      );
      // ERST abonnieren, DANN leeren (sonst Lücke oder Verdoppelung).
      final iMsgSub = aufbau.indexOf('incomingMessages.listen(');
      final iBinSub = aufbau.indexOf('incomingBinary.listen(');
      final iAbholen = aufbau.indexOf('_nehmeGepufferteEingaenge();');
      expect(iMsgSub, greaterThan(0));
      expect(iBinSub, greaterThan(iMsgSub));
      expect(
        iAbholen,
        greaterThan(iBinSub),
        reason: 'Die Reihenfolge Abonnieren -> Leeren ist das A und O.',
      );
      // Eingänge anderer Partner wandern zurück in den Puffer.
      expect(aufbau, contains('legeTexteZurueck('));
      expect(aufbau, contains('legeBinaerZurueck('));
    });
  });

  group('Der globale Eingang', () {
    final inbox = File(
      'lib/services/chat/global_relay_inbox.dart',
    ).readAsStringSync();

    test('holt den Puffer in jedem Tick ab', () {
      expect(
        inbox,
        contains('await _p2pAbholen();'),
        reason: 'Ohne Abholung bleibt der Puffer gefüllt und ungemeldet.',
      );
      expect(inbox, contains('takeGepufferteEingaenge('));
      // Vor dem Relay-Holen: die Direkt-Eingänge haben Vorrang, sie
      // haben keinen zweiten Weg.
      expect(
        inbox.indexOf('await _p2pAbholen();'),
        lessThan(inbox.indexOf('fetchPending(ack: false)')),
      );
      // Nicht zustellbares wandert zurück (kein Datenverlust).
      expect(inbox, contains('legeTexteZurueck('));
      expect(inbox, contains('legeBinaerZurueck('));
    });

    test('verbindet im Vordergrund neu und trennt im Hintergrund', () {
      expect(
        inbox,
        contains('_stelleP2pWiederHer()'),
        reason:
            'Nach dem Zurückkommen muss die Verbindung stehen - sonst '
            'kommen die Warteschlangen beider Seiten erst beim nächsten '
            'Chat-Öffnen.',
      );
      expect(
        inbox,
        contains('_trenneP2p()'),
        reason: 'Im Hintergrund trennt (Akku), bei offenem Chat der Screen.',
      );
      // Beide nur ohne offenen Chat - der Screen entscheidet sonst selbst.
      expect(inbox, contains('activeChatIdProvider'));
    });
  });
}
