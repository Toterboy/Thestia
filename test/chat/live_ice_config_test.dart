// LIVE-TEST: die ICE-Konfiguration des Servers (25.12.2026).
//
// WOFÜR: Die Datenschutzerklärung sagt "Es gibt derzeit keinen
// TURN-Relay-Server." Geprüft werden kann das nur mit einer echten
// Sitzung - die Funktion antwortet ohne Token mit 401. Dieser Test
// ruft ice-config mit der Puppen-Sitzung auf und meldet, welche
// Server herauskommen: STUN immer, TURN nur wenn konfiguriert.
//
// DSE-HALT: Kommt ein turn:-Server heraus, schlägt der Test fehl -
// dann muss der Satz in der Datenschutzerklärung angepasst werden
// (genau das steht in der Fehlermeldung).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/live_test_support.dart';

void main() {
  final env = envLesen();

  test('die ICE-Konfiguration meldet STUN und (derzeit) kein TURN', () async {
    if (!liveTestsLaufen(env)) {
      markTestSkipped(liveSkipGrund);
      return;
    }

    final client = http.Client();
    addTearDown(client.close);

    final token = await sitzung(env, kontoA, client);
    expect(
      token,
      isNotNull,
      reason: 'Ohne Sitzung fuer das Testkonto wurde nichts geprueft.',
    );

    final antwort = await client.post(
      Uri.parse('${env['SUPABASE_URL']}/functions/v1/ice-config'),
      headers: {
        'apikey': publishableKey(env)!,
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: '{}',
    );
    expect(
      antwort.statusCode,
      200,
      reason: 'HTTP ${antwort.statusCode}: ${antwort.body}',
    );

    final roh = jsonDecode(antwort.body) as Map<String, dynamic>;
    final server = (roh['iceServers'] as List).cast<Map<String, dynamic>>();
    final urls = server.map((s) => s['urls'].toString()).toList();
    // ignore: avoid_print
    print('ICE-Server: ${urls.join(', ')}');

    expect(
      urls.where((u) => u.startsWith('stun:')),
      isNotEmpty,
      reason: 'Die STUN-Server müssen in der Antwort stehen.',
    );
    expect(
      urls.where((u) => u.startsWith('turn:') || u.startsWith('turns:')),
      isEmpty,
      reason:
          'TURN ist konfiguriert! Der Satz in der Datenschutzerklärung '
          '("Es gibt derzeit keinen TURN-Relay-Server.") muss dann '
          'angepasst werden - siehe tool/web/make_privacy_policy.py und '
          'docs/recht/DATENSCHUTZ.md.',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));
}
