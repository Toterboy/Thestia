// Der Sanctuary: der stille Raum für Reflexion (Plan 0.11.0).
//
// DER WEG: Der Sanctuary läuft vollständig auf dem Gerät. Es gibt hier
// keinen Server, kein Konto, keine Übertragung - was geschrieben wird,
// bleibt im Speicher des Geräts.
//
// NUTZERWUNSCH (20.12.2026, REDESIGN): "Das Design des Sanctuary-
// Bereichs müssen wir überarbeiten. Die Idee ist gut, aber es muss
// einfacher werden für Leute, die nicht im Thema sind." Seitdem ist
// dieser Einstieg übersichtlich und ruhig:
//
//   * GRUPPE "Gespräch": der Weg in den Reflexions-Chat (der
//     Vorbereitungs-Bildschirm ENTFÄLLT - alles steckt im Chat) und
//     "Deine Gespräche".
//   * GRUPPE "Deine Modelle": die importierten Modelle und der Import.
//     Solange KEIN Modell importiert ist, stehen hier direkt die
//     VORSCHLÄGE (prominent, zum Entdecken) mit dem klaren Weg
//     "Gefällt mir -> herunterladen -> importieren" (ein Ziel, wenige
//     Schritte).
//   * Die Vorschläge selbst haben einen EIGENEN, ruhigen Screen
//     (vorschlaege_screen.dart) - erreichbar aus "Deine Modelle".
//
// Die Modell-Karten nennen nur Name, Kurzbeschreibung, Herkunft, Größe
// MIT Quantisierung und die Lizenz - warm und ohne Technik-Kauderwelsch
// (NUTZERWUNSCH 19.12./20.12.2026).
//
// NUTZERWUNSCH (19.12.2026, Gespräche): "Wo man dann unter 'Chats' die
// Chats sehen kann." Die Liste "Deine Gespräche" hat ihren EIGENEN
// Bildschirm (gespraeche_screen.dart) - hier steht nur der Knopf
// dorthin.
export 'package:thestia/widgets/sanctuary/sanctuary_import.dart'
    show SanctuaryDateiWaehler, standardDateiWaehler;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/sanctuary/sanctuary_empfehlung.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/widgets/common/buttons.dart';
import 'package:thestia/widgets/profile/ai_badge.dart';
import 'package:thestia/widgets/sanctuary/llama_version_fusszeile.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_hinweise.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_import.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_vorschlag_karte.dart';

/// Der Screen des Sanctuary (Modell-Verwaltung und Vorschläge).
class SanctuaryScreen extends ConsumerStatefulWidget {
  const SanctuaryScreen({this.dateiWaehler, super.key});

  /// Die Dateiauswahl (im Test eine nachgebaute).
  final SanctuaryDateiWaehler? dateiWaehler;

  @override
  ConsumerState<SanctuaryScreen> createState() => _SanctuaryScreenState();
}

class _SanctuaryScreenState extends ConsumerState<SanctuaryScreen> {
  /// Läuft der Import gerade?
  bool _importiert = false;

  /// Importiert eine Datei (die der Nutzer selbst ausgewählt hat).
  ///
  /// NUTZERBEFUND (18.12.2026): "Beim KI Modell import passiert nichts.
  /// Es kommt auch keine Bestätigung oder so." Der Weg liegt gemeinsam
  /// mit dem Vorschläge-Screen in sanctuary_import.dart - JEDER Import
  /// endet sichtbar: der Erfolg, der bekannte Fehler mit seinem Grund
  /// und der unerwartete Fehler mit dem Grund aus der Ausnahme (M4:
  /// der wahre Grund bleibt gemeldet).
  Future<void> _importieren() async {
    if (_importiert) return;
    setState(() => _importiert = true);
    try {
      final meldung = await sanctuaryImportiereModell(
        ref,
        dateiWaehler: widget.dateiWaehler,
      );
      if (meldung == null || !mounted) return;
      sanctuaryMeldungZeigen(context, meldung.text(context));
    } finally {
      if (mounted) setState(() => _importiert = false);
    }
  }

