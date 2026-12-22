// Die Zertifikatsprüfung (Pinning) am Prüfstein des Aufrufs.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/utils/security/cert_pinning.dart die eigentliche Prüfung offen:
// [CertPinning.verifyCertificate] war nie aufgerufen worden (Zeilen
// 85-97), die Zurückweisungs-Meldungen der beiden Clients (Zeilen 170,
// 195) ebenso wenig wie der Aussteller-Fallback (Zeilen 212-227).
//
// DER GRUND: Hier hängt der Man-in-the-Middle-Schutz. Zwei Zustände
// müssen stimmen:
//   * außerhalb des Rotationsfensters zählt NUR der exakte Leaf-Pin -
//     jeder andere Zertifikats-Hash bricht die Verbindung ab,
//   * INNERHALB des Fensters darf der Aussteller-Fallback fangen - aber
//     nur, wenn Aussteller, Ziel-Host und Gültigkeitszeitraum alle
//     zusammenpassen (Audit M-9: exakter CN + Organisation).
//
// DER WEG, die Clients zu prüfen: [X509Certificate] ist eine reine
// Schnittstelle, aber den Zurückweisungs-Callback eines echten
// [HttpClient] kann man nicht aufrufen - es gibt nur einen Setter. Der
// Test stellt deshalb einen EIGENEN TLS-Server mit selbstgebasteltem
// Zertifikat auf (Schleife 127.0.0.1) und verbindet sich dorthin.
// Genau so läuft der Handschlag auch auf dem Gerät: das Zertifikat
// wird gezeigt, geprüft, abgelehnt - und die Meldung des Dienstes
// verrät, welcher Zweig lief.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein unbekannter Host wird abgelehnt (es gibt keine Pins),
//   * ein Pin-Mismatch außerhalb des Fensters wird abgelehnt,
//   * im Fenster fängt der Aussteller-Fallback - bei passendem
//     Aussteller, Host und Gültigkeit,
//   * fremder Aussteller, abgelaufene Gültigkeit und falscher Host
//     werden jeweils einzeln abgelehnt,
//   * der Client ohne Pins lehnt den echten Handschlag ab und meldet
//     den fehlenden Prüfstein,
//   * der gepinnte Client meldet den Pin-Mismatch und bricht ab,
//   * die Hilfen zum Rotationsfenster passen zum Ablaufdatum des Leafs.
//
// NICHT ABDECKBAR HIER: der Zweig "exakter Pin passt" (Zeile 94, der
// return true) - er braucht die echten DER-Bytes des Serverzertifikats
// (SHA-256 ist nicht umkehrbar). Der Vergleich selbst läuft bei jedem
// Aufruf.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/utils/security/cert_pinning.dart';
import 'package:thestia/utils/security/cert_pins.dart';

/// Der Host, für den die App Pins führt.
const String _host = 'jftuigjbmmuvrckbchqo.supabase.co';

