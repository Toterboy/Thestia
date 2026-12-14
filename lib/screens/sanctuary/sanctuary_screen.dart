// Der Sanctuary: der stille Raum für Reflexion (Plan 0.11.0).
//
// DER WEG: Der Sanctuary läuft vollständig auf dem Gerät. Es gibt hier
// keinen Server, kein Konto, keine Übertragung - was geschrieben wird,
// bleibt im Speicher des Geräts.
//
// WAS AUF DIESEM SCREEN IST (28.11.2026):
//   * das Pflichtbanner (KIs machen Fehler, das ersetzt keine Therapie),
//   * das Reflexionsfeld mit der Krisen-Erkennung,
//   * die importierten Modelle und der Import-Knopf,
//   * der Katalog der empfohlenen Modelle (die App lädt nichts selbst).
//
// STAND (0.11.0): die Inferenz läuft - llama.cpp über den lokalen
// Fork (third_party/llama_flutter_android), geladen wird nur, was der
// Nutzer selbst importiert hat. Der Rest des Screens bleibt wie er ist.
import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/sanctuary/sanctuary_empfehlung.dart';
import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/services/sanctuary/sanctuary_krise.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/widgets/common/buttons.dart';
import 'package:thestia/widgets/profile/ai_badge.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_krise_banner.dart';

/// Die Dateiauswahl für den Import.
///
/// DER WEG: Der Weg ist eine eigene Funktion, damit der Test sie
/// ersetzen kann (die echte Auswahl braucht das Betriebssystem). Der
/// Import selbst bleibt derselbe.
typedef SanctuaryDateiWaehler = Future<String?> Function();

/// Die Standard-Auswahl: die Datei-Auswahl des Geräts.
///
/// DER WEG: Die Auswahl liefert den Pfad der GGUF-Datei. Auf Android legt
/// sie die gewählte Datei in den Cache der App - von dort liest der
/// Import sie (und kopiert sie dann in das eigene Verzeichnis).
Future<String?> standardDateiWaehler() async {
  final datei = await openFile(
    acceptedTypeGroups: const <XTypeGroup>[
      XTypeGroup(label: 'GGUF', extensions: <String>['gguf']),
    ],
  );
  return datei?.path;
}

/// Der Text-Schlüssel zu einem Importfehler.
///
/// DER WEG: Die Fehler des Dienstes haben einen Code - hier wird er
/// fest auf einen Text-Schlüssel abgebildet. So steht in der Oberfläche
/// nie ein roher Code.
String _fehlerKey(SanctuaryImportFehler? fehler) {
  switch (fehler?.code) {
    case 'kein_gguf':
      return 'sanctuary.importFehler.kein_gguf';
    case 'zu_klein':
      return 'sanctuary.importFehler.zu_klein';
    case 'zu_gross':
      return 'sanctuary.importFehler.zu_gross';
    case 'kopieren_fehlt':
      return 'sanctuary.importFehler.kopieren_fehlt';
    default:
      return 'sanctuary.importFehler.datei_fehlt';
  }
}

/// Der Screen des Sanctuary.
class SanctuaryScreen extends ConsumerStatefulWidget {
  const SanctuaryScreen({this.dateiWaehler, super.key});

  /// Die Dateiauswahl (im Test eine nachgebaute).
  final SanctuaryDateiWaehler? dateiWaehler;

  @override
  ConsumerState<SanctuaryScreen> createState() => _SanctuaryScreenState();
}

class _SanctuaryScreenState extends ConsumerState<SanctuaryScreen> {
  /// Der Text im Reflexionsfeld.
  final TextEditingController _feld = TextEditingController();

  /// Läuft der Import gerade?
  bool _importiert = false;

