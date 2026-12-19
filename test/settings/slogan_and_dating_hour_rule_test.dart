// Der Slogan der App und die Geschlechtsregel der Dating Hour.
//
// BEFUND (14.11.2026, Betreiber):
//   * "Slogan der App: Dating, das dich ins echte Leben zurückführt."
//   * "Bei Dating Hour irgendweise umsetzen, dass von beiden
//      Geschlechtern welche in dem Event sind, wenn alle Hetero."
//
// RICHTIGGESTELLT (19.12.2026, Nutzer): "Das Event ist für alle, aber
// es wird halt nach den eigenen Einstellungen gesucht." Die Texte
// sagen jetzt genau das - "für alle Heterosexuellen" kommt nirgends
// mehr vor.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Slogan steht als Überschrift des Willkommens-Screens (der
//     erste Bildschirm, den ein Nutzer sieht) - in beiden Sprachen,
//   * die Regeln der Dating Hour erklären, wie gepaart wird,
//   * der Wartezustand sagt: für alle - gesucht wird nach den eigenen
//     Einstellungen.
//
// DIE REGEL SELBST (Server) wird von
// tool/checks/check_dating_hour_gender_mix.py am lebenden Server geprüft -
// hier geht es um das, was der Nutzer davon sieht.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/screens/dating_hour/dating_hour_rules_screen.dart';

import '../support/l10n_quellen.dart';
import '../support/quelltext.dart';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Der Slogan', () {
    test('er steht als Ueberschrift des Willkommens-Screens', () {
      // DER WEG ÜBER DIE TEXTE UND NICHT ÜBER DEN BILDSCHIRM: Der
      // Willkommens-Screen zeigt seinen Inhalt erst, wenn das Logo
      // geladen ist (precacheImage) - im Test gibt es das Bild nicht,
      // der Screen bleibt also leer. Der Text wird deshalb hier
      // geprüft (und der Bildschirm in der Quelle).
      expect(
        L10n.tWithoutContext('welcome.t1'),
        'Dating, das dich ins echte Leben zurückführt.',
        reason:
            'Der Slogan ist die Ueberschrift des ersten Bildschirms - er '
            'muss dort stehen.',
      );

      final quelle = liesQuelltext('lib/screens/welcome/welcome_screen.dart');
      expect(
        quelle.contains("'welcome.t1'"),
        isTrue,
        reason:
            'Der Willkommens-Screen muss den Slogan als Ueberschrift '
            'nehmen.',
      );
    });

    test('er steht in beiden Sprachen', () {
      // Die englische Mappe ist privat - deshalb wird die Quelle
      // gelesen (so macht es der L10n-Test des Projekts auch).
      final quelle = liesL10nQuellen();
      expect(
        quelle.contains(
          "'welcome.t1': 'Dating that brings you back into real life.',",
        ),
        isTrue,
        reason:
            'Der Slogan muss auch auf Englisch stehen - die App ist '
            'zweisprachig.',
      );
    });

    test('er steht auch im Store-Eintrag', () {
      // Der Store-Eintrag ist der zweite Ort, an dem der Slogan steht
      // (die kurze Beschreibung). Ohne das wären App und Store
      // verschiedene Apps.
      for (final sprache in ['de-DE', 'en-US']) {
        final datei = File(
          'fastlane/metadata/android/$sprache/short_description.txt',
        );
        expect(
          datei.existsSync(),
          isTrue,
          reason: 'Die kurze Beschreibung fuer $sprache fehlt.',
        );
        final text = datei.readAsStringSync();
        expect(
          text.trim(),
          startsWith('Dating'),
          reason:
              'Die kurze Beschreibung im Store ist der Slogan-Slot - sie '
              'soll mit dem Slogan beginnen ($sprache).',
        );
      }
    });
  });

  group('Die Dating-Hour-Regel', () {
    testWidgets('die Regeln erklaeren, wie gepaart wird', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: DatingHourRulesScreen())),
      );
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      // Die neue Regel steht in der Übersicht (zusammengeklappt -
      // der Titel ist sichtbar, der Text wird beim Aufklappen gezeigt).
      expect(
        find.text('Wer mit wem zusammenkommt'),
        findsOneWidget,
        reason:
            'Die Regel muss in den Regeln stehen - der Nutzer soll wissen, '
            'nach wem gesucht wird.',
      );
    });

    test('der Wartezustand sagt, dass das Event für alle ist', () {
      // NUTZERBEFUND (19.12.2026): "Dort steht für alle Heterosexuellen
      // ... Das Event ist für alle, aber es wird halt nach den eigenen
      // Einstellungen gesucht." Die Texte sagen jetzt genau das.
      for (final key in ['dh.event.genderMixHint', 'dh.rules.7.body']) {
        final text = L10n.tWithoutContext(key);
        expect(
          text,
          contains('für alle'),
          reason:
              'Der Text zu $key muss sagen, dass das Event für alle ist - '
              'nicht nur für Heterosexuelle.',
        );
        expect(
          text.toLowerCase(),
          matches(RegExp(r'eigen\w* einstellungen')),
          reason:
              'Der Text zu $key muss sagen, dass nach den eigenen '
              'Einstellungen gesucht wird.',
        );
      }
    });
  });
}
