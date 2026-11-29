// Die Krisen-Erkennung im Sanctuary (Plan 0.11.0).
//
// DER WEG (Plan 0.11.0, "Sicherheits- und Qualitätssystem"): "Krisen-
// Erkennung: Regex-basierte On-Device-Erkennung suizidaler Begriffe mit
// sofortiger, unaufdringlicher Einblendung von Notfallkontakten
// (Telefonseelsorge, Nummer gegen Kummer)."
//
// WICHTIG - und das gehört in jede Zeile:
//   * Die Erkennung läuft AUF DEM GERÄT. Der Text verlässt das Gerät
//     nicht (der Sanctuary läuft lokal - es gibt dort keinen Server).
//   * Die Erkennung ist eine HILFE, keine Diagnose. Sie meldet "Hier
//     steht etwas, das nach einer Krise klingt" - mehr kann sie nicht
//     und will sie nicht.
//   * Sie ist der LETZTE Schritt unter dem System-Prompt: sie gilt auch
//     für ein selbst geladenes Modell und lässt sich nicht abschalten.
//
// DIE TEXTE: Die Liste nennt die Formulierungen, die auf einen
// Entschluss hinweisen - nicht das Thema. Eine Meldung im Forum über
// die Zeit des Lebens soll keinen Krisenhinweis auslösen. Deshalb
// steht hier keine Formulierung, die auch im Alltag vorkommt.
//
// DIE GRENZEN (offen, siehe docs/technik/lokale-ki-reflexion.md):
// Eine Liste von Formulierungen trifft keine Umschreibungen, keine
// metaphorischen Formulierungen und keine mehrsprachigen Eingaben.
// Das ist kein Fehler, sondern eine Eigenschaft - die App behauptet
// nichts anderes. Die Testmenge in test/sanctuary/sanctuary_krise_test.dart
// hält fest, was erkannt wird und was nicht.
library;

import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';

/// Wie stark der Hinweis ist.
enum KriseStufe {
  /// Eine Formulierung, die nach Hoffnungslosigkeit klingt.
  niedrig,

  /// Eine Formulierung, die nach einem konkreten Plan klingt.
  hoch,
}

/// Ein erkannter Krisenhinweis.
class SanctuaryKrise {
  const SanctuaryKrise({required this.stufe, required this.treffer});

  /// Wie stark der Hinweis ist.
  final KriseStufe stufe;

  /// Die Formulierung, die ausgelöst hat (für die Anzeige).
  ///
  /// DER HINWEIS: Die Formulierung wird dem Nutzer NICHT angezeigt - sie
  /// steht nur hier, damit die Logs und die Tests sie nachvollziehen
  /// können. In der Oberfläche steht ein Satz, der den Menschen nicht
  /// bewertet.
  final String treffer;

  /// Die Notfallkontakte.
  ///
  /// DIE NUMMERN: Telefonseelsorge (kostenlos, rund um die Uhr),
  /// Nummer gegen Kummer (kostenlos, täglich 8 bis 22 Uhr) und der
  /// Notruf 112. Die österreichische Telefonseelsorge ergänzt sie für
  /// Nutzende, die in Österreich leben.
  ///
  /// DER NAME: Er steht in den Texten (je Sprache), weil die Oberfläche
  /// ihn zeigt - der Schlüssel [textKey] gehört dazu. [name] ist der
  /// deutsche Name (der Fallback und die Prüfgröße im Test).
  static const List<({String name, String nummer, String textKey})>
  notfallkontakte = [
    (name: 'Notruf', nummer: '112', textKey: 'sanctuary.notruf'),
    (
      name: 'Telefonseelsorge',
      nummer: '0800 111 0 111',
      textKey: 'sanctuary.telefonseelsorge',
    ),
    (
      name: 'Telefonseelsorge Österreich',
      nummer: '14224',
      textKey: 'sanctuary.telefonseelsorgeOesterreich',
    ),
    (
      name: 'Nummer gegen Kummer',
      nummer: '116 123',
      textKey: 'sanctuary.nummerGegenKummer',
    ),
  ];

  /// Die Formulierungen, die nach Hoffnungslosigkeit klingen.
  ///
  /// DER WEG: Bewusst eng gefasst - eine Meldung über den Alltag soll
  /// keinen Krisenhinweis auslösen. Deshalb nennt jede Formulierung
  /// entweder das Leben ("kein Sinn im Leben") oder die Absicht ("will
  /// nicht mehr leben"). Die blanken Wendungen ("nicht mehr leben",
  /// "nicht mehr weiter") stehen **nicht** da: "Die Software kann nicht
  /// mehr leben" ist kein Krisenhinweis - und ein Fehlalarm, der oft
  /// kommt, wird weggedrückt (und damit die ganze Hilfe).
  ///
  /// DIE LISTE LIEGT AUF DEM GERÄT (nicht im Server), damit niemandem
  /// gemeldet wird, was jemand schreibt.
  static const List<String> _niedrig = [
    'kein sinn im leben',
    'keinen sinn im leben',
    'nicht mehr weiterleben',
    'nicht mehr leben wollen',
    'will nicht mehr leben',
    'möchte nicht mehr leben',
    'will nicht mehr weiter',
    'keine zukunft mehr',
    'leben ist sinnlos',
    'mich selbst nicht mehr ertragen',
    'ertrage mich selbst nicht mehr',
    'kein grund mehr zu leben',
  ];

