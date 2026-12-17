// Der Teil '_ReportedImage'.
//
// DER WEG: Die Datei war zu lang (> 1000 Zeilen). Der Teil
// ist über `part` mit der Hauptdatei verbunden - so bleiben
// die privaten Namen (und der Zugriff auf die privaten Felder)
// unverändert.
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.

part of '../admin_screen.dart';

/// Das gemeldete Bild in einer Zeile der Foto-Moderation
/// (Nutzerwunsch 17.12.2026).
///
/// Die Bytes kommen über die Edge Function `admin-reported-image`
/// (JWT + is_admin-Check, service_role) - der Bucket `reported-images`
/// hat bewusst keine Client-Policy, ein Signed-URL-Weg wie bei den
/// Einsprüchen (_SignedAppealImage) ist hier nicht möglich. Die
/// Anfrage wird pro Widget-Instanz gecacht (und im Dienst noch einmal
/// je Zeile - die KI-Prüfung braucht dieselben Bytes).
///
/// Tippen vergrößert das Bild (der Betreiber soll es sich genau
/// ansehen können).
class _ReportedImage extends ConsumerStatefulWidget {
  const _ReportedImage({required this.moderationId});

  /// Die photo_moderation-Zeile - der Pfad selbst bleibt serverseitig.
  final int moderationId;

  @override
  ConsumerState<_ReportedImage> createState() => _ReportedImageState();
}
