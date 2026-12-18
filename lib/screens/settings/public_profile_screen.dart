// Das Untermenü "Was andere über mich sehen" (02.12.2026).
//
// NUTZERWUNSCH (Betreiber): "Was andere über mich sehen soll in einem
// Untermenü sein, mit den ganzen Buttons, da es sonst so überladen
// aussieht." Vorher standen die sieben Schalter (Musik, Lieblingssong,
// Lieblings-Künstler, Gewohnheiten) direkt im Datenschutz-Abschnitt der
// Einstellungen - der Haupt-Screen wurde dadurch lang und unruhig.
//
// NUTZERWUNSCH (19.12.2026): "Ganz viele Buttons - übersichtlicher
// machen, in Kategorien (z. B. Icon/Überschrift 'Präferenzen' und
// darunter die Buttons zu den Präferenzen, usw.)." Seitdem stehen die
// Schalter in drei ruhigen Gruppen mit Symbol und Überschrift:
// "Vorstellung", "Musik" und "Gewohnheiten" - jede in ihrer eigenen
// runden Karte (wie in den anderen Einstellungen).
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

/// Eine Kategorie von Schaltern (Symbol, Überschrift, Schalter).
///
/// NUTZERWUNSCH (19.12.2026): "Ganz viele Buttons - übersichtlicher
/// machen, in Kategorien." Die Aufteilung folgt den Inhalten:
/// die Vorstellung (das Erste, was andere sehen), die Musik und die
/// Gewohnheiten.
class _SchalterKategorie {
  const _SchalterKategorie({
    required this.titelKey,
    required this.icon,
    required this.schalter,
  });

  /// Der L10n-Key der Überschrift.
  final String titelKey;

  /// Das Symbol neben der Überschrift.
  final IconData icon;

  /// Die Schalter dieser Kategorie.
  final List<_OeffentlicherSchalter> schalter;
}

class PublicProfileScreen extends ConsumerWidget {
  const PublicProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    final kategorien = <_SchalterKategorie>[
      _SchalterKategorie(
        titelKey: 'settings.kategorieVorstellung',
        icon: Icons.record_voice_over_outlined,
        schalter: [
          // DER VORSTELLUNGS-SCHALTER (Punkt 6 der Betreiber-Liste,
          // 03.12.2026): "Ob andere die Vorstellung sehen können" - er
          // steht VORN, weil die Vorstellung das erste ist, was jemand
          // von einem anderen sieht. Der Server maskiert (Migration 230).
          _OeffentlicherSchalter(
            'settings.showIntro',
            (a) => a.showIntro,
            notifier.setShowIntro,
            subKey: 'settings.showIntroSub',
          ),
        ],
      ),
      _SchalterKategorie(
        titelKey: 'settings.kategorieMusik',
        icon: Icons.music_note_outlined,
        schalter: [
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
        ],
      ),
      _SchalterKategorie(
        titelKey: 'settings.kategorieGewohnheiten',
        icon: Icons.local_cafe_outlined,
        schalter: [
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
        ],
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
          const SizedBox(height: 16),
          for (final kategorie in kategorien) ...[
            _KategorieKopf(icon: kategorie.icon, titelKey: kategorie.titelKey),
            const SizedBox(height: 8),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // JEDER PUNKT EIN SCHALTER. Der Server entscheidet
                    // (Migration 222): die andere Person sieht das Profil
                    // über den Server - ein Schalter nur im Gerät wäre
                    // wertlos.
                    for (final schalterEintrag in kategorie.schalter)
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
            const SizedBox(height: 16),
          ],
          Text(
            L10n.t(context, 'settings.localDataNote'),
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ),
    );
  }
}

/// Der Kopf einer Kategorie: Symbol und Überschrift.
class _KategorieKopf extends StatelessWidget {
  const _KategorieKopf({required this.icon, required this.titelKey});

  /// Das Symbol der Kategorie.
  final IconData icon;

  /// Der L10n-Key der Überschrift.
  final String titelKey;

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 18, color: thema.colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            L10n.t(context, titelKey),
            style: thema.textTheme.titleSmall?.copyWith(
              color: thema.colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    );
  }
}
