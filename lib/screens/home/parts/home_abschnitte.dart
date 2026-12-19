// Der Teil 'home_abschnitte': die drei Abschnitte des Start-
// bildschirms (Neue Nachrichten, Neue Likes, Neue Funken) mit
// ihren Karten.
//
// DER WEG: Die Datei war zu lang (> 1000 Zeilen). Der Teil ist
// über `part` mit der Hauptdatei verbunden - so bleiben die
// privaten Namen (und der Zugriff auf die privaten Felder)
// unverändert.
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.

part of '../home_screen.dart';

/// BEREICH 1: Neue Nachrichten - zeigt bis zu 5 Personen mit Vorschau
Widget _buildMessagesSection(
  BuildContext context,
  WidgetRef ref,
  List<match_model.Match> matchesWithMessages,
  int totalNewMessages,
  UserProfile myProfile,
  AppSettings settings,
) {
  return SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SectionHeader(
            title: L10n.t(context, 'home.newMessages'),
            count: totalNewMessages,
            onTap: totalNewMessages > 0
                ? () => _goToInteressenTab(context, 2)
                : null,
          ),
          const SizedBox(height: 12),
          if (matchesWithMessages.isEmpty)
            SizedBox(
              width: double.infinity,
              child: _EmptyStateCard(
                icon: Icons.chat_bubble_outline,
                title: L10n.t(context, 'home.noMessages'),
                subtitle: L10n.t(context, 'home.noMessagesSub'),
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: matchesWithMessages.map((match_model.Match match) {
                final partner = match.partner;
                final lastMessage = _getLastMessagePreview(ref, match.id);
                final isPhotosVisible = AgeSafetyRules.arePhotosVisible(
                  targetAge: partner.age ?? 16,
                  viewerAge: myProfile.age ?? 16,
                  blindModeEnabled: settings.blindModeEnabled,
                  revealPhotosAfterMatch: settings.revealPhotosAfterMatch,
                  isMatched: match.photosUnlocked,
                );

                return SizedBox(
                  width: double.infinity,
                  child: Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: InkWell(
                      onTap: () {
                        // Gelesen + Funke gesehen markieren (Badge weg).
                        ref.read(chatProvider.notifier).markRead(match.id);
                        final seenBox = ref.read(seenProvider.notifier);
                        if (match.isQrContact) {
                          seenBox.markQrSeen([match.id]);
                        } else {
                          final id = int.tryParse(match.id);
                          if (id != null) seenBox.markMatchesSeen([id]);
                        }
                        context.push(AppRoutes.chatDetailPath(match.id));
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 26,
                              backgroundColor: isPhotosVisible
                                  ? Theme.of(context)
                                        .colorScheme
                                        .primaryContainer
                                  : Colors.grey.shade300,
                              child: !isPhotosVisible
                                  ? const Icon(
                                      Icons.visibility_off,
                                      color: Colors.white,
                                    )
                                  : const Icon(
                                      Icons.person,
                                      color: Colors.white,
                                    ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          partner.name,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                              ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (match.unreadCount > 0)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary,
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Text(
                                            '${match.unreadCount}',
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(color: Colors.white),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    lastMessage,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    ),
  );
}

/// Helper: letzte Nachricht als Preview-Text
String _getLastMessagePreview(WidgetRef ref, String matchId) {
  final messages = ref.read(chatProvider.notifier).messagesFor(matchId);
  if (messages.isEmpty) return L10n.tWithoutContext('home.noMessagesPreview');
  final last = messages.last;
  switch (last.type) {
    case MessageType.image:
      return '🖼️ ${L10n.tWithoutContext('home.previewImage')}';
    case MessageType.voice:
      return '🎤 ${L10n.tWithoutContext('home.previewVoice').replaceAll('{sec}', '${last.durationSeconds}')}';
    default:
      return last.text;
  }
}

/// BEREICH 2: Neue Likes
Widget _buildLikesSection(
  BuildContext context,
  int likedCount,
  UserProfile myProfile, [
  bool laedt = false,
]) {
  return SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SectionHeader(
            title: L10n.t(context, 'home.newLikes'),
            count: likedCount,
            onTap: likedCount > 0 ? () => _goToInteressenTab(context, 1) : null,
          ),
          const SizedBox(height: 12),
          if (likedCount == 0)
            SizedBox(
              width: double.infinity,
              child: laedt
                  ? const CalmLoading(
                      lines: 1,
                      padding: EdgeInsets.symmetric(vertical: 12),
                    )
                  : _EmptyStateCard(
                      icon: Icons.favorite_border,
                      title: L10n.t(context, 'home.noLikes'),
                      subtitle: L10n.t(context, 'home.discoverSub'),
                    ),
            )
          else
            SizedBox(
              width: double.infinity,
              child: Card(
                child: InkWell(
                  onTap: () => _goToInteressenTab(context, 1),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Icon(
                          Icons.favorite,
                          color: Theme.of(context).colorScheme.primary,
                          size: 28,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$likedCount ${likedCount == 1 ? 'neues Like' : 'neue Likes'}',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                L10n.t(context, 'home.tapToSeeLikes'),
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// BEREICH 3: Neue Matches
Widget _buildMatchesSection(
  BuildContext context,
  int newMatches,
  UserProfile myProfile, [
  bool laedt = false,
]) {
  return SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SectionHeader(
            title: L10n.t(context, 'home.newSparks'),
            count: newMatches,
            onTap: newMatches > 0 ? () => _goToInteressenTab(context, 2) : null,
          ),
          const SizedBox(height: 12),
          if (newMatches == 0)
            SizedBox(
              width: double.infinity,
              child: laedt
                  ? const CalmLoading(
                      lines: 1,
                      padding: EdgeInsets.symmetric(vertical: 12),
                    )
                  : _EmptyStateCard(
                      icon: Icons.people_outline,
                      title: L10n.t(context, 'home.noSparks'),
                      subtitle: L10n.t(context, 'home.likesSub'),
                    ),
            )
          else
            SizedBox(
              width: double.infinity,
              child: Card(
                child: InkWell(
                  onTap: () => _goToInteressenTab(context, 2),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Icon(
                          Icons.people_outline,
                          color: Theme.of(context).colorScheme.primary,
                          size: 28,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$newMatches ${newMatches == 1 ? 'neuer Funke' : 'neue Funken'}',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                L10n.t(context, 'home.tapToSeeSparks'),
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// Section-Header mit Titel, Anzahl und optionaler Navigation
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.count, this.onTap});

  final String title;
  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Expanded: der Titel gibt dem Button Platz, statt selbst
        // über den Rand zu laufen (RenderFlex-Overflow bei großer
        // Systemschrift).
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
        ),
        if (onTap != null)
          TextButton.icon(
            onPressed: onTap,
            icon: const Icon(Icons.chevron_right, size: 18),
            label: Text(
              count > 0
                  ? L10n.tf(context, 'home.viewCount', {'count': '$count'})
                  : L10n.t(context, 'home.viewAll'),
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
      ],
    );
  }
}

/// Leere Status-Karte für Bereiche ohne Inhalt
class _EmptyStateCard extends StatelessWidget {
  const _EmptyStateCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Card(
      // Clip.none: Bei großen Systemschriften kann die zentrierte Titel-
      // Zeile minimal über die Glyphen-Box hinausragen - ein Kanten-Clip
      // der Card würde dann einzelne Buchstaben (z. B. das "n" in
      // "Keine neuen Funken") abschneiden.
      clipBehavior: Clip.none,
      color: Theme.of(context).colorScheme.surfaceContainerHighest
          .withValues(alpha: 0.5),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Icon(
              icon,
              size: 48,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
              overflow: TextOverflow.visible,
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