/// Das selbstgebaute Zertifikat des Test-Servers (CN=localhost,
/// gültig bis 2126). Es gehört zu KEINEM gepinnten Hash - genau das
/// ist der Zustand, den der Client ablehnen muss.
const String _testZertifikatPem = '''
-----BEGIN CERTIFICATE-----
MIIDCTCCAfGgAwIBAgIUEBvH4RJEARkEp325JsGL5VhSG0MwDQYJKoZIhvcNAQEL
BQAwFDESMBAGA1UEAwwJbG9jYWxob3N0MCAXDTI2MTEzMDIxMDE0OFoYDzIxMjYx
MTA3MjEwMTQ4WjAUMRIwEAYDVQQDDAlsb2NhbGhvc3QwggEiMA0GCSqGSIb3DQEB
AQUAA4IBDwAwggEKAoIBAQCt28Ge+diTl6uUwjAYhCIrqcBxXbLIneaucG5jxj10
xNmt+/1j0bLd01BIaVcRYPxzhVmAyFQzBFcHkagzfPM6MfMdYlVePf9uy0xaVqnc
Qf6tGZAt3tVizIOYjzOkPv90AA6gh7+KV49u2eimM/1lmg+tdCbhdslj1QVSXjkK
pZOV9A4lLghqAW827+7i+8Z/3yRr6hCyyiXDjixhlKDR7Cq3C2HsbwKesE+5iIs6
SQBxgQlDKkPv8YcMFmkB0patClkjQIuSouVq1obWIbbjjVDRRjR32VPzDkja2adU
LIy+FtjQ1BuMCGq+I9eedWU9e1LzwxkXD/mi0uOOgumlAgMBAAGjUTBPMAwGA1Ud
EwEB/wQCMAAwGgYDVR0RBBMwEYIJbG9jYWxob3N0hwR/AAABMA4GA1UdDwEB/wQE
AwIFoDATBgNVHSUEDDAKBggrBgEFBQcDATANBgkqhkiG9w0BAQsFAAOCAQEAabOJ
PTy1LcZuhBANefzxXUOb1tKrLjoSJ8TBaQ/ejqEWpksmvigR0FqxiXQpE8v3hw1h
ALyEpmq+F6KEPV6Nxx7J7QPhlB/8w3v07WpT+PgBrJZYOHNdIFKjM75udhxSnm35
K7C43jKmaQISMu4A8JYNkAOo0JxK47E74MSC2nxGEMvcrrIresUz1E5mKvAcE7Qj
qEw++7NWIzFgjnFtB7CWSqB9fUbhzyR4nuYNC8XBeyPhMM6ThChZ2/8nq/tqwbWJ
JoWwPiubZBn2UQOd47MU0ZKCvvEcXR3VqRulqTEl6h49Rx2b4e2G5XrYIcAwG2Q8
AglF72TZXf/+iNPQbw==
-----END CERTIFICATE-----
''';

/// Der Private Schlüssel zum Test-Zertifikat (nur im Test, nur lokal).
const String _testSchluesselPem = '''
-----BEGIN RSA PRIVATE KEY-----
MIIEpAIBAAKCAQEArdvBnvnYk5erlMIwGIQiK6nAcV2yyJ3mrnBuY8Y9dMTZrfv9
Y9Gy3dNQSGlXEWD8c4VZgMhUMwRXB5GoM3zzOjHzHWJVXj3/bstMWlap3EH+rRmQ
Ld7VYsyDmI8zpD7/dAAOoIe/ilePbtnopjP9ZZoPrXQm4XbJY9UFUl45CqWTlfQO
JS4IagFvNu/u4vvGf98ka+oQssolw44sYZSg0ewqtwth7G8CnrBPuYiLOkkAcYEJ
QypD7/GHDBZpAdKWrQpZI0CLkqLlataG1iG2441Q0UY0d9lT8w5I2tmnVCyMvhbY
0NQbjAhqviPXnnVlPXtS88MZFw/5otLjjoLppQIDAQABAoIBAACnvmASAv3zaWMj
JDlDbjmJ5z7GIqFc7vyjUdcwbRTelQ9xzq+sn6b0X+4V740SN4Fb9E1m8+JJVuah
ZufixavnekoXD8lOJINPYtdIUlWRLhuK6B80Isu/h5Nwnro0vpO6WFPEjzU/RTwe
uCDAO2lBnmOB94+L+hBVQjLgRgjDO2MAVd4yv3q1jfAX9MzfI7hCt0JmflMuOE7x
7RJC3i8bKb2GrhBZPmQOxp8A+wq/u26Rzyk9z1/KCzwYXm+7h5+24h8kQk5wu2qQ
Xg5vSEOCgkbgaL2Wjnv7W4lnZcjAQiiOs2rku8lOWObQpKo7i1uAUVfjXskbnWFx
3CKNe4ECgYEA8vGIdXwYz4uMxp1M9+mm6K7UsAKSZrd5IU2nxRqGvng53AQlxhYL
rtt5dhW6nTQiGmyb1lta0TPtiqkb6y+aNNJ9mJ4G3rkrzTBjtCwCaUk/RQHd994w
vNoxbldLjk70XJLoz8c/FufXc7C+QhhEs83sfg5CZ+csKfvLJlyq+CECgYEAtzO8
kuzZcWYxp+2ynw4fZSzVDrheKtZ599oxAoyO+jciZtvrN0YBIrzSpgvcZHVI6dom
xgbu8I8D9gYcJJUa/hpIhGGXhtAY7W11Sg9XlVUZaLCjtd3BY8Dt731njfvY7gcM
5S68vAy7oeVyj28r75MiKrUWRvmUiRzvTNT18QUCgYEAoeT1E52MBxquyFhgx0CM
OrjvAQ/lsc+IR/ow1/eSXXFO1WBqL7PXO0IEkf1u632nUEaaHuGoBot9O47wDO0e
7R5sFf0RBPEO0GDzwEgnnzPxlrHk0l3dyqv4jthbgEz7KIm53WSglUoQWIcqcm8r
sUqD04j7FbSGyL+DpF/SiyECgYB7SF+P577z5rdnsDdRfal25lKB02PbI/Vz6uqs
MnZMvylxWnDRA1TkUXjXsIehOqPUaq9I94V3cGZT+wyZOZWuhXVjUGEtoYAE1nHl
Yqmnnlq47pVcX1wyirQTQ6qaC26Rz0DIQUlUqqThb4xGJaPFVpfZcX8KSA3CrywB
4hWXGQKBgQDaj43lqhy4zpOxyT20CZqikNKLIvUtHF8xfGHBZcNywgWJ+4RrKPSA
bL0ZBv539DDAb478sJEjZUTbeIcvq9E02UcRi7k8dDafzsvfoN+2vE5TojS7AXQZ
Nai/YwzU4F7+KvjasZFEZ3CwV44W8H18D3rIlzLgCEmGkHsJYvPvFg==
-----END RSA PRIVATE KEY-----
''';

