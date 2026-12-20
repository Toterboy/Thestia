// Die Rollen des KI-Gesprächs in der Anzeige: Name, Erläuterung und
// die feste Auswahl-Karte.
//
// NUTZERWUNSCH (18.12.2026): "Es soll kurz erläutert werden wofür die
// Rollen sind. Also jede einzeln wann man welche nimmt." Jede Rolle
// bekommt deshalb eine kurze Erläuterung.
//
// NUTZERWUNSCH (20.12.2026, REDESIGN): Der Vorbereitungs-Bildschirm ist
// entfallen - die Auswahl der Rollen lebt jetzt in der antippbaren
// Kopfzeile des Reflexions-Chats (sanctuary_auswahl_sheet.dart), mit
// denselben Karten und Erläuterungen.
//
// NUTZERWUNSCH (18.12.2026): "Der eigentliche Chat mit der KI soll
// nicht auf dem selben Screen sein wie die Einstellungen mit der
// Rolle." Die AUSWAHL lebt in der Vorbereitung; der Chat zeigt die
// gewählte Rolle nur noch als Hinweis (siehe [sanctuaryRolleName]).
//
// STABILE ABMESSUNGEN (NUTZERBEFUND 18.12.2026, "Geruckel"): Die
// Auswahl-Karte ändert beim Antippen NUR Farben - Rahmen, Häkchen-Slot
// und Texte haben in jedem Zustand dieselbe Größe. Sonst springt eine
// Auswahl beim Tippen um (vorher: die Chips wuchsen um ihren Haken und
// die Reihe bricht in zwei Reihen um).
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/sanctuary/sanctuary_prompt.dart';

/// Der Anzeige-Name einer Gesprächsrolle (L10n).
///
/// NUTZERWUNSCH (18.12.2026): "dann kann man auswählen zwischen z. B.
/// Unterhalten, Unterstützung und co." Die Namen sind Texte und
/// gehören deshalb in die Textdateien, nicht in die Rollen selbst.
String sanctuaryRolleName(
  BuildContext context,
  SanctuaryGespraechsrolle rolle,
) {
  switch (rolle) {
    case SanctuaryGespraechsrolle.unterhalten:
      return L10n.t(context, 'sanctuary.rolleUnterhalten');
    case SanctuaryGespraechsrolle.unterstuetzung:
      return L10n.t(context, 'sanctuary.rolleUnterstuetzung');
    case SanctuaryGespraechsrolle.nachdenken:
      return L10n.t(context, 'sanctuary.rolleNachdenken');
  }
}

/// Die Erläuterung einer Gesprächsrolle: WANN nimmt man sie?
///
/// NUTZERWUNSCH (18.12.2026): "Es soll kurz erläutert werden wofür die
/// Rollen sind. Also jede einzeln wann man welche nimmt."
String sanctuaryRolleErklaerung(
  BuildContext context,
  SanctuaryGespraechsrolle rolle,
) {
  switch (rolle) {
    case SanctuaryGespraechsrolle.unterhalten:
      return L10n.t(context, 'sanctuary.rolleUnterhaltenErklaerung');
    case SanctuaryGespraechsrolle.unterstuetzung:
      return L10n.t(context, 'sanctuary.rolleUnterstuetzungErklaerung');
    case SanctuaryGespraechsrolle.nachdenken:
      return L10n.t(context, 'sanctuary.rolleNachdenkenErklaerung');
  }
}

/// Eine Rolle als große, feste Karte: Name, Erläuterung, Häkchen.
///
/// DER WEG: Eine Karte und kein Chip - die drei Rollen stehen unter-
/// einander, jede mit ihrer Erläuterung. Das ist beim Lesen ruhiger
/// als drei Knöpfe in einer Reihe, und die Auswahl springt nicht um
/// (siehe den Kopf der Datei).
class SanctuaryRolleKarte extends StatelessWidget {
  const SanctuaryRolleKarte({
    required this.rolle,
    required this.gewaehlt,
    required this.onTap,
    super.key,
  });

  /// Die Rolle dieser Karte.
  final SanctuaryGespraechsrolle rolle;

  /// Ist diese Rolle gerade gewählt?
  final bool gewaehlt;

  /// Wird beim Antippen gerufen.
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    final scheme = thema.colorScheme;
    final name = sanctuaryRolleName(context, rolle);
    final erklaerung = sanctuaryRolleErklaerung(context, rolle);
    return Semantics(
      selected: gewaehlt,
      button: true,
      label: '$name. $erklaerung',
      child: Card(
        // STABIL: der Rahmen ist in BEIDEN Zuständen gleich dick -
        // beim Auswählen ändert sich nur die Farbe. Ein Rahmen, der
        // beim Tippen dazukäme, ließe die Liste springen.
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: gewaehlt ? scheme.primary : scheme.outlineVariant,
            width: 2,
          ),
        ),
        color: gewaehlt
            ? scheme.secondaryContainer
            : scheme.surfaceContainerLow,
        margin: const EdgeInsets.only(bottom: 8),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // DER FESTE HÄKCHEN-SLOT: immer 24x24 - ob befüllt
                // oder nicht, die Zeile springt nicht.
                SizedBox(
                  width: 24,
                  height: 24,
                  child: gewaehlt
                      ? Icon(
                          Icons.check_circle,
                          size: 24,
                          color: scheme.primary,
                        )
                      : Icon(
                          Icons.circle_outlined,
                          size: 24,
                          color: scheme.outline,
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: thema.textTheme.titleSmall),
                      const SizedBox(height: 4),
                      Text(
                        erklaerung,
                        style: thema.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
