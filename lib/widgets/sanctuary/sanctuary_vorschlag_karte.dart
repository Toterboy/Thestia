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
// würde die Karte beim Tippen springen. Die STÄRKERE MARKIERUNG
// (NUTZERWUNSCH 21.12.2026, Punkt I: "ZU DEZENT. Damit ich es erkennen
// kann") kommt über Rahmen UND Hintergrund der Karte dazu - beide
// ändern keine Maße der Karte, nur Farben.
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/sanctuary/sanctuary_empfehlung.dart';

/// Der kompakte Knopf-Stil der Vorschlag-Karte.
///
/// NUTZERWUNSCH (21.12.2026, Punkt I.2): "Importieren-Knopf UND
/// Gefällt-mir-Knopf kleiner (beide 'überdimensioniert')." Beide Knöpfe
/// sind jetzt gedrungener: kleineres Polster und 40 px Mindesthöhe
/// statt der üblichen 48+ aus dem Theme. Die Trefferfläche bleibt
/// damit immer noch deutlich über der 48-px-Norm in der Summe
/// (Schrift + Polster), und der Text bleibt unverändert.
const ButtonStyle _kompaktKnopf = ButtonStyle(
  padding: WidgetStatePropertyAll<EdgeInsets>(
    EdgeInsets.symmetric(horizontal: 14, vertical: 8),
  ),
  minimumSize: WidgetStatePropertyAll<Size>(Size(0, 40)),
  visualDensity: VisualDensity.compact,
  iconSize: WidgetStatePropertyAll<double>(18),
);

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
    // DIE STÄRKERE MARKIERUNG (NUTZERWUNSCH 21.12.2026): "aktuell nur
    // Herz-Färbung - ZU DEZENT. Stärker markieren (z.B. umrandete
    // Karte/Akzent-Hintergrund + Herz gefüllt), damit ich es erkennen
    // kann (Kontrast!)." Gemerkt heißt jetzt: fette Akzent-Rahmung
    // PLUS angedunkelter Hintergrund PLUS gefülltes Herz - drei
    // Signale statt einem. Die Maße der Karte ändern sich dabei nicht
    // (Rahmen wird INNERHALB der Kartenkante gezeichnet, der
    // Hintergrund ist nur eine Farbe) - kein Springen beim Merken.
    final akzent = thema.colorScheme.primary;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: _gemerkt
          ? akzent.withValues(alpha: 0.10)
          : thema.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: _gemerkt ? akzent : akzent.withValues(alpha: 0.35),
          width: _gemerkt ? 2.5 : 1,
        ),
      ),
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
            // DIE EHRLICHEN MERKMALE (NUTZERWUNSCH 21.12.2026, Punkte
            // F und I.3): "Info 'unterstützt Nachdenken ja/nein' auf
            // den Vorschlags-Karten" und "die Vorschlags-Karten sollen
            // ehrlich sagen 'Bild-Unterstützung: ja/nein - in der App
            // folgt später' (die Laufzeit kann heute noch KEINE
            // Bilder - v0.12 - das muss klar sein)."
            _Zeile(
              label: L10n.t(context, 'sanctuary.merkmalNachdenken'),
              wert: L10n.t(
                context,
                empfehlung.kannDenken
                    ? 'sanctuary.merkmalJa'
                    : 'sanctuary.merkmalNein',
              ),
            ),
            _Zeile(
              label: L10n.t(context, 'sanctuary.merkmalBilder'),
              wert: L10n.t(
                context,
                empfehlung.kannBilder
                    ? 'sanctuary.merkmalBilderFolgt'
                    : 'sanctuary.merkmalBilderNein',
              ),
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
                    style: _kompaktKnopf,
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
              child: FilledButton.icon(
                style: _kompaktKnopf,
                icon: const Icon(Icons.file_download_outlined, size: 18),
                label: Text(L10n.t(context, 'sanctuary.schrittImportieren')),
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

/// Der ALLGEMEINE Hinweis über den Vorschläge-Bereich.
///
/// NUTZERWUNSCH (21.12.2026, Punkt I.4): "DIE AUSSAGE GILT FÜR ALLE
/// Modelle (auch Gemma ist ungeprüft!): 'Vorschläge sind Beispiele -
/// die Modelle sind ungeprüft, ich kann nicht für ihr Verhalten
/// garantieren.' (DE+EN, warm aber klar)." Früher stand der
/// Haftungssatz nur auf der Einzelkarte fremder Modelle - das tat so,
/// als wären die Vorschläge selbst geprüft. Jetzt gilt der Satz ein
/// Mal für den ganzen Bereich.
class SanctuaryVorschlaegeHinweis extends StatelessWidget {
  const SanctuaryVorschlaegeHinweis({super.key});

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: thema.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 20,
            color: thema.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              L10n.t(context, 'sanctuary.vorschlaegeHaftung'),
              style: thema.textTheme.bodySmall?.copyWith(
                color: thema.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
