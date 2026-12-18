// Der KI-Reflexions-Chat des Sanctuary - ein eigener Bildschirm.
//
// NUTZERWUNSCH (18.12.2026): "Außerdem soll der KI-Chat ein eigenes
// Fenster/Screen sein." Und: "Baue jetzt aber noch ein Entladen-Button
// vom KI-Modell ein, damit man über Laden und Entladen Kontrolle hat."
//
// DER WEG: Der Chat war vorher ein Teil des Sanctuary-Bildschirms
// (zwischen Modell-Liste und Katalog). Er hat hier seinen eigenen
// Raum bekommen - das Textfeld, die Krisen-Erkennung, die Antwort und
// die neue Laden-/Entladen-Kontrolle des Modells. Was BLEIBT, ist die
// Schutzschicht unter dem Modell:
//
//   * das Pflichtbanner (KIs machen Fehler, das ersetzt keine Therapie),
//   * die Krisen-Erkennung läuft bei jedem Tastendruck UND auf der
//     Antwort des Modells (Plan 0.11.0: unter dem Modell, nicht nur am
//     Eingabefeld),
//   * der Knopf mit den Notfallkontakten bleibt in der Kopfzeile.
//
// DIE LADEN-/ENTLAGEN-KONTROLLE (NUTZERWUNSCH 18.12.2026): Eine
// Statuszeile sagt, was im Speicher liegt ("Modell: geladen
// (m.gguf)" / "Modell: entladen"), zwei Knöpfe laden und entladen.
// Während eine Reflexion läuft, ist das Entladen gesperrt (der Knopf
// ist ausgegraut, der Weg heißt: erst abbrechen, dann entladen).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/services/sanctuary/sanctuary_krise.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/widgets/common/buttons.dart';
import 'package:thestia/widgets/profile/ai_badge.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_hinweise.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_krise_banner.dart';

/// Der KI-Reflexions-Chat.
class KiChatScreen extends ConsumerStatefulWidget {
  const KiChatScreen({super.key});

  @override
  ConsumerState<KiChatScreen> createState() => _KiChatScreenState();
}

class _KiChatScreenState extends ConsumerState<KiChatScreen> {
  /// Der Text im Reflexionsfeld.
  final TextEditingController _feld = TextEditingController();

  /// Das Modell, mit dem reflektiert wird (null = das erste der Liste).
  ///
  /// DER WEG: Der Nutzer kann ein Modell antippen; sonst nimmt die App
  /// das erste importierte.
  SanctuaryModell? _gewaehltesModell;

  /// Der Inferenz-Notifier (für das Aufräumen beim Verlassen).
  late final SanctuaryInferenzNotifier _inferenz;

