// Der Teil '_KiCheckSection'.
//
// DER WEG: Die Datei war zu lang (> 1000 Zeilen). Der Teil
// ist über `part` mit der Hauptdatei verbunden - so bleiben
// die privaten Namen (und der Zugriff auf die privaten Felder)
// unverändert.
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.

part of '../admin_screen.dart';

/// "KI-Prüfung" für ein gemeldetes Bild (Nutzerwunsch 17.12.2026).
///
/// Die Prüfung läuft LOKAL auf dem Gerät des Admins (On-Device-Modell,
/// ImageSafetyService) - das Bild verlässt dafür NICHT das Gerät und
/// geht auch nicht an einen Drittanbieter. Gezeigt wird der Befund als
/// "unangemessen: ja/nein (Score)".
class _KiCheckSection extends ConsumerStatefulWidget {
  const _KiCheckSection({required this.moderationId});

  /// Die photo_moderation-Zeile - die Bildbytes teilt sich dieser
  /// Knopf mit der Miniatur (_ReportedImage) über den Dienst-Cache.
  final int moderationId;

  @override
  ConsumerState<_KiCheckSection> createState() => _KiCheckSectionState();
}
