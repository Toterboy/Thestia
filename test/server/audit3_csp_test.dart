// Regressionstest für Security-Audit Teil 3 (CSP, M-4).
//
// BEFUND: Die Content-Security-Policy erlaubte script-src 'unsafe-inline'
// - jedes injizierte Inline-Skript lief. Kritisch, weil das Eltern-Portal
// Capability-Tokens in der URL trägt (ein XSS dort stiehlt sie). Die
// Inline-Skripte liegen jetzt in eigenen .js-Dateien.
//
// Der Test ist statisch: er liest Header und Seiten wie sie sind.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Die Webseiten laufen ohne unsafe-inline', () {
    test('die CSP in _headers erlaubt keine Inline-Skripte', () {
      final headers = File('passkey-assets/_headers').readAsStringSync();
      final csp = headers
          .split('\n')
          .firstWhere((z) => z.contains('Content-Security-Policy'));
      final scriptSrc = csp.split('script-src')[1].split(';')[0];
      expect(scriptSrc, contains("'self'"));
      expect(
        scriptSrc,
        isNot(contains("'unsafe-inline'")),
        reason:
            'In script-src darf kein unsafe-inline stehen - style-src '
            'darf es behalten.',
      );
    });

    test('die Meta-CSPs ziehen mit', () {
      for (final pfad in [
        'passkey-assets/index.html',
        'passkey-assets/en/index.html',
      ]) {
        final inhalt = File(pfad).readAsStringSync();
        final csp = inhalt
            .split('\n')
            .firstWhere((z) => z.contains('Content-Security-Policy'));
        expect(
          csp.split('script-src')[1].split(';')[0],
          isNot(contains("'unsafe-inline'")),
          reason: '$pfad: die Meta-CSP muss zur Header-CSP passen.',
        );
      }
    });

    test('keine Inline-Skripte mehr in den Seiten', () {
      for (final pfad in [
        'passkey-assets/index.html',
        'passkey-assets/en/index.html',
        'passkey-assets/eltern-einstellungen.html',
        'passkey-assets/en/eltern-einstellungen.html',
      ]) {
        final inhalt = File(pfad).readAsStringSync();
        expect(
          RegExp(r'<script>\s*\n').hasMatch(inhalt),
          isFalse,
          reason:
              '$pfad: ein <script>-Block ohne src ist ein Inline-Skript - '
              'die CSP würde es sperren.',
        );
      }
    });

    test('die ausgelagerten Skripte liegen daneben', () {
      for (final pfad in [
        'passkey-assets/head-schalter.js',
        'passkey-assets/seiten-funktionen.js',
        'passkey-assets/eltern-portal.js',
        'passkey-assets/en/head-schalter.js',
        'passkey-assets/en/seiten-funktionen.js',
        'passkey-assets/en/eltern-portal.js',
      ]) {
        expect(
          File(pfad).existsSync(),
          isTrue,
          reason: '$pfad fehlt - die Seiten verweisen darauf.',
        );
      }
    });
  });
}
