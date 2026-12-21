// Die Auswahl aus der Kopfzeile des Reflexions-Chats: Modell und Rolle
// (NUTZERWUNSCH 20.12.2026).
//
// DER NUTZERWUNSCH: "Kopfzeile: nicht mehr 'Reflexions-Chat + Rolle'
// starr, sondern zeigt DAS GEWÄHLTE MODELL UND DIE ROLLE, und sie ist
// ANTIIPPBAR -> öffnet eine Auswahl (Modell wechseln: alle importierten
// Modelle; Rolle wechseln: die drei Rollen 'Unterhalten/Unterstützung/
// Nachdenken' mit ihren Erläuterungen)." Und: "'Entladen' kommt in die
// Modell-Auswahl der Kopfzeile" - die alte Statuszeile "Modell:
// geladen/entladen" kann weg, die Information steckt hier.
//
// MODELLWECHSEL IM GESPRÄCH (NUTZERWUNSCH 20.12.2026): "jederzeit
// möglich, wenn die KI gerade NICHT schreibt … Während eines laufenden
// Beitrags gesperrt (mit klarem Hinweis)." Die Modell-Zeilen sind
// während eines Laufs ausgegraut, und eine ruhige Zeile sagt warum.
// Die Rollen sind IMMER wählbar - sie wirken auf den nächsten Lauf.
//
// STABILE ABMESSUNGEN: Die Modell-Zeilen haben einen festen
// Häkchen-Slot (wie die Rollen-Karten) - beim Auswählen ändert sich nur
// die Farbe, nichts springt (siehe layout_stabilitaet_test).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/services/sanctuary/sanctuary_lade_merker.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/sanctuary/sanctuary_prompt.dart';
import 'package:thestia/widgets/common/buttons.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_rollen.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_umbenennen.dart';

