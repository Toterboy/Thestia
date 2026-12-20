// Der Gedankengang im Gespräch - aufklappbar (NUTZERWUNSCH 20.12.2026).
//
// DER NUTZERWUNSCH: "Wenn die Denkstufe AN ist und das Modell nachdenkt,
// soll der Gedankengang IM GESPRÄCH sichtbar sein - aber aufgeräumt:
// als AUFKLAPPBARES Element ('Denkt nach…' während des Laufs, danach
// z. B. 'Gedankengang' oder 'Nachgedacht'), Tippen klappt auf/zu. Das
// Antwort-Blasen-Text enthält NUR die eigentliche Antwort."
//
// DER WEG: Eine ruhige Zeile mit kleinem Lichtsymbol und der
// Beschriftung. Tippen klappt den Text darunter auf und wieder zu
// (feste Zeile, kein Springen der Blasen darunter - der Inhalt wächst
// unter der Zeile nach unten). Während des Laufs heißt die Zeile "Denkt
// nach…" und der Text wächst sichtbar mit (die Zeile bleibt stehen, nur
// das Aufgeklappte wächst). Für Screenreader ist der Zustand
// auf/zu als solcher benannt.
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';

/// Ein Gedankengang als aufklappbares Element.
class SanctuaryGedankengang extends StatefulWidget {
  const SanctuaryGedankengang({
    required this.text,
    this.laeuft = false,
    super.key,
  });

  /// Der Gedankengang (kann während des Laufs wachsen).
  final String text;

  /// Denkt das Modell gerade nach (die Zeile heißt dann "Denkt nach…")?
  final bool laeuft;

  @override
  State<SanctuaryGedankengang> createState() => _SanctuaryGedankengangState();
}

class _SanctuaryGedankengangState extends State<SanctuaryGedankengang> {
  /// Ist der Gedankengang aufgeklappt?
  bool _offen = false;

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    final beschriftung = widget.laeuft
        ? L10n.t(context, 'sanctuary.gedankengangLaeuft')
        : L10n.t(context, 'sanctuary.gedankengang');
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
              // unten, die Zeile darüber bleibt, wo sie ist.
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