/// Ein Zertifikat mit festen Angaben (Schnittstelle aus dart:io).
class _Zertifikat implements X509Certificate {
  _Zertifikat({
    required List<int> derBytes,
    required this.issuer,
    required this.startValidity,
    required this.endValidity,
  }) : der = Uint8List.fromList(derBytes);

  @override
  final Uint8List der;

  @override
  final String issuer;

  @override
  final DateTime startValidity;

  @override
  final DateTime endValidity;

  @override
  String get pem => '-----BEGIN CERTIFICATE----- (Test)';

  @override
  Uint8List get sha1 => Uint8List.fromList(List<int>.filled(20, 1));

  @override
  String get subject => 'CN=test';
}

void main() {
  /// Der Aussteller des gepinnten Leafs (CN + Organisation).
  const korrekterAussteller = 'CN=WE1, O=Google Trust Services';

  /// Ein Zertifikat, dessen Bytes KEINEN der gepinnten Hashes ergeben.
  _Zertifikat fremdesZertifikat({
    String issuer = korrekterAussteller,
    DateTime? gueltigVon,
    DateTime? gueltigBis,
  }) {
    final jetzt = DateTime.now();
    return _Zertifikat(
      derBytes: List<int>.generate(64, (i) => (i * 7 + 3) % 256),
      issuer: issuer,
      startValidity: gueltigVon ?? jetzt.subtract(const Duration(days: 30)),
      endValidity: gueltigBis ?? jetzt.add(const Duration(days: 30)),
    );
  }

  group('Die Prüfung eines Zertifikats', () {
    test('ein unbekannter Host wird abgelehnt', () {
      final erg = CertPinning.verifyCertificate(
        expectedHost: 'gibt-es-nicht.example',
        cert: fremdesZertifikat(),
        certHost: 'gibt-es-nicht.example',
        now: DateTime.utc(2026, 12, 15),
      );

      expect(
        erg,
        isFalse,
        reason:
            'Für einen Host ohne Pins gibt es nichts zu prüfen - eine '
            'Verbindung ohne Nachweis wäre ein offenes Tor.',
      );
    });

    test('ein Pin-Mismatch außerhalb des Rotationsfensters wird abgelehnt', () {
      // DER ZUSTAND VOR DEM FENSTER: Der Leaf ist noch gültig, das
      // gepinnte Zertifikat passt aber nicht - dann zählt nur der Pin.
      final erg = CertPinning.verifyCertificate(
        expectedHost: _host,
        cert: fremdesZertifikat(),
        certHost: _host,
        now: DateTime.utc(2026, 11, 1),
      );

      expect(
        erg,
        isFalse,
        reason:
            'Wer das Rotationsfenster verfehlt, bekommt keine Verbindung - '
            'sonst wäre der Leaf-Pin faktisch optional (Audit 16.11.2026).',
      );
    });

    test('im Rotationsfenster fängt der Aussteller-Fallback', () {
      // DAS FENSTER: 45 Tage vor bis 14 Tage nach dem Ablauf des
      // gepinnten Leafs. Das Datum wird aus dem EINTRAG gerechnet -
      // ein fest verdrahtetes Datum bricht bei jeder Rotation neu
      // (22.12.2026 nach der Erneuerung genau das erlebt). Der
      // Ablaufzeitpunkt selbst liegt sicher im Fenster.
      final ablauf = CertPinning.pinnedLeafValidUntil(_host)!;
      final erg = CertPinning.verifyCertificate(
        expectedHost: _host,
        cert: fremdesZertifikat(),
        certHost: _host,
        now: ablauf,
      );

      expect(
        erg,
        isTrue,
        reason:
            'Im Fenster rotieren die Zertifikate - ein frisches Zertifikat '
            'dieselben Ausstellers für denselben Host muss angenommen '
            'werden, sonst verlieren alle Nutzer nach der Erneuerung den '
            'Zugang.',
      );
    });

    test('ein fremder Aussteller wird auch im Fenster abgelehnt', () {
      final erg = CertPinning.verifyCertificate(
        expectedHost: _host,
        cert: fremdesZertifikat(issuer: 'CN=Fremde CA, O=Unbekannt'),
        certHost: _host,
        now: DateTime.utc(2026, 12, 15),
      );

      expect(
        erg,
        isFalse,
        reason:
            'Ein kompromittierter Aussteller darf das Fenster nicht '
            'ausnutzen - genau davor schützt die Gegenprobe (Audit M-9).',
      );
    });

    test('ein abgelaufenes Zertifikat wird abgelehnt', () {
      final erg = CertPinning.verifyCertificate(
        expectedHost: _host,
        cert: fremdesZertifikat(
          gueltigVon: DateTime.utc(2026, 1, 1),
          gueltigBis: DateTime.utc(2026, 6, 1),
        ),
        certHost: _host,
        now: DateTime.utc(2026, 12, 15),
      );

      expect(
        erg,
        isFalse,
        reason:
            'Ein Zertifikat außerhalb seines Gültigkeitszeitraums ist kein '
            'Nachweis - auch nicht vom richtigen Aussteller.',
      );
    });

    test('ein Zertifikat für einen anderen Host wird abgelehnt', () {
      final erg = CertPinning.verifyCertificate(
        expectedHost: _host,
        cert: fremdesZertifikat(),
        certHost: 'andere-akte.example',
        now: DateTime.utc(2026, 12, 15),
      );

      expect(
        erg,
        isFalse,
        reason:
            'Aussteller und Gültigkeit passen, aber der Name gehört einem '
            'anderen Rechner - dann ist die Verbindung trotzdem nicht die '
            'gesuchte.',
      );
    });
  });

  group('Der echte Handschlag gegen einen fremden TLS-Server', () {
    late SecureServerSocket server;

    setUp(() async {
      final kontext = SecurityContext()
        ..useCertificateChainBytes(utf8.encode(_testZertifikatPem))
        ..usePrivateKeyBytes(utf8.encode(_testSchluesselPem));
      server = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        kontext,
      );
      server.listen(
        (socket) => socket.destroy(),
        onError: (Object _) {
          // DER ABGEBROCHENE HANDSCHLAG: Der Client meldet das
          // Zertifikat und trennt - der Server meldet das als Fehler auf
          // dem Strom. Das ist hier KEIN Testfehler, sondern der Erfolg.
        },
        cancelOnError: true,
      );
    });

    tearDown(() => server.close());

    /// Verbindet sich zum Test-Server und liefert, ob es geklappt hat,
    /// zusammen mit der aufgezeichneten Ausgabe des Dienstes.
    Future<({bool verbunden, String ausgabe})> verbinden(
      HttpClient client,
    ) async {
      final zeilen = <String>[];
      final vorher = debugPrint;
      debugPrint = (nachricht, {wrapWidth}) {
        if (nachricht != null) zeilen.add(nachricht);
      };
      try {
        final anfrage = await client.getUrl(
          Uri.parse('https://127.0.0.1:${server.port}/'),
        );
        final antwort = await anfrage.close();
        await antwort.drain<void>();
        return (verbunden: true, ausgabe: zeilen.join('\n'));
      } catch (_) {
        return (verbunden: false, ausgabe: zeilen.join('\n'));
      } finally {
        debugPrint = vorher;
      }
    }

    test(
      'der Client ohne Pins lehnt ab und meldet den fehlenden Prüfstein',
      () async {
        final client = CertPinning.pinnedHttpClient('kein-pinn.example');
        addTearDown(() => client.close(force: true));

        final erg = await verbinden(client);

        expect(
          erg.verbunden,
          isFalse,
          reason:
              'Ohne Pins gibt es keinen Prüfstein - der Client darf sich '
              'trotzdem nicht verbinden (Fail-closed, kein Rückfall auf den '
              'System-Vertrauensspeicher).',
        );
        expect(
          erg.ausgabe,
          contains('Keine Pins für'),
          reason:
              'Die Ablehnung muss nachvollziehbar sein - ohne Meldung wüsste '
              'niemand, warum die Verbindung zustande kam oder nicht.',
        );
      },
    );

    test('der gepinnte Client meldet den Pin-Mismatch und bricht ab', () async {
      final client = CertPinning.pinnedHttpClient(_host);
      addTearDown(() => client.close(force: true));

      final erg = await verbinden(client);

      expect(
        erg.verbunden,
        isFalse,
        reason:
            'Das fremde Zertifikat gehört nicht zu den gepinnten Hashes - '
            'die Verbindung muss abgebrochen werden, auch wenn Zertifikat '
            'und Name formal in Ordnung sind.',
      );
      expect(
        erg.ausgabe,
        contains('Pin-Mismatch'),
        reason:
            'Der Mismatch wird als möglicher MITM-Angriff gemeldet - diese '
            'Meldung ist die Spur, die ein Prüfer braucht.',
      );
    });
  });

  group('Die Hilfen zum Rotationsfenster', () {
    test('das Fenster liegt um das Ablaufdatum des Leafs', () {
      final fenster = CertPinning.rotationWindowFor(_host);
      final blatt = CertPinning.pinnedLeafValidUntil(_host);

      expect(fenster, isNotNull);
      expect(blatt, isNotNull);
      expect(
        fenster!.to.difference(blatt!).inDays,
        kRotationGraceDays,
        reason:
            'Nach dem Ablauf hat das gepinnte Zertifikat noch '
            '$kRotationGraceDays Tage Nachlauf - länger nicht.',
      );
      expect(
        fenster.from.difference(blatt).inDays,
        -kRotationLeadDays,
        reason:
            'Vor dem Ablauf läuft das Fenster $kRotationLeadDays Tage '
            "früh - dann stellt Let's Encrypt das neue Zertifikat aus.",
      );
    });

    test('ein unbekannter Host hat kein Fenster', () {
      expect(
        CertPinning.rotationWindowFor('gibt-es-nicht.example'),
        isNull,
        reason: 'Ohne Pins gibt es auch nichts, was rotieren könnte.',
      );
      expect(CertPinning.pinnedCertHashesFor('gibt-es-nicht.example'), isEmpty);
    });

    test('die gepinnten Hashes sind gültiges Base64 mit 32 Bytes', () {
      for (final host in kPinnedHosts.keys) {
        for (final hash in CertPinning.pinnedCertHashesFor(host)) {
          expect(
            base64Decode(hash),
            hasLength(32),
            reason: 'Der Pin von $host muss ein SHA-256-Hash sein.',
          );
        }
      }
    });
  });
}
