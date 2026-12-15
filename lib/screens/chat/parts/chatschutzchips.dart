// Der Teil '_SchutzChips' (Audit 15.12.2026).
//
// DER WEG: Die Datei chatdetailaufbau.dart war über der Grenze von
// 1000 Zeilen (test/code_datei_groessen_test.dart). Die Schutz-
// Kennzeichen in der Kopfzeile (Weg der Nachricht + Post-Quanten-
// Schutz) sind ein eigenes kleines Stück - wie die anderen Teile über
// `part` mit dem Bildschirm verbunden.
//
// Der Test `code_datei_groessen_test` verhindert, dass die Hauptdatei
// wieder zu lang wird.
part of '../chat_detail_screen.dart';

/// Die Schutz-Kennzeichen neben dem Namen in der Kopfzeile.
///
/// DER WEG:
///   * "P2P" oder "E2E" sagt, WIE die Nachricht läuft (beide Wege
///     sind Ende-zu-Ende verschlüsselt - ein offenes Schloss wäre
///     irreführend),
///   * "PQ" erscheint, wenn die Unterhaltung über ZWEI
///     Verschlüsselungen läuft (Signal UND ML-KEM-768) - damit ist der
///     Post-Quanten-Schutz sichtbar, statt nur im Code zu stehen.
class _SchutzChips extends ConsumerWidget {
  const _SchutzChips({required this.p2pConnected, required this.partnerId});

  /// Läuft der direkte Kanal (P2P) - oder der Server-Weg (E2E)?
  final bool p2pConnected;

  /// Der Partner (für den PQ-Status der Unterhaltung).
  final String partnerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final pqAktiv = ref.read(encryptionServiceProvider).pqAktiv(partnerId);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: p2pConnected
              ? L10n.t(context, 'chat.verbindungP2P')
              : L10n.t(context, 'chat.verbindungE2E'),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              // NEUTRAL (07.12.2026, Betreiberbefund): vorher grün
              // (online) und orange (wartend) - daran war abzulesen,
              // ob die andere Person gerade in der App ist. Die Anzeige
              // zeigt jetzt nur noch den WEG: "P2P" direkt oder "E2E"
              // über den Server.
              color: scheme.secondaryContainer.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // BEIDE Wege sind Ende-zu-Ende verschlüsselt - ein
                // offenes Schloss wäre irreführend.
                Icon(Icons.lock, size: 13, color: scheme.onSecondaryContainer),
                const SizedBox(width: 4),
                Text(
                  p2pConnected ? 'P2P' : 'E2E',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: scheme.onSecondaryContainer,
                  ),
                ),
              ],
            ),
          ),
        ),
        // DER POST-QUANTEN-SCHUTZ: sichtbar, wenn die Nachrichten über
        // ZWEI Verschlüsselungen laufen (Signal UND ML-KEM-768).
        if (pqAktiv)
          Tooltip(
            message: L10n.t(context, 'chat.pqSchutz'),
            child: Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: scheme.tertiaryContainer.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.security,
                    size: 13,
                    color: scheme.onTertiaryContainer,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'PQ',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: scheme.onTertiaryContainer,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
