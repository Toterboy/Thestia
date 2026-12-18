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
import 'package:flutter/material.dart';

/// Eine Chatblase: eine Nachricht des Menschen oder der KI.
class SanctuaryChatBlase extends StatelessWidget {
  const SanctuaryChatBlase({
    super.key,
    required this.text,
    required this.istNutzer,
  });

  /// Der Text der Nachricht.
  final String text;

  /// Ist das eine eigene Nachricht (rechts und dunkel)?
  final bool istNutzer;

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

    return Align(
      alignment: istNutzer ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        // Nicht die ganze Breite - wie in einem echten Chat bleibt die
        // Blase am Rand stehen.
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.78,
        ),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(text, style: TextStyle(color: textColor)),
      ),
    );
  }
}