  /// Das Modell, mit dem reflektiert wird (null = das neueste).
  ///
  /// DER WEG: Der Nutzer kann ein Modell antippen; sonst nimmt die App
  /// das neueste importierte.
  SanctuaryModell? _gewaehltesModell;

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
  }

  /// Der Inferenz-Notifier (für das Aufräumen beim Verlassen).
  late final SanctuaryInferenzNotifier _inferenz;

  @override
  void dispose() {
    _feld
      ..removeListener(_pruefe)
      ..dispose();
    // AUDIT 4 (H1): ein geladenes Modell belegt 1-3 GB RAM. Der
    // Bildschirm gibt ihn hier frei - vorher blieb er für die Lebenszeit
    // der App im Speicher (der Provider ist nicht autoDispose). OHNE
    // Zustands-Schreiben: beim Weggehen ist das Element schon abgebaut.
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

  /// Importiert eine Datei (die der Nutzer selbst ausgewählt hat).
  Future<void> _importieren() async {
    if (_importiert) return;
    setState(() => _importiert = true);
    try {
      final waehler = widget.dateiWaehler ?? standardDateiWaehler;
      final pfad = await waehler();
      if (pfad == null || pfad.isEmpty) return;
      final ergebnis = await ref
          .read(sanctuaryModelleProvider.notifier)
          .importieren(pfad);
      if (!mounted) return;
      final text = ergebnis.ok
          ? L10n.t(context, 'sanctuary.importOk')
          : L10n.t(context, _fehlerKey(ergebnis.fehler));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    } finally {
      if (mounted) setState(() => _importiert = false);
    }
  }

  /// Löscht ein Modell.
  Future<void> _loeschen(SanctuaryModell modell) async {
    await ref.read(sanctuaryModelleProvider.notifier).loeschen(modell.pfad);
    // AUDIT 4 (H2): die Auswahl darf nicht auf eine gelöschte Datei
    // zeigen - sonst startet die Reflexion mit einem Pfad ins Nichts
    // (die Meldung "Speicher voll" war dann falsch).
    if (_gewaehltesModell?.pfad == modell.pfad && mounted) {
      setState(() => _gewaehltesModell = null);
    }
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

  /// Das Modell, mit dem reflektiert wird (das neueste, solange der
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

  /// Bricht die laufende Reflexion ab.
  void _abbrechen() {
    ref.read(sanctuaryInferenzProvider.notifier).abbrechen();
  }

  /// Verwirft die Antwort (der Weg zurück zum leeren Feld).
  Future<void> _verwerfen() async {
    await ref.read(sanctuaryInferenzProvider.notifier).zuruecksetzen();
    if (mounted) {
      ref.read(sanctuaryKriseProvider.notifier).pruefe(_feld.text);
    }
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

    // Das gewählte Modell (das neueste, solange der Nutzer keines
    // auswählt).
    final gewaehlt = _modellFuer(modelle);
    final kannStarten =
        gewaehlt != null && _feld.text.trim().isNotEmpty && !inferenz.laeuft;

    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t(context, 'sanctuary.title')),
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
          const _Pflichtbanner(),
          const SizedBox(height: 16),
          if (!kiExtras) ...[
            // Der Regler in den Einstellungen ist zu: nur die Extras
            // sind weg, das Pflichtbanner bleibt.
            const _KiAusHinweis(),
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
            if (modelle.isEmpty)
              Text(
                L10n.t(context, 'sanctuary.keinModell'),
                style: Theme.of(context).textTheme.bodySmall,
              )
            else
              Text(
                L10n.tf(context, 'sanctuary.modellGewaehlt', {
                  'modell': gewaehlt?.name ?? '',
                }),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 8),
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
            Row(
              children: [
                Expanded(
                  child: Text(
                    L10n.t(context, 'sanctuary.modelleTitel'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const SizedBox(width: 8),
                // KENNZEICHNUNG (0.11.0): importierte GGUF-Modelle sind
                // eigene lokale KI - gekennzeichnet, wo sie stehen.
                const AiBadge.localCompact(),
              ],
            ),
            const SizedBox(height: 8),
            if (modelle.isEmpty)
              Text(
                L10n.t(context, 'sanctuary.modelleLeer'),
                style: Theme.of(context).textTheme.bodySmall,
              )
            else
              for (final modell in modelle)
                _ModellKarte(
                  modell: modell,
                  loeschen: _loeschen,
                  gewaehlt: gewaehlt?.pfad == modell.pfad,
                  auswaehlen: () => setState(() => _gewaehltesModell = modell),
                ),
            const SizedBox(height: 12),
            PrimaryButton(
              label: L10n.t(context, 'sanctuary.modellImportieren'),
              icon: const Icon(Icons.file_download_outlined),
              loading: _importiert,
              onPressed: _importieren,
            ),
            const SizedBox(height: 8),
            Text(
              L10n.t(context, 'sanctuary.modellImportHinweis'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: Text(
                    L10n.t(context, 'sanctuary.katalogTitel'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const SizedBox(width: 8),
                const AiBadge.localCompact(),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              L10n.t(context, 'sanctuary.katalogHinweis'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            _Katalog(
              stufe: SanctuaryKatalog.stufe1,
              titel: L10n.t(context, 'sanctuary.stufe1'),
            ),
            const SizedBox(height: 12),
            _Katalog(
              stufe: SanctuaryKatalog.stufe2,
              titel: L10n.t(context, 'sanctuary.stufe2'),
            ),
            const SizedBox(height: 24),
            // AUDIT 4 (M7): dieser Hinweis ("Die Antworten kommen,
            // sobald auf diesem Gerät ein Modell läuft") stand bisher
            // IMMER da - auch direkt unter einer fertigen Antwort.
            // Er gilt nur, solange kein Modell da ist.
            if (modelle.isEmpty)
              Text(
                L10n.t(context, 'sanctuary.inferenzOffen'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 24),
          ],
        ],
      ),
    );
  }

  /// Zeigt die Notfallkontakte (der Knopf in der Kopfzeile).
  void _zeigeHilfe(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => const _HilfeSheet(),
    );
  }
}

/// Der Hinweis, wenn die KI-Zusatzfunktionen ausgeschaltet sind.
///
/// DER WEG: Der Regler in den Einstellungen schaltet nur die Extras ab
/// (Reflexions-Chat, Import eigener Modelle). Die Sicherheits-KI der
/// App - Video-Verifikation und Bild-Vorprüfung - bleibt an: sie ist
/// kein Extra, sondern Schutz für alle. Der Hinweis sagt genau das,
/// statt die KI einfach verschwinden zu lassen.
class _KiAusHinweis extends StatelessWidget {
  const _KiAusHinweis();

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.memory_outlined,
                  color: thema.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    L10n.t(context, 'sanctuary.kiAusTitel'),
                    style: thema.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(L10n.t(context, 'sanctuary.kiAusText')),
          ],
        ),
      ),
    );
  }
}

