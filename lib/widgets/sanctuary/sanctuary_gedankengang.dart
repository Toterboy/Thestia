// Der Gedankengang im Gespräch - aufklappbar (NUTZERWUNSCH 20.12.2026,
// erweitert 21.12.2026).
//
// DER NUTZERWUNSCH: "Wenn die Denkstufe AN ist und das Modell nachdenkt,
// soll der Gedankengang IM GESPRÄCH sichtbar sein - aber aufgeräumt:
// als AUFKLAPPBARES Element ('Denkt nach…' während des Laufs, danach
// z. B. 'Gedankengang' oder 'Nachgedacht'), Tippen klappt auf/zu. Das
// Antwort-Blasen-Text enthält NUR die eigentliche Antwort."
//
// NUTZERWUNSCH (21.12.2026): "WAHREND DES LAUFS: ein aufklappbares
// Element 'Denkt nach ...' (das Fenster darf GROSS sein, der Text darf
// wachsen), nach Abschluss: 'Nachgedacht für X Sekunden' (Standard
// ZUGEKLAPPT, Tippen klappt auf/zu)."
//
// DER WEG: Eine ruhige Zeile mit kleinem Lichtsymbol und der
// Beschriftung. Tippen klappt den Text darunter auf und wieder zu
// (feste Zeile, kein Springen der Blasen darunter - der Inhalt wächst
// unter der Zeile nach unten). Während des Laufs heißt die Zeile "Denkt
// nach…", das Element steht AUF (der Text darf wachsen, das Fenster
// darf groß sein) - mit dem Ende des Laufs klappt es auf die
// Beschriftung "Nachgedacht für X Sekunden" ZU (der Standard, siehe
// oben). Für Screenreader ist der Zustand auf/zu als solcher benannt.
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';

/// Ein Gedankengang als aufklappbares Element.
class SanctuaryGedankengang extends StatefulWidget {
  const SanctuaryGedankengang({
    required this.text,
    this.laeuft = false,
    this.dauer,
    super.key,
  });

  /// Der Gedankengang (kann während des Laufs wachsen).
  final String text;

  /// Denkt das Modell gerade nach (die Zeile heißt dann "Denkt nach…",
  /// das Element steht auf, damit das Wachstum sichtbar ist)?
  final bool laeuft;

  /// Wie lange nachgedacht wurde (in Sekunden, null = nicht gemessen).
  ///
  /// NUTZERWUNSCH (21.12.2026): "Nachgedacht für X Sekunden" - nach
  /// dem Ende des Laufs steht die Dauer in der Zeile. Ohne Angabe
  /// (alte Gespräche) bleibt es beim stillen "Gedankengang".
  final int? dauer;

  @override
  State<SanctuaryGedankengang> createState() => _SanctuaryGedankengangState();
}

class _SanctuaryGedankengangState extends State<SanctuaryGedankengang> {
  /// Ist der Gedankengang aufgeklappt?
  ///
  /// DER WEG (21.12.2026): während des Laufs steht das Element AUF
  /// (der wachsende Text ist sichtbar) - mit dem Ende klappt es zu.
  bool _offen = false;

  @override
  void initState() {
    super.initState();
    _offen = widget.laeuft;
  }

  @override
  void didUpdateWidget(SanctuaryGedankengang alt) {
    super.didUpdateWidget(alt);
    // DER LAUF IST VORBEI: der Standard nach dem Abschluss ist
    // ZUGEKLAPPT (NUTZERWUNSCH 21.12.2026) - ein Tippen klappt wieder
    // auf.
    if (alt.laeuft && !widget.laeuft) _offen = false;
    // EIN NEUER LAUF: wieder auf (das Wachstum sichtbar).
    if (!alt.laeuft && widget.laeuft) _offen = true;
  }

  /// Die Beschriftung der Zeile (Lauf, Dauer oder still).
  String _beschriftung(BuildContext context) {
    if (widget.laeuft) return L10n.t(context, 'sanctuary.gedankengangLaeuft');
    final dauer = widget.dauer;
    if (dauer == null) return L10n.t(context, 'sanctuary.gedankengang');
    return dauer == 1
        ? L10n.t(context, 'sanctuary.gedankengangFertig1')
        : L10n.tf(context, 'sanctuary.gedankengangFertig', {'sek': '$dauer'});
  }

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    final beschriftung = _beschriftung(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.78,
        ),
        child: Container(
          margin: const EdgeInsets.only(top: 8),
          decoration: BoxDecoration(
            color: thema.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: thema.colorScheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // DIE ZEILE: immer gleich hoch - Tippen klappt auf/zu.
              Semantics(
                // EIGENER KNOTEN (container): Zustand und Beschriftung
                // bleiben genau dieser Zeile zugeordnet.
                container: true,
                button: true,
                expanded: _offen,
                label:
                    '$beschriftung. ${_offen ? L10n.t(context, 'sanctuary.gedankengangZu') : L10n.t(context, 'sanctuary.gedankengangAuf')}',
                child: ExcludeSemantics(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => setState(() => _offen = !_offen),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.lightbulb_outline,
                            size: 16,
                            color: thema.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              beschriftung,
                              style: thema.textTheme.labelSmall?.copyWith(
                                color: thema.colorScheme.onSurfaceVariant,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ),
                          Icon(
                            _offen
                                ? Icons.keyboard_arrow_down
                                : Icons.keyboard_arrow_right,
                            size: 18,
                            color: thema.colorScheme.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // DER INHALT: nur aufgeklappt sichtbar - er wächst nach
              // unten (das Fenster darf GROSS sein), die Zeile darüber
              // bleibt, wo sie ist.
              if (_offen)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: Text(
                    widget.text,
                    style: thema.textTheme.bodySmall?.copyWith(
                      color: thema.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
