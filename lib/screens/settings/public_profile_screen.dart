// Das Untermenü "Was andere über mich sehen" (02.12.2026).
//
// NUTZERWUNSCH (Betreiber): "Was andere über mich sehen soll in einem
// Untermenü sein, mit den ganzen Buttons, da es sonst so überladen
// aussieht." Vorher standen die sieben Schalter (Musik, Lieblingssong,
// Lieblings-Künstler, Gewohnheiten) direkt im Datenschutz-Abschnitt der
// Einstellungen - der Haupt-Screen wurde dadurch lang und unruhig.
//
// Die Schalter sind unverändert (derselbe Setter, derselbe Serverpfad
// über Migration 222) - nur der Ort wechselt. Der Weg dorthin bleibt
// als Zeile im Datenschutz-Abschnitt.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/settings/app_settings.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_routes.dart';

/// Ein Schalter für das öffentliche Profil.
///
/// NUTZERWUNSCH (22.11.2026): Die Punkte (Musik, Lieblingssong,
/// Lieblings-Künstler) und die Gewohnheiten sollen je einzeln
/// ein- und ausgeschaltet werden können.
class _OeffentlicherSchalter {
  const _OeffentlicherSchalter(
    this.titelKey,
    this.lesen,
    this.setzen, {
    this.subKey,
  });

  /// Der L10n-Key des Titels.
  final String titelKey;

  /// Optionaler L10n-Key des Untertitels - nur dort, wo die Folge
  /// wichtig ist (Vorstellungs-Schalter).
  final String? subKey;

  /// Liest den aktuellen Stand.
  final bool Function(AppSettings) lesen;

  /// Schreibt den neuen Stand (lokal und auf dem Server).
  final Future<void> Function(bool) setzen;
}

class PublicProfileScreen extends ConsumerWidget {
  const PublicProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    final schalter = <_OeffentlicherSchalter>[
      // DER VORSTELLUNGS-SCHALTER (Punkt 6 der Betreiber-Liste,
      // 03.12.2026): "Ob andere die Vorstellung sehen können" - er
      // steht VORN, weil die Vorstellung das erste ist, was jemand von
      // einem anderen sieht. Der Server maskiert (Migration 230).
      _OeffentlicherSchalter(
        'settings.showIntro',
        (a) => a.showIntro,
        notifier.setShowIntro,
        subKey: 'settings.showIntroSub',
      ),
      _OeffentlicherSchalter(
        'settings.showMusicLiked',
        (a) => a.showMusicLiked,
        notifier.setShowMusicLiked,
      ),
      _OeffentlicherSchalter(
        'settings.showMusicDisliked',
        (a) => a.showMusicDisliked,
        notifier.setShowMusicDisliked,
      ),
      _OeffentlicherSchalter(
        'settings.showFavoriteSong',
        (a) => a.showFavoriteSong,
        notifier.setShowFavoriteSong,
      ),
      _OeffentlicherSchalter(
        'settings.showFavoriteBand',
        (a) => a.showFavoriteBand,
        notifier.setShowFavoriteBand,
      ),
      _OeffentlicherSchalter(
        'settings.showHabitsSmoking',
        (a) => a.showHabitsSmoking,
        notifier.setShowHabitsSmoking,
      ),
      _OeffentlicherSchalter(
        'settings.showHabitsAlcohol',
        (a) => a.showHabitsAlcohol,
        notifier.setShowHabitsAlcohol,
      ),
      _OeffentlicherSchalter(
        'settings.showHabitsDrugs',
        (a) => a.showHabitsDrugs,
        notifier.setShowHabitsDrugs,
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go(AppRoutes.home);
            }
          },
        ),
        title: Text(L10n.t(context, 'settings.publicProfileFields')),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            L10n.t(context, 'settings.publicProfileFieldsSub'),
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // JEDER PUNKT EIN SCHALTER. Der Server entscheidet
                  // (Migration 222): die andere Person sieht das Profil
                  // über den Server - ein Schalter nur im Gerät wäre
                  // wertlos.
                  for (final schalterEintrag in schalter)
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(L10n.t(context, schalterEintrag.titelKey)),
                      subtitle: schalterEintrag.subKey == null
                          ? null
                          : Text(
                              L10n.t(context, schalterEintrag.subKey!),
                              style: const TextStyle(fontSize: 11),
                            ),
                      value: schalterEintrag.lesen(settings),
                      onChanged: (v) => unawaited(schalterEintrag.setzen(v)),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            L10n.t(context, 'settings.localDataNote'),
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ),
    );
  }
}
