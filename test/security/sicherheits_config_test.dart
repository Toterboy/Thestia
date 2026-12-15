// Die signierte Sicherheits-Konfiguration (Nutzerwunsch 15.12.2026:
// "Sicherheitsupdates in der App statt jedes Mal ein neues Release").
//
// WAS HIER GEPRÜFT WIRD:
//   * eine gültig signierte Konfiguration wird angenommen,
//   * ein manipulierter Klartext wird abgelehnt (fail-closed),
//   * ein fremder Schlüssel wird abgelehnt,
//   * ohne eingebauten Vertrauensanker passiert NICHTS,
//   * die kanonische Form ist stabil (sortierte Schlüssel),
//   * ein Update wird angezeigt, nach dem Anwenden nicht mehr,
//   * die Zertifikats-Pins werden zur Laufzeit ersetzt,
//   * die Protokoll-Version reist im Envelope mit (Feld `pv`).
//
// DER WEG: Das Schlüsselpaar erzeugt der Test selbst (ML-DSA-65) -
// die Krypto-Primitiven selbst prüft das Paket mit NIST-Vektoren.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pqcrypto/pqcrypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/services/chat/protokoll_version.dart';
import 'package:thestia/services/chat/signal_envelope.dart';
import 'package:thestia/services/security/sicherheits_config.dart';
import 'package:thestia/services/security/sicherheits_config_service.dart';
import 'package:thestia/utils/security/cert_pinning.dart';
import 'package:thestia/widgets/common/sicherheits_update_dialog.dart';

/// Ein Schlüsselpaar für die Tests.
({String oeffentlich, String privat, Uint8List rohOeffentlich})
schluesselPaar() {
  final (oeffentlich, privat) = MlDsa.generateKeyPair(DilithiumParams.mlDsa65);
  return (
    oeffentlich: base64Encode(oeffentlich),
    privat: base64Encode(privat),
    rohOeffentlich: oeffentlich,
  );
}

/// Signiert [daten] und gibt (rohtext, signatur) zurück.
(String, String) signiere(Map<String, dynamic> daten, Uint8List privat) {
  final rohtext = SicherheitsConfig.kanonisch(daten);
  final signatur = MlDsa.sign(
    privat,
    Uint8List.fromList(utf8.encode(rohtext)),
    DilithiumParams.mlDsa65,
  );
  return (rohtext, base64Encode(signatur));
}

