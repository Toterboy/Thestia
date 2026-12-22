import 'package:thestia/utils/common/best_effort.dart';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Audit M-17: Entschlüsselte Voice-Notes (`thestia_incoming_*.m4a`,
/// historisch `wisp_incoming_*.m4a`) wurden in
/// das System-Temp-Verzeichnis geschrieben und NIE gelöscht - der
/// E2E-Versprechen ("Inhalte existieren nur im Speicher") wurde damit am
/// Ruhe-Zustand untergraben.
///
/// SICHERHEITSPRÜFUNG (01.12.2026): Dieselbe Lücke galt für die
/// ÜBERLEBENSRESTE zweier weiterer Pfade - nach einem Absturz/Abbruch
/// blieben sie liegen:
///   * `thestia_call_*.m4a`   die empfangenen Sprachpakete eines Anrufs
///     (entschlüsselt, zur Wiedergabe ins Temp geschrieben),
///   * `thestia_ptt_*.m4a`    das "Sprechen"-Mikrofon des Anrufs,
///   * `thestia_voice_*.m4a`  die eigene Sprachnachricht vor dem
///     Versand.
/// Die regulären Pfade löschen ihre Dateien sofort (call_screen,
/// chatsprache) - hier geht es um den garantierten Aufräum-Lauf für
/// den Fall, dass DAS nicht mehr dazu kam.
///
/// AUDIT 15.12.2026: Die Sprachnachrichten liegen jetzt
/// VERSCHLÜSSELT auf der Platte (`.enc`, SichereAudiodatei) und der
/// Klartext entsteht nur kurz zur Wiedergabe (`thestia_play_*.m4a`).
/// Beide Formen gehören zum Aufräumen: die Chiffre, weil sie ohne
/// Schlüssel nutzlos ist, und die Klartext-Reste nach einem Absturz
/// MITTEN in der Wiedergabe.
///
/// Diese Utility löscht alle entschlüsselten Temp-Audio-Reste. Sie wird
/// aufgerufen:
/// - bei der Account-Löschung ([AuthNotifier.deleteAccount]),
/// - optional beim App-Start (Aufräumen alter Reste).
///
/// Die eigentliche Prävention passiert in chat_detail_screen.dart: Die
/// Datei wird nach der Wiedergabe/ beim Verlassen des Chats sofort
/// entfernt; hier handelt es sich um den garantierten Aufräum-Lauf.
Future<void> cleanupDecryptedTempFiles() async {
  try {
    final dir = await getTemporaryDirectory();
    if (!await dir.exists()) return;
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      final passtPraefix =
          name.startsWith('thestia_incoming_') ||
          name.startsWith('wisp_incoming_') ||
          name.startsWith('thestia_call_') ||
          name.startsWith('thestia_ptt_') ||
          name.startsWith('thestia_voice_') ||
          name.startsWith('thestia_play_');
      if (passtPraefix && (name.endsWith('.m4a') || name.endsWith('.enc'))) {
        // Einzelne Datei gesperrt -> überspringen, Rest weiter aufräumen.
        await bestEffort('delete', () async {
          await entity.delete();
        });
      }
    }
  } catch (e) {
    if (kDebugMode) appLog('[TEMP_CLEANUP] fehlgeschlagen: $e');
  }
}
