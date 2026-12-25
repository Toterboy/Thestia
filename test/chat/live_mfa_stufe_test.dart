// Live-Nachweis: der zweite Faktor (AAL2) funktioniert am echten
// Server - Anlegen eines kurzen Faktors, Bestätigung mit eigenem
// Code, Wirkung auf gesperrte Funktionen, Abbauen.
//
// WARUM EIGENE DATEI (23.12.2026): die anderen Live-Tests nutzen die
// normale Sitzung (ihre Konten haben keinen Faktor, mehr braucht der
// Nachrichtenweg nicht). Dieser Test hier prüft den ZWEI-FAKTOR-WEG
// selbst: seit der Server-Härtung (Migration 232/237) verlangen
// sensible Funktionen die zweite Stufe, sobald ein Konto einen Faktor
// hat - genau das wird hier in beide Richtungen bewiesen.
//
// WICHTIG: dieser Test legt einen Faktor AN und räumt ihn wieder ab.
// Er darf deshalb nicht parallel gegen dieselben Konten laufen wie
// andere Faktor-Anleger (es gibt nur ihn - die anderen Live-Tests
// legen keine Faktoren an).
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/live_test_support.dart';

void main() {
  final env = envLesen();

  test('Der Zwei-Faktor-Aufstieg: erste Stufe wird abgewiesen, zweite '
      'Stufe kommt durch', () async {
    final client = http.Client();
    addTearDown(client.close);

    // 1) Erste Stufe (Magic-Link) - wie ein Nutzer ohne Faktor.
    final basis = await sitzung(env, kontoA, client);
    expect(basis, isNotNull, reason: 'Keine Sitzung fuer A.');

    // 2) Aufstieg: kurzer eigener Faktor, eigener Code -> zweite Stufe
    //    (die vorhandene Sitzung wiederverwenden - ein zweiter
    //    Magic-Link wäre Verschwendung und Wettlauf).
    final aufstieg = await sitzungAal2(env, kontoA, client, basis: basis);
    expect(
      aufstieg,
      isNotNull,
      reason: 'Der Aufstieg auf die zweite Stufe muss gelingen.',
    );

    // 3) GEGENPROBE: mit gesetztem Faktor verlangt der Server die
    //    zweite Stufe - die alte Sitzung (erste Stufe) muss er mit
    //    "auth_strength_insufficient" abweisen. Genau das war der
    //    Live-Befund vom 23.12.2026 (403 im Nachrichten-Test).
    const ziel = {
      'p_receiver': '',
      'p_ciphertext': 'dGVzdA==',
      'p_msg_type': 3,
      'p_kind': 'text',
    };
    final ersteStufe = await rpc(env, client, 'relay_store', {
      ...ziel,
      'p_receiver': kontoB,
    }, basis!);
    expect(
      ersteStufe.statusCode,
      403,
      reason:
          'Ohne zweite Stufe muss die gesperrte Funktion '
          'abweisen.',
    );
    expect(
      ersteStufe.body,
      contains('auth_strength_insufficient'),
      reason: 'Die Abweisung muss als Stufen-Problem erkennbar sein.',
    );

    // 4) Die zweite Stufe kommt durch das Auth-Gate. Danach darf die
    //    Beziehungs-Prüfung meckern - sie ist nicht Thema hier.
    final zweiteStufe = await rpc(env, client, 'relay_store', {
      ...ziel,
      'p_receiver': kontoB,
    }, aufstieg!.token);
    expect(
      zweiteStufe.statusCode,
      isNot(403),
      reason: 'Mit zweiter Stufe muss das Auth-Gate offen sein.',
    );
    expect(zweiteStufe.body, isNot(contains('auth_strength_insufficient')));

    // 5) Abbauen: der Faktor verschwindet wieder, das Konto ist
    //    danach wie vorher.
    await faktorEntfernen(env, client, aufstieg);
  },
      timeout: const Timeout(Duration(minutes: 2)),
      skip: liveTestsLaufen(env)
          ? null
          : 'Ohne .env und ohne LIVE_KONTO_A/LIVE_KONTO_B gibt es '
              'keinen Server und keine Schlüssel. (Der Test legt einen '
              'Zwei-Faktor an - nur im Live-Betrieb sinnvoll.)');
}
