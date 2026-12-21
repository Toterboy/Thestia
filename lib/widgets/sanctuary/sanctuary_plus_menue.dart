// Der Plus-Knopf LINKS IN der Textblase und sein kleines Menü
// (NUTZERWUNSCH 21.12.2026).
//
// DER NUTZERWUNSCH: "Die Symbole über der Eingabe (Gluehbirne etc.)
// nehmen Platz weg: NEU gibt es einen PLUS-KNOPF LINKS IN DER
// TEXTBUBBLE (design-mäßig integriert, der Text läuft NICHT
// darüber). Das Plus öffnen ein kleines Menü mit: (a) 'Nachdenken
// an/aus' (Zustand sichtbar), (b) 'Bild hinzufügen' (NUR bei
// multimodalen Modellen sichtbar - es gibt noch keine solchen, also
// bleibt der Punkt versteckt, aber die Halterung fertig). Die alte
// Gluehbirne-Leiste entfällt damit."
//
// DER WEG: Der Knopf sitzt als Präfix INNERHALB der Blase des
// Eingabefeldes (siehe SecureComposer.knopfInBubble) - der Text
// beginnt rechts daneben und läuft nicht darüber. Er öffnet ein
// kleines Menü (kein eigenes Blatt, keine neue Fläche):
//   * "Nachdenken: an/aus" steht IMMER darin und zeigt seinen
//     Zustand (Häkchen UND Text) - die Denkstufe ist eine
//     Gesprächs-Einstellung und wirkt auf den nächsten Lauf (bei
//     Modellen, die nachdenken können),
//   * "Bild anhängen" erscheint NUR bei multimodalen Modellen
//     (Halterung für v0.12 - solche Modelle gibt es noch nicht).
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';

/// Die Einträge des Plus-Menüs.
enum _PlusEintrag { denken, bild }

/// Der Plus-Knopf mit seinem Menü (links in der Textblase).
class SanctuaryPlusKnopf extends StatelessWidget {
  const SanctuaryPlusKnopf({
    required this.denkstufe,
    required this.multimodal,
    required this.onDenkstufe,
    required this.onBild,
    super.key,
  });

  /// Ist die Denkstufe eingeschaltet (der Zustand im Menü)?
  final bool denkstufe;

  /// Kann das gewählte Modell Bilder lesen (dann gibt es "Bild
  /// anhängen" - bei allen heutigen Modellen bleibt der Punkt weg)?
  final bool multimodal;

  /// Schaltet die Denkstufe um.
  final VoidCallback onDenkstufe;

  /// Hängt ein Bild an (die Halterung für v0.12).
  final VoidCallback onBild;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      // EIGENER KNOTEN (container): der Knopf heißt, was er tut.
      container: true,
      button: true,
      label: L10n.t(context, 'sanctuary.plusMenue'),
      child: ExcludeSemantics(
        child: PopupMenuButton<_PlusEintrag>(
          padding: EdgeInsets.zero,
          tooltip: L10n.t(context, 'sanctuary.plusMenue'),
          onSelected: (eintrag) {
            switch (eintrag) {
              case _PlusEintrag.denken:
                onDenkstufe();
              case _PlusEintrag.bild:
                onBild();
            }
          },
          itemBuilder: (context) => <PopupMenuEntry<_PlusEintrag>>[
            // NACHDENKEN: immer da, mit sichtbarem Zustand (Häkchen
            // UND Text "an"/"aus" - auch für Screenreader eindeutig).
            CheckedPopupMenuItem<_PlusEintrag>(
              value: _PlusEintrag.denken,
              checked: denkstufe,
              child: Text(
                denkstufe
                    ? L10n.t(context, 'sanctuary.plusDenkenAn')
                    : L10n.t(context, 'sanctuary.plusDenkenAus'),
              ),
            ),
            // BILD: nur bei multimodalen Modellen (v0.12) - bis dahin
            // bleibt der Punkt versteckt, die Halterung ist fertig.
            if (multimodal)
              PopupMenuItem<_PlusEintrag>(
                value: _PlusEintrag.bild,
                child: Text(L10n.t(context, 'sanctuary.bildAnhaengen')),
              ),
          ],
          // DER KNOPF SELBST: schlank, damit die Blase einzeilig
          // bleibt (kein 48er-IconBlock als Präfix).
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(
              Icons.add,
              size: 22,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
