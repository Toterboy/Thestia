// Die gemeinsamen Hinweise des Sanctuary (NUTZERWUNSCH 18.12.2026).
//
// DER WEG: Der Reflexions-Chat ist ein eigener Bildschirm geworden
// ("Außerdem soll der KI-Chat ein eigenes Fenster/Screen sein").
// Pflichtbanner und KI-Aus-Hinweis stehen auf BEIDEN Bildschirmen -
// als eigene Widgets in einer Datei, statt als Kopie in zwei Dateien.
// Eine Kopie wäre irgendwann still auseinander gelaufen: das
// Pflichtbanner ("KIs machen Fehler ... ersetzt keine Therapie") ist
// eine Pflicht und darf auf keinem der beiden fehlen.
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';

/// Das Pflichtbanner (oben auf den Sanctuary-Bildschirmen).
///
/// DER WEG: Der Hinweis ist nicht wegklickbar - er gehört zu jedem
/// Blick auf den Sanctuary (Plan 0.11.0: "Pflichtbanner").
class SanctuaryPflichtbanner extends StatelessWidget {
  const SanctuaryPflichtbanner({super.key});

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Card(
      color: thema.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.info_outline,
              color: thema.colorScheme.onSecondaryContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                L10n.t(context, 'sanctuary.banner'),
                style: thema.textTheme.bodyMedium?.copyWith(
                  color: thema.colorScheme.onSecondaryContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Das Pflichtbanner in klein (die Fußzeile des Reflexions-Chats).
///
/// NUTZERWUNSCH (19.12.2026): "Dieser Hinweis mit 'KI kann Fehler
/// machen', wenn man im Reflexionschat selbst ist, kleiner irgendwo
/// anzeigen." Der Hinweis bleibt also - aber als ruhige kleine Zeile
/// unter der Eingabe statt als große Karte über dem Gespräch.
///
/// NUTZERWUNSCH (20.12.2026): "FUSSZEILE KÜRZEN: 'KI kann Fehler
/// machen' + kurzer Zusatz bleiben als EINE knappe Zeile (wie bei
/// üblichen Chatbots). 'Dein Text bleibt auf diesem Gerät' wird
/// ENTFERNT (der Text war zu lang/überladen)." Seitdem steht hier der
/// Kurztext - eine Zeile, kein Aufsatz.
class SanctuaryPflichtbannerKompakt extends StatelessWidget {
  const SanctuaryPflichtbannerKompakt({super.key});

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Text(
      L10n.t(context, 'sanctuary.bannerKurz'),
      textAlign: TextAlign.center,
      style: thema.textTheme.labelSmall?.copyWith(
        color: thema.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// Der Hinweis, wenn die KI-Zusatzfunktionen ausgeschaltet sind.
///
/// DER WEG: Der Regler in den Einstellungen schaltet nur die Extras ab
/// (Reflexions-Chat, Import eigener Modelle). Die Sicherheits-KI der
/// App - Video-Verifikation und Bild-Vorprüfung - bleibt an: sie ist
/// kein Extra, sondern Schutz für alle. Der Hinweis sagt genau das,
/// statt die KI einfach verschwinden zu lassen.
class SanctuaryKiAusHinweis extends StatelessWidget {
  const SanctuaryKiAusHinweis({super.key});

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.memory_outlined,
                  color: thema.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    L10n.t(context, 'sanctuary.kiAusTitel'),
                    style: thema.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(L10n.t(context, 'sanctuary.kiAusText')),
          ],
        ),
      ),
    );
  }
}