  @override
  void initState() {
    super.initState();
    // DIE PRÜFUNG LÄUFT BEI JEDEM TASTENDRUCK: Deshalb wird sie hier
    // angestoßen und nicht erst beim Senden - die Hilfe soll da sein,
    // solange jemand schreibt.
    _feld.addListener(_pruefe);
    // AUDIT 4 (H1): gemerkt für das Aufräumen beim Verlassen. ref.read
    // DARF im dispose nicht mehr benutzt werden (Riverpod 2.6: "Cannot
    // use ref after the widget was disposed") - der Notifier selbst
    // lebt im Container weiter und ist hier erreichbar.
    _inferenz = ref.read(sanctuaryInferenzProvider.notifier);
    // DER ABGLEICH DES LADE-STATUSES: Beim Verlassen gibt
    // modellFreigeben das Modell frei, schreibt aber bewusst nicht in
    // den Zustand (H1). Beim Wiederkommen holt dieser Abgleich die
    // Anzeige auf den Stand der Engine - ERST nach dem Frame, weil
    // initState mitten im Bauen läuft und ein Zustands-Schreiben dort
    // "markNeedsBuild during build" auslösen würde.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _inferenz.statusAbgleichen();
    });
  }

  @override
  void dispose() {
    _feld
      ..removeListener(_pruefe)
      ..dispose();
    // AUDIT 4 (H1): ein geladenes Modell belegt 1-3 GB RAM. Der
    // Bildschirm gibt ihn hier frei - OHNE Zustands-Schreiben: beim
    // Weggehen ist das Element schon abgebaut (siehe modellFreigeben).
    unawaited(_inferenz.modellFreigeben());
    super.dispose();
  }

  /// Prüft den Text und merkt sich das Ergebnis (in der Oberfläche).
  void _pruefe() {
    ref.read(sanctuaryKriseProvider.notifier).pruefe(_feld.text);
    // DER WEG: Der Knopf richtet sich danach, ob ein Text da ist
    // (ohne Text startet keine Reflexion). Ohne dieses setState bliebe
    // der Knopf stehen, bis sich etwas anderes änderte.
    if (mounted) setState(() {});
  }

  /// Das Modell, mit dem reflektiert wird (das erste, solange der
  /// Nutzer keines auswählt).
  ///
  /// AUDIT 4 (H2): eine Auswahl, die es nicht mehr gibt (gelöscht),
  /// wird ignoriert - sonst hieß es weiter "Für diese Reflexion: X"
  /// und der Start lief gegen eine gelöschte Datei.
  SanctuaryModell? _modellFuer(List<SanctuaryModell> modelle) {
    final gewaehlt = _gewaehltesModell;
    if (gewaehlt != null && modelle.any((m) => m.pfad == gewaehlt.pfad)) {
      return gewaehlt;
    }
    return modelle.isEmpty ? null : modelle.first;
  }

  /// Startet die Reflexion (das Modell antwortet).
  ///
  /// DER WEG: Das Modell muss schon importiert sein - die App lädt
  /// keines herunter. Fehlt es, sagt der Knopf das (er ist dann
  /// ausgegraut).
  Future<void> _starten() async {
    final modell = _modellFuer(ref.read(sanctuaryModelleProvider));
    if (modell == null) return;
    final notifier = ref.read(sanctuaryInferenzProvider.notifier);
    await notifier.starte(
      _feld.text,
      modellPfad: modell.pfad,
      modellGroesse: modell.groesseBytes,
    );
    // DIE ZWEITE PRÜFUNG: Die Antwort des Modells wird genauso
    // geprüft wie der Text des Menschen - die Erkennung liegt unter
    // dem Modell (Plan 0.11.0).
    if (!mounted) return;
    final antwort = ref.read(sanctuaryInferenzProvider).antwort;
    final krise = sanctuaryPruefeKrise(antwort);
    if (krise != null) {
      ref.read(sanctuaryKriseProvider.notifier).pruefe(antwort);
    }
  }

  /// Bricht die laufende Reflexion ab.
  void _abbrechen() {
    ref.read(sanctuaryInferenzProvider.notifier).abbrechen();
  }

  /// Verwirft die Antwort (der Weg zurück zum leeren Feld).
  ///
  /// DER WEG: Wie bisher gibt das Verwerfen auch das Modell frei -
  /// die Statuszeile sagt das jetzt sichtbar ("Modell: entladen").
  Future<void> _verwerfen() async {
    await ref.read(sanctuaryInferenzProvider.notifier).zuruecksetzen();
    if (mounted) {
      ref.read(sanctuaryKriseProvider.notifier).pruefe(_feld.text);
    }
  }

  /// Lädt das gewählte Modell - ohne eine Reflexion zu starten.
  ///
  /// NUTZERWUNSCH (18.12.2026): "...damit man über Laden und Entladen
  /// Kontrolle hat." Das Laden dauert je nach Modell einige Sekunden -
  /// wer es vorab startet, wartet nicht mitten im Schreiben.
  Future<void> _modellLaden() async {
    final modell = _modellFuer(ref.read(sanctuaryModelleProvider));
    if (modell == null) return;
    await ref
        .read(sanctuaryInferenzProvider.notifier)
        .modellLaden(pfad: modell.pfad, modellGroesse: modell.groesseBytes);
  }

  /// Entlädt das Modell und gibt den Speicher frei.
  ///
  /// NUTZERWUNSCH (18.12.2026): "...damit man über Laden und Entladen
  /// Kontrolle hat." Der Knopf ist während einer Reflexion gesperrt -
  /// der Weg heißt "erst abbrechen, dann entladen" (siehe
  /// [SanctuaryInferenzNotifier.entladen]).
  Future<void> _entladen() async {
    await ref.read(sanctuaryInferenzProvider.notifier).entladen();
  }

  /// Zeigt die Notfallkontakte (der Knopf in der Kopfzeile).
  void _zeigeHilfe(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => const _HilfeSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final krise = ref.watch(sanctuaryKriseProvider);
    final notifier = ref.read(sanctuaryKriseProvider.notifier);
    final modelle = ref.watch(sanctuaryModelleProvider);
    final inferenz = ref.watch(sanctuaryInferenzProvider);

    // Die KI-Zusatzfunktionen (0.11.0): nur die Extras hängen an diesem
    // Regler - die Sicherheitsprüfungen der App laufen unabhängig davon.
    final kiExtras = ref.watch(settingsProvider).kiExtrasEnabled;

    // Das gewählte Modell (das erste, solange der Nutzer keines
    // auswählt).
    final gewaehlt = _modellFuer(modelle);
    final kannStarten =
        gewaehlt != null && _feld.text.trim().isNotEmpty && !inferenz.laeuft;

    // DIE STATUSZEILE (NUTZERWUNSCH 18.12.2026): sie nennt nicht nur
    // "geladen/entladen", sondern auch, WELCHES Modell im Speicher
    // liegt - nach einem Wechsel der Auswahl ist sonst nicht klar,
    // wovon die Rede ist.
    final geladenerName = inferenz.modellPfad?.split(RegExp(r'[/\\]')).last;
    final statusText = inferenz.modellGeladen
        ? L10n.tf(context, 'sanctuary.modellGeladen', {
            'modell': geladenerName ?? '',
          })
        : L10n.t(context, 'sanctuary.modellNichtGeladen');

    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t(context, 'sanctuary.kiChatTitel')),
        actions: [
          // DER KNÖPF BLEIBT: Auch wenn der Hinweis weggetippt wurde,
          // ist die Hilfe einen Fingertipp entfernt.
          // NUTZERWUNSCH (14.12.2026): "komme ich nicht unbedingt
          // darauf, dass mir das Herz helfen kann" - ein nacktes
          // Herz-Symbol wird nicht als Hilfe gelesen. Jetzt mit
          // sichtbarem Text.
          if (krise == null)
            TextButton.icon(
              icon: const Icon(Icons.favorite_outline),
              label: Text(L10n.t(context, 'sanctuary.kriseHilfeKnopf')),
              onPressed: () => _zeigeHilfe(context),
            ),
        ],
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
            Row(
              children: [
                Expanded(
                  child: Text(
                    L10n.t(context, 'sanctuary.reflexionTitel'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const SizedBox(width: 8),
                // KENNZEICHNUNG (0.11.0): die Reflexion läuft über ein
                // lokales Modell - das steht sichtbar am Titel.
                const AiBadge.localCompact(),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              L10n.t(context, 'sanctuary.reflexionHinweis'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _feld,
              minLines: 3,
              maxLines: 8,
              textInputAction: TextInputAction.newline,
              // Datenschutz (06.12.2026): Der Sanctuary-Raum ist bewusst
              // ohne Speicher und ohne Konto. Auch die Tastatur darf hier
              // nichts lernen - sonst wäre die Eingabe das einzige Teil,
              // das Spuren hinterlässt.
              enableIMEPersonalizedLearning: false,
              enableSuggestions: false,
              autocorrect: false,
              decoration: InputDecoration(
                hintText: L10n.t(context, 'sanctuary.reflexionFeld'),
                border: const OutlineInputBorder(),
              ),
            ),
            if (krise != null) ...[
              const SizedBox(height: 16),
              SanctuaryKriseBanner(
                krise: krise,
                aufGedrueckt: notifier.verbergen,
              ),
            ],
            const SizedBox(height: 16),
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
              // DIE WAHL: ein Tipp auf ein Modell setzt es für die
              // nächste Reflexion - die Wahl ist sichtbar (die
              // "Für diese Reflexion:"-Zeile darunter).
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final modell in modelle)
                    ChoiceChip(
                      label: Text(modell.name),
                      selected: gewaehlt?.pfad == modell.pfad,
                      onSelected: (_) =>
                          setState(() => _gewaehltesModell = modell),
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
            if (!inferenz.modellGeladen)
              SecondaryButton(
                label: L10n.t(context, 'sanctuary.modellLaden'),
                // Ohne gewähltes Modell und während etwas läuft gibt es
                // nichts zu laden.
                onPressed: gewaehlt != null && !inferenz.laeuft
                    ? _modellLaden
                    : null,
              )
            else ...[
              SecondaryButton(
                label: L10n.t(context, 'sanctuary.modellEntladen'),
                // DER WEG: Während eine Reflexion läuft, ist das
                // Entladen gesperrt - erst abbrechen, dann entladen.
                // Ein Entladen unter einer laufenden nativen Erzeugung
                // würde llama.cpp in freigegebenen Speicher schreiben
                // lassen; die Notifier-Seite fängt denselben Fall
                // zusätzlich ab (SanctuaryInferenzNotifier.entladen).
                onPressed: inferenz.laeuft ? null : _entladen,
              ),
              if (inferenz.laeuft) ...[
                const SizedBox(height: 4),
                Text(
                  L10n.t(context, 'sanctuary.modellEntladenGesperrt'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: PrimaryButton(
                    label: L10n.t(context, 'sanctuary.starten'),
                    icon: const Icon(Icons.play_arrow),
                    loading: inferenz.laeuft,
                    onPressed: kannStarten ? _starten : null,
                  ),
                ),
                if (inferenz.laeuft) ...[
                  const SizedBox(width: 8),
                  SecondaryButton(
                    label: L10n.t(context, 'sanctuary.abbrechen'),
                    onPressed: _abbrechen,
                  ),
                ],
              ],
            ),
            if (inferenz.fehler != null) ...[
              const SizedBox(height: 12),
              Text(
                inferenz.fehler!,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (inferenz.antwort.isNotEmpty) ...[
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        L10n.t(context, 'sanctuary.antwort'),
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      Text(inferenz.antwort),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _verwerfen,
                          child: Text(L10n.t(context, 'sanctuary.verwerfen')),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 24),
          ],
        ],
      ),
    );
  }
}

/// Das Blatt mit den Notfallkontakten (der Knopf in der Kopfzeile).
class _HilfeSheet extends StatelessWidget {
  const _HilfeSheet();

  @override
  Widget build(BuildContext context) {
    const krise = SanctuaryKrise(stufe: KriseStufe.hoch, treffer: 'manuell');
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: SanctuaryKriseBanner(
          krise: krise,
          zeigeHinweis: false,
          aufGedrueckt: () => Navigator.of(context).maybePop(),
        ),
      ),
    );
  }
}
