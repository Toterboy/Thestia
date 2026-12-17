// Der Teil '_KiCheckSectionState'.
//
// DER WEG: Die Datei war zu lang (> 1000 Zeilen). Der Teil
// ist über `part` mit der Hauptdatei verbunden - so bleiben
// die privaten Namen (und der Zugriff auf die privaten Felder)
// unverändert.
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.

part of '../admin_screen.dart';

class _KiCheckSectionState extends ConsumerState<_KiCheckSection> {
  bool _prueft = false;
  bool _pruefungGestartet = false;
  ImageSafetyResult? _ergebnis;
  bool _bildFehlt = false;

  Future<void> _pruefe() async {
    setState(() {
      _prueft = true;
      _pruefungGestartet = true;
      _ergebnis = null;
      _bildFehlt = false;
    });
    // Die Bytes kommen aus dem Dienst-Cache - dieselben, die die
    // Miniatur zeigt (kein zweiter Abruf, kein doppeltes Rate-Limit).
    final bytes = await ref
        .read(photoModerationServiceProvider)
        .fetchReportedImage(widget.moderationId);
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      setState(() {
        _prueft = false;
        _bildFehlt = true;
      });
      return;
    }
    // Die lokale On-Device-KI. Liefert null, wenn das Modell auf
    // diesem Gerät nicht verfügbar ist (dann bleibt nur der eigene
    // Augenschein des Admins).
    final ergebnis = await ImageSafetyService.instance.classifyImage(bytes);
    if (!mounted) return;
    setState(() {
      _prueft = false;
      _ergebnis = ergebnis;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: _prueft ? null : _pruefe,
              icon: const Icon(Icons.psychology_alt_outlined),
              label: Text(L10n.t(context, 'admin.aiCheck')),
            ),
            // KI-Transparenz: dieser Befund stammt aus der lokalen
            // On-Device-KI des Admin-Geräts.
            if (_ergebnis != null) const AiBadge.localCompact(),
          ],
        ),
        if (_prueft) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(L10n.t(context, 'admin.aiCheckRunning'))),
            ],
          ),
        ],
        if (_bildFehlt) ...[
          const SizedBox(height: 8),
          Text(
            L10n.t(context, 'admin.aiCheckImageFailed'),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: Theme.of(context).colorScheme.error),
          ),
        ],
        // Ohne Modell auf diesem Gerät bleibt nur der eigene
        // Augenschein des Admins - das wird offen gesagt.
        if (_pruefungGestartet &&
            !_prueft &&
            !_bildFehlt &&
            _ergebnis == null) ...[
          const SizedBox(height: 8),
          Text(
            L10n.t(context, 'admin.aiCheckUnavailable'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        if (_ergebnis case final ergebnis?) ...[
          const SizedBox(height: 8),
          Text(
            ergebnis.isFlagged
                ? L10n.tf(context, 'admin.aiCheckInappropriate', {
                    'score': (ergebnis.criticalScore * 100).toStringAsFixed(0),
                  })
                : L10n.tf(context, 'admin.aiCheckAppropriate', {
                    'score': (ergebnis.criticalScore * 100).toStringAsFixed(0),
                  }),
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(fontWeight: FontWeight.w500),
          ),
        ],
      ],
    );
  }
}
