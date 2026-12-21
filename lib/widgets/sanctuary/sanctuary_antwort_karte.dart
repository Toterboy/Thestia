// Die Karte der jüngsten Modell-Antwort - mit ihren Aktionen
// (NUTZERWUNSCH 21.12.2026).
//
// DER NUTZERWUNSCH: "'Antwort verwerfen' (groß, rechts) ENTFERNEN.
// Stattdessen KLEINE Symbole LINKS unten an der Modell-Antwort:
// KOPIEREN (Zwischenablage, kurze Meldung), NEU GENERIEREN
// (Wiederholungspfeile, runder Kreis - lässt die Antwort neu
// erzeugen), LöSCHEN (Mülleimer). Daumen hoch/runter: bewusst
// NICHT." Und: "die Symbole links-bündig, die Antwort-Bubble bleibt
// aufraeumig".
//
// DER WEG: Die Blase bleibt, wie sie war (Absender über der Blase,
// Text darin) - unter dem Text steht eine ruhige Reihe mit den drei
// kleinen Symbolen, linksbündig und mit Namen für Screenreader. Sie
// erscheint erst, wenn der Lauf vorbei ist (während des Laufs gibt es
// nur "Abbrechen" an der Eingabe). Die Karte selbst bleibt bewusst
// dünn: die Handlungen leben im Bildschirm (Kopieren meldet sich,
// Neu generieren startet den Lauf neu, Löschen entfernt die Antwort).
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';

/// Die Antwort des Modells mit Kopieren, Neu generieren und Löschen.
class SanctuaryAntwortKarte extends StatelessWidget {
  const SanctuaryAntwortKarte({
    required this.text,
    required this.absender,
    required this.laeuft,
    this.onKopieren,
    this.onNeuGenerieren,
    this.onLoeschen,
    super.key,
  });

  /// Der Antwort-Text (NUR die Antwort - der Gedankengang steht
  /// getrennt darüber).
  final String text;

  /// Der Absender (der Anzeige-Name des Modells).
  final String absender;

  /// Schreibt die KI gerade (dann gibt es keine Aktionen)?
  final bool laeuft;

  /// Kopiert die Antwort in die Zwischenablage.
  final VoidCallback? onKopieren;

  /// Lässt die Antwort neu erzeugen.
  final VoidCallback? onNeuGenerieren;

  /// Löscht die Antwort.
  final VoidCallback? onLoeschen;

  /// Eine kleine Aktion links unten (mit Namen für Screenreader).
  Widget _aktion({
    required IconData icon,
    required String beschriftung,
    required VoidCallback? onPressed,
  }) {
    return Semantics(
      // EIGENER KNOTEN (container): die Aktion wird als Knopf mit
      // Namen gelesen ("Antwort kopieren") und nicht nur als Bild.
      container: true,
      button: true,
      label: beschriftung,
      child: ExcludeSemantics(
        child: IconButton(
          icon: Icon(icon),
          iconSize: 20,
          visualDensity: VisualDensity.compact,
          tooltip: beschriftung,
          onPressed: onPressed,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.78,
        ),
        child: Card(
          margin: const EdgeInsets.symmetric(vertical: 4),
          color: thema.colorScheme.surfaceContainerHighest,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // DER ABSENDER UND DIE BLASE - wie der Absendername im
                // Personen-Chat (NUTZERWUNSCH 20.12.2026: "das MODELL
                // ALS ABSENDER"). FÜR SCREENREADER: der Name ist der
                // Absender, klar vorlesbar ("Gemma 4 E2B schreibt: …").
                Semantics(
                  // EIGENER KNOTEN (container): die Beschriftung bleibt
                  // genau dieser Blase zugeordnet.
                  container: true,
                  label:
                      '$absender ${L10n.t(context, 'sanctuary.absenderSchreibt')}: $text',
                  child: ExcludeSemantics(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          absender,
                          style: thema.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: thema.colorScheme.primary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          text,
                          style: TextStyle(
                            color: thema.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // DIE AKTIONEN (NUTZERWUNSCH 21.12.2026): klein und
                // LINKS-bündig unter der Antwort - Kopieren, Neu
                // generieren, Löschen. Während des Laufs gibt es
                // nichts zu tun (dann läuft "Abbrechen" an der
                // Eingabe).
                if (!laeuft)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [
                        _aktion(
                          icon: Icons.copy_outlined,
                          beschriftung: L10n.t(
                            context,
                            'sanctuary.antwortKopieren',
                          ),
                          onPressed: onKopieren,
                        ),
                        _aktion(
                          icon: Icons.refresh,
                          beschriftung: L10n.t(context, 'sanctuary.antwortNeu'),
                          onPressed: onNeuGenerieren,
                        ),
                        _aktion(
                          icon: Icons.delete_outline,
                          beschriftung: L10n.t(
                            context,
                            'sanctuary.antwortLoeschen',
                          ),
                          onPressed: onLoeschen,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
