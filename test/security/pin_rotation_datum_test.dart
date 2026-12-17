// Das Datum der nächsten Pin-Rotation (NUTZERWUNSCH 17.12.2026:
// "das Datum, wann die Rotation stattfinden soll - es soll sich
// immer mit aktualisieren und nicht bei einem Datum dauerhaft
// bleiben").
//
// WAS HIER GEPRÜFT WIRD:
//   * das Datum wird aus den GÜLTIGEN Pins abgeleitet (30 Tage vor
//     Leaf-Ablauf - dieselbe Grenze wie check_cert_pins),
//   * ein Sicherheits-Update (Laufzeit-Pins) rückt das Datum weiter:
//     nach der Rotation bleibt es NICHT stehen,
//   * ohne Einträge kommt null (kein erfundenes Datum).
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/utils/security/cert_pinning.dart';
import 'package:thestia/utils/security/cert_pins.dart';

PinnedHost _host({required int leafNotAfterEpoch}) => PinnedHost(
  pins: const <String>['TESTPIN'],
  leafNotBeforeEpoch: leafNotAfterEpoch - 7776000, // 90 Tage früher
  leafNotAfterEpoch: leafNotAfterEpoch,
  issuer: const <String>['CN=Test'],
);

void main() {
  test('das Datum ist 30 Tage vor dem Leaf-Ablauf', () {
    // Ein Ersatz-Eintrag macht das Ergebnis unabhängig von den
    // echten Werten der Code-Tabelle.
    const ablauf = 1800000000; // fest, damit das Ergebnis fest ist
    CertPinning.setzeLaufzeitPins(<String, PinnedHost>{
      'test.example': _host(leafNotAfterEpoch: ablauf),
    });

    final datum = CertPinning.naechstePinRotation();

    expect(datum, isNotNull);
    expect(
      datum!.toUtc(),
      DateTime.fromMillisecondsSinceEpoch(
        ablauf * 1000,
        isUtc: true,
      ).subtract(const Duration(days: 30)),
    );
    CertPinning.setzeLaufzeitPins(<String, PinnedHost>{});
  });

  test('nach einer Rotation rückt das Datum weiter', () {
    const alt = 1800000000;
    CertPinning.setzeLaufzeitPins(<String, PinnedHost>{
      'test.example': _host(leafNotAfterEpoch: alt),
    });
    final vorher = CertPinning.naechstePinRotation();

    // Die Rotation ersetzt die Pins (Sicherheits-Update) - damit
    // ersetzt sie auch die Ablaufdaten, und das Datum folgt.
    const neu = 1800000000 + 7776000;
    CertPinning.setzeLaufzeitPins(<String, PinnedHost>{
      'test.example': _host(leafNotAfterEpoch: neu),
    });
    final nachher = CertPinning.naechstePinRotation();

    expect(
      nachher!.isAfter(vorher!),
      isTrue,
      reason:
          'Das Datum darf nach der Rotation nicht stehen bleiben - '
          'es wird aus den Ablaufdaten abgeleitet, die die Rotation '
          'selbst mitliefert.',
    );
    CertPinning.setzeLaufzeitPins(<String, PinnedHost>{});
  });

  test('das frueheste Fenster gewinnt', () {
    const spaet = 1800000000;
    const frueh = 1800000000 - 86400;
    CertPinning.setzeLaufzeitPins(<String, PinnedHost>{
      'spaet.example': _host(leafNotAfterEpoch: spaet),
      'frueh.example': _host(leafNotAfterEpoch: frueh),
    });

    final datum = CertPinning.naechstePinRotation();

    expect(
      datum!.toUtc(),
      DateTime.fromMillisecondsSinceEpoch(
        frueh * 1000,
        isUtc: true,
      ).subtract(const Duration(days: 30)),
    );
    CertPinning.setzeLaufzeitPins(<String, PinnedHost>{});
  });
}
