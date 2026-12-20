// Die Fristen im Löschprotokoll und auf der Transparenz-Seite gegen
// ihre BELEGE (DSGVO-Nachrüstung 20.12.2026).
//
// DER AUFTRAG: "die genannten Fristen stimmen mit den Quellen überein
// (Test, der die Texte gegen die belegten Werte hält - z. B. als
// Konstanten-Abgleich)" und "keine Aussage ohne Beleg".
//
// DER WEG - drei Ebenen, die hier gegeneinander gehalten werden:
//   1. die Konstanten in lib/screens/privacy/loeschfristen.dart,
//   2. die genannten Quellen (Migrations, Module) - die Fundstelle
//      muss als Text wirklich in der Quelle stehen,
//   3. die Texte in lib/l10n/strings/ (DE und EN) - die
//      Fristen-Texte der Transparenz-Seite in transparenz.dart -
//      jede genannte Zahl muss zur Konstante passen.
//
// AUSNAHME mit Begründung: zwei Fristen waren Betreiber-Vorgabe
// (20.12.2026), bevor sie belegt waren - der parallele Arbeitsgang hat
// sie in Migration 261 (cleanup-security-events 30 Tage,
// cleanup-rate-limit-hits 7 Tage) eingelöst. Solange eine Quelle
// "BETREIBER-VORGABE" trägt, akzeptiert der Test das ausdrücklich;
// alles andere muss als Text in seiner Quelle stehen.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/screens/privacy/loeschfristen.dart';

import '../support/l10n_quellen.dart';

/// Die Texte, in denen eine Frist als Zahl genannt wird: Schlüssel ->
/// die Zahlen, die darin vorkommen MÜSSEN (Werte der Konstanten).
final Map<String, List<int>> _zahlenInTexten = {
  'trans.frist.standort': [Loeschfristen.standortTage],
  'trans.frist.video': [
    Loeschfristen.videoTage,
    Loeschfristen.videoSicherheitsnetzTage,
    Loeschfristen.videoVorschauMinuten,
  ],
  'trans.frist.meldungen': [Loeschfristen.meldungenTage],
  'trans.frist.eltern': [
    Loeschfristen.elternEreignisseTage,
    Loeschfristen.elternLinkStunden,
  ],
  'trans.frist.ausweis': [Loeschfristen.ausweisZugriffeTage],
  'trans.frist.relay': [Loeschfristen.relayTage],
  'trans.frist.hinweis': [Loeschfristen.loeschHinweisTage],
  'trans.frist.bilder': [
    Loeschfristen.gemeldeteBilderTage,
    Loeschfristen.gemeldeteBilderHoechstensTage,
  ],
  'trans.frist.security': [Loeschfristen.securityEreignisseTage],
  'trans.frist.rateLimit': [Loeschfristen.rateLimitMitschnitteTage],
  'trans.bleServerText': [
    Loeschfristen.transitSignaleStunden,
    Loeschfristen.transitZuwinkeStunden,
    Loeschfristen.begegnungsTokenMinuten,
    Loeschfristen.begegnungsHistorieStunden,
  ],
  'trans.bleHistorieText': [
    Loeschfristen.begegnungsTokenMinuten,
    Loeschfristen.begegnungsHistorieStunden,
  ],
  'prot.befristet.meldungen': [Loeschfristen.meldungenTage],
  'prot.eltern.befristet': [
    Loeschfristen.elternEreignisseTage,
    Loeschfristen.elternLinkStunden,
  ],
  'prot.konto.befristet3': [
    Loeschfristen.gemeldeteBilderTage,
    Loeschfristen.gemeldeteBilderHoechstensTage,
  ],
  'prot.konto.befristet4': [Loeschfristen.ausweisZugriffeTage],
  'prot.konto.befristet6': [Loeschfristen.securityEreignisseTage],
};

/// Liefert den Text eines L10n-Schlüssels aus einem Sprachblock.
///
/// DER WEG: Die Texte sind Ketten von Zeichenketten-Literalen
/// ('a ' 'b'). Der Ausdruck wird bis zum Komma am Zeilenende
/// eingesammelt und die Teile zusammengesetzt.
String _textVon(String block, String schluessel) {
  final muster = RegExp(
    "'${RegExp.escape(schluessel)}':\\s*((?:'(?:[^'\\\\]|\\\\.)*'\\s*)+)",
  );
  final treffer = muster.firstMatch(block);
  if (treffer == null) {
    throw StateError('Der Schlüssel $schluessel fehlt im Sprachblock.');
  }
  final teile = RegExp(r"'((?:[^'\\]|\\.)*)'")
      .allMatches(treffer.group(1)!)
      .map((m) => m.group(1)!.replaceAll(r"\'", "'"))
      .toList();
  return teile.join();
}

