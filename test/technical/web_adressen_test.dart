// Die Sprachwahl für thestia.de-Seiten und der Modus-Merker der Website
// (Nutzerwunsch 12.12.2026).
//
// BEFUNDE, die hier festgehalten werden:
//   * Wer die App auf Englisch stellt, soll auch den Sicherheitscheck
//     und die Rechtsseiten auf Englisch bekommen - die Fassung liegt
//     unter /en/. Vorher bekam eine englische App immer Deutsch.
//   * Der Hell-/Dunkel-Modus der Website sprang beim Sprachwechsel auf
//     den Systemzustand zurück: der Schalter ist eine reine CSS-Checkbox
//     ohne Merker, ein Sprachwechsel ist ein neuer Seitenaufruf.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:thestia/utils/common/web_adressen.dart';

void main() {
  group('thestiaSeite', () {
    test('Deutsch bleibt unverändert', () {
      expect(thestiaSeite('/', 'de'), '/');
      expect(thestiaSeite('/kinderschutz', 'de'), '/kinderschutz');
    });

    test('Englisch bekommt das Sprachverzeichnis', () {
      expect(thestiaSeite('/kinderschutz', 'en'), '/en/kinderschutz');
      expect(
        thestiaSeite('/', 'en'),
        '/en/',
        reason:
            'Die Startseite endet mit einem Slash - /en allein '
            'würde auf vielen Hosts umleiten oder 404 liefern.',
      );
    });

    test('der Host bleibt in den Aufrufern unverändert', () {
      // Turnstile validiert den Hostnamen der aufrufenden Seite - der
      // Sprachpfad darf daran nichts ändern.
      expect(
        Uri.parse('https://auth.thestia.de${thestiaSeite('/', 'en')}').host,
        'auth.thestia.de',
      );
    });
  });

  group('die App öffnet die passende Fassung', () {
    test('der Sicherheitscheck wählt die Sprache', () {
      final quelle = File('lib/widgets/settings/captcha_challenge.dart')
          .readAsStringSync();
      expect(
        quelle.contains('thestiaSeite'),
        isTrue,
        reason: 'Der Sicherheitscheck muss die App-Sprache berücksichtigen.',
      );
      expect(quelle.contains('L10n.localeOf'), isTrue);
    });

    test('die Kinderschutz-Seite wählt die Sprache', () {
      final quelle = File('lib/screens/legal/community_guidelines_screen.dart')
          .readAsStringSync();
      expect(quelle.contains('thestiaSeite'), isTrue);
    });
  });

  group('der Modus-Merker der Website', () {
    test('jede Seite mit Schalter hat auch den Merker', () {
      for (final seite
          in Directory('passkey-assets')
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.html'))) {
        final inhalt = seite.readAsStringSync();
        if (!inhalt.contains('id="modus-umschalter"')) continue;
        expect(
          inhalt.contains('modus-merken.js'),
          isTrue,
          reason:
              '${seite.path}: ohne den Merker springt der Modus beim '
              'Sprachwechsel auf den Systemzustand zurück.',
        );
      }
    });

    test('das Merker-Skript setzt und speichert den Zustand', () {
      final quelle = File('passkey-assets/modus-merken.js').readAsStringSync();
      expect(quelle.contains('localStorage'), isTrue);
      expect(quelle.contains('checked = '), isTrue);
      expect(quelle.contains('change'), isTrue);
    });

    test('die Kopfzeilen-Vorlage bringt den Merker mit', () {
      // Sonst verschwindet er beim nächsten Theme-Durchlauf wieder.
      final quelle = File('tool/helpers/web_theme.py').readAsStringSync();
      expect(quelle.contains('modus-merken.js'), isTrue);
    });
  });
}
