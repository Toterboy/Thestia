import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:thestia/utils/security/cert_pinning.dart';

/// Unit-Tests für die Cert-Pinning-Konfiguration (DER-Hashes).
void main() {
  test('Alle konfigurierten DER-Pins sind gültiges Base64', () {
    for (final pin in CertPinning.pinnedCertHashes) {
      expect(
        () => base64Decode(pin),
        returnsNormally,
        reason: 'Pin $pin ist kein gültiges Base64.',
      );
    }
  });

  test('Alle DER-Pins haben SHA-256-Länge (32 Bytes)', () {
    for (final pin in CertPinning.pinnedCertHashes) {
      final bytes = base64Decode(pin);
      expect(
        bytes.length,
        equals(32),
        reason: 'Pin $pin hat ${bytes.length} Bytes, erwartet 32.',
      );
    }
  });

  test('Mindestens 3 DER-Pins (Leaf + Intermediate + Root)', () {
    expect(CertPinning.pinnedCertHashes.length, greaterThanOrEqualTo(3));
  });

  test('Alle DER-Pins sind untereinander verschieden', () {
    final unique = CertPinning.pinnedCertHashes.toSet();
    expect(unique.length, equals(CertPinning.pinnedCertHashes.length));
  });

  test('isPinnedHost erkennt gepinnte Hosts (case-insensitiv, v0.9.0)', () {
    expect(
      CertPinning.isPinnedHost('jftuigjbmmuvrckbchqo.supabase.co'),
      isTrue,
    );
    expect(
      CertPinning.isPinnedHost('JFTUIGJBMMUVRCKBCHQO.SUPABASE.CO'),
      isTrue,
    );
    expect(CertPinning.isPinnedHost('router.huggingface.co'), isTrue);
    expect(CertPinning.isPinnedHost('evil-supabase.co'), isFalse);
    expect(CertPinning.isPinnedHost('supabase.co'), isFalse);
    expect(CertPinning.isPinnedHost(''), isFalse);
  });

  // ---------------------------------------------------------------------
  // Der Rotations-Fallback (Audit 16.11.2026)
  //
  // BEFUND: Der Fallback war DAUERHAFT offen. Ein Leaf-Pin-Mismatch
  // wurde still auf CA-Ebene degradiert - der Leaf-Pin war damit
  // faktisch optional (ein CA-Kompromiss wäre sofort MITM-fähig).
  // Live belegt: der gepinnte Leaf-Pin war am 24.10.2026 veraltet, und
  // die App lief nur noch über diesen Fallback.
  // ---------------------------------------------------------------------
  group('Das Rotationsfenster', () {
    test('ein Pin-Mismatch ist ausserhalb des Fensters fatal', () {
      // Weit vor dem Ablauf des gepinnten Leafs: kein Fallback.
      expect(
        CertPinning.pinMismatchAllowed(
          host: 'jftuigjbmmuvrckbchqo.supabase.co',
          now: DateTime.utc(2026, 11, 16),
        ),
        isFalse,
        reason:
            'Ausserhalb des Rotationsfensters darf ein falscher Leaf-Pin '
            'NICHT durch den Aussteller-Fallback aufgefangen werden.',
      );
    });

    test('im Rotationsfenster ist der Fallback offen', () {
      final fenster = CertPinning.rotationWindowFor(
        'jftuigjbmmuvrckbchqo.supabase.co',
      );
      expect(fenster, isNotNull);
      expect(
        CertPinning.pinMismatchAllowed(
          host: 'jftuigjbmmuvrckbchqo.supabase.co',
          now: fenster!.from.add(const Duration(days: 1)),
        ),
        isTrue,
        reason:
            'Um das Ablaufdatum rotieren die Zertifikate - dort muss der '
            'Fallback offen sein, sonst bricht die App beim Rotieren ab.',
      );
    });

    test('nach dem Fenster ist der Fallback wieder zu', () {
      final fenster = CertPinning.rotationWindowFor(
        'jftuigjbmmuvrckbchqo.supabase.co',
      );
      expect(
        CertPinning.pinMismatchAllowed(
          host: 'jftuigjbmmuvrckbchqo.supabase.co',
          now: fenster!.to.add(const Duration(days: 1)),
        ),
        isFalse,
      );
    });

    test('fuer einen unbekannten Host gibt es keinen Fallback', () {
      expect(
        CertPinning.pinMismatchAllowed(
          host: 'evil-supabase.co',
          now: DateTime.utc(2026, 12, 1),
        ),
        isFalse,
      );
    });
  });

  group('Der gepinnte Leaf ist nicht veraltet', () {
    test('der Leaf-Pin laeuft nicht bald ab', () {
      // BEFUND (Audit 16.11.2026): Der gepinnte Leaf-Pin war am
      // 24.10.2026 veraltet - die App lief nur noch über den
      // (dauerhaft offenen) Aussteller-Fallback. Dieser Test verhindert,
      // dass das wieder passiert.
      //
      // ZWEI ZUSTAENDE (22.12.2026): AUSSERHALB des Rotationsfensters
      // gilt der harte Stolperdraht - der Pin muss mehr als 30 Tage
      // tragen. INNERHALB des Fensters (die letzten 30 Tage vor dem
      // Leaf-Ablauf) übernimmt der automatische Lauf "Pin-Rotation":
      // täglich, mit Freigabe durch den Betreiber, Ausrollen der neuen
      // Pins und Backup-Pins für den Übergang. Dort wird geprüft, dass
      // der Pin nicht ABGELAUFEN ist - der Lauf meldet sich per Mail,
      // sobald gehandelt werden muss (Vorab- und Freigabe-Mail).
      const host = 'jftuigjbmmuvrckbchqo.supabase.co';
      final bis = CertPinning.pinnedLeafValidUntil(host);
      expect(bis, isNotNull, reason: 'Der Leaf-Pin braucht ein Ablaufdatum.');
      final tage = bis!.difference(DateTime.now()).inDays;
      if (CertPinning.pinMismatchAllowed(host: host)) {
        expect(
          tage,
          greaterThan(0),
          reason:
              'Der gepinnte Leaf ist abgelaufen ($tage Tage) - selbst im '
              'Rotationsfenster darf er nicht auslaufen, sonst steht die '
              'App ohne Kontakt da.',
        );
      } else {
        expect(
          tage,
          greaterThan(30),
          reason:
              'Der gepinnte Leaf-Pin laeuft in nur $tage Tagen ab - bitte vor '
              'dem Release erneuern (dart run tool/scripts/rotate_cert_pins.dart).',
        );
      }
    });
  });
}