/// Das Pflichtbanner (oben auf dem Screen).
///
/// DER WEG: Der Hinweis ist nicht wegklickbar - er gehört zu jedem
/// Blick auf den Sanctuary (Plan 0.11.0: "Pflichtbanner").
class _Pflichtbanner extends StatelessWidget {
  const _Pflichtbanner();

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Card(
      color: thema.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.info_outline,
              color: thema.colorScheme.onSecondaryContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                L10n.t(context, 'sanctuary.banner'),
                style: thema.textTheme.bodyMedium?.copyWith(
                  color: thema.colorScheme.onSecondaryContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Eine Karte für ein importiertes Modell.
class _ModellKarte extends StatelessWidget {
  const _ModellKarte({
    required this.modell,
    required this.loeschen,
    required this.gewaehlt,
    required this.auswaehlen,
  });

  final SanctuaryModell modell;
  final Future<void> Function(SanctuaryModell) loeschen;

  /// Ist dieses das Modell, mit dem reflektiert wird?
  final bool gewaehlt;

  /// Das Modell auswählen (für die Reflexion).
  final VoidCallback auswaehlen;

  @override
  Widget build(BuildContext context) {
    final empfehlung = SanctuaryKatalog.passendZu(modell.name);
    final thema = Theme.of(context);
    return Card(
      color: gewaehlt ? thema.colorScheme.secondaryContainer : null,
      child: ListTile(
        leading: Icon(gewaehlt ? Icons.radio_button_checked : Icons.memory),
        title: Text(modell.name),
        onTap: auswaehlen,
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              L10n.tf(context, 'sanctuary.modellGroesse', {
                'mb': '${modell.groesseMb}',
              }),
            ),
            // DER HINWEIS: Ein fremdes Modell ist ungeprüft - das muss man
            // wissen, bevor man es benutzt.
            if (empfehlung == null)
              Text(
                L10n.t(context, 'sanctuary.modellFremd'),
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

/// Der Katalog einer Stufe.
class _Katalog extends StatelessWidget {
  const _Katalog({required this.stufe, required this.titel});

  final List<SanctuaryEmpfehlung> stufe;
  final String titel;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(titel, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        for (final empfehlung in stufe)
          _Empfehlungskarte(empfehlung: empfehlung),
      ],
    );
  }
}

/// Eine Karte mit den Angaben zu einem empfohlenen Modell.
class _Empfehlungskarte extends StatelessWidget {
  const _Empfehlungskarte({required this.empfehlung});

  final SanctuaryEmpfehlung empfehlung;

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(empfehlung.name, style: thema.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              L10n.t(context, empfehlung.textKey),
              style: thema.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            _Zeile(
              label: L10n.t(context, 'sanctuary.herkunft'),
              wert: empfehlung.herkunft,
            ),
            _Zeile(
              label: L10n.t(context, 'sanctuary.groesse'),
              wert: L10n.tf(context, 'sanctuary.modellGroesse', {
                'mb': '${empfehlung.groesseMb}',
              }),
            ),
            _Zeile(
              label: L10n.t(context, 'sanctuary.ram'),
              wert: L10n.tf(context, 'sanctuary.modellGroesse', {
                'mb': '${empfehlung.ramMb}',
              }),
            ),
            _Zeile(
              label: L10n.t(context, 'sanctuary.lizenz'),
              wert: L10n.t(context, empfehlung.lizenzTextKey),
            ),
            _Zeile(
              label: L10n.t(context, 'sanctuary.quantisierung'),
              wert: empfehlung.quantisierungenGroessen.entries
                  .map(
                    (e) =>
                        '${e.key} (${L10n.tf(context, 'sanctuary.modellGroesse', {'mb': '${e.value}'})})',
                  )
                  .join(', '),
            ),
          ],
        ),
      ),
    );
  }
}

/// Eine Zeile "Bezeichnung: Wert".
class _Zeile extends StatelessWidget {
  const _Zeile({required this.label, required this.wert});

  final String label;
  final String wert;

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        '$label: $wert',
        style: thema.textTheme.bodySmall?.copyWith(
          color: thema.colorScheme.onSurfaceVariant,
        ),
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
