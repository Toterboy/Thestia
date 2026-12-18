// Der Sanctuary: der stille Raum für Reflexion (Plan 0.11.0).
//
// DER WEG: Der Sanctuary läuft vollständig auf dem Gerät. Es gibt hier
// keinen Server, kein Konto, keine Übertragung - was geschrieben wird,
// bleibt im Speicher des Geräts.
//
// WAS AUF DIESEM SCREEN IST (NUTZERWUNSCH 18.12.2026):
//   * das Pflichtbanner (KIs machen Fehler, das ersetzt keine Therapie),
//   * der Weg in den Reflexions-Chat (ein eigener Bildschirm),
//   * die importierten Modelle und der Import-Knopf,
//   * der Katalog der empfohlenen Modelle (die App lädt nichts selbst).
//
// NUTZERWUNSCH (18.12.2026): "Außerdem soll der KI-Chat ein eigenes
// Fenster/Screen sein." Der Reflexions-Chat (Textfeld, Krisenhinweis,
// Antwort, Laden/Entladen des Modells) lebt deshalb seitdem in
// ki_chat_screen.dart - dieser Screen bleibt die Verwaltung der
// Modelle und der Einstieg in den Chat.
import 'package:file_selector/file_selector.dart';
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
import 'package:thestia/widgets/sanctuary/sanctuary_hinweise.dart';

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

/// Der Screen des Sanctuary (Modell-Verwaltung und Katalog).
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
            // NUTZERWUNSCH (18.12.2026): "Außerdem soll der KI-Chat ein
            // eigenes Fenster/Screen sein." Der Weg dorthin ist der
            // deutliche Knopf oben - der Chat hat jetzt seinen eigenen
            // Raum (mit dem Textfeld und der Laden-/Entladen-Kontrolle).
            PrimaryButton(
              label: L10n.t(context, 'sanctuary.kiChatOeffnen'),
              icon: const Icon(Icons.chat_bubble_outline),
              onPressed: () => context.push(AppRoutes.kiChat),
            ),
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
                _ModellKarte(modell: modell, loeschen: _loeschen),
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
      child: ListTile(
        leading: const Icon(Icons.memory),
        title: Text(modell.name),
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