/// Ein kleines Beispiel-Payload.
Map<String, dynamic> beispiel({int version = 2}) => <String, dynamic>{
  'version': version,
  'protokollVersion': 1,
  'minProtokollVersion': 1,
  'brauchtNeustart': false,
  'certPins': <String, dynamic>{
    'beispiel.test': <String, dynamic>{
      'pins': <String>['AQID'],
      'leafNotBeforeEpoch': 1767225600,
      'leafNotAfterEpoch': 1774051200,
      'issuer': <String>['CN=R11'],
    },
  },
  'features': <String, dynamic>{'transit_spark_enabled': true},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Die Signatur der Sicherheits-Konfiguration', () {
    test('eine gültig signierte Konfiguration wird angenommen', () {
      final schluessel = schluesselPaar();
      final (rohtext, signatur) = signiere(
        beispiel(),
        base64Decode(schluessel.privat),
      );

      final config = SicherheitsConfig.pruefe(
        rohtext: rohtext,
        signaturBase64: signatur,
        oeffentlichBase64: schluessel.oeffentlich,
      );

      expect(config.version, 2);
      expect(config.certPins.keys, <String>['beispiel.test']);
      expect(config.certPins['beispiel.test']!.pins, <String>['AQID']);
      expect(config.features['transit_spark_enabled'], isTrue);
      expect(config.brauchtNeustart, isFalse);
    });

    test('ein manipulierter Klartext wird abgelehnt', () {
      final schluessel = schluesselPaar();
      final (rohtext, signatur) = signiere(
        beispiel(),
        base64Decode(schluessel.privat),
      );
      // Der Angreifer ändert die Pins NACH dem Signieren.
      final manipuliert = rohtext.replaceFirst('AQID', 'BQYH');

      expect(
        () => SicherheitsConfig.pruefe(
          rohtext: manipuliert,
          signaturBase64: signatur,
          oeffentlichBase64: schluessel.oeffentlich,
        ),
        throwsA(isA<SicherheitsConfigFehler>()),
        reason:
            'Die Signatur deckt den GANZEN Klartext ab - sonst '
            'könnte jemand Pins nachträglich austauschen.',
      );
    });

    test('ein fremder Schlüssel wird abgelehnt', () {
      final echtes = schluesselPaar();
      final fremdes = schluesselPaar();
      final (rohtext, signatur) = signiere(
        beispiel(),
        base64Decode(echtes.privat),
      );

      expect(
        () => SicherheitsConfig.pruefe(
          rohtext: rohtext,
          signaturBase64: signatur,
          oeffentlichBase64: fremdes.oeffentlich,
        ),
        throwsA(isA<SicherheitsConfigFehler>()),
      );
    });

    test('ohne eingebauten Vertrauensanker passiert nichts', () {
      // FAIL-CLOSED: der leere Platzhalter in
      // sicherheits_config_trust.dart darf KEINE Konfiguration
      // durchlassen - auch keine gültig signierte.
      final schluessel = schluesselPaar();
      final (rohtext, signatur) = signiere(
        beispiel(),
        base64Decode(schluessel.privat),
      );

      expect(
        () => SicherheitsConfig.pruefe(
          rohtext: rohtext,
          signaturBase64: signatur,
          oeffentlichBase64: '',
        ),
        throwsA(isA<SicherheitsConfigFehler>()),
      );
    });

    test('die kanonische Form ist stabil', () {
      // Sortierte Schlüssel, kein Leerraum - die Form, die signiert
      // und gespeichert wird.
      expect(
        SicherheitsConfig.kanonisch(<String, dynamic>{
          'b': 1,
          'a': <String, dynamic>{'d': 2, 'c': 3},
        }),
        '{"a":{"c":3,"d":2},"b":1}',
      );
    });
  });

  group('Das Holen und Anwenden', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await SharedPreferences.getInstance();
      SignalProtokollVersion.zuruecksetzen();
      CertPinning.zuruecksetzenLaufzeitPins();
    });

    test('ein Update wird angezeigt, nach dem Anwenden nicht mehr', () async {
      final schluessel = schluesselPaar();
      final (rohtext, signatur) = signiere(
        beispiel(version: 2),
        base64Decode(schluessel.privat),
      );
      final dienst = SicherheitsConfigService(
        oeffentlich: schluessel.oeffentlich,
        lesen: () async => <String, String>{
          SicherheitsConfigService.configKey: rohtext,
          SicherheitsConfigService.signaturKey: signatur,
        },
      );

      final update = await dienst.holeVerfuegbaresUpdate();
      expect(update, isNotNull, reason: 'Version 2 ist noch nicht angewendet.');

      final brauchtNeustart = await dienst.wendeAn(update!);
      expect(brauchtNeustart, isFalse);

      expect(
        await dienst.holeVerfuegbaresUpdate(),
        isNull,
        reason: 'Eine bestätigte Konfiguration kommt nicht wieder.',
      );
    });

    test('eine kaputte Signatur wird nie angezeigt', () async {
      final schluessel = schluesselPaar();
      final (rohtext, signatur) = signiere(
        beispiel(),
        base64Decode(schluessel.privat),
      );
      final dienst = SicherheitsConfigService(
        oeffentlich: schluessel.oeffentlich,
        lesen: () async => <String, String>{
          SicherheitsConfigService.configKey: rohtext,
          SicherheitsConfigService.signaturKey: signatur.replaceFirst('A', 'B'),
        },
      );

      expect(await dienst.holeVerfuegbaresUpdate(), isNull);
    });

    test('die Pins werden zur Laufzeit ersetzt', () async {
      final schluessel = schluesselPaar();
      final (rohtext, signatur) = signiere(
        beispiel(),
        base64Decode(schluessel.privat),
      );
      final dienst = SicherheitsConfigService(
        oeffentlich: schluessel.oeffentlich,
        lesen: () async => <String, String>{
          SicherheitsConfigService.configKey: rohtext,
          SicherheitsConfigService.signaturKey: signatur,
        },
      );
      final config = (await dienst.holeGeprueft())!;
      await dienst.wendeAn(config);

      expect(CertPinning.pinnedCertHashesFor('beispiel.test'), <String>[
        'AQID',
      ], reason: 'Der Pin aus der Konfiguration gilt jetzt.');
      expect(CertPinning.isPinnedHost('beispiel.test'), isTrue);

      CertPinning.zuruecksetzenLaufzeitPins();
      expect(
        CertPinning.pinnedCertHashesFor('beispiel.test'),
        isEmpty,
        reason: 'Ohne Laufzeit-Eintrag gilt wieder die Tabelle im Code.',
      );
    });
  });

  group('Die Protokoll-Version im Envelope', () {
    test('die Version reist mit', () {
      final mit = SignalEnvelope.parse(
        '{"type":"signal_message","ciphertext":"AA==","messageType":1,'
        '"pv":2}',
      );
      expect(mit?.protokollVersion, 2);

      final ohne = SignalEnvelope.parse(
        '{"type":"signal_message","ciphertext":"AA==","messageType":1}',
      );
      expect(ohne?.protokollVersion, 1, reason: 'Fehlt das Feld, gilt 1.');

      final kaputt = SignalEnvelope.parse(
        '{"type":"signal_message","ciphertext":"AA==","messageType":1,'
        '"pv":0}',
      );
      expect(
        kaputt?.protokollVersion,
        1,
        reason: 'Verrückte Werte fallen auf 1 zurück.',
      );
    });

    test('die Version wird nur angehoben', () {
      SignalProtokollVersion.setze(3);
      expect(SignalProtokollVersion.aktuell, 3);
      SignalProtokollVersion.setze(2);
      expect(
        SignalProtokollVersion.aktuell,
        3,
        reason: 'Ein Update darf die Version nicht zurückschrauben.',
      );
      SignalProtokollVersion.zuruecksetzen();
    });
  });

  group('Das Popup', () {
    /// Die Beispiel-Konfiguration für die Dialog-Tests.
    SicherheitsConfig config() {
      final schluessel = schluesselPaar();
      final (rohtext, signatur) = signiere(
        beispiel(),
        base64Decode(schluessel.privat),
      );
      return SicherheitsConfig.pruefe(
        rohtext: rohtext,
        signaturBase64: signatur,
        oeffentlichBase64: schluessel.oeffentlich,
      );
    }

    testWidgets('wird gezeigt und wendet bei Bestätigung an', (tester) async {
      var angewendet = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => zeigeSicherheitsUpdate(
                  context: context,
                  config: config(),
                  anwenden: () async {
                    angewendet = true;
                    return false;
                  },
                ),
                child: const Text('prüfen'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('prüfen'));
      await tester.pumpAndSettle();

      // DER HINWEIS: erst wenn es eins gibt, sieht der Nutzer etwas.
      expect(find.text('Sicherheitsupdate verfügbar'), findsOneWidget);

      await tester.tap(find.text('Jetzt anwenden'));
      await tester.pumpAndSettle();

      expect(angewendet, isTrue);
      expect(
        find.text('Sicherheitsupdate angewendet.'),
        findsOneWidget,
        reason: 'Der Nutzer muss sehen, dass es passiert ist.',
      );
    });

    testWidgets('bei "Später" passiert nichts', (tester) async {
      var angewendet = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => zeigeSicherheitsUpdate(
                  context: context,
                  config: config(),
                  anwenden: () async {
                    angewendet = true;
                    return false;
                  },
                ),
                child: const Text('prüfen'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('prüfen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Später'));
      await tester.pumpAndSettle();

      expect(angewendet, isFalse);
      expect(find.text('Sicherheitsupdate verfügbar'), findsNothing);
    });
  });
}
