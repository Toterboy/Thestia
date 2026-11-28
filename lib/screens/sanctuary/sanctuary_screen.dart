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
// WAS NOCH FEHLT: die Inferenz selbst (llama.cpp über FFI - die
// native Abhängigkeit ist noch nicht im Haus). Der Screen sagt das
// offen, statt eine Antwort vorzutäuschen.
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/sanctuary/sanctuary_empfehlung.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/services/sanctuary/sanctuary_krise.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/widgets/common/buttons.dart';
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

  @override
  void initState() {
    super.initState();
    // DIE PRÜFUNG LÄUFT BEI JEDEM TASTENDRUCK: Deshalb wird sie hier
    // angestoßen und nicht erst beim Senden - die Hilfe soll da sein,
    // solange jemand schreibt.
    _feld.addListener(_pruefe);
  }

  @override
  void dispose() {
    _feld
      ..removeListener(_pruefe)
      ..dispose();
    super.dispose();
  }

  /// Prüft den Text und merkt sich das Ergebnis (in der Oberfläche).
  void _pruefe() {
    ref.read(sanctuaryKriseProvider.notifier).pruefe(_feld.text);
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
  }

  @override
  Widget build(BuildContext context) {
    final krise = ref.watch(sanctuaryKriseProvider);
    final notifier = ref.read(sanctuaryKriseProvider.notifier);
    final modelle = ref.watch(sanctuaryModelleProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t(context, 'sanctuary.title')),
        actions: [
          // DER KNÖPF BLEIBT: Auch wenn der Hinweis weggetippt wurde,
          // ist die Hilfe einen Fingertipp entfernt.
          if (krise == null)
            IconButton(
              icon: const Icon(Icons.favorite_outline),
              tooltip: L10n.t(context, 'sanctuary.kriseHilfeKnopf'),
              onPressed: () => _zeigeHilfe(context),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const _Pflichtbanner(),
          const SizedBox(height: 16),
          Text(
            L10n.t(context, 'sanctuary.reflexionTitel'),
            style: Theme.of(context).textTheme.titleMedium,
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
          const SizedBox(height: 24),
          Text(
            L10n.t(context, 'sanctuary.modelleTitel'),
            style: Theme.of(context).textTheme.titleMedium,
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
          Text(
            L10n.t(context, 'sanctuary.katalogTitel'),
            style: Theme.of(context).textTheme.titleMedium,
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
          Text(
            L10n.t(context, 'sanctuary.inferenzOffen'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 24),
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
              wert: empfehlung.quantisierungen.join(', '),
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
