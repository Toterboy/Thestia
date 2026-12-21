// Die vorgeschlagenen Modelle auf einem EIGENEN Screen
// (NUTZERWUNSCH 20.12.2026).
//
// DER NUTZERWUNSCH: "Die vorgeschlagenen Modelle bekommen einen EIGENEN
// Screen (zusammengefasster, ruhiger) - von 'Deine Modelle' bzw. dem
// Sanctuary aus erreichbar." Und (zum Einstieg): "solange KEIN Modell
// importiert ist, erscheinen die VORSCHLÄGE direkt dort (prominent, zum
// Entdecken) - mit einem klaren Weg 'Gefällt mir -> herunterladen ->
// importieren'."
//
// DER WEG: Dieser Bildschirm sammelt alle Vorschläge an einem ruhigen
// Ort - jede Karte erklärt das Modell für Leute, die nicht im Thema
// sind (Name, warme Kurzbeschreibung, Herkunft, Größe MIT
// Quantisierung, Lizenz) und trägt den klaren Weg in drei Schritten
// (siehe SanctuaryVorschlagKarte). Die kleine Auswahl in "Deine
// Modelle" (solange dort nichts steht) führt über den Knopf "Vorschläge
// ansehen" hierher.
//
// DER IMPORT: genauso wie überall sonst (sanctuary_import.dart) - die
// App lädt nichts herunter, die Datei holt der Nutzer selbst.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/sanctuary/sanctuary_empfehlung.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_import.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_vorschlag_karte.dart';

/// Der Screen der vorgeschlagenen Modelle.
class SanctuaryVorschlaegeScreen extends ConsumerStatefulWidget {
  const SanctuaryVorschlaegeScreen({this.dateiWaehler, super.key});

  /// Die Dateiauswahl (im Test eine nachgebaute).
  final SanctuaryDateiWaehler? dateiWaehler;

  @override
  ConsumerState<SanctuaryVorschlaegeScreen> createState() =>
      _SanctuaryVorschlaegeScreenState();
}

class _SanctuaryVorschlaegeScreenState
    extends ConsumerState<SanctuaryVorschlaegeScreen> {
  /// Läuft der Import gerade?
  bool _importiert = false;

  /// Importiert eine Datei (die der Nutzer selbst ausgewählt hat).
  ///
  /// DER WEG: derselbe wie in "Deine Modelle" (sanctuary_import.dart) -
  /// jede Auswahl endet sichtbar, mit Erfolg oder mit dem Grund des
  /// Fehlers (M4: nie still verschlucken).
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(L10n.t(context, 'sanctuary.katalogTitel'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // DER RUHIGE EINSTIEG: was diese Modelle sind und dass die
          // App nichts selbst herunterlädt.
          Text(
            L10n.t(context, 'sanctuary.vorschlaegeWeg'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          Text(
            L10n.t(context, 'sanctuary.katalogHinweis'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          // DER ALLGEMEINE HINWEIS (NUTZERWUNSCH 21.12.2026, I.4): die
          // Haftungs-Aussage gilt für ALLE Modelle dieses Bereichs -
          // auch die Vorschläge sind ungeprüft.
          const SanctuaryVorschlaegeHinweis(),
          const SizedBox(height: 16),
          _Stufe(
            titel: L10n.t(context, 'sanctuary.stufe1'),
            empfehlungen: SanctuaryKatalog.stufe1,
            onImport: _importieren,
          ),
          const SizedBox(height: 16),
          _Stufe(
            titel: L10n.t(context, 'sanctuary.stufe2'),
            empfehlungen: SanctuaryKatalog.stufe2,
            onImport: _importieren,
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

/// Eine Stufe des Katalogs: eine Überschrift über ihren Karten.
class _Stufe extends StatelessWidget {
  const _Stufe({
    required this.titel,
    required this.empfehlungen,
    required this.onImport,
  });

  /// Die Überschrift der Stufe.
  final String titel;

  /// Die Modelle dieser Stufe.
  final List<SanctuaryEmpfehlung> empfehlungen;

  /// Der Weg zum Import.
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          titel,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        for (final empfehlung in empfehlungen)
          SanctuaryVorschlagKarte(empfehlung: empfehlung, onImport: onImport),
      ],
    );
  }
}
