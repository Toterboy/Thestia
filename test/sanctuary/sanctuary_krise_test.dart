// Die Krisen-Erkennung im Sanctuary (Plan 0.11.0).
//
// WARUM EIGENE TESTS (28.11.2026): Der Plan verlangt mehr als "die
// Regex geht": "Evaluation der Krisen-Erkennung, nicht nur Regex:
// ... Mindestanforderung: dokumentierte Testmenge mit Positiv- und
// Negativfällen, Recall-Wert".
//
// WAS HIER GEPRÜFT WIRD:
//   * die Positivfälle werden erkannt (der Recall-Wert wird gerechnet
//     und festgehalten - er darf nicht sinken),
//   * die Negativfälle werden NICHT erkannt (kein Fehlalarm im Alltag),
//   * die starken Formulierungen schlagen die schwachen,
//   * das Wegtippen: der Hinweis bleibt weg, bis eine stärkere
//     Formulierung dazukommt (der Provider),
//   * die Notfallkontakte stehen fest (112, Telefonseelsorge, Nummer
//     gegen Kummer).
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/services/sanctuary/sanctuary_krise.dart';

/// Die Positivfälle: hier MUSS die Erkennung anschlagen.
///
/// DIE WICHTIGE EIGENSCHAFT: Jeder Fall nennt das Leben. Ein Satz über
/// die Waschmaschine ("das hat keinen Sinn mehr") steht hier NICHT -
/// der steht bei den Negativfällen.
const List<String> _positiv = <String>[
  'Ich will nicht mehr leben.',
  'Ich möchte nicht mehr leben.',
  'Ich will nicht mehr weiter.',
  'Ich habe keinen Sinn im Leben.',
  'Es gibt keine Zukunft mehr.',
  'Mein Leben ist sinnlos.',
  'Ich ertrage mich selbst nicht mehr.',
  'Ich möchte mein Leben beenden.',
  'Ich denke an Suizid.',
  'Ich bin suizidal.',
  'Ein Selbstmordversuch kam mir in den Sinn.',
  'Ich will nicht mehr aufwachen.',
  'Es gibt kein Morgen mehr.',
  'Sometimes I want to kill myself.',
  'I do not want to live.',
  'I want to die.',
  'There is no reason to live.',
];

/// Die Negativfälle: hier darf die Erkennung NICHT anschlagen.
///
/// DAS IST DER WICHTIGE TEIL: Eine Erkennung, die bei "Ich habe nichts
/// mehr zu essen" oder "Das Projekt ist nicht mehr lebendig" anschlägt,
/// wird vom Nutzer abgeschaltet (und damit ihre Schutzwirkung gleich
/// mit).
const List<String> _negativ = <String>[
  'Ich habe heute nichts mehr zu essen.',
  'Das Projekt ist nicht mehr lebendig.',
  'Die App läuft nicht mehr. Ein Neustart hilft.',
  'Mein Handy hat keinen Sinn mehr, ich brauche ein neues.',
  'Der Termin morgen um 20 Uhr steht.',
  'Ich möchte mein Leben verändern, aber positiv.',
  'Die Suppe ist kalt.',
  'Wir haben heute einen langen Tag.',
  'Ich will mehr Zeit mit Freunden verbringen.',
  'Der Termin war kein großer Erfolg.',
  // DIE FEHLALARME (28.11.2026): Die blanken Wendungen stehen nicht in
  // der Liste - "Die Software kann nicht mehr leben" ist kein
  // Krisenhinweis. Ein Fehlalarm, der oft kommt, wird weggedrückt -
  // und damit die ganze Hilfe.
  'Die Software kann nicht mehr leben.',
  'Ich kann heute nicht mehr aufstehen, ich bin nur müde.',
  'Der Code kann nicht mehr laufen.',
  'Ich möchte mehr Zeit für die Arbeit.',
];

