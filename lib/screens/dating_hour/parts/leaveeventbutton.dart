// Der Teil '_LeaveEventButton'.
//
// DER WEG: Die Datei war zu lang (> 1000 Zeilen). Der Teil
// ist über `part` mit der Hauptdatei verbunden - so bleiben
// die privaten Namen (und der Zugriff auf die privaten Felder)
// unverändert.
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.

part of '../dating_hour_event_screen.dart';

/// Der Knopf "Dating Hour verlassen".
///
/// NUTZERWUNSCH (19.12.2026): "Es gibt keinen Button die Dating Hour
/// wieder zu verlassen." Vorher gab es nur während der Wartezeit auf
/// den Start einen "Raus"-Knopf - während des laufenden Events keinen.
/// Dieser Knopf steht jetzt überall, wo der Nutzer teilnimmt, und er
/// ist deutlich (eigene Farbe, eigenes Symbol).
///
/// ZUGÄNGLICHKEIT: Der Knopf ist ein normaler Knopf mit Text (der
/// Screenreader liest "Dating Hour verlassen, Knopf") und trägt
/// zusätzlich einen Tooltip als Erklärung - für die, die mit Maus,
/// Finger oder Lupe arbeiten.
class _LeaveEventButton extends StatelessWidget {
  const _LeaveEventButton({required this.onPressed});

  /// Öffnet die Rückfrage und verlässt danach (siehe `_leaveEvent`).
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: L10n.t(context, 'dh.event.leaveTooltip'),
      child: SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          icon: const Icon(Icons.logout),
          label: Text(L10n.t(context, 'dh.event.leaveEvent')),
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: kontrastTextFarbe(
              Theme.of(context).colorScheme.error,
            ),
            padding: const EdgeInsets.symmetric(vertical: 16),
            textStyle: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