/// Der Inhalt des Auswahl-Blatts (Modell und Rolle).
///
/// DER WEG: Ein eigenes Widget (kein Dialog-Wirrwarr) - die Kopfzeile
/// legt es als Blatt vor, und die Tests pumpen es direkt.
class SanctuaryAuswahlSheet extends ConsumerWidget {
  const SanctuaryAuswahlSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final thema = Theme.of(context);
    final modelle = ref.watch(sanctuaryModelleProvider);
    final inferenz = ref.watch(sanctuaryInferenzProvider);
    final gewaehlt = sanctuaryModellFuer(
      modelle,
      ref.watch(gewaehltesModellProvider),
    );
    // MODELLWECHSEL GESPERRT? (NUTZERWUNSCH 20.12.2026): "Während eines
    // laufenden Beitrags gesperrt (mit klarem Hinweis)."
    final wechselGesperrt = inferenz.laeuft;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              L10n.t(context, 'sanctuary.auswahlTitel'),
              style: thema.textTheme.titleMedium,
            ),
            const SizedBox(height: 16),
            // DER MODELL-TEIL.
            Text(
              L10n.t(context, 'sanctuary.modellAuswahlTitel'),
              style: thema.textTheme.titleSmall?.copyWith(
                color: thema.colorScheme.primary,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            if (modelle.isEmpty)
              Text(
                L10n.t(context, 'sanctuary.keinModell'),
                style: thema.textTheme.bodySmall,
              )
            else
              for (final modell in modelle)
                _ModellZeile(
                  modell: modell,
                  gewaehlt: gewaehlt?.pfad == modell.pfad,
                  geladen:
                      inferenz.modellPfad != null &&
                      SanctuaryLadeMerker.gleicherPfad(
                        inferenz.modellPfad!,
                        modell.pfad,
                      ),
                  gesperrt: wechselGesperrt,
                  onTap: () =>
                      ref.read(gewaehltesModellProvider.notifier).state =
                          modell,
                  // MODELL UMBENENNEN (NUTZERWUNSCH 21.12.2026): das
                  // Stift-Symbol an der Zeile öffnet den Dialog, der
                  // eigene Name bleibt pro Modell/Datei gespeichert.
                  // Der Notifier wird VOR dem Warten geholt (nach dem
                  // Warten darf das Element schon weg sein).
                  onUmbenennen: () async {
                    final merker = ref.read(sanctuaryModelleProvider.notifier);
                    final name = await zeigeUmbenennenDialog(context, modell);
                    if (name == null) return;
                    await merker.umbenennen(modell, name);
                  },
                ),
            if (wechselGesperrt) ...[
              const SizedBox(height: 4),
              Text(
                L10n.t(context, 'sanctuary.modellWechselGesperrt'),
                style: thema.textTheme.bodySmall?.copyWith(
                  color: thema.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 8),
            // ENTLADEN HIER (NUTZERWUNSCH 20.12.2026): "die Statuszeile
            // 'Modell: geladen/entladen' kann der neuen Kopfzeile weichen
            // … 'Entladen' kommt in die Modell-Auswahl der Kopfzeile".
            if (inferenz.modellGeladen) ...[
              SecondaryButton(
                label: L10n.t(context, 'sanctuary.modellEntladen'),
                // DER WEG: Während etwas läuft, ist das Entladen
                // gesperrt - erst abbrechen, dann entladen (der Hinweis
                // darunter sagt genau das).
                onPressed: inferenz.laeuft
                    ? null
                    : () async {
                        await ref
                            .read(sanctuaryInferenzProvider.notifier)
                            .entladen();
                      },
              ),
              if (inferenz.laeuft) ...[
                const SizedBox(height: 4),
                Text(
                  L10n.t(context, 'sanctuary.modellEntladenGesperrt'),
                  style: thema.textTheme.bodySmall?.copyWith(
                    color: thema.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
            // AUTO-ENTLADEN (NUTZERWUNSCH 21.12.2026, Punkt H): "KI wird
            // beim Verlassen des Chats automatisch entladen -
            // bestätigen/dokumentieren, das wäre auch gut zu wissen".
            // BESTÄTIGT: ki_chat_screen.dispose() ruft modellFreigeben()
            // -> engine.aufraeumen() -> Modell verlässt den Speicher.
            // Hier steht es dem Nutzer.
            const SizedBox(height: 4),
            Text(
              L10n.t(context, 'sanctuary.autoEntladenHinweis'),
              style: thema.textTheme.bodySmall?.copyWith(
                color: thema.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            // DER ROLLEN-TEIL (NUTZERWUNSCH 20.12.2026): die drei
            // Rollen wandern mit ihren Erläuterungen hierher.
            Text(
              L10n.t(context, 'sanctuary.rolleTitel'),
              style: thema.textTheme.titleSmall?.copyWith(
                color: thema.colorScheme.primary,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              L10n.t(context, 'sanctuary.rolleHinweis'),
              style: thema.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            for (final rolle in SanctuaryGespraechsrolle.values)
              SanctuaryRolleKarte(
                rolle: rolle,
                gewaehlt: inferenz.rolle == rolle,
                onTap: () => ref
                    .read(sanctuaryInferenzProvider.notifier)
                    .rolleWaehlen(rolle),
              ),
          ],
        ),
      ),
    );
  }
}

/// Eine Modell-Zeile mit FESTEM Häkchen-Slot (kein Springen).
class _ModellZeile extends StatelessWidget {
  const _ModellZeile({
    required this.modell,
    required this.gewaehlt,
    required this.geladen,
    required this.gesperrt,
    required this.onTap,
    required this.onUmbenennen,
  });

  final SanctuaryModell modell;
  final bool gewaehlt;
  final bool geladen;

  /// Ist der Wechsel gesperrt (die KI schreibt gerade)?
  final bool gesperrt;
  final VoidCallback onTap;

  /// Öffnet den Eingabe-Dialog zum Umbenennen (NUTZERWUNSCH
  /// 21.12.2026: "kleines STIFT-SYMBOL in der Modelauswahl").
  final VoidCallback onUmbenennen;

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    final scheme = thema.colorScheme;
    // DER DATEINAME BLEIBT SICHTBAR (NUTZERWUNSCH 21.12.2026): als
    // kleine Zusatzzeile unter dem Anzeige-Namen - "Hilfe beim
    // Wiedererkennen" (und nur, wenn er überhaupt abweicht).
    final zeigtDateiname = modell.anzeigeName != modell.name;
    return Semantics(
      selected: gewaehlt,
      button: !gesperrt,
      label:
          '${modell.anzeigeName}. ${geladen ? L10n.t(context, 'sanctuary.geladenKurz') : ''}',
      child: ExcludeSemantics(
        child: Card(
          // STABIL: der Rahmen ist in BEIDEN Zuständen gleich dick -
          // beim Auswählen ändert sich nur die Farbe.
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: gewaehlt ? scheme.primary : scheme.outlineVariant,
              width: 2,
            ),
          ),
          color: gewaehlt
              ? scheme.secondaryContainer
              : scheme.surfaceContainerLow,
          margin: const EdgeInsets.only(bottom: 8),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: gesperrt ? null : onTap,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  // DER FESTE HÄKCHEN-SLOT: immer 24x24 - ob befüllt
                  // oder nicht, die Zeile springt nicht.
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: gewaehlt
                        ? Icon(
                            Icons.check_circle,
                            size: 24,
                            color: scheme.primary,
                          )
                        : Icon(
                            Icons.circle_outlined,
                            size: 24,
                            color: scheme.outline,
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          modell.anzeigeName,
                          style: thema.textTheme.titleSmall,
                        ),
                        if (zeigtDateiname)
                          Text(
                            L10n.tf(context, 'sanctuary.dateinameZeile', {
                              'datei': modell.name,
                            }),
                            style: thema.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        if (geladen)
                          Text(
                            L10n.t(context, 'sanctuary.geladenKurz'),
                            style: thema.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  // DAS STIFT-SYMBOL (NUTZERWUNSCH 21.12.2026):
                  // "Tippen öffnen Eingabe-Dialog". Immer sichtbar -
                  // wer nichts umbenennt, lässt den Namen einfach
                  // stehen.
                  Semantics(
                    container: true,
                    button: true,
                    label: L10n.t(context, 'sanctuary.umbenennen'),
                    child: ExcludeSemantics(
                      child: IconButton(
                        icon: const Icon(Icons.edit_outlined, size: 20),
                        visualDensity: VisualDensity.compact,
                        tooltip: L10n.t(context, 'sanctuary.umbenennen'),
                        onPressed: onUmbenennen,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
