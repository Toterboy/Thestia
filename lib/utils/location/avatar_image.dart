import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/utils/chat/exif_stripper.dart';
import 'package:thestia/widgets/profile/profile_avatar_box.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Profilbild auswählen und interaktiv quadratisch zuschneiden.
///
/// Wird von der Einrichtung ("Dein Profil") und "Profil bearbeiten"
/// genutzt, damit beide identisch funktionieren. Gibt null zurück, wenn
/// der Nutzer abgebrochen hat. [context] ist optional und färbt den
/// Crop-Screen im aktiven Theme.
///
/// NUTZERWUNSCH (14.12.2026): "Es soll nach dem Zuschneiden des Bildes
/// eine Vorschau des Profilbildes geben, wobei man dann nochmal zum
/// Zuschneiden zurückkehren kann oder bestätigen kann. Einfach weil das
/// Format im Profil länglich und nicht quadratisch ist."
///
/// DER WEG: Der Zuschnitt ist quadratisch (1:1 - die Avatare werden
/// auch kreisförmig gezeigt), die ANZEIGE im Profil ist aber länglich
/// ([ProfileAvatarBox], 118x152, BoxFit.cover). Was man zuschneidet,
/// sieht man deshalb im Profil ZUM TEIL NICHT - oben und unten wird
/// beschnitten. Die Vorschau zeigt jetzt GENAU die Profilform (dieselbe
/// Komponente, die alle Profilstellen benutzen), mit zwei Wegen:
/// "Neu zuschneiden" führt zurück in den Crop-Screen, "Bestätigen"
/// nimmt das Bild so.
Future<Uint8List?> pickAndCropAvatar([BuildContext? context]) async {
  // Farben VOR den async-Aufrufen lesen (keine Context-Nutzung nach Gaps).
  final scheme = context == null ? null : Theme.of(context).colorScheme;
  final brand = scheme?.primary ?? const Color(0xFFE9457B);
  final picker = ImagePicker();
  final picked = await picker.pickImage(
    source: ImageSource.gallery,
    maxWidth: 2048,
    maxHeight: 2048,
    imageQuality: 90,
  );
  if (picked == null) return null;

  // Schleife: der Kreis "zuschneiden - Vorschau" darf beliebig oft
  // durchlaufen werden, bis bestätigt oder abgebrochen wird.
  while (true) {
    // Quadratischer Zuschnitt (1:1) - Avatare werden kreisförmig gezeigt.
    final cropped = await ImageCropper().cropImage(
      sourcePath: picked.path,
      aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1),
      compressFormat: ImageCompressFormat.jpg,
      compressQuality: 85,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: 'Bild zuschneiden',
          toolbarColor: brand,
          toolbarWidgetColor: scheme?.onPrimary ?? Colors.white,
          activeControlsWidgetColor: brand,
          lockAspectRatio: true,
          hideBottomControls: false,
        ),
        IOSUiSettings(
          title: 'Bild zuschneiden',
          aspectRatioLockEnabled: true,
          resetAspectRatioEnabled: false,
          aspectRatioPickerButtonHidden: true,
        ),
      ],
    );
    if (cropped == null) return null;

    final roh = await cropped.readAsBytes();
    if (kDebugMode) {
      appLog('[AvatarImage] zugeschnitten: ${roh.length} Bytes');
    }
    // Audit M-21: EXIF (GPS, Geräteinfos) explizit entfernen - der Avatar
    // wird an Matches ausgeliefert. Fail-closed: Ohne erfolgreiches
    // Re-Encoding wird kein Bild hochgeladen.
    final bytes = await stripImageMetadata(roh);
    if (bytes == null) return null;

    // Ohne Context (Hintergrundfluss) keine Vorschau möglich.
    if (context == null || !context.mounted) return bytes;

    final entscheidung = await zeigeAvatarVorschau(context, bytes);
    if (entscheidung == 'ok') return bytes;
    if (entscheidung == null) return null; // Abbruch = Bild verworfen.
    // 'crop': nochmal zuschneiden - dieselbe Quelle, der Kreis beginnt
    // wieder beim Crop-Screen.
  }
}

/// Zeigt das Bild so, wie das Profil es zeigt - mit den Wegen
/// "Neu zuschneiden" und "Bestätigen".
///
/// Rückgabe: 'ok' | 'crop' | null (abgebrochen).
Future<String?> zeigeAvatarVorschau(BuildContext context, Uint8List bytes) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(L10n.t(ctx, 'profile.edit.photoPreviewTitle')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // DIESELBE Komponente wie überall im Profil (118x152,
          // BoxFit.cover) - die Vorschau kann damit nicht abweichen
          // von dem, was andere zu sehen bekommen.
          ProfileAvatarBox(bytes: bytes, placeholderIcon: Icons.person),
          const SizedBox(height: 12),
          Text(
            L10n.t(ctx, 'profile.edit.photoPreviewHint'),
            style: Theme.of(ctx).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
      // NUTZERWUNSCH (14.12.2026): Buttons mittig statt rechts.
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop('crop'),
          child: Text(L10n.t(ctx, 'profile.edit.photoPreviewCrop')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop('ok'),
          child: Text(L10n.t(ctx, 'profile.edit.photoPreviewOk')),
        ),
      ],
    ),
  );
}
