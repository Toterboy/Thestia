// Der Teil '_AdminUebersicht'.
//
// ANLASS (NUTZERWUNSCH 19.12.2026): "Mache bitte den Admin Screen noch
// etwas übersichtlicher, da man durch das Swipen oben in den
// Kategorien nicht mehr so schnell erkennt, was es alles gibt. Also
// am besten eine Übersichtsseite, von der man dann zu den anderen
// Punkten kommt oder so halt. Natürlich im selben Design wie die
// ganze App."
//
// DER WEG: Der Admin-Bereich startet in DIESER Übersicht - alle
// Bereiche als runde Karten mit Abschnittsköpfen (wie in den
// Einstellungen), jede Karte mit Name und einer kurzen Beschreibung,
// was dahinter ist. Ein Tipp führt in den Bereich; die Reiter-Leiste
// bleibt dort als schneller Wechsel erhalten, ein Knopf führt
// zurück auf die Übersicht.
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.

part of '../admin_screen.dart';

/// Ein Bereich in der Übersicht: Name, Beschreibung und Symbol.
class _UebersichtEintrag {
  const _UebersichtEintrag({
    required this.index,
    required this.icon,
    required this.nameKey,
    required this.beschreibungKey,
  });

  /// Der Reiter-Index des Bereichs - so führt der Eintrag dorthin.
  final int index;

  /// Das Symbol der Karte.
  final IconData icon;

  /// Der L10n-Key des Namens (derselbe wie auf der Reiter-Pille).
  final String nameKey;

  /// Der L10n-Key der Beschreibung ("was dahinter ist").
  final String beschreibungKey;
}

/// Die acht Bereiche, in der Reihenfolge der Reiter.
const List<_UebersichtEintrag> _uebersichtEintraege = [
  _UebersichtEintrag(
    index: 0,
    icon: Icons.flag,
    nameKey: 'admin.tabReports',
    beschreibungKey: 'admin.uebersichtDescReports',
  ),
  _UebersichtEintrag(
    index: 1,
    icon: Icons.bug_report,
    nameKey: 'admin.tabBugs',
    beschreibungKey: 'admin.uebersichtDescBugs',
  ),
  _UebersichtEintrag(
    index: 2,
    icon: Icons.verified,
    nameKey: 'admin.tabVerification',
    beschreibungKey: 'admin.uebersichtDescVerification',
  ),
  _UebersichtEintrag(
    index: 3,
    icon: Icons.photo_library,
    nameKey: 'admin.tabModeration',
    beschreibungKey: 'admin.uebersichtDescModeration',
  ),
  _UebersichtEintrag(
    index: 4,
    icon: Icons.image_search,
    nameKey: 'admin.tabAppeals',
    beschreibungKey: 'admin.uebersichtDescAppeals',
  ),
  _UebersichtEintrag(
    index: 5,
    icon: Icons.block,
    nameKey: 'admin.tabBans',
    beschreibungKey: 'admin.uebersichtDescBans',
  ),
  _UebersichtEintrag(
    index: 6,
    icon: Icons.location_on_outlined,
    nameKey: 'admin.tabLocations',
    beschreibungKey: 'admin.uebersichtDescLocations',
  ),
  _UebersichtEintrag(
    index: 7,
    icon: Icons.inbox_outlined,
    nameKey: 'admin.tabMail',
    beschreibungKey: 'admin.uebersichtDescMail',
  ),
];

/// Die Übersichtsseite des Admin-Bereichs.
///
/// Sie beantwortet "was es alles gibt" auf EINEM Blick - jede Karte
/// benennt einen Bereich und sagt, was dahinter liegt. Der Aufbau
/// folgt dem der Einstellungen: Abschnittsköpfe über runden Karten.
class _AdminUebersicht extends StatelessWidget {
  const _AdminUebersicht({required this.onOeffne});

  /// Öffnet den Bereich zum Reiter-Index.
  final void Function(int) onOeffne;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        _AdminSectionTitle(L10n.t(context, 'admin.uebersichtBereiche')),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(
              children: [
                for (final (i, eintrag) in _uebersichtEintraege.indexed) ...[
                  if (i > 0) const Divider(),
                  _UebersichtKachel(eintrag: eintrag, onOeffne: onOeffne),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        _AdminSectionTitle(L10n.t(context, 'admin.uebersichtWerkzeuge')),
        // NUTZERWUNSCH (19.12.2026): "dort angezeigt wird, wenn es ein
        // llama.cpp update gibt" - die Karte mit der eingebauten Version
        // und dem Such-Knopf steht hier in der Übersicht (nur auf
        // Abruf, kein Hintergrund-Verkehr).
        const LlamaUpdateKarte(),
      ],
    );
  }
}

/// Eine Kachel der Übersicht: Name und Beschreibung, per Tipp offen.
class _UebersichtKachel extends StatelessWidget {
  const _UebersichtKachel({required this.eintrag, required this.onOeffne});

  /// Der dargestellte Bereich.
  final _UebersichtEintrag eintrag;

  /// Öffnet den Bereich zum Reiter-Index.
  final void Function(int) onOeffne;

  @override
  Widget build(BuildContext context) {
    final name = L10n.t(context, eintrag.nameKey);
    final beschreibung = L10n.t(context, eintrag.beschreibungKey);
    // SCREENREADER (NUTZERWUNSCH 19.12.2026): "jeder Eintrag muss sich
    // benennen ('Verwaltung, öffnen' o. Ä.)" - die Kachel bekommt eine
    // eigene Beschriftung aus Name und Handlung, die Beschreibung
    // folgt als Hinweis. Die Einzeltexte darunter werden dabei nicht
    // zusätzlich vorgelesen (excludeSemantics).
    return Semantics(
      button: true,
      label: L10n.tf(context, 'admin.uebersichtOeffnen', {'bereich': name}),
      hint: beschreibung,
      excludeSemantics: true,
      child: ListTile(
        key: ValueKey('uebersicht_${eintrag.nameKey}'),
        leading: Icon(eintrag.icon),
        title: Text(name),
        subtitle: Text(beschreibung),
        trailing: const Icon(Icons.chevron_right),
        contentPadding: EdgeInsets.zero,
        onTap: () => onOeffne(eintrag.index),
      ),
    );
  }
}

/// Ein Abschnittskopf (im Design der Einstellungen).
class _AdminSectionTitle extends StatelessWidget {
  const _AdminSectionTitle(this.text);

  /// Die Überschrift des Abschnitts.
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
