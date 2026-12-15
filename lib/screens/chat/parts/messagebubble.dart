// Der Teil '_MessageBubble'.
//
// DER WEG: Die Datei war zu lang (> 1000 Zeilen). Der Teil
// ist über `part` mit der Hauptdatei verbunden - so bleiben
// die privaten Namen (und der Zugriff auf die privaten Felder)
// unverändert.
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.

part of '../chat_detail_screen.dart';

/// Sprechende Blase für Text-, Bild- und Sprachnachrichten mit
/// Playback-Unterstützung für Voice.
///
/// Nutzerwunsch Gruppierung: [showName] blendet den Absendernamen über
/// der Bubble ein (neue Gruppe nach Senderwechsel, > 3 Minuten Abstand
/// oder max. 3 Nachrichten am Stück). Jede Nachricht bleibt in ihrer
/// eigenen Bubble und trägt eine kleine Zeitanzeige.
class _MessageBubble extends StatefulWidget {
  const _MessageBubble({
    required this.msg,
    required this.mine,
    required this.blurEnabled,
    required this.onReportImage,
    this.showName = false,
    this.senderName = '',
    this.onDelete,
    this.onAntwort,
    this.onAntwortZiel,
  });

  final Message msg;
  final bool mine;

  /// Bilder (fremder Seite) standardmäßig verpixelt anzeigen?
  final bool blurEnabled;

  /// Meldet dieses Bild als unangemessenen Inhalt.
  final void Function(Message msg) onReportImage;

  /// Namens-Header über der Bubble anzeigen (Gruppenstart)?
  final bool showName;

  /// Anzuzeigender Absendername (z. B. "Du" oder Partnername).
  final String senderName;

  /// "Für alle löschen" (nur eigene Textnachrichten).
  ///
  /// BEFUND (11.11.2026): Wie bei Whatsapp - die Nachricht wird für
  /// beide Seiten ungelesbar, mit einem Hinweis im Verlauf.
  final void Function(Message msg)? onDelete;

  /// Auf diese Nachricht ANTWORTEN (Audit 15.12.2026, Nutzerwunsch
  /// "Antwort auf den bisher abgespielten Bereich der Audio").
  ///
  /// Beim Antworten wird der "bisher abgespielte Bereich" als Ziel
  /// gemerkt - wo die Wiedergabe stand, als der Nutzer antwortete.
  final void Function(Message msg)? onAntwort;

  /// Tap auf ein ANTWORT-ZITAT: springt zur zitierten Nachricht (und
  /// bei Sprache an die zitierte Stelle).
  final void Function(String zielId, int bisSekunden)? onAntwortZiel;

  /// Uhrzeit (HH:mm) der Nachricht, lokal formatiert.
  ///
  /// Das Format-Objekt wird einmal pro State-Instanz erzeugt: `DateFormat.Hm()`
  /// löst bei jedem Aufruf die Locale neu auf - das war bei langen
  /// Verlaufen ein spürbarer Kostenfaktor (pro Bubble pro Build).
  static final DateFormat _timeFormat = DateFormat.Hm();

  String get _timeLabel {
    try {
      return _timeFormat.format(msg.timestamp.toLocal());
    } catch (_) {
      return '';
    }
  }

  @override
  State<_MessageBubble> createState() => _MessageBubbleState();
}

/// Das Antwort-Zitat über einer Bubble (Audit 15.12.2026).
///
/// DER WEG: klein, unaufdringlich, mit Tap zurück zur zitierten
/// Stelle. Bei Antworten auf eine Sprachnachricht steht der bespielte
/// Bereich dabei ("bis 0:42") - damit erkennt man, um WELCHEN Teil es
/// geht (der ganze Nutzerwunsch).
class _AntwortZitat extends StatelessWidget {
  const _AntwortZitat({required this.bisSekunden, required this.onTap});

  /// Das Ende des bespielten Bereichs (null = keine Sprachnachricht).
  final int? bisSekunden;

  /// Der Tap: zurück zur zitierten Nachricht.
  final VoidCallback onTap;

  String _fmt(int sekunden) {
    final m = sekunden ~/ 60;
    final s = (sekunden % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final bis = bisSekunden;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest
              .withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.reply_outlined,
              size: 14,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(width: 4),
            Text(
              bis == null
                  ? L10n.t(context, 'chat.replyZitat')
                  : L10n.tf(context, 'chat.replyZitatAudio', {
                      'bis': _fmt(bis),
                    }),
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: Theme.of(context).colorScheme.primary),
            ),
          ],
        ),
      ),
    );
  }
}
