// Das Löschprotokoll: drei Gruppen, die JEDEN Lösch-Weg begleiten.
//
// DSGVO-NACHRÜSTUNG (20.12.2026): "Bei Kontolöschung oder Widerruf der
// Elternfreigabe genau anzeigen, was SOFORT gelöscht wird, was bei
// Dritten/Gegenseite bleibt, und welche Nachweisdaten (inkl.
// Frist/Rechtsgrundlage) vorübergehend liegen bleiben."
//
// DIE DREI GRUPPEN:
//   1. "Sofort gelöscht" - was der Server in diesem Zug entfernt
//      (abgeleitet aus `supabase/functions/delete-user-data/index.ts`
//      und `supabase/functions/delete-account/index.ts`).
//   2. "Bleibt woanders" - Kopien, die an einem anderen Ort liegen und
//      dort nicht von unserer Löschung erreicht werden (Gerät der
//      Gegenseite, deren lokaler Verlauf).
//   3. "Bleibt befristet" - Nachweisdaten mit Frist und Zweck
//      (Fristen siehe `loeschfristen.dart`, dort mit Beleg).
//
// Die Texte leben in `lib/l10n/strings/datenschutz.dart` (Schlüssel
// `prot.*`). Was keinen Beleg hat, steht hier nicht.
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';

/// Eine Zeile des Protokolls: [text] ist der L10n-Schlüssel des Textes,
/// [titel] optional ein L10n-Schlüssel darüber (z. B. Kategorie-Name).
class ProtokollZeile {
  const ProtokollZeile(this.text, {this.titel});

  final String? titel;
  final String text;
}

/// Eine Gruppe des Protokolls: [kopf] ist der L10n-Schlüssel der
/// Überschrift ("Sofort gelöscht", "Bleibt woanders", "Bleibt
/// befristet"), [zeilen] die Einträge darunter.
class ProtokollGruppe {
  const ProtokollGruppe(this.kopf, {required this.zeilen});

  final String kopf;
  final List<ProtokollZeile> zeilen;
}

/// Die Kategorien der selektiven Löschung (siehe
/// `delete-user-data/index.ts`) - in der Reihenfolge des
/// Lösch-Bildschirms.
const List<String> protokollKategorien = [
  'fotos',
  'standort',
  'profil',
  'likes',
  'funken',
  'nachrichten',
  'geraete',
  'stimmung',
  'meldungen',
  'transit',
  'elternaufsicht',
];

/// Was bei einer Kategorie woanders bleibt (Kopien bei der Gegenseite).
/// Kategorien ohne Eintrag hinterlassen keine fremden Kopien.
final Map<String, List<ProtokollZeile>> _woandersBeiKategorie = {
  'nachrichten': const [ProtokollZeile('prot.woanders.nachrichten')],
  'funken': const [ProtokollZeile('prot.woanders.funken')],
};

/// Was bei einer Kategorie als Nachweis befristet bleibt. Kategorien
/// ohne Eintrag hinterlassen keine Nachweisdaten - bis auf die
/// Sicherungen des Hostings, die für jede Löschung gelten und deshalb
/// immer dabei sind.
final Map<String, List<ProtokollZeile>> _befristetBeiKategorie = {
  'meldungen': const [ProtokollZeile('prot.befristet.meldungen')],
};

/// Der Hinweis auf die Sicherungen des Hosting-Anbieters (gilt für
/// jede Löschung - Datenschutzerklärung, Abschnitt 7).
const ProtokollZeile _backups = ProtokollZeile('prot.befristet.backups');

/// Der Text für eine Gruppe ohne Einträge: sagt ausdrücklich, dass
/// nichts bleibt (statt einer leeren Gruppe).
const Map<String, String> _leererGruppeText = {
  'prot.woandersTitle': 'prot.leer.woanders',
  'prot.befristetTitle': 'prot.leer.befristet',
  'prot.sofortTitle': 'prot.leer.sofort',
};

/// Das Protokoll für die selektive Löschung der gewählten Kategorien
/// (Parameter: die Schlüssel wie "fotos", "standort", ...).
///
/// "alles" fasst alle Kategorien zusammen und nennt zusätzlich, was
/// nur bei "alles" mitgelöscht wird (letzte Profilangaben, Sitzungen,
/// Quiz-Teilnahmen, Zähler).
List<ProtokollGruppe> protokollFuerKategorien(List<String> gewaehlt) {
  final alles = gewaehlt.contains('alles');
  final kategorien = alles
      ? protokollKategorien
      : protokollKategorien.where(gewaehlt.contains).toList();

  // Gruppe 1: die gewählten Kategorien mit ihrem Klartext (derselbe
  // Text wie in den Checkboxen - er sagt, was genau verschwindet).
  final sofort = <ProtokollZeile>[
    for (final k in kategorien) ProtokollZeile('del.${k}Sub', titel: 'del.$k'),
    if (alles) const ProtokollZeile('prot.sofort.allesRest'),
  ];

  // Gruppe 2: Kopien bei der Gegenseite (nur wo das zutrifft).
  final woanders = <ProtokollZeile>[
    for (final k in kategorien) ...?_woandersBeiKategorie[k],
  ];

  // Gruppe 3: befristete Nachweisdaten (nur wo das zutrifft) - plus
  // die Sicherungen des Hostings, sobald überhaupt gelöscht wird.
  final befristet = <ProtokollZeile>[
    for (final k in kategorien) ...?_befristetBeiKategorie[k],
    if (kategorien.isNotEmpty) _backups,
  ];

  return [
    ProtokollGruppe('prot.sofortTitle', zeilen: sofort),
    ProtokollGruppe('prot.woandersTitle', zeilen: woanders),
    ProtokollGruppe('prot.befristetTitle', zeilen: befristet),
  ];
}

