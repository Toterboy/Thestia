// Der Teil '_AntwortLeiste' (Audit 15.12.2026).
//
// DER WEG: Die Datei chatdetailaufbau.dart war über der Grenze von
// 1000 Zeilen. Die Antwort-Leiste (die zeigt, WORAUF die nächste
// Nachricht antwortet) ist ein eigenes kleines Stück - wie
// _VoiceMessage und die anderen Teile über `part` verbunden.
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.
part of '../chat_detail_screen.dart';

/// Die Leiste über der Eingabe, die das ANTWORT-ZIEL zeigt
/// (Audit 15.12.2026, Nutzerwunsch "Antwort auf den bisher
/// abgespielten Bereich der Audio").
///
/// DER WEG: Bei Antworten auf eine Sprachnachricht steht der
/// bespielte Bereich dabei ("bis 0:42") - damit erkennt man, um
/// WELCHEN Teil es geht. Der X-Knopf wirft das Ziel weg.
class _AntwortLeiste extends StatelessWidget {
  const _AntwortLeiste({required this.bisSekunden, required this.onWeg});

  /// Das Ende des bespielten Bereichs (null = keine Sprachnachricht).
  final int? bisSekunden;

  /// Der X-Knopf: Antwort-Ziel verwerfen.
  final VoidCallback onWeg;

  /// Sekunden als m:ss.
  static String _fmt(int sekunden) {
    final m = sekunden ~/ 60;
    final s = (sekunden % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final bis = bisSekunden;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            Icons.reply_outlined,
            size: 16,
            color: Theme.of(context).colorScheme.onSecondaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              bis == null
                  ? L10n.t(context, 'chat.replyLeiste')
                  : L10n.tf(context, 'chat.replyLeisteAudio', {
                      'bis': _fmt(bis),
                    }),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSecondaryContainer,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close, size: 18),
            tooltip: L10n.t(context, 'chat.replyWeg'),
            onPressed: onWeg,
          ),
        ],
      ),
    );
  }
}
