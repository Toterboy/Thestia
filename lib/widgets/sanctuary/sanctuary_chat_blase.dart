// Die Chatblase des KI-Chats (NUTZERWUNSCH 18.12.2026): "Der Screen
// mit dem Chat sieht nicht so cool aus. Der Chat soll mehr wie der Chat
// mit anderen echten Personen aufgebaut sein."
//
// DER WEG: Die Blasen des PERSONEN-Chats
// (lib/screens/chat/parts/messagebubble.dart) sind private Teile des
// dortigen Bildschirms. Hier steht die eigene, kleine Blase in
// derselben Sprache - eigene Nachrichten rechts und dunkel, die der KI
// links und hell - bewusst ohne Abhängigkeit von jenem Bildschirm
// (kleine gemeinsame Bausteine dürfen ausgelagert werden, wenn es sauber
// bleibt; eine Verrenkung über `part` in einen fremden Screen wäre es
// nicht).
//
// NUTZERWUNSCH (20.12.2026): "Die Modell-Antworten sollen das MODELL
// ALS ABSENDER zeigen (wie eine Person im Chat) - z. B. 'Gemma 4 E2B'
// … über/in der Blase, statt des heutigen Sammel-Labels. Der
// Nutzer-Seite bleibt 'Du'." Jede Blase trägt deshalb einen
// Absender-Namen - beim Modellwechsel mitten im Gespräch zeigt jede
// Blase das Modell, das sie geschrieben hat. Screenreader lesen den
// Namen als Absender vor (Semantics: "Gemma 4 E2B schreibt: …").
//
// NUTZERWUNSCH (20.12.2026, Gedankengang): Gehört zu einer KI-Nachricht
// ein Gedankengang, steht er als aufklappbares Element ÜBER der Blase
// (siehe SanctuaryGedankengang) - die Blase selbst trägt nur die
// eigentliche Antwort.
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_gedankengang.dart';

/// Eine Chatblase: eine Nachricht des Menschen oder der KI.
class SanctuaryChatBlase extends StatelessWidget {
  const SanctuaryChatBlase({
    super.key,
    required this.text,
    required this.istNutzer,
    this.absender,
    this.gedanke,
    this.gedankeDauer,
  });

  /// Der Text der Nachricht.
  final String text;

  /// Ist das eine eigene Nachricht (rechts und dunkel)?
  final bool istNutzer;

  /// Der Absender-Name (der Anzeige-Name des Modells bei KI-Nachrichten
  /// - sonst null, dann steht "Du" bzw. der KI-Name).
  final String? absender;

  /// Der Gedankengang zur Nachricht (Denkstufe an, sonst null).
  final String? gedanke;

  /// Wie lange das Modell nachgedacht hat (in Sekunden, sonst null).
  ///
  /// NUTZERWUNSCH (21.12.2026): "Nachgedacht für X Sekunden" - die
  /// Dauer steht im aufklappbaren Gedankengang-Element.
  final int? gedankeDauer;

  /// Der Name über der Blase (für Anzeige und Screenreader).
  String _name(BuildContext context) {
    if (istNutzer) return L10n.t(context, 'sanctuary.absenderDu');
    final name = absender;
    return (name == null || name.trim().isEmpty)
        ? L10n.t(context, 'sanctuary.kiAbsender')
        : name;
  }

  @override
  Widget build(BuildContext context) {
    // DIE FARBEN WIE IM PERSONEN-CHAT: eigene Nachrichten in der
    // Primärfarbe mit weißer Schrift, die der KI in der hellen Fläche
    // mit ruhiger Schrift.
    final color = istNutzer
        ? Theme.of(context).colorScheme.primary
        : Theme.of(context).colorScheme.surfaceContainerHighest;
    final textColor = istNutzer
        ? Colors.white
        : Theme.of(context).colorScheme.onSurfaceVariant;
    final name = _name(context);
    final gedankeText = gedanke?.trim() ?? '';
    // EINE REINE DENK-NACHRICHT (abgebrochener Lauf): dann gibt es nur
    // das Gedankengang-Element und KEINE leere Blase.
    final hatText = text.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // DER GEDANKENGANG: aufklappbar über der Blase (nur KI-Nachrichten
        // und nur, wenn es einen gibt).
        if (!istNutzer && gedankeText.isNotEmpty)
          SanctuaryGedankengang(text: gedankeText, dauer: gedankeDauer),
        // DER ABSENDER UND DIE BLASE: der Name steht wie im Personen-
        // Chat über seiner Blase.
        if (hatText)
          Semantics(
            // FÜR SCREENREADER: der Name ist der Absender, nicht nur eine
            // Überschrift (NUTZERWUNSCH 20.12.2026) - deshalb lesen die
            // Hilfsmittel "Gemma 4 E2B schreibt: …" als ein Ganzes.
            // EIGENER KNOTEN (container): die Beschriftung bleibt genau
            // dieser Blase zugeordnet.
            container: true,
            label:
                '$name ${L10n.t(context, 'sanctuary.absenderSchreibt')}: $text',
            child: ExcludeSemantics(
              child: Align(
                alignment: istNutzer
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: Column(
                  crossAxisAlignment: istNutzer
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(
                        left: 12,
                        right: 12,
                        top: 4,
                      ),
                      child: Text(
                        name,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    Container(
                      margin: const EdgeInsets.symmetric(vertical: 2),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      // Nicht die ganze Breite - wie in einem echten Chat
                      // bleibt die Blase am Rand stehen.
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.sizeOf(context).width * 0.78,
                      ),
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Text(text, style: TextStyle(color: textColor)),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
