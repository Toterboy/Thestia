// Profil-Fortschritt als sanfter Hinweis (Kurz-Setup, 11.12.2026).
//
// WARUM: Die Einrichtung fragt das Profil nicht mehr ab - Bio,
// Interessen, Vorstellung, Musik und Gewohnheiten werden im Profil-Edit
// gepflegt. Damit das nicht in Vergessenheit gerät, zeigt diese Karte,
// wie vollständig das Profil schon ist und was noch fehlt. Sie
// verschwindet von selbst, sobald alles ausgefüllt ist.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/routing/app_router.dart';

class ProfilFortschrittKarte extends ConsumerWidget {
  const ProfilFortschrittKarte({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(profileProvider);
    // Die Punkte, die das Profil ausmachen - jeder Punkt ist ein Feld.
    final punkte = <(String, bool)>[
      ('home.progressPhoto', p.photos.isNotEmpty),
      ('home.progressBio', p.bio.trim().isNotEmpty),
      ('home.progressInterests', p.interests.isNotEmpty),
      (
        'home.progressIntro',
        p.introText.trim().isNotEmpty || p.introAudioPath != null,
      ),
      ('home.progressMusic', p.musicLiked.isNotEmpty),
      (
        'home.progressHabits',
        p.smoking != null || p.alcohol != null || p.drugs != null,
      ),
    ];
    final erfuellt = punkte.where((e) => e.$2).length;
    if (erfuellt == punkte.length) return const SizedBox.shrink();
    final quote = erfuellt / punkte.length;
    final fehlend = punkte
        .where((e) => !e.$2)
        .map((e) => L10n.t(context, e.$1))
        .join(', ');

    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.secondaryContainer,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => context.push(AppRoutes.profileEdit),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                L10n.tf(context, 'home.progressTitle', {
                  'p': '${(quote * 100).round()}',
                }),
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(color: scheme.onSecondaryContainer),
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: quote, minHeight: 6),
              ),
              const SizedBox(height: 8),
              Text(
                L10n.tf(context, 'home.progressMissing', {'list': fehlend}),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSecondaryContainer),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