/// Das Protokoll der vollständigen Kontolöschung (Edge Function
/// `delete-account`).
List<ProtokollGruppe> protokollKontoLoeschung() {
  return const [
    ProtokollGruppe(
      'prot.sofortTitle',
      zeilen: [
        ProtokollZeile('prot.konto.sofort1'),
        ProtokollZeile('prot.konto.sofort2'),
      ],
    ),
    ProtokollGruppe(
      'prot.woandersTitle',
      zeilen: [
        ProtokollZeile('prot.konto.woanders1'),
        ProtokollZeile('prot.konto.woanders2'),
      ],
    ),
    ProtokollGruppe(
      'prot.befristetTitle',
      zeilen: [
        ProtokollZeile('prot.konto.befristet1'),
        ProtokollZeile('prot.konto.befristet2'),
        ProtokollZeile('prot.konto.befristet3'),
        ProtokollZeile('prot.konto.befristet4'),
        ProtokollZeile('prot.konto.befristet5'),
        ProtokollZeile('prot.konto.befristet6'),
      ],
    ),
  ];
}

/// Das Protokoll des Widerrufs der Elternfreigabe
/// (`revoke_guardian_consent`, Migration 179).
List<ProtokollGruppe> protokollElternfreigabe() {
  return const [
    ProtokollGruppe(
      'prot.sofortTitle',
      zeilen: [ProtokollZeile('prot.eltern.sofort')],
    ),
    ProtokollGruppe(
      'prot.woandersTitle',
      zeilen: [ProtokollZeile('prot.eltern.woanders')],
    ),
    ProtokollGruppe(
      'prot.befristetTitle',
      zeilen: [ProtokollZeile('prot.eltern.befristet')],
    ),
  ];
}

/// Zeigt ein Löschprotokoll an: drei Gruppen mit ihren Zeilen.
///
/// [kompakt] macht die Zeilen kleiner - für Dialoge, in denen noch
/// Eingabefelder und Knöpfe Platz brauchen.
class LoeschProtokoll extends StatelessWidget {
  const LoeschProtokoll({
    super.key,
    required this.gruppen,
    this.kompakt = false,
  });

  /// Die drei Gruppen in der Reihenfolge ihrer Anzeige.
  final List<ProtokollGruppe> gruppen;

  /// Kleinerer Zeilenabstand (für Dialoge).
  final bool kompakt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final zeilenStil = kompakt
        ? theme.textTheme.bodySmall?.copyWith(height: 1.35)
        : theme.textTheme.bodyMedium?.copyWith(height: 1.4);
    final children = <Widget>[];

    for (final gruppe in gruppen) {
      if (children.isNotEmpty) {
        children.add(SizedBox(height: kompakt ? 10 : 14));
      }
      children.add(
        Text(
          L10n.t(context, gruppe.kopf),
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.bold,
          ),
        ),
      );
      children.add(SizedBox(height: kompakt ? 4 : 6));

      // Eine leere Gruppe sagt ausdrücklich, dass nichts bleibt -
      // eine leere Überschrift würde Fragen offen lassen.
      final zeilen = gruppe.zeilen.isEmpty
          ? [
              ProtokollZeile(
                _leererGruppeText[gruppe.kopf] ?? 'prot.leer.sofort',
              ),
            ]
          : gruppe.zeilen;

      for (final zeile in zeilen) {
        final titel = zeile.titel;
        if (titel != null) {
          children.add(
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                L10n.t(context, titel),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          );
        }
        children.add(
          Padding(
            padding: EdgeInsets.only(
              left: 12,
              top: titel == null ? 4 : 2,
              bottom: kompakt ? 2 : 4,
            ),
            child: Text('• ${L10n.t(context, zeile.text)}', style: zeilenStil),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }
}

/// Ein Dialog-Body mit Protokoll: begrenzt in der Höhe und scrollbar,
/// damit auch die lange Kontolöschung in kleine Bildschirme passt.
class LoeschProtokollDialog extends StatelessWidget {
  const LoeschProtokollDialog({
    super.key,
    required this.gruppen,
    this.vorspann,
  });

  final List<ProtokollGruppe> gruppen;

  /// Optionaler L10n-Schlüssel eines Hinweises über dem Protokoll.
  final String? vorspann;

  @override
  Widget build(BuildContext context) {
    final hoehe = MediaQuery.of(context).size.height;
    return SizedBox(
      width: 320,
      // Die Höhe ist begrenzt UND scrollbar (die Kontolöschung hat
      // sechs befristete Nachweise - auf kleinen Bildschirmen müsste
      // der Dialog sonst überlaufen).
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: hoehe * 0.55),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (vorspann != null) ...[
                Text(L10n.t(context, vorspann!)),
                const SizedBox(height: 12),
              ],
              LoeschProtokoll(gruppen: gruppen, kompakt: true),
            ],
          ),
        ),
      ),
    );
  }
}