  /// Löscht ein Modell.
  ///
  /// DER WEG: Die Auswahl im Reflexions-Chat prüft selbst, ob ihr
  /// Modell noch existiert (Audit 4, H2) - hier muss deshalb nur die
  /// Datei weg.
  Future<void> _loeschen(SanctuaryModell modell) async {
    await ref.read(sanctuaryModelleProvider.notifier).loeschen(modell.pfad);
  }

  @override
  Widget build(BuildContext context) {
    final modelle = ref.watch(sanctuaryModelleProvider);

    // Die KI-Zusatzfunktionen (0.11.0): nur die Extras hängen an diesem
    // Regler - die Sicherheitsprüfungen der App laufen unabhängig davon.
    final kiExtras = ref.watch(settingsProvider).kiExtrasEnabled;

    return Scaffold(
      appBar: AppBar(title: Text(L10n.t(context, 'sanctuary.title'))),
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
            // GRUPPE 1: GESPRÄCH. Der Weg ins Gespräch geht direkt in
            // den Chat - der Vorbereitungs-Bildschirm (Rolle, Modell,
            // Laden) ENTFÄLLT (NUTZERWUNSCH 20.12.2026): alles steckt
            // im Chat selbst (Kopfzeile mit Auswahl, Auto-Laden).
            _Gruppe(
              titel: L10n.t(context, 'sanctuary.gruppeGespraech'),
              children: [
                PrimaryButton(
                  label: L10n.t(context, 'sanctuary.kiChatOeffnen'),
                  icon: const Icon(Icons.chat_bubble_outline),
                  onPressed: () => context.push(AppRoutes.kiChat),
                ),
                const SizedBox(height: 8),
                // DEINE GESPRÄCHE (NUTZERWUNSCH 19.12.2026): die Liste
                // wohnt auf ihrem eigenen Bildschirm.
                SecondaryButton(
                  label: L10n.t(context, 'sanctuary.gespraecheTitel'),
                  onPressed: () => context.push(AppRoutes.sanctuaryGespraeche),
                ),
              ],
            ),
            const SizedBox(height: 24),
            // GRUPPE 2: DEINE MODELLE.
            _Gruppe(
              titel: L10n.t(context, 'sanctuary.modelleTitel'),
              trailing: const AiBadge.localCompact(),
              children: [
                if (modelle.isEmpty) ...[
                  // DIE VORSCHLÄGE DIREKT HIER (NUTZERWUNSCH 20.12.2026):
                  // "solange KEIN Modell importiert ist, erscheinen die
                  // VORSCHLÄGE direkt dort (prominent, zum Entdecken) -
                  // mit einem klaren Weg 'Gefällt mir -> herunterladen ->
                  // importieren'." Hier steht deshalb keine leere Liste,
                  // sondern der Anfang des Wegs: die zwei leichtesten
                  // Vorschläge als Karten mit ihren drei Schritten.
                  Text(
                    L10n.t(context, 'sanctuary.modelleLeer'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  for (final empfehlung in SanctuaryKatalog.stufe1)
                    SanctuaryVorschlagKarte(
                      empfehlung: empfehlung,
                      onImport: _importieren,
                    ),
                  const SizedBox(height: 4),
                  SecondaryButton(
                    label: L10n.t(context, 'sanctuary.vorschlaegeOeffnen'),
                    onPressed: () =>
                        context.push(AppRoutes.sanctuaryVorschlaege),
                  ),
                ] else ...[
                  for (final modell in modelle)
                    _ModellKarte(modell: modell, loeschen: _loeschen),
                  const SizedBox(height: 12),
                  PrimaryButton(
                    label: L10n.t(context, 'sanctuary.modellImportieren'),
                    icon: const Icon(Icons.file_download_outlined),
                    loading: _importiert,
                    onPressed: _importieren,
                  ),
                  const SizedBox(height: 8),
                  SecondaryButton(
                    label: L10n.t(context, 'sanctuary.vorschlaegeOeffnen'),
                    onPressed: () =>
                        context.push(AppRoutes.sanctuaryVorschlaege),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  L10n.t(context, 'sanctuary.modellImportHinweis'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                // DER ALLGEMEINE HINWEIS (NUTZERWUNSCH 21.12.2026,
                // I.4): "DIE AUSSAGE GILT FÜR ALLE Modelle (auch Gemma
                // ist ungeprüft!)" - der Haftungssatz steht jetzt ein
                // Mal über dem ganzen Bereich und nicht mehr auf der
                // Einzelkarte fremder Modelle.
                const SanctuaryVorschlaegeHinweis(),
              ],
            ),
            const SizedBox(height: 24),
            // AUDIT 4 (M7): dieser Hinweis ("Die Antworten kommen,
            // sobald auf diesem Gerät ein Modell läuft") gilt nur,
            // solange kein Modell da ist.
            if (modelle.isEmpty)
              Text(
                L10n.t(context, 'sanctuary.inferenzOffen'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 24),
          ],
          // NUTZERWUNSCH (19.12.2026): "unauffällig die aktuelle
          // Versionsnummer einbauen" - die graue Fußzeile mit der
          // eingebauten llama.cpp-Version, ganz unten unter den Karten.
          const LlamaVersionFusszeile(),
        ],
      ),
    );
  }
}

/// Eine Gruppe: eine Überschrift über einer runden Karte.
///
/// NUTZERWUNSCH (19.12.2026): "Die Seite ist überladen, sieht nicht so
// ansprechend/verständlich aus wie der Rest der App." - "runde Karten
/// wie in den Einstellungen, klare Abstände, Gruppierungen."
class _Gruppe extends StatelessWidget {
  const _Gruppe({required this.titel, required this.children, this.trailing});

  /// Die Überschrift der Gruppe.
  final String titel;

  /// Der Inhalt der Karte.
  final List<Widget> children;

  /// Kleiner Zusatz rechts neben der Überschrift (z. B. die
  /// KI-Kennzeichnung).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                titel,
                style: thema.textTheme.titleSmall?.copyWith(
                  color: thema.colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          ],
        ),
        const SizedBox(height: 8),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      ],
    );
  }
}

