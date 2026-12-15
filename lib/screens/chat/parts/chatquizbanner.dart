// Der Teil '_QuizBanner'.
//
// DER WEG: Die Datei chatdetailaufbau.dart war über der Grenze von
// 1000 Zeilen (test/code_datei_groessen_test.dart). Das Kennenlern-
// Quiz-Banner ist ein eigenes kleines Stück - wie die anderen Teile
// über `part` mit dem Bildschirm verbunden.
part of '../chat_detail_screen.dart';

/// Das Banner zum Kennenlern-Quiz über der Eingabe.
///
/// Der WEG (v0.9.1): Das Quiz schaltet NUR das Foto frei - chatten
/// ist unabhängig möglich. Vorschlag erst nach 50-70 Nachrichten pro
/// Chat (Schwelle je Match deterministisch). Das Banner lässt sich
/// wegtippen (07.12.2026 - vorher kam es bei jedem Öffnen wieder).
class _QuizBanner extends StatelessWidget {
  const _QuizBanner({required this.matchId, required this.onWeg});

  /// Die Match-ID (für die Quiz-Route).
  final String matchId;

  /// Das Banner wegtippen.
  final VoidCallback onWeg;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: Theme.of(context).colorScheme.tertiaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          const Icon(Icons.photo_outlined, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              L10n.t(context, 'chat.quizBanner'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.tonal(
            onPressed: () {
              final serverId = int.tryParse(matchId);
              if (serverId == null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(L10n.t(context, 'chat.quizUnavailable')),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
                return;
              }
              // Push: Zurück landet wieder in DIESEM Chat.
              context.push(AppRoutes.quizPath(serverId));
            },
            child: Text(L10n.t(context, 'chat.quizOpen')),
          ),
          // SCHLIESSEN (07.12.2026): vorher ließ sich das Banner gar
          // nicht wegtun - es kam bei jedem Öffnen wieder.
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close, size: 18),
            tooltip: L10n.t(context, 'common.close'),
            onPressed: onWeg,
          ),
        ],
      ),
    );
  }
}
