// "Deine Gespräche": die gespeicherten KI-Gespräche des Sanctuary auf
// einem EIGENEN Bildschirm (NUTZERWUNSCH 19.12.2026).
//
// DER NUTZERWUNSCH: "wenn ich jetzt mehrere hätte, dann würde damit ja
// der ganze Screen vollgemüllt werden. Es wäre gut, wenn da immer ein
// Datum dann dran steht und das nochmal unter einem extra
// Menü/Schrägstrich Screen halt ist."
//
// DER WEG: Die Liste wohnt deshalb nicht mehr im Sanctuary
// (sanctuary_screen.dart) - sie hat ihren eigenen Bildschirm
// (Route '/sanctuary/gespraeche'), erreichbar über den Knopf "Deine
// Gespräche". Jeder Eintrag zeigt TITEL und DATUM deutlich (das Datum
// ist eine eigene Zeile mit Benennung, damit Screenreader "Zuletzt
// geschrieben: 19.12.2026" und nicht eine nackte Zahl vorlesen).
// Tippen öffnet den Chat mit seinem Verlauf, je Eintrag gibt es einen
// Löschen-Knopf und unten einen zum Löschen aller Gespräche.
//
// Die Daten selbst liegen wie bisher verschlüsselt im Gerät
// (sanctuary_gespraeche_provider.dart).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/sanctuary/sanctuary_gespraeche_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/widgets/common/buttons.dart';

/// Die Liste der gespeicherten Gespräche.
class SanctuaryGespraecheScreen extends ConsumerWidget {
  const SanctuaryGespraecheScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gespraeche = ref.watch(sanctuaryGespraecheProvider);
    return Scaffold(
      appBar: AppBar(title: Text(L10n.t(context, 'sanctuary.gespraecheTitel'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            L10n.t(context, 'sanctuary.gespraecheHinweis'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          if (gespraeche.isEmpty)
            Text(
              L10n.t(context, 'sanctuary.gespraecheLeer'),
              style: Theme.of(context).textTheme.bodySmall,
            )
          else ...[
            for (final gespraech in gespraeche)
              _GespraechKarte(gespraech: gespraech),
            const SizedBox(height: 8),
            // ALLE AUF EINMAL (NUTZERWUNSCH 19.12.2026): "Löschen:
            // einzeln + 'alle löschen'". Weil das mehrere Gespräche auf
            // einmal trifft, fragt dieser Weg NACH - der Einzelknopf
            // am Eintrag löscht sofort.
            SecondaryButton(
              label: L10n.t(context, 'sanctuary.gespraecheAlleLoeschen'),
              onPressed: () => _alleLoeschen(context, ref),
            ),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  /// Fragt nach und löscht dann alle Gespräche.
  Future<void> _alleLoeschen(BuildContext context, WidgetRef ref) async {
    final ja = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(L10n.t(context, 'sanctuary.gespraecheAlleFrage')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(L10n.t(context, 'sanctuary.abbrechen')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(L10n.t(context, 'sanctuary.gespraecheAlleJa')),
          ),
        ],
      ),
    );
    if (ja != true) return;
    await ref.read(sanctuaryGespraecheProvider.notifier).alleLoeschen();
  }
}

/// Ein Gespräch als Karte: Titel, DATUM und die Wege (öffnen, löschen).
///
/// NUTZERWUNSCH (19.12.2026): "Es wäre gut, wenn da immer ein Datum
/// dann dran steht." Das Datum ist deshalb keine Fußnote, sondern eine
/// eigene Zeile mit sprechender Benennung.
class _GespraechKarte extends ConsumerWidget {
  const _GespraechKarte({required this.gespraech});

  final SanctuaryGespraech gespraech;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final titel = gespraech.titel.isEmpty
        ? L10n.t(context, 'sanctuary.gespraechOhneTitel')
        : gespraech.titel;
    final datum = DateFormat('dd.MM.yyyy')
        .format(gespraech.geaendertAm.toLocal());
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () =>
            context.push('${AppRoutes.kiChat}?gespraech=${gespraech.id}'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.forum_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(titel, style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text(
                      L10n.tf(context, 'sanctuary.gespraecheDatum', {
                        'date': datum,
                      }),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: L10n.t(context, 'sanctuary.gespraechLoeschen'),
                onPressed: () => ref
                    .read(sanctuaryGespraecheProvider.notifier)
                    .loeschen(gespraech.id),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
