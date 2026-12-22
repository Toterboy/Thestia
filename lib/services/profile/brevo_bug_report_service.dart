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
  Future<bool> submitBugReport({
    required String summary,
    String? description,
    List<String>? base64Images,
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

      final deviceInfo = await _collectDeviceInfo();
      final userId = SupabaseService.currentUser?.id;

      final body = <String, dynamic>{
        'description': desc,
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
