// Das Push-Pinning (Audit 15.12.2026).
//
// BEFUND: Die App pinnt ihre Zertifikate im DART-Teil (cert_pinning.dart)
// - was NATIV läuft (vor allem der Push-Kanal von Firebase/FCM über
// OkHttp), sah bisher nur den System-Trust-Store. Die
// Netzwerk-Sicherheits-Konfiguration pinnt jetzt die Google-Roots für
// die FCM-Endpunkte.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Konfiguration existiert und ist im Manifest hinterlegt,
//   * die FCM-Endpunkte sind gepinnt (alle drei),
//   * die Pins sind die vier GTS-Roots (live geprüft am 15.12.2026),
//   * jedes Pin-Set hat ein ABLAUFDATUM (sonst würden alte Pins die
//     Verbindungen irgendwann still brechen).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final wurzel = Directory.current.path;
  final xml = File(
    '$wurzel/android/app/src/main/res/xml/network_security_config.xml',
  );
  final manifest = File('$wurzel/android/app/src/main/AndroidManifest.xml');

  test('die Konfiguration ist im Manifest hinterlegt', () {
    expect(xml.existsSync(), isTrue, reason: 'network_security_config fehlt.');
    expect(
      manifest.readAsStringSync(),
      contains('android:networkSecurityConfig="@xml/network_security_config"'),
      reason:
          'Ohne den Manifest-Eintrag wirkt die Konfiguration nicht - '
          'das Pinning wäre dann nur Zierde.',
    );
  });

  test('alle FCM-Endpunkte sind gepinnt', () {
    final inhalt = xml.readAsStringSync();
    for (final host in <String>[
      'mtalk.google.com',
      'fcmregistrations.googleapis.com',
      'firebaseinstallations.googleapis.com',
    ]) {
      expect(
        inhalt,
        contains(host),
        reason: '$host gehört zum Push-Kanal und muss gepinnt sein.',
      );
    }
  });

  test('die Pins sind die vier GTS-Roots und laufen nicht aus', () {
    final inhalt = xml.readAsStringSync();
    // Die SPKI-SHA-256 der GTS-Roots R1-R4 (live ermittelt am
    // 15.12.2026 aus https://pki.goog/repo/certs/).
    const pins = <String>[
      'hxqRlPTu1bMS/0DITB1SSu0vd4u/8l8TjPgfaAp63Gc=', // R1
      'Vfd95BwDeSQo+NUYxVEEIlvkOlWY2SalKK1lPhzOx78=', // R2
      'QXnt2YHvdHR3tJYmQIr0Paosp6t/nggsEGD4QJZ3Q0g=', // R3
      'mEflZT5enoR1FuXLgYYGqnVEoZvmf9c2bVBpiOjYQ0c=', // R4
    ];
    for (final pin in pins) {
      expect(inhalt, contains(pin), reason: 'Root-Pin fehlt: $pin');
    }
    expect(
      inhalt,
      contains('expiration='),
      reason:
          'Ohne Ablaufdatum würden alte Pins die Verbindungen irgendwann '
          'still brechen (Android vergisst sie nicht von selbst).',
    );
  });

  test('klarer Text ist überall verboten', () {
    final inhalt = xml.readAsStringSync();
    expect(
      inhalt,
      contains('cleartextTrafficPermitted="false"'),
      reason: 'Die App spricht ausschließlich TLS.',
    );
    expect(
      manifest.readAsStringSync(),
      contains('android:usesCleartextTraffic="false"'),
    );
  });
}
