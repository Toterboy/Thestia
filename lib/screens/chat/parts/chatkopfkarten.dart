// Kopf-Karten des Chats (03.12.2026, 1000-Zeilen-Grenze):
// Altersdifferenz-Hinweis (Jugendschutz) und Erinnerungs-Karte
// (Herzensstärke-Moment) sind aus chatdetailaufbau.dart hierher
// gewandert - beide hingen nur an wenigen lokalen Werten, die jetzt
// als Parameter mitkommen.

part of '../chat_detail_screen.dart';

extension _ChatDetailKopfkarten on _ChatDetailScreenState {
  /// Der Altersdifferenz-Hinweis (v0.9.1, Jugendschutz): ab 10 Jahren
  /// Unterschied - Profile können falsche Angaben enthalten. Das Tap-
  /// Ziel (Safety Center) bleibt wie gehabt.
  Widget _baueAltersHinweis(BuildContext context, int myAge, int partnerAge) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: Card(
        color: Colors.orange.shade100,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        margin: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => context.push(AppRoutes.safetyCenter),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 20,
                  color: Colors.orange.shade900,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    L10n.tf(context, 'chat.ageGapHint', {
                      'my': '$myAge',
                      'other': '$partnerAge',
                    }),
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.orange.shade900,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Die Erinnerungs-Karte (Idee 1): EIN Moment pro Chat-Öffnung,
  /// wegwischbar - der Dismiss landet wie bisher in den Prefs (je
  /// Match + Moment).
  Widget _baueErinnerungsKarte(
    BuildContext context,
    Milestone milestone,
    int? serverId,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Card(
        color: Theme.of(context).colorScheme.tertiaryContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.favorite,
                size: 20,
                color: Theme.of(context).colorScheme.onTertiaryContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${L10n.t(context, 'milestone.title')} · '
                      '${L10n.t(context, milestone.titleKey)}',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: Theme.of(
                          context,
                        ).colorScheme.onTertiaryContainer,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      L10n.tf(context, milestone.bodyKey, {
                        'date': milestone.formattedDate(
                          Localizations.localeOf(context).languageCode,
                        ),
                      }),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(
                          context,
                        ).colorScheme.onTertiaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 16),
                tooltip: L10n.t(context, 'milestone.dismiss'),
                onPressed: () async {
                  // Dismiss je Match+Moment (Prefs).
                  final key =
                      '${serverId ?? widget.matchId.hashCode}:${milestone.type}';
                  await bestEffort('toList', () async {
                    final storage = ref.read(localStorageProvider);
                    final raw = await storage.getString(
                      _ChatDetailScreenState._milestoneDismissedKey,
                    );
                    final dismissed =
                        (jsonDecode(raw ?? '[]') as List)
                            .map((e) => '$e')
                            .toSet()
                          ..add(key);
                    await storage.saveString(
                      _ChatDetailScreenState._milestoneDismissedKey,
                      jsonEncode(dismissed.toList()),
                    );
                    _milestoneDismissed = dismissed;
                  });
                  if (mounted) _setzeState(() {});
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
