// Der Teil '_ReportedImageState'.
//
// DER WEG: Die Datei war zu lang (> 1000 Zeilen). Der Teil
// ist über `part` mit der Hauptdatei verbunden - so bleiben
// die privaten Namen (und der Zugriff auf die privaten Felder)
// unverändert.
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.

part of '../admin_screen.dart';

class _ReportedImageState extends ConsumerState<_ReportedImage> {
  Future<Uint8List?>? _bytesFuture;
  int? _geladeneId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sicherLaden();
  }

  @override
  void didUpdateWidget(covariant _ReportedImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.moderationId != widget.moderationId) _sicherLaden();
  }

  void _sicherLaden() {
    if (_geladeneId == widget.moderationId && _bytesFuture != null) return;
    _geladeneId = widget.moderationId;
    _bytesFuture = ref
        .read(photoModerationServiceProvider)
        .fetchReportedImage(widget.moderationId);
  }

  /// Das Bild vergrößert anzeigen - der Betreiber soll Details erkennen
  /// können. Die Bytes sind schon da (kein zweiter Abruf).
  void _zeigeGross(Uint8List bytes) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: GestureDetector(
          onTap: () => Navigator.of(ctx).pop(),
          child: InteractiveViewer(
            maxScale: 4,
            child: Image.memory(
              bytes,
              fit: BoxFit.contain,
              // Wie überall: dekodiert wird nie die volle Auflösung
              // (Decompression-Bombe-Schutz).
              cacheWidth: 1200,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final future = _bytesFuture;
    if (future == null) {
      return const ColoredBox(
        color: Color(0x22000000),
        child: Icon(Icons.image_not_supported),
      );
    }
    return FutureBuilder<Uint8List?>(
      future: future,
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) {
          return const ColoredBox(
            color: Color(0x22000000),
            child: Icon(Icons.image_not_supported),
          );
        }
        return Tooltip(
          message: L10n.t(context, 'admin.reportImageTooltip'),
          child: GestureDetector(
            onTap: () => _zeigeGross(bytes),
            child: Image.memory(
              bytes,
              fit: BoxFit.cover,
              // Das Miniatur: dreifache Dichte reicht für 96 logische
              // Pixel - und dekodiert wird nie die volle Auflösung.
              cacheWidth: 96 * 3,
              errorBuilder: (context, _, _) => const ColoredBox(
                color: Color(0x22000000),
                child: Icon(Icons.image_not_supported),
              ),
            ),
          ),
        );
      },
    );
  }
}
