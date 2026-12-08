// Die Play-Integrity-Attestierung (v0.9.0, nachgezogen am 29.11.2026).
//
// ANLASS (29.11.2026): Die Coverage-Messung zeigte für
// lib/services/auth/play_integrity_service.dart 38 Prozent - und die
// Datei hängt an der Video-Verifizierung (manipulationsschutz).
//
// WAS HIER GEPRÜFT WIRD:
//   * der Channel liefert das Token (mit der Nonce im Aufruf),
//   * ein PlatformException ergibt null (kein harter Fehler),
//   * jeder andere Fehler ergibt ebenfalls null,
//   * ohne Android gibt es gar kein Token (der Aufrufer nutzt dann die
//     manuelle Queue) - und KEINEN Absturz.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/services/auth/play_integrity_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const kanal = MethodChannel('thestia/integrity');
  final nachrichten = <MethodCall>[];

  /// Setzt den Ersatz für den nativen Aufruf.
  void setzeAntwort(Future<Object?> Function(MethodCall) antwort) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(kanal, (anruf) async {
          nachrichten.add(anruf);
          return antwort(anruf);
        });
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(kanal, null);
    nachrichten.clear();
  });

  group('fetchViaChannel', () {
    test('liefert das Token des Kanals', () async {
      setzeAntwort((_) async => 'das-token');

      final token = await PlayIntegrityService.fetchViaChannel('nonce-123');

      expect(token, 'das-token');
      expect(nachrichten, hasLength(1));
      expect(nachrichten.first.method, 'requestToken');
      expect(
        (nachrichten.first.arguments as Map<Object?, Object?>)['nonce'],
        'nonce-123',
        reason:
            'Die Nonce muss mitgegeben werden - sonst ist das Token nutzlos.',
      );
    });

    test('ein PlatformException ergibt null', () async {
      setzeAntwort(
        (_) async => throw PlatformException(
          code: 'nicht_verfuegbar',
          message: 'kein Play Integrity',
        ),
      );

      expect(await PlayIntegrityService.fetchViaChannel('n'), isNull);
    });

    test('jeder andere Fehler ergibt ebenfalls null', () async {
      setzeAntwort((_) async => throw StateError('kaputt'));

      expect(await PlayIntegrityService.fetchViaChannel('n'), isNull);
    });

    test(
      'ein leeres Token bleibt leer (requestToken macht daraus null)',
      () async {
        setzeAntwort((_) async => '');

        expect(await PlayIntegrityService.fetchViaChannel('n'), '');
      },
    );
  });

  group('requestToken', () {
    test('ohne Android gibt es kein Token (aber auch keinen Fehler)', () async {
      // DER WEG: Der Test läuft nicht auf Android - das ist der Weg,
      // den F-Droid-Build und die Web-Variante gehen.
      var aufgerufen = false;
      setzeAntwort((_) async {
        aufgerufen = true;
        return 'token';
      });

      final ergebnis = await PlayIntegrityService.requestToken();

      expect(ergebnis, isNull);
      expect(
        aufgerufen,
        isFalse,
        reason: 'Ohne Android wird der native Teil gar nicht gefragt.',
      );
    });

    test('mit erlaubter Plattform kommen Token und Nonce', () async {
      setzeAntwort((_) async => 'das-token');

      final ergebnis = await PlayIntegrityService.requestToken(
        plattformErlaubt: true,
      );

      expect(ergebnis, isNotNull);
      expect(ergebnis!.token, 'das-token');
      expect(
        ergebnis.nonce.length,
        44,
        reason: 'Die Nonce sind 32 Zufalls-Bytes in base64url.',
      );
      expect(
        (nachrichten.first.arguments as Map<Object?, Object?>)['nonce'],
        ergebnis.nonce,
        reason: 'Die Nonce im Aufruf ist die Nonce im Ergebnis.',
      );
    });

    test('zwei Aufrufe haben zwei verschiedene Nonces', () async {
      setzeAntwort((_) async => 'das-token');

      final erster = await PlayIntegrityService.requestToken(
        plattformErlaubt: true,
      );
      final zweiter = await PlayIntegrityService.requestToken(
        plattformErlaubt: true,
      );

      expect(erster!.nonce, isNot(zweiter!.nonce));
    });

    test(
      'die serverseitige Nonce geht an den Kanal und kommt zurueck',
      () async {
        // SECURITY-AUDIT 08.12.2026 (H-4): Die Nonce kommt vom Server
        // (an die Nutzer-ID gebunden, einmalig). Der Client darf sie
        // nicht mehr selbst erfinden - der Server nimmt solche nicht an.
        setzeAntwort((_) async => 'das-token');

        final ergebnis = await PlayIntegrityService.requestToken(
          plattformErlaubt: true,
          serverNonce: 'server-nonce-1',
        );

        expect(ergebnis!.nonce, 'server-nonce-1');
        expect(
          (nachrichten.first.arguments as Map<Object?, Object?>)['nonce'],
          'server-nonce-1',
          reason:
              'Die Nonce im Token-Aufruf muss die serverseitige Nonce sein.',
        );
      },
    );

    test('ein leeres Token ergibt null', () async {
      setzeAntwort((_) async => '');

      expect(
        await PlayIntegrityService.requestToken(plattformErlaubt: true),
        isNull,
      );
    });

    test('ein Fehler ergibt null (kein harter Fehler)', () async {
      setzeAntwort((_) async => throw PlatformException(code: 'kaputt'));

      expect(
        await PlayIntegrityService.requestToken(plattformErlaubt: true),
        isNull,
      );
    });
  });
}
