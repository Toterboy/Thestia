import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/utils/common/best_effort.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Service für den Versand von Bug-Reports per E-Mail über Brevo.
///
/// Sendet den Report an die Supabase Edge Function `send-bug-report`,
/// die ihrerseits die Brevo-API aufruft. Der Brevo-API-Key bleibt
/// serverseitig und ist nicht im App-Code enthalten.
class BrevoBugReportService {
  BrevoBugReportService._();

  /// Sendet einen Bug-Report an die Edge Function.
  ///
  /// [summary] wird nur verwendet, falls [description] leer ist.
  /// [base64Images] sind optionale, base64-kodierte Screenshots
  /// (maximal 5, serverseitig zusätzlich erzwungen).
  ///
  /// [mitDiagnose] hängt den Ausschnitt des internen Protokolls an
  /// (DiagnosePuffer, lib/utils/common/app_log.dart). DATENSCHUTZ:
  /// das passiert NUR, wenn der Nutzer es beim Senden ausdrücklich
  /// bestätigt hat - der Bug-Report-Bildschirm reicht den Wert seiner
  /// Einverständnis-Abfrage weiter (Standard: aus). Ohne diese
  /// Bestätigung verlässt nichts von den internen Meldungen das
  /// Gerät.
  Future<bool> submitBugReport({
    required String summary,
    String? description,
    List<String>? base64Images,
    bool mitDiagnose = false,
  }) async {
    try {
      final desc = (description?.trim() ?? '').isNotEmpty
          ? description!.trim()
          : summary.trim();

      if (desc.length > 5000) {
        appLog('[BREVO] Bug-Report abgelehnt: Beschreibung zu lang.');
        return false;
      }
      final images = base64Images?.take(5).toList() ?? const <String>[];

      // DER PROTOKOLL-AUSSCHNITT (22.12.2026): nur mit bestätigtem
      // Einverständnis - und nur, soweit in den Berichtstext noch Platz
      // ist (die Grenze von 5000 Zeichen gilt für den GESAMTEN Text,
      // serverseitig erzwungen).
      var berichtText = desc;
      if (mitDiagnose) {
        final ausschnitt = await DiagnosePuffer.ausschnitt();
        final mitAusschnitt = haengeDiagnoseAn(desc, ausschnitt);
        if (mitAusschnitt == desc && ausschnitt.trim().isNotEmpty) {
          appLog('[BREVO] Diagnose-Auszug ohne Platz - ohne ihn gesendet.');
        }
        berichtText = mitAusschnitt;
      }

      final deviceInfo = await _collectDeviceInfo();
      final userId = SupabaseService.currentUser?.id;

      final body = <String, dynamic>{
        'description': berichtText,
        'deviceInfo': deviceInfo,
      };

      if (userId != null) {
        body['userId'] = userId;
      }
      if (images.isNotEmpty) {
        body['images'] = [
          for (var i = 0; i < images.length; i++)
            {'name': 'screenshot_${i + 1}.jpg', 'content': images[i]},
        ];
      }

      // MIT ZEITLIMIT (15.11.2026): ohne Grenze blieb der Versand
      // stehen, wenn die Function keine Antwort bekam.
      final response = await SupabaseService.rufeEdgeFunktion(
        'send-bug-report',
        body: body,
      );

      if (response.status == 200) {
        appLog('[BREVO] Bug-Report akzeptiert.');
        return true;
      }

      final error = response.data is Map
          ? (response.data as Map)['error'] ?? 'Unbekannter Fehler'
          : response.status;
      appLog('[BREVO] Bug-Report abgelehnt: $error');
      return false;
    } catch (e) {
      appLog('[BREVO] Bug-Report fehlgeschlagen: $e');
      return false;
    }
  }

  /// Der Trenner zwischen Nutzertext und Protokoll-Ausschnitt im
  /// Berichtstext.
  static const String diagnoseTrenner = '--- Internes Protokoll ---';

  /// Hängt den Protokoll-Ausschnitt als abgesetzten Block an den Text.
  ///
  /// WARUM SO (22.12.2026): Der Bericht geht als EIN Text durch den
  /// bestehenden Kanal (Edge Function `send-bug-report`): dieselbe
  /// Nachricht landet in der Support-Mail und im Admin-Bildschirm,
  /// ohne dass am Server etwas geändert werden muss. Die Grenze von
  /// 5000 Zeichen (dort erzwungen) gilt für den GESAMTEN Text.
  ///
  /// DESHALB DIE REIHENFOLGE: Der Nutzertext bleibt unangetastet -
  /// er ist das, was der Nutzer gesagt hat. Passt der Ausschnitt nicht
  /// mehr daneben, fallen seine ÄLTESTEN Zeilen raus: die jüngsten
  /// Meldungen erklären den Fehler. Passt gar nichts mehr, geht der
  /// Bericht ohne Ausschnitt raus (das wird protokolliert).
  @visibleForTesting
  static String haengeDiagnoseAn(
    String text,
    String ausschnitt, {
    int maxLaenge = 5000,
  }) {
    if (ausschnitt.trim().isEmpty) return text;
    final kopf = '\n\n$diagnoseTrenner\n';
    final zeilen = ausschnitt.split('\n');
    String baue() => text + kopf + zeilen.join('\n');
    while (zeilen.isNotEmpty && baue().length > maxLaenge) {
      zeilen.removeAt(0);
    }
    return zeilen.isEmpty ? text : baue();
  }

  /// Sammelt grundlegende Geräteinformationen für den Report.
  ///
  /// NUTZERWUNSCH (27.10.2026): es soll nicht nur "Android" dastehen,
  /// sondern die GENAUE Version - "Android 16" statt "Android". Ohne die
  /// Version ist ein Report nicht zuordenbar, weil sich das Verhalten
  /// zwischen den Android-Versionen unterscheidet (Splash-Screen ab
  /// Android 12, Randverhalten ab Android 15).
  ///
  /// Ergänzt sind Gerätemodell und die App-Version: der Report nennt
  /// damit genau die Konstellation, in der der Fehler aufgetreten ist.
  Future<String> _collectDeviceInfo() async {
    final buffer = StringBuffer();
    if (kIsWeb) {
      buffer.writeln('Plattform: Web');
    } else {
      try {
        buffer.writeln('Plattform: ${Platform.operatingSystem}');
      } catch (_) {
        buffer.writeln('Plattform: unbekannt');
      }
    }

    // Genaue Systemversion.
    // Ohne die Angabe ist der Report trotzdem brauchbar.
    await bestEffort('writeln', () async {
      if (!kIsWeb && Platform.isAndroid) {
        final info = await DeviceInfoPlugin().androidInfo;
        buffer.writeln(
          'Android: ${info.version.release} (API ${info.version.sdkInt})',
        );
        buffer.writeln('Geraet: ${info.brand} ${info.model}');
      } else if (!kIsWeb && Platform.isIOS) {
        final info = await DeviceInfoPlugin().iosInfo;
        buffer.writeln('iOS: ${info.systemVersion}');
        buffer.writeln('Geraet: ${info.model}');
      }
    });

    // App-Version: zu welchem Build der Fehler gehört.
    await bestEffort('writeln', () async {
      final info = await PackageInfo.fromPlatform();
      buffer.writeln('App: ${info.version} (Build ${info.buildNumber})');
    });

    return buffer.toString().trim();
  }
}

/// Provider für den Brevo Bug-Report-Service.
final brevoBugReportServiceProvider = Provider<BrevoBugReportService>((ref) {
  return BrevoBugReportService._();
});