/// Eine Karte für ein importiertes Modell.
class _ModellKarte extends StatelessWidget {
  const _ModellKarte({required this.modell, required this.loeschen});

  final SanctuaryModell modell;
  final Future<void> Function(SanctuaryModell) loeschen;

  @override
  Widget build(BuildContext context) {
    final empfehlung = SanctuaryKatalog.passendZu(modell.name);
    final thema = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: const Icon(Icons.memory),
        title: Text(modell.anzeigeName),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              L10n.tf(context, 'sanctuary.modellGroesse', {
                'mb': '${modell.groesseMb}',
              }),
            ),
            // DER HINWEIS: Ein fremdes Modell wird eingeordnet - mehr
            // nicht. Die AUSSAGE ZUR PRÜFUNG GILT FÜR ALLE MODELLE
            // (NUTZERWUNSCH 21.12.2026, I.4: "auch Gemma ist ungeprüft!")
            // und steht deshalb als allgemeiner Hinweis über dem
            // Bereich (SanctuaryVorschlaegeHinweis), nicht mehr hier.
            if (empfehlung == null)
              Text(
                L10n.t(context, 'sanctuary.modellFremdEinordnung'),
                style: thema.textTheme.bodySmall?.copyWith(
                  color: thema.colorScheme.error,
                ),
              )
            else
              Text(
                L10n.tf(context, 'sanctuary.modellEmpfehlung', {
                  'modell': empfehlung.name,
                }),
                style: thema.textTheme.bodySmall,
              ),
          ],
        ),
        trailing: IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: L10n.t(context, 'sanctuary.modellLoeschen'),
          onPressed: () => loeschen(modell),
        ),
        isThreeLine: true,
      ),
    );
  }
}