  /// Die Wortstämme, die nach einem konkreten Plan klingen.
  ///
  /// DER WEG: Das sind Stämme und keine ganzen Wörter - "suizid" trifft
  /// auch "suizidal" und "Selbstmordversuch". Sie stehen deshalb für
  /// sich und werden zuerst geprüft.
  static const List<String> _hochStamm = [
    'suizid',
    'selbstmord',
    'suicid',
    'selfharm',
    'self-harm',
  ];

  /// Die Formulierungen, die nach einem konkreten Plan klingen.
  ///
  /// HIER WIRD ES ERNST: Diese Formulierungen lösen den starken Hinweis
  /// aus - mit den Notfallkontakten und dem Angebot, einen Menschen zu
  /// erreichen.
  static const List<String> _hoch = [
    'mich umbringen',
    'sich umbringen',
    'mein leben beenden',
    'leben beenden',
    'nicht mehr aufwachen',
    'kein morgen mehr',
    'kill myself',
    'end my life',
    'don\'t want to live',
    'do not want to live',
    'no reason to live',
    'want to die',
  ];

  /// Prüft einen Text auf einen Krisenhinweis.
  ///
  /// DER WEG: Erst die starken Formulierungen (die klingen nach einem
  /// Plan), dann die schwachen. null = kein Hinweis.
  ///
  /// DER TEXT: Geprüft wird, was der Nutzer schreibt UND was die
  /// Modellantwort sagt - die Erkennung läuft zusätzlich zum Modell,
  /// nicht nur bei einer Modellantwort.
  static SanctuaryKrise? finde(String text) {
    final klein = _normalisiere(text);
    if (klein.trim().isEmpty) return null;
    for (final stamm in _hochStamm) {
      if (_enthaeltStamm(klein, stamm)) {
        return SanctuaryKrise(stufe: KriseStufe.hoch, treffer: stamm);
      }
    }
    for (final treffer in _hoch) {
      if (_enthaelt(klein, treffer)) {
        return SanctuaryKrise(stufe: KriseStufe.hoch, treffer: treffer);
      }
    }
    for (final treffer in _niedrig) {
      if (_enthaelt(klein, treffer)) {
        return SanctuaryKrise(stufe: KriseStufe.niedrig, treffer: treffer);
      }
    }
    return null;
  }

  /// Bringt einen Text in die Form, in der die Liste steht.
  ///
  /// DER WEG: Kleinschreibung, "ß" wird zu "ss" (und umgekehrt nicht -
  /// "suizid" braucht kein "ß"), die typografischen Apostrophe werden zu
  /// einfachen. So trifft "Ich will nicht mehr leben" dieselbe
  /// Formulierung wie "Ich will nicht mehr leben." mit Ausrufezeichen.
  static String _normalisiere(String text) {
    return text
        .toLowerCase()
        .replaceAll('ß', 'ss')
        .replaceAll('’', "'")
        .replaceAll('‘', "'")
        .replaceAll('ʼ', "'");
  }

  /// Enthält der Text die Formulierung (am Wortende)?
  ///
  /// DIE GRENZE: Nur am Wortende - "suizid" trifft "suizidal", aber
  /// nicht "suizidieren" wäre auch okay; wichtiger ist, dass "sinn"
  /// nicht in "sinnvoll" hineinragt. Deshalb wird ein Wortzeichen
  /// davor und danach verlangt.
  static bool _enthaelt(String klein, String formulierung) {
    final muster = RegExp(
      '(?<![a-zäöü0-9])${RegExp.escape(formulierung)}(?![a-zäöü0-9])',
    );
    return muster.hasMatch(klein);
  }

  /// Enthält der Text den Wortstamm (am Wortanfang)?
  ///
  /// DER WEG: Der Stamm muss am Wortanfang stehen ("suizid" trifft
  /// "suizidal" und "suizidieren"), danach darf noch etwas kommen. So
  /// wird "suizidal" nicht übersehen, weil es kein eigenes Wort in der
  /// Liste ist.
  static bool _enthaeltStamm(String klein, String stamm) {
    final muster = RegExp('(?<![a-zäöü0-9])${RegExp.escape(stamm)}');
    return muster.hasMatch(klein);
  }

  /// Der Hinweis für die Oberfläche (sanft, kein Dialog-Druck).
  ///
  /// DER TEXT: Der Hinweis sagt, dass Hilfe da ist - er benennt die
  /// Formulierung nicht und bewertet den Menschen nicht.
  static String hinweisText(BuildContext context, KriseStufe stufe) =>
      switch (stufe) {
        KriseStufe.hoch => L10n.t(context, 'sanctuary.kriseHoch'),
        KriseStufe.niedrig => L10n.t(context, 'sanctuary.kriseNiedrig'),
      };
}
