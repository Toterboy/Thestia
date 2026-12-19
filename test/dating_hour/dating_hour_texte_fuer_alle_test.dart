// Die Dating-Hour-Texte: das Event ist für ALLE.
//
// NUTZERBEFUND (19.12.2026): "Der Dating Hour Text ist falsch. Dort
// steht für alle Heterosexuellen und danach eventuell auch für andere
// sinngemäß. Das Event ist für alle, aber es wird halt nach den eigenen
// Einstellungen gesucht. Bitte fixen."
//
// WAS HIER GEPRÜFT WIRD:
//   * der falsche Satz ("für alle Heterosexuellen" / "for heterosexual
//     people") kommt in KEINER Sprache mehr vor,
//   * die neuen Texte sagen: das Event ist für alle - gesucht wird nach
//     den eigenen Einstellungen (Deutsch UND Englisch).
//
// DER WEG: Geprüft werden die TEXTINHALTE selbst (die L10n-Quellen),
// nicht der Bildschirm - die Stellen, die das Event beschreiben
// (Wartehinweis und Regel "Wer mit wem zusammenkommt"), lesen beide
// aus denselben Schlüsseln.
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';

import '../support/l10n_quellen.dart';

/// Der Wert eines Eintrags aus einem Sprachblock.
///
/// Die englische Mappe ist privat - deshalb wird die Quelle gelesen
/// (so macht es der L10n-Test des Projekts auch). Mehrzeilige Texte
/// bestehen aus mehreren aneinandergereihten Stücken - die Stücke
/// werden hier wieder zusammengefügt.
String eintrag(String block, String key) {
  final start = block.indexOf("'$key':");
  expect(
    start,
    greaterThanOrEqualTo(0),
    reason: 'Der Schlüssel $key fehlt im Sprachblock.',
  );
  final rest = block.substring(start + key.length + 3);
  final ende = rest.indexOf("',\n");
  expect(
    ende,
    greaterThanOrEqualTo(0),
    reason: 'Der Eintrag $key hat kein Ende (",-Zeilenschluss").',
  );
  final stuecke = RegExp(r"'((?:[^'\\]|\\.)*)'")
      .allMatches(rest.substring(0, ende + 1));
  return stuecke.map((m) => m.group(1)!).join();
}

void main() {
  group('Der falsche Satz', () {
    test('kommt in keiner Sprache mehr vor', () {
      final quelle = liesL10nQuellen().toLowerCase();
      expect(
        quelle,
        isNot(contains('hetero')),
        reason:
            'NUTZERBEFUND (19.12.2026): "Dort steht für alle '
            'Heterosexuellen ..." Das ist FALSCH - das Event ist für alle. '
            'Das Wort ("Heterosexuellen", "heterosexual", "Hetero") darf '
            'in keiner Sprache mehr in den Texten stehen.',
      );
      expect(
        quelle,
        isNot(contains('anderen geschlechts')),
        reason:
            'Auch die Umschreibung "jemand des anderen Geschlechts" sagt '
            'das Falsche: Nicht ein Geschlecht wird gesucht, sondern das, '
            'was der Nutzer in seinen Einstellungen sucht.',
      );
      expect(
        quelle,
        isNot(contains('other gender')),
        reason:
            'Die englische Fassung der Umschreibung ("other gender") ist '
            'genauso falsch und genauso weg.',
      );
    });
  });

  group('Die neuen Texte', () {
    const schluessel = ['dh.event.genderMixHint', 'dh.rules.7.body'];

    test('sagen auf Deutsch: für alle - gesucht wird nach den eigenen '
        'Einstellungen', () {
      for (final key in schluessel) {
        final text = L10n.tWithoutContext(key);
        expect(
          text,
          contains('für alle'),
          reason:
              'Der Text zu $key muss sagen, dass das Event für alle ist - '
              'nicht nur für manche.',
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

    test('sagen auf Englisch: for everyone - searched by your own '
        'settings', () {
      final en = liesL10nQuellenEn();
      for (final key in schluessel) {
        final text = eintrag(en, key);
        expect(
          text,
          contains('for everyone'),
          reason:
              'The English text for $key must say that the event is for '
              'everyone.',
        );
        expect(
          text.toLowerCase(),
          contains('own settings'),
          reason:
              'The English text for $key must say that the search follows '
              'your own settings.',
        );
      }
    });

    test('die Rückfrage zum Verlassen ist in beiden Sprachen da', () {
      // Der Verlassen-Knopf und seine Rückfrage gehören zu den Texten
      // der Dating Hour - ohne sie wäre der Knopf für englische Nutzer
      // unbeschriftet.
      final en = liesL10nQuellenEn();
      for (final key in [
        'dh.event.leaveEvent',
        'dh.event.leaveConfirmTitle',
        'dh.event.leaveConfirmBody',
        'dh.event.leaveConfirmYes',
        'dh.event.leaveConfirmNo',
        'dh.event.leaveTooltip',
      ]) {
        expect(
          L10n.tWithoutContext(key),
          isNot(key),
          reason: 'Der deutsche Text zu $key fehlt.',
        );
        expect(
          eintrag(en, key),
          isNotEmpty,
          reason: 'Der englische Text zu $key fehlt.',
        );
      }
    });
  });
}