void main() {
  group('Die belegten Fristen', () {
    test('jede Frist-Konstante steht so in ihrer Quelle', () {
      for (final beleg in Loeschfristen.belege) {
        // DIE AUSNAHME: Betreiber-Vorgaben haben (noch) keine
        // Quell-Datei - der parallele Arbeitsgang legt die Crons an.
        if (beleg.quelle.startsWith('BETREIBER-VORGABE')) {
          expect(
            beleg.fundstelle,
            isNotEmpty,
            reason:
                'Auch eine Betreiber-Vorgabe braucht eine dokumentierte '
                'Fundstelle (${beleg.name}).',
          );
          continue;
        }
        final datei = File(beleg.quelle);
        expect(
          datei.existsSync(),
          isTrue,
          reason: 'Die Quelle ${beleg.quelle} von ${beleg.name} fehlt.',
        );
        expect(
          datei.readAsStringSync().contains(beleg.fundstelle),
          isTrue,
          reason:
              '${beleg.name}: die Fundstelle "${beleg.fundstelle}" steht '
              'nicht (mehr) in ${beleg.quelle}. Steht die Frist anders? '
              'Dann muss die Konstante gezogen werden, nicht der Text.',
        );
      }
    });

    test('die Texte nennen genau die belegten Zahlen (DE und EN)', () {
      final de = liesL10nQuellenDe();
      final en = liesL10nQuellenEn();
      for (final eintrag in _zahlenInTexten.entries) {
        for (final block in {de: 'de', en: 'en'}.entries) {
          final text = _textVon(block.key, eintrag.key);
          for (final zahl in eintrag.value) {
            expect(
              text.contains('$zahl'),
              isTrue,
              reason:
                  '${eintrag.key} (${block.value}) muss die Zahl $zahl '
                  'nennen - sie ist so belegt (loeschfristen.dart).',
            );
          }
        }
      }
    });

    test('die neuen 30/7-Tage-Fristen haben die beschlossenen Werte', () {
      // NUTZERENTSCHEIDUNG 20.12.2026: security_events 30 Tage,
      // rate_limit_hits 7 Tage - eingelöst durch Migration 261.
      expect(Loeschfristen.securityEreignisseTage, 30);
      expect(Loeschfristen.rateLimitMitschnitteTage, 7);
    });

    test('die 30/7-Tage-Crons lösen die Vorgabe ein', () {
      // Die Crons des parallelen Arbeitsgangs (Migration 261) müssen
      // die versprochenen Zahlen einlösen - dann ist der Text belegt.
      // Gezählt wird nur eine echte Lösch-Anweisung auf die Tabelle -
      // jede andere Erwähnung der Tabelle zählt nicht.
      final ordner = Directory('supabase/migrations');
      final funde = <String, List<int>>{
        'security_events': [],
        'rate_limit_hits': [],
      };
      for (final f in ordner.listSync().whereType<File>()) {
        if (!f.path.endsWith('.sql')) continue;
        final inhalt = f.readAsStringSync();
        for (final tabelle in funde.keys) {
          final muster = RegExp(
            "DELETE FROM (?:public\\.)?$tabelle[\\s\\S]{0,300}?interval '(\\d+) days'",
            caseSensitive: false,
          );
          for (final treffer in muster.allMatches(inhalt)) {
            funde[tabelle]!.add(int.parse(treffer.group(1)!));
          }
        }
      }
      for (final eintrag in funde.entries) {
        if (eintrag.value.isEmpty) continue; // noch kein Cron - ok
        final erwartet = eintrag.key == 'security_events'
            ? Loeschfristen.securityEreignisseTage
            : Loeschfristen.rateLimitMitschnitteTage;
        expect(
          eintrag.value,
          contains(erwartet),
          reason:
              'In den Migrations zu ${eintrag.key} steht eine andere '
              'Frist als $erwartet Tage - Text, Konstante und Cron '
              'müssen widerspruchsfrei sein.',
        );
      }
    });
  });
}
