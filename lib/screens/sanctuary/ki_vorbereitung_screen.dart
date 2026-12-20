// Die Vorbereitung des KI-Gesprächs: Rolle, Modell und Laden - alles,
// was VOR dem Gespräch wichtig ist (Plan 0.11.0).
//
// NUTZERWUNSCH (18.12.2026): "Der eigentliche Chat mit der KI soll
// nicht auf dem selben Screen sein wie die Einstellungen mit der
// Rolle." Und: "Es soll kurz erläutert werden wofür die Rollen sind.
// Also jede einzeln wann man welche nimmt."
//
// DER WEG: Der Sanctuary hat deshalb seitdem DREI Stufen:
//
//   1. sanctuary_screen.dart     - die Verwaltung (Import, Katalog),
//   2. ki_vorbereitung_screen.dart - DIESE Datei: die Rolle mit ihrer
//      Erläuterung, die Modell-Auswahl, das Laden/Entladen,
//   3. ki_chat_screen.dart       - nur noch das Gespräch.
//
// Die Auswahl bleibt im bestehenden Provider-Zustand erhalten
// (sanctuaryInferenzProvider.rolleWaehlen und gewaehltesModellProvider) -
// wer also zurückgeht, findet seine Wahl wieder vor.
//
// STABILE ABMESSUNGEN (NUTZERBEFUND 18.12.2026, "Geruckel"): Die
// Auswahl-Elemente auf diesem Screen ändern beim Antippen NUR Farben -
// die Rollen sind feste Karten (siehe sanctuary_rollen.dart), die
// Modell-Chips tragen einen Häkchen-Slot mit fester Größe. Vorher
// wuchsen die Chips beim Auswählen um ihren Haken, und eine Reihe
// bricht in zwei Reihen um - genau das kurze Ruckeln beim Tippen.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/sanctuary/sanctuary_gespraeche_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/sanctuary/sanctuary_prompt.dart';
import 'package:thestia/widgets/common/buttons.dart';
import 'package:thestia/widgets/profile/ai_badge.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_behalten_wahl.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_hinweise.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_rollen.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_trotzdem_dialog.dart';

/// Der Vorbereitungs-Bildschirm des KI-Gesprächs.
class KiVorbereitungScreen extends ConsumerStatefulWidget {
  const KiVorbereitungScreen({super.key});

  @override
  ConsumerState<KiVorbereitungScreen> createState() =>
      _KiVorbereitungScreenState();
}

class _KiVorbereitungScreenState extends ConsumerState<KiVorbereitungScreen> {
  /// Der Inferenz-Notifier (für das Laden und das Aufräumen).
  late final SanctuaryInferenzNotifier _inferenz;

  /// Die gespeicherten Gespräche (die Wahl "behalten" hängt daran).
  late final SanctuaryGespraecheNotifier _gespraeche;

  /// Wird das nächste Gespräch auf dem Gerät behalten?
  ///
  /// NUTZERWUNSCH (19.12.2026): "das mit dem, dass das Gespräch auf dem
  /// Gerät bleibt, das soll bevor man auf 'Gespräch starten' drückt,
  /// einstellbar sein und dann halt auch individuell für den Chat."
  /// Die Wahl steht deshalb hier, VOR dem Start-Knopf, und wird beim
  /// Start an das jeweils gestartete Gespräch übergeben (siehe
  /// [_gespraechStarten]).
  bool _behalten = false;

