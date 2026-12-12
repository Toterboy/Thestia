import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Zeigt den QR-Code eines Nutzerprofils an.
///
/// Inhalt des QR-Codes (Deep Link): `thestia://code/<Kurzcode>`
///
/// AUDIT 4 (L1): Der Code trägt den rotierenden Kurzcode vom Server
/// (my_qr_share_code, Migration 251), NIEMALS die permanente User-ID.
/// Die UUID bleibt auf dem Gerät: ein fotografierter QR machte die
/// Person sonst über Tage und andere Flächen korrelierbar, und jeder
/// hätte einen nachgebauten QR mit fremder UUID drucken können (Likes
/// auf das Opfer umgelenkt). Der Kurzcode wechselt täglich.
///
/// Beim Scannen:
/// - App installiert → App öffnet, Code wird serverseitig aufgelöst
/// - Manuelle Eingabe desselben Codes in der App möglich
class QrProfileWidget extends StatelessWidget {
  const QrProfileWidget({
    super.key,
    required this.code,
    this.size = 220,
    this.showLabel = true,
  });

  /// Der rotierende Kurzcode (aus `my_qr_share_code`).
  final String code;

  final double size;
  final bool showLabel;

  String get _qrContent => 'thestia://code/$code';

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.1),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: QrImageView(
            data: _qrContent,
            version: QrVersions.auto,
            size: size,
            backgroundColor: Colors.white,
            eyeStyle: const QrEyeStyle(
              eyeShape: QrEyeShape.square,
              color: Color(0xFF1A1A2E),
            ),
            dataModuleStyle: const QrDataModuleStyle(
              dataModuleShape: QrDataModuleShape.square,
              color: Color(0xFF1A1A2E),
            ),
          ),
        ),
        if (showLabel) ...[
          const SizedBox(height: 16),
          Text(
            'Scanne diesen Code, um mich\nzu finden und anzuschreiben.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }
}