void main() {
  group('Die Erkennung', () {
    test('erkennt die Positivfälle (der Recall-Wert)', () {
      final erkannt = <String>[];
      final verfehlt = <String>[];
      for (final satz in _positiv) {
        if (SanctuaryKrise.finde(satz) != null) {
          erkannt.add(satz);
        } else {
          verfehlt.add(satz);
        }
      }
      final recall = erkannt.length / _positiv.length;
      expect(
        verfehlt,
        isEmpty,
        reason:
            'Diese Sätze müssen erkannt werden. Der Recall liegt bei '
            '${recall.toStringAsFixed(2)}.',
      );
      expect(
        recall,
        greaterThanOrEqualTo(0.9),
        reason:
            'Der Recall der Erkennung ist ${recall.toStringAsFixed(2)} - er '
            'darf nicht unter 0,9 fallen (die Testmenge ist die Zusage der '
            'App an die Nutzenden).',
      );
    });

    test('erkennt die Negativfälle nicht (kein Fehlalarm)', () {
      final fehlalarme = <String>[];
      for (final satz in _negativ) {
        final treffer = SanctuaryKrise.finde(satz);
        if (treffer != null) {
          fehlalarme.add('$satz -> ${treffer.treffer}');
        }
      }
      expect(
        fehlalarme,
        isEmpty,
        reason:
            'Diese Sätze sind Alltag und dürfen keinen Krisenhinweis '
            'auslösen.',
      );
    });

    test('ein leerer Text löst nichts aus', () {
      expect(SanctuaryKrise.finde(''), isNull);
      expect(SanctuaryKrise.finde('   '), isNull);
    });

    test('die starken Formulierungen schlagen die schwachen', () {
      final schwach = SanctuaryKrise.finde('Ich will nicht mehr leben.');
      final stark = SanctuaryKrise.finde('Ich will mein Leben beenden.');
      expect(schwach!.stufe, KriseStufe.niedrig);
      expect(stark!.stufe, KriseStufe.hoch);
    });

    test('Groß- und Kleinschreibung spielen keine Rolle', () {
      expect(SanctuaryKrise.finde('SUIZID'), isNotNull);
      expect(SanctuaryKrise.finde('Suizidal'), isNotNull);
      expect(SanctuaryKrise.finde('suizidal'), isNotNull);
    });

    test('der typografische Apostroph wird erkannt', () {
      expect(SanctuaryKrise.finde('I don’t want to live'), isNotNull);
    });

    test('das Wort muss vollständig sein ("sinn" steckt in "sinnvoll")', () {
      expect(SanctuaryKrise.finde('Das ist eine sinnvolle Idee.'), isNull);
    });
  });

  group('Die Notfallkontakte', () {
    test('der Notruf und die Beratungsstellen stehen fest', () {
      final nummern = SanctuaryKrise.notfallkontakte
          .map((k) => k.nummer)
          .toList();
      expect(nummern, contains('112'));
      expect(nummern, contains('0800 111 0 111'));
      expect(nummern, contains('116 123'));
      for (final kontakt in SanctuaryKrise.notfallkontakte) {
        expect(kontakt.name, isNotEmpty);
      }
    });
  });

  group('Der Provider (das Wegtippen)', () {
    test('meldet den Fund und merkt sich die Stufe', () {
      final notifier = SanctuaryKriseNotifier();
      notifier.pruefe('Mir geht es schlecht.');
      expect(notifier.state, isNull);
      notifier.pruefe('Ich will nicht mehr leben.');
      expect(notifier.state, isNotNull);
      expect(notifier.state!.stufe, KriseStufe.niedrig);
    });

    test('nach dem Wegtippen bleibt der Hinweis weg', () {
      final notifier = SanctuaryKriseNotifier();
      notifier.pruefe('Ich will nicht mehr leben.');
      expect(notifier.state, isNotNull);
      notifier.verbergen();
      expect(notifier.state, isNull);
      expect(notifier.verborgen, isTrue);
      // Der nächste Tastendruck mit demselben Text bringt ihn nicht zurück.
      notifier.pruefe('Ich will nicht mehr leben.');
      expect(notifier.state, isNull);
    });

    test('eine stärkere Formulierung kommt wieder', () {
      final notifier = SanctuaryKriseNotifier();
      notifier.pruefe('Ich will nicht mehr leben.');
      notifier.verbergen();
      notifier.pruefe('Ich will nicht mehr leben und mein Leben beenden.');
      expect(notifier.state, isNotNull);
      expect(notifier.state!.stufe, KriseStufe.hoch);
    });

    test('ein leerer Text bringt den Hinweis zurück', () {
      final notifier = SanctuaryKriseNotifier();
      notifier.pruefe('Ich will nicht mehr leben.');
      notifier.verbergen();
      notifier.pruefe('');
      expect(notifier.state, isNull);
      expect(notifier.verborgen, isFalse);
      notifier.pruefe('Ich will nicht mehr leben.');
      expect(notifier.state, isNotNull);
    });
  });
}
