import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/find_match_models.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/dating_hour/find_your_match_browse_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/utils/location/age_safety_rules.dart';
import 'package:thestia/widgets/profile/profile_widgets.dart';
import 'package:thestia/widgets/settings/age_range_sliders.dart';

/// "Find your Spark" - STÖBERN NACH INTERESSENS-KATEGORIE.
///
/// BEFUND (09.11.2026, Betreiber): "dann entweder Zufallsvorstellung
/// oder Vorstellungen anderer nach Kategorien ansehen. Also Kategorien
/// sind die Interessens-Kategorien. Auf diesen neuen Teil mit den
/// Kategorien soll ein Bereich mit 18+ sein, wo von 18 bis 99+ alle
/// gesehen werden (Aber man kann nach Alter filtern mit Regler) und ein
/// 16-17 Bereich ohne Vorstellung mit Alter darüber. Wichtig ist,
/// dass diese Grenze wirklich klappt, wie auch überall anders auch,
/// damit die Kinder/Jugend geschützt sind. Natürlich da dann E2E
/// immer. Verschlüsselt auf Server speichern."
///
/// WAS HIER SICHTBAR IST UND WAS NICHT:
/// * Der **Text** der Vorstellung (der liegt in `profiles.intro_text`).
/// * Die **Interessen** der Person.
/// * NICHT die Aufnahme: das Audio ist optional und wird - wie bisher -
///   erst beim Funke freigegeben (match-media, serverseitig geprüft).
///   E2E bleibt also: verschlüsselt auf dem Server, entschlüsselt
///   erst auf dem Gerät.
///
/// DIE ALTERSSGRENZE: Die Grenzen kommen aus `AgeSafetyRules` (16/17
/// für Minderjährige, 18-99 für Erwachsene) - und der SERVER
/// begrenzt sie zusätzlich. Ein 16-Jähriger kann also weder durch
/// den Regler noch durch einen manipulierten Client einen Erwachsenen
/// sehen: die Kandidaten kommen aus `public_profiles`, und die Sicht
/// filtert über `profile_discovery_visible_full`
/// (Migration 203/204).
class FindYourMatchCategoryScreen extends ConsumerStatefulWidget {
  const FindYourMatchCategoryScreen({super.key});

  @override
  ConsumerState<FindYourMatchCategoryScreen> createState() =>
      _FindYourMatchCategoryScreenState();
}