  @override
  void initState() {
    super.initState();
    _inferenz = ref.read(sanctuaryInferenzProvider.notifier);
    _gespraeche = ref.read(sanctuaryGespraecheProvider.notifier);
    // DER ABGLEICH DES LADE-STATUSES: Das Modell kann schon aus einem
    // früheren Besuch im Speicher liegen (oder beim Verlassen
    // freigegeben worden sein) - die Anzeige folgt der Engine. ERST
    // nach dem Frame, weil initState mitten im Bauen läuft und ein
    // Zustands-Schreiben dort "markNeedsBuild during build" auslösen
    // würde.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _inferenz.statusAbgleichen();
    });
  }

  @override
  void dispose() {
    // AUDIT 4 (H1): ein geladenes Modell belegt 1-3 GB RAM. Wer den
    // ganzen Bereich verlässt, gibt es hier frei - OHNE
    // Zustands-Schreiben (beim Weggehen ist das Element schon
    // abgebaut, siehe [SanctuaryInferenzNotifier.modellFreigeben]).
    unawaited(_inferenz.modellFreigeben());
    super.dispose();
  }

  /// Lädt das gewählte Modell - ohne eine Reflexion zu starten.
  ///
  /// NUTZERWUNSCH (18.12.2026): "...damit man über Laden und Entladen
  /// Kontrolle hat." Das Laden dauert je nach Modell einige Sekunden -
  /// wer es vorab startet, wartet nicht mitten im Schreiben.
  ///
  /// [trotzdem] hebt die Sperre des Lade-Merkers einmalig auf (der
  /// Knopf "Trotzdem versuchen", siehe [_trotzdemVersuchen]).
  Future<void> _modellLaden({bool trotzdem = false}) async {
    final modell = _gewaehltesModell();
    if (modell == null) return;
    await ref
        .read(sanctuaryInferenzProvider.notifier)
        .modellLaden(
          pfad: modell.pfad,
          modellGroesse: modell.groesseBytes,
          trotzdem: trotzdem,
        );
  }

  /// Der Knopf "Trotzdem versuchen" - einmalig gegen die Sperre laden.
  ///
  /// DER WEG (20.12.2026, NUTZERBEFUND "wenn jetzt ein fix machst und
  /// es dann trotzdem nicht starten können weil das Zeug verweigert
  /// wurde"): Ohne diesen Knopf könnte der Nutzer einen GEFIXTEN
  /// Build nie testen, weil die Sperre des letzten Absturzes alles
  /// sperrt. Vorher fragt eine kurze Warnung nach - die App stürzt
  /// beim nächsten Mal möglicherweise wieder ab.
  Future<void> _trotzdemVersuchen() async {
    final modell = _gewaehltesModell();
    if (modell == null) return;
    // DER DIALOG LIEGT GEMEINSAM mit dem Chat
    // (widgets/sanctuary/sanctuary_trotzdem_dialog.dart) - beides
    // klingt gleich, weil beides dasselbe riskiert.
    if (!await zeigtTrotzdemBestaetigung(context)) return;
    if (!mounted) return;
    await _modellLaden(trotzdem: true);
  }

  /// Entlädt das Modell und gibt den Speicher frei.
  ///
  /// NUTZERWUNSCH (18.12.2026): "...damit man über Laden und Entladen
  /// Kontrolle hat." Während etwas läuft, ist der Knopf gesperrt - der
  /// Weg heißt "erst abbrechen, dann entladen".
  Future<void> _entladen() async {
    await ref.read(sanctuaryInferenzProvider.notifier).entladen();
  }

  /// Bricht eine noch laufende Reflexion ab (der Weg zum Entladen).
  void _abbrechen() {
    ref.read(sanctuaryInferenzProvider.notifier).abbrechen();
  }

  /// Startet das Gespräch: die Wahl "behalten" gilt für DIESES Gespräch.
  ///
  /// NUTZERWUNSCH (19.12.2026): "das soll bevor man auf 'Gespräch
  /// starten' drückt, einstellbar sein und dann halt auch individuell
  /// für den Chat." Der Stand wird deshalb hier übergeben - beim
  /// Verlassen des Chats entscheidet er, ob das Gespräch geschrieben
  /// wird (siehe SanctuaryGespraecheNotifier.gespraechBeenden).
  void _gespraechStarten() {
    _gespraeche.aufbewahrenWaehlen(_behalten);
    context.push(AppRoutes.kiChat);
  }

  /// Das Modell, mit dem reflektiert wird (das gewählte, sonst das
  /// erste) - mit dem Rückfall aus Audit 4 (H2).
  SanctuaryModell? _gewaehltesModell() {
    return sanctuaryModellFuer(
      ref.read(sanctuaryModelleProvider),
      ref.read(gewaehltesModellProvider),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inferenz = ref.watch(sanctuaryInferenzProvider);
    final modelle = ref.watch(sanctuaryModelleProvider);
    final gewaehlt = sanctuaryModellFuer(
      modelle,
      ref.watch(gewaehltesModellProvider),
    );

    // Die KI-Zusatzfunktionen (0.11.0): nur die Extras hängen an diesem
    // Regler - die Sicherheitsprüfungen der App laufen unabhängig davon.
    final kiExtras = ref.watch(settingsProvider).kiExtrasEnabled;

    // DIE STATUSZEILE: sie nennt nicht nur "geladen/entladen", sondern
    // auch, WELCHES Modell im Speicher liegt (NUTZERWUNSCH 18.12.2026:
    // "damit man über Laden und Entladen Kontrolle hat.").
    final geladenerName = inferenz.modellPfad?.split(RegExp(r'[/\\]')).last;
    final statusText = inferenz.modellGeladen
        ? L10n.tf(context, 'sanctuary.modellGeladen', {
            'modell': geladenerName ?? '',
          })
        : L10n.t(context, 'sanctuary.modellNichtGeladen');

    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t(context, 'sanctuary.vorbereitungTitel')),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SanctuaryPflichtbanner(),
          const SizedBox(height: 16),
          if (!kiExtras) ...[
            // Der Regler in den Einstellungen ist zu: nur die Extras
            // sind weg, das Pflichtbanner bleibt.
            const SanctuaryKiAusHinweis(),
          ] else ...[
            // DIE ROLLEN-AUSWAHL (NUTZERWUNSCH 18.12.2026): "Es soll
            // kurz erläutert werden wofür die Rollen sind. Also jede
            // einzeln wann man welche nimmt." Jede Rolle ist eine
            // feste Karte mit Name UND Erläuterung - die Wahl bleibt
            // während der Sitzung gewählt (sie liegt im
            // Provider-Zustand).
            Row(
              children: [
                Expanded(
                  child: Text(
                    L10n.t(context, 'sanctuary.rolleTitel'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const SizedBox(width: 8),
                // KENNZEICHNUNG (0.11.0): wer hier wählt, wählt den
                // System-Prompt einer KI.
                const AiBadge.localCompact(),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              L10n.t(context, 'sanctuary.rolleHinweis'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            for (final rolle in SanctuaryGespraechsrolle.values)
              SanctuaryRolleKarte(
                rolle: rolle,
                gewaehlt: inferenz.rolle == rolle,
                onTap: () => _inferenz.rolleWaehlen(rolle),
              ),
            const SizedBox(height: 16),
            // DIE MODELL-AUSWAHL (bis 18.12.2026 im Gespräch - jetzt
            // gehört sie zur Vorbereitung).
            if (modelle.isEmpty) ...[
              Text(
                L10n.t(context, 'sanctuary.keinModell'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ] else ...[
              Text(
                L10n.t(context, 'sanctuary.modellAuswahlTitel'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final modell in modelle)
                    _ModellChip(
                      modell: modell,
                      gewaehlt: gewaehlt?.pfad == modell.pfad,
                      onTap: () =>
                          ref.read(gewaehltesModellProvider.notifier).state =
                              modell,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                L10n.tf(context, 'sanctuary.modellGewaehlt', {
                  'modell': gewaehlt?.name ?? '',
                }),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 16),
            // DIE LADEN-/ENTLAGEN-KONTROLLE (NUTZERWUNSCH 18.12.2026):
            // "damit man über Laden und Entladen Kontrolle hat."
            Row(
              children: [
                Icon(
                  inferenz.modellGeladen ? Icons.memory : Icons.memory_outlined,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    statusText,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // DER LADE-UNFALL (19.12.2026, NUTZERBEFUND "Wenn ich das
            // KI Modell lade schließt sich die App"): Starb die App
            // beim letzten Ladeversuch, sagt das hier EINE Zeile.
            // GESPERRT (derselbe Build) bleibt der Knopf "Modell
            // laden" - der Weg heraus heißt "Trotzdem versuchen" (mit
            // kurzer Warnung) oder "Löschen" in der Modell-Liste.
            // NUR EIN HINWEIS (anderer Build, 20.12.2026): Nach einem
            // Update kann der Absturz gefixt sein - die Zeile warnt
            // dann einmalig, gesperrt wird aber nichts mehr.
            if (inferenz.ladeUnfallPfad != null) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      L10n.tf(
                        context,
                        inferenz.ladeUnfallGesperrt
                            ? 'sanctuary.ladeUnfall'
                            : 'sanctuary.ladeUnfallHinweis',
                        {
                          'modell': inferenz.ladeUnfallPfad!
                              .split(RegExp(r'[/\\]'))
                              .last,
                        },
                      ),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            if (!inferenz.modellGeladen) ...[
              SecondaryButton(
                label: L10n.t(context, 'sanctuary.modellLaden'),
                // Ohne gewähltes Modell und während etwas läuft gibt
                // es nichts zu laden. Und ein Modell, das die App
                // beim Laden getötet hat, wird nicht noch einmal
                // geladen (der Merker, siehe oben) - dafür gibt es
                // "Trotzdem versuchen".
                onPressed:
                    gewaehlt != null &&
                        !inferenz.laeuft &&
                        !inferenz.ladeUnfallFuer(gewaehlt.pfad)
                    ? _modellLaden
                    : null,
              ),
              if (gewaehlt != null &&
                  inferenz.ladeUnfallFuer(gewaehlt.pfad) &&
                  !inferenz.laeuft) ...[
                const SizedBox(height: 4),
                SecondaryButton(
                  label: L10n.t(context, 'sanctuary.trotzdemVersuchen'),
                  onPressed: _trotzdemVersuchen,
                ),
              ],
            ] else ...[
              SecondaryButton(
                label: L10n.t(context, 'sanctuary.modellEntladen'),
                // DER WEG: Während eine Reflexion läuft, ist das
                // Entladen gesperrt - erst abbrechen, dann entladen
                // (die Notifier-Seite fängt denselben Fall zusätzlich
                // ab, siehe SanctuaryInferenzNotifier.entladen).
                onPressed: inferenz.laeuft ? null : _entladen,
              ),
              if (inferenz.laeuft) ...[
                const SizedBox(height: 4),
                Text(
                  L10n.t(context, 'sanctuary.modellEntladenGesperrt'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 4),
                SecondaryButton(
                  label: L10n.t(context, 'sanctuary.abbrechen'),
                  onPressed: _abbrechen,
                ),
              ],
            ],
            if (inferenz.fehler != null) ...[
              const SizedBox(height: 8),
              Text(
                inferenz.fehler!,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 24),
            // DIE WAHL "BEHALTEN" (NUTZERWUNSCH 19.12.2026): "das mit
            // dem, dass das Gespräch auf dem Gerät bleibt, das soll
            // bevor man auf 'Gespräch starten' drückt, einstellbar sein
            // und dann halt auch individuell für den Chat." Der
            // Schalter steht deshalb hier, VOR dem Start-Knopf - die
            // Wahl gilt für das Gespräch, das gleich beginnt. Vorher
            // saß sie im leeren Gespräch über der Eingabe.
            SanctuaryBehaltenWahl(
              wert: _behalten,
              onGeaendert: (an) => setState(() => _behalten = an),
            ),
            const SizedBox(height: 16),
            // DER WEG IN DAS GESPRÄCH (NUTZERWUNSCH 18.12.2026): hier
            // wird gewählt und geladen - geschrieben wird auf dem
            // eigenen Bildschirm.
            PrimaryButton(
              label: L10n.t(context, 'sanctuary.gespraechStarten'),
              icon: const Icon(Icons.chat_bubble_outline),
              onPressed: _gespraechStarten,
            ),
            const SizedBox(height: 24),
          ],
        ],
      ),
    );
  }
}

/// Ein Modell als Chip mit FESTEM Häkchen-Slot.
///
/// STABILE ABMESSUNGEN (NUTZERBEFUND 18.12.2026, "Geruckel"): der
/// Häkchen-Platz ist immer da (18x18) - beim Auswählen füllt er sich,
/// die Breite des Chips bleibt aber dieselbe. Ein Haken, der beim
/// Tippen dazukäme, ließe den Wrap umbrechen (eine Reihe, zwei
/// Reihen, alles springt).
class _ModellChip extends StatelessWidget {
  const _ModellChip({
    required this.modell,
    required this.gewaehlt,
    required this.onTap,
  });

  final SanctuaryModell modell;
  final bool gewaehlt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: gewaehlt,
      button: true,
      label: modell.name,
      child: ExcludeSemantics(
        child: ChoiceChip(
          // Der feste Slot: immer 18x18, gefüllt oder leer.
          avatar: SizedBox(
            width: 18,
            height: 18,
            child: gewaehlt
                ? Icon(
                    Icons.check,
                    size: 18,
                    color: Theme.of(context).colorScheme.onSecondaryContainer,
                  )
                : null,
          ),
          showCheckmark: false,
          label: Text(modell.name),
          selected: gewaehlt,
          onSelected: (_) => onTap(),
        ),
      ),
    );
  }
}
