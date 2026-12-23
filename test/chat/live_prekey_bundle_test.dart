// Live-Nachweis: das PreKey-Bundle des Partners lässt sich verwenden.
//
// BEFUND (07.11.2026, Betreiber): "Nachrichten kommen noch immer nicht
// an."
//
// WARUM DIESER TEST: Beim Verschlüsseln prüft die Bibliothek die
// Signatur des Signed PreKeys des Partners:
//
//     if (!Curve.verifySignature(
//           preKey.getIdentityKey().publicKey,
//           preKey.getSignedPreKey()!.serialize(),
//           preKey.getSignedPreKeySignature())) {
//       throw InvalidKeyException('Invalid signature on device key!');
//     }
//
// Passen die drei Teile nicht zusammen, kann die App KEINE Sitzung
// aufbauen - und damit KEINE Nachricht verschlüsseln. Die Folge:
// Die Nachricht wird nie zugestellt, ohne dass irgendwo ein Fehler
// sichtbar wird.
//
// Dieser Test holt das ECHTE Bundle eines echten Kontos vom Server
// und baut genau daraus die Sitzung - so wie die App es macht. Wenn die
// App ihr Bundle falsch signiert, scheitert es HIER.
//
// Der Test läuft nur mit .env (der CI hat keine Schlüssel).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

import '../support/live_test_support.dart';

void main() {
  final env = envLesen();

  test(
    'das PreKey-Bundle des Partners laesst sich zu einer Sitzung '
    'verwenden',
    () async {
      final client = http.Client();
      addTearDown(client.close);

      final tokenA = await sitzung(env, kontoA, client);
      final tokenB = await sitzung(env, kontoB, client);
      expect(tokenA, isNotNull, reason: 'Keine Sitzung für A.');
      expect(tokenB, isNotNull, reason: 'Keine Sitzung für B.');

      // Die Beziehung muss stehen, sonst gibt der Endpunkt das Bundle
      // nicht heraus (404 "nicht verfügbar"). Das ist Absicht: ohne
      // Beziehung bekommt niemand die Schlüssel eines Fremden.
      final match = await beziehungAufbauen(env, client, tokenA!, tokenB!);
      expect(
        match,
        isTrue,
        reason:
            'Der beidseitige Like muss sofort einen Match ergeben - '
            'vorher blieb der Like liegen.',
      );

      // Die Puppen nutzen nie die App - ihr PreKey-Bundle muss also
      // hier veröffentlicht werden (genau wie die App es nach dem
      // Login tut). Ohne Bundle gibt es nur 404.
      expect(
        await bundleVeroeffentlichen(env, client, tokenB),
        isTrue,
        reason: 'B muss sein PreKey-Bundle veröffentlichen koennen.',
      );
      await bundleVeroeffentlichen(env, client, tokenA);

      // Das echte Bundle holen - genau so wie die App es macht.
      //
      // WIEDERHOLUNG MIT FRISCHEM MATERIAL (24.12.2026): die anderen
      // Live-Test-Dateien publizieren ebenfalls und das Projekt
      // erlaubt nur eine Sitzung pro Nutzer - bei einem unglücklichen
      // Zeitpunkt passt der geholte Bundle dann nicht zur Prüfung
      // (InvalidKeyException) oder der Token ist bereits ausgebaut.
      // Neu veröffentlichen, neu holen, kurz warten - das ist der
      // Zustand, den auch die App beim Wiederholen herstellt.
      Object? letzterFehler;
      Map<String, dynamic>? b;
      for (var versuch = 0; versuch < 3; versuch++) {
        if (versuch > 0) {
          await Future<void>.delayed(Duration(seconds: 4 * versuch));
          await bundleVeroeffentlichen(env, client, tokenB);
        }
        final antwort = await client.get(
          Uri.parse('${env['SUPABASE_URL']!}/functions/v1/prekeys/$kontoB'),
          headers: {
            'apikey': publishableKey(env)!,
            'Authorization': 'Bearer $tokenA',
          },
        );
        if (antwort.statusCode != 200) {
          letzterFehler = 'Abruf HTTP ${antwort.statusCode}: ${antwort.body}';
          continue;
        }
        b = jsonDecode(antwort.body) as Map<String, dynamic>;
        final identityKey = IdentityKey.fromBytes(
          base64Decode(b['identityKeyPublic'] as String),
          0,
        );
        final signedPreKey = Curve.decodePoint(
          base64Decode(b['signedPreKeyPublic'] as String),
          0,
        );
        final signatur = base64Decode(b['signedPreKeySignature'] as String);

        if (!Curve.verifySignature(
          identityKey.publicKey,
          signedPreKey.serialize(),
          signatur,
        )) {
          letzterFehler = 'Die Signatur des Signed Pre Keys passt nicht.';
          continue;
        }

        // Und die Sitzung baut wirklich auf.
        final store = InMemorySignalProtocolStore(
          IdentityKeyPair(
            IdentityKey(Curve.generateKeyPair().publicKey),
            Curve.generateKeyPair().privateKey,
          ),
          31337,
        );
        final builder = SessionBuilder.fromSignalStore(
          store,
          SignalProtocolAddress(kontoB, 1),
        );
        try {
          await builder.processPreKeyBundle(
            PreKeyBundle(
              b['registrationId'] as int,
              1,
              b['preKeyId'] as int,
              Curve.decodePoint(base64Decode(b['preKeyPublic'] as String), 0),
              b['signedPreKeyId'] as int,
              signedPreKey,
              signatur,
              identityKey,
            ),
          );
          letzterFehler = null;
          break;
        } catch (e) {
          letzterFehler = 'Sitzungsbau: $e';
        }
      }
      expect(
        letzterFehler,
        isNull,
        reason:
            'Nach mehreren Versuchen mit frischem Bundle: '
            '$letzterFehler',
      );
    },
    skip: liveTestsLaufen(env) ? null : 'Ohne .env und ohne LIVE_KONTO_A/LIVE_KONTO_B gibt es keinen Server und keine Schluessel.',
  );
}