class _FindYourMatchCategoryScreenState
    extends ConsumerState<FindYourMatchCategoryScreen> {
  /// Läuft ein Like? (Doppel-Tap-Schutz, Audit F2.)
  bool _liking = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(findYourMatchBrowseProvider.notifier).loadKategorien(),
    );
  }

  Future<void> _like(UserProfile profil) async {
    // SECURITY-AUDIT 08.12.2026 (F2): Doppel-Tap-Schutz wie im
    // Zufalls-Deck (find_your_match_screen) - jeder zweite Tap war ein
    // zweiter Like-Aufruf (verbrauchte das Limit, doppelte Meldung).
    if (_liking) return;
    setState(() => _liking = true);
    try {
      final ergebnis = await ref
          .read(findYourMatchBrowseProvider.notifier)
          .like(profil);
      if (!mounted) return;
      final text = !ergebnis.ok
          ? L10n.t(context, 'match.likeFailed')
          : ergebnis.isMatch
          ? L10n.tf(context, 'match.likeMutual', {'name': profil.name})
          : ergebnis.alreadyMatched
          ? L10n.tf(context, 'match.likeAlreadyMatched', {'name': profil.name})
          : ergebnis.matchEnded
          ? L10n.tf(context, 'match.likeMatchEnded', {'name': profil.name})
          : L10n.tf(context, 'match.liked', {'name': profil.name});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(text),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
        ),
      );
    } finally {
      if (mounted) setState(() => _liking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(findYourMatchBrowseProvider);
    final notifier = ref.read(findYourMatchBrowseProvider.notifier);
    final eigenesProfil = ref.watch(profileProvider);
    final blickAlter = eigenesProfil.age ?? 18;
    final eigeneInteressen = eigenesProfil.interests;
    final grenzeMin = AgeSafetyRules.minFilterAge(blickAlter);
    final grenzeMax = AgeSafetyRules.maxFilterAge(blickAlter);

    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t(context, 'fymb.title')),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: L10n.t(context, 'fymb.reload'),
            onPressed: state.laedt ? null : notifier.neuLaden,
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // --- Die Altersspanne des Browsers -------------------------
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: AgeRangeSliders(
                  minValue: state.alterMin.clamp(grenzeMin, grenzeMax),
                  maxValue: state.alterMax.clamp(grenzeMin, grenzeMax),
                  boundsMin: grenzeMin,
                  boundsMax: grenzeMax,
                  onChanged: (min, max) => notifier.setzeAltersspanne(min, max),
                  minLabelPrefix: L10n.t(context, 'profile.edit.minAgeLabel'),
                  maxLabelPrefix: L10n.t(context, 'profile.edit.maxAgeLabel'),
                  labelSuffix: L10n.t(context, 'common.years'),
                ),
              ),
            ),
          ),
          // --- Die Kategorien ---------------------------------------
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              L10n.t(context, 'fymb.categories'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          SizedBox(
            height: 52,
            // AUDIT-UX (14.12.2026): "zeigt doppelt an, dass es gerade
            // niemanden gibt. Eins ist schon direkt da und das andere
            // laedt." Die Leiste zeigte die Leer-Meldung SOFORT, waehrend
            // unten noch geladen wurde - zwei "niemand"-Meldungen
            // gleichzeitig. Jetzt: beim Laden bleibt die Leiste still
            // (die Meldung unten zeigt den Lade-Kreis), die
            // Leer-Meldung erscheint erst, wenn wirklich keine
            // Kategorien da sind.
            child: state.kategorien.isEmpty
                ? (state.laedt
                      ? const SizedBox.shrink()
                      : Center(
                          child: Text(
                            L10n.t(context, 'fymb.noCategories'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ))
                : ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      for (final k in state.kategorien)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            selected: state.kategorie == k.category,
                            label: Text('${k.category} (${k.count})'),
                            onSelected: state.laedt
                                ? null
                                : (_) => notifier.waehleKategorie(k.category),
                          ),
                        ),
                    ],
                  ),
          ),
          // --- Die Kandidaten ----------------------------------------
          Expanded(
            child: state.laedt
                ? const Center(child: CircularProgressIndicator())
                : state.kandidaten.isEmpty
                ? _EmptyHint(
                    kategorie: state.kategorie,
                    kategorien: state.kategorien,
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    itemCount: state.kandidaten.length,
                    itemBuilder: (context, i) {
                      final profil = state.kandidaten[i];
                      return _KandidatKarte(
                        profil: profil,
                        eigeneInteressen: eigeneInteressen,
                        onLike: () => _like(profil),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Der Leerzustand der Kategorie-Sicht: KEINE Sackgasse.
///
/// BEFUND (11.11.2026): Bei einer leeren Kategorie stand nur ein nackter
/// Text - der Nutzer stand da. Die App kennt aber die Zahl je Kategorie
/// (`get_find_match_categories`). Also sagt sie, wo es Menschen gibt.
///
/// Ist überhaupt niemand da, wird das ehrlich gesagt - mit dem Hinweis,
/// später wiederzukommen.
class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.kategorie, required this.kategorien});

  /// Die gewählte Kategorie (der Name im Text).
  final String? kategorie;

  /// Alle Kategorien mit ihren Zahlen.
  final List<CategoryCount> kategorien;

  @override
  Widget build(BuildContext context) {
    // Die Kategorien mit Menschen - die gewählte fällt weg.
    final mitMenschen =
        kategorien.where((k) => k.count > 0 && k.category != kategorie).toList()
          ..sort((a, b) => b.count.compareTo(a.count));
    final gezeigt = mitMenschen.take(3).toList();

    if (gezeigt.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            L10n.t(context, 'fymb.emptyNoOne'),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final liste = gezeigt.map((k) => '${k.category} (${k.count})').join(', ');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          L10n.tf(context, 'fymb.emptyOther', {
            'kategorie': kategorie ?? '',
            'liste': liste,
          }),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}

/// Eine Karte mit einem Kandidaten: Name, Alter, Vorstellungstext,
/// Interessen - und der Like-Knopf.
class _KandidatKarte extends StatelessWidget {
  const _KandidatKarte({
    required this.profil,
    required this.eigeneInteressen,
    required this.onLike,
  });

  final UserProfile profil;
  final List<String> eigeneInteressen;
  final VoidCallback onLike;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: scheme.primaryContainer,
                  child: const Icon(Icons.visibility_off, color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '${profil.name}'
                    '${profil.age != null ? ', ${profil.age}' : ''}',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                FilledButton.icon(
                  onPressed: onLike,
                  icon: const Icon(Icons.favorite, size: 18),
                  label: Text(L10n.t(context, 'fymb.like')),
                ),
              ],
            ),
            if (profil.introText.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                profil.introText.trim(),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
            if (profil.interests.isNotEmpty) ...[
              const SizedBox(height: 10),
              Builder(
                builder: (context) {
                  // Interessen-Abgleich: gemeinsame Interessen mit dem
                  // eigenen Profil hervorheben ("beide mögen Pop").
                  final gemeinsam = profil.interests
                      .where(eigeneInteressen.contains)
                      .toList();
                  final andere = profil.interests
                      .where((i) => !eigeneInteressen.contains(i))
                      .toList();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (gemeinsam.isNotEmpty) ...[
                        Row(
                          children: [
                            Icon(
                              Icons.favorite,
                              size: 16,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              L10n.t(context, 'profile.detail.commonWithYou'),
                              style: Theme.of(context).textTheme.labelLarge
                                  ?.copyWith(color: scheme.primary),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        InterestChips(interests: gemeinsam, highlighted: true),
                        const SizedBox(height: 12),
                      ],
                      if (andere.isNotEmpty) InterestChips(interests: andere),
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
