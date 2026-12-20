// Die Karte eines vorgeschlagenen Modells (NUTZERWUNSCH 20.12.2026).
//
// DER NUTZERWUNSCH: "Die vorgeschlagenen Modelle bekommen einen EIGENEN
// Screen (zusammengefasster, ruhiger) … Die Modell-Karten sollen Laien
// erklären (kurz, warm, ohne Technik-Kauderwelsch - die heutige
// Struktur 'Name/Kurzbeschreibung/Herkunft/Größe/Lizenz' darf bleiben,
// aber vereinfacht/ruhiger)." Und: "mit einem klaren Weg 'Gefällt mir ->
// herunterladen -> importieren' (ein Ziel, wenige Schritte)."
//
// DER WEG: Die Karte hält die alte, bewährte Reihenfolge - Name,
// warme Kurzbeschreibung, Herkunft, Größe MIT Quantisierung, Lizenz -
// und darunter die DREI SCHRITTE als nummerierte Reihe: Gefällt mir
// (ein Merken), die Datei herunterladen (die App lädt nichts selbst)
// und importieren (die Datei-Auswahl des Geräts). Ein Ziel, wenige
// Schritte - jeder Schritt ist eindeutig der nächste.
//
// STABILE ABMESSUNGEN: Der Knopf "Gefällt mir" wechselt beim Merken nur
// die Farbe seines Herzens (der Text bleibt, die Breite bleibt) - sonst
// würde die Karte beim Tippen springen.
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/sanctuary/sanctuary_empfehlung.dart';
import 'package:thestia/widgets/common/buttons.dart';

/// Die Karte eines vorgeschlagenen Modells.
class SanctuaryVorschlagKarte extends StatefulWidget {
  const SanctuaryVorschlagKarte({
    required this.empfehlung,
    required this.onImport,
    super.key,
  });

  /// Das vorgeschlagene Modell.
  final SanctuaryEmpfehlung empfehlung;

  /// Der Weg zum Import (die Datei-Auswahl des Geräts).
  final VoidCallback onImport;

  @override
  State<SanctuaryVorschlagKarte> createState() =>
      _SanctuaryVorschlagKarteState();
}

class _SanctuaryVorschlagKarteState extends State<SanctuaryVorschlagKarte> {
  /// Hat der Nutzer dieses Modell gemerkt ("Gefällt mir")?
  bool _gemerkt = false;

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    final empfehlung = widget.empfehlung;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              empfehlung.name,
              style: thema.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),
            // DIE WÄRME (NUTZERWUNSCH 20.12.2026): "kurz, warm, ohne
            // Technik-Kauderwelsch" - die Kurzbeschreibung sagt, wofür
            // das Modell gut ist, nicht wie es gebaut ist.
            Text(
              L10n.t(context, empfehlung.textKey),
              style: thema.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            _Zeile(
              label: L10n.t(context, 'sanctuary.herkunft'),
              wert: empfehlung.herkunft,
            ),
            // DIE GRÖSSE MIT IHRER QUANTISIERUNG (NUTZERWUNSCH
            // 19.12.2026): "wenn sie da steht, muss klar sein, dass sie
            // MIT der Quantisierung gemeint ist (z. B. Q4_K_M)".
            _Zeile(
              label: L10n.t(context, 'sanctuary.groesse'),
              wert: L10n.tf(context, 'sanctuary.modellGroesseQuant', {
                'mb': '${empfehlung.groesseMb}',
                'quant': _standardQuantisierung(empfehlung),
              }),
            ),
            _Zeile(
              label: L10n.t(context, 'sanctuary.lizenz'),
              wert: L10n.t(context, empfehlung.lizenzTextKey),
            ),
            const SizedBox(height: 12),
            // DER WEG: Gefällt mir -> herunterladen -> importieren
            // (NUTZERWUNSCH 20.12.2026: "ein Ziel, wenige Schritte").
            _Schritt(
              nummer: 1,
              child: Semantics(
                selected: _gemerkt,
                button: true,
                label: _gemerkt
                    ? L10n.t(context, 'sanctuary.schrittGemerkt')
                    : L10n.t(context, 'sanctuary.schrittGefallt'),
                child: ExcludeSemantics(
                  child: OutlinedButton.icon(
                    // STABIL: nur das Herz wechselt die Füllung - Text
                    // und Breite bleiben (kein Springen der Karte).
                    icon: Icon(
                      _gemerkt ? Icons.favorite : Icons.favorite_outline,
                      size: 18,
                    ),
                    label: Text(L10n.t(context, 'sanctuary.schrittGefallt')),
                    onPressed: () => setState(() => _gemerkt = !_gemerkt),
                  ),
                ),
              ),
            ),
            _Schritt(
              nummer: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    L10n.t(context, 'sanctuary.schrittHerunterladen'),
                    style: thema.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    L10n.t(context, 'sanctuary.schrittHerunterladenText'),
                    style: thema.textTheme.bodySmall?.copyWith(
                      color: thema.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            _Schritt(
              nummer: 3,
              child: PrimaryButton(
                label: L10n.t(context, 'sanctuary.schrittImportieren'),
                icon: const Icon(Icons.file_download_outlined),
                onPressed: widget.onImport,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Die Quantisierung, für die die Größenangabe gilt.
  ///
  /// DER WEG: [SanctuaryEmpfehlung.groesseMb] ist die Größe der
  /// üblichen Variante Q4_K_M (siehe Modell-Kommentar) - steht sie in
  /// der Liste, ist sie die gemeinte. Sonst die erste der Liste.
  String _standardQuantisierung(SanctuaryEmpfehlung empfehlung) {
    const ueblich = 'Q4_K_M';
    if (empfehlung.quantisierungen.contains(ueblich)) return ueblich;
    return empfehlung.quantisierungen.isEmpty
        ? ueblich
        : empfehlung.quantisierungen.first;
  }
}

/// Ein Schritt des Wegs: eine Nummer und sein Inhalt.
class _Schritt extends StatelessWidget {
  const _Schritt({required this.nummer, required this.child});

  /// Die Nummer des Schritts (1 bis 3).
  final int nummer;

  /// Der Inhalt des Schritts.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // DER FESTE PLATZ FÜR DIE NUMMER: immer gleich breit, damit
          // die Schritte untereinander stehen.
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: thema.colorScheme.secondaryContainer,
              shape: BoxShape.circle,
            ),
            child: Text(
              '$nummer',
              style: thema.textTheme.labelSmall?.copyWith(
                color: thema.colorScheme.onSecondaryContainer,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// Eine Zeile "Bezeichnung: Wert" (ruhig, klein).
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
