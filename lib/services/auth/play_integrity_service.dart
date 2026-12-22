import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Play-Integrity-Attestierung für die Video-Verifizierung (v0.9.0,
/// Manipulationsschutz).
///
/// Nur Play-Builds auf Android fordern ein Token an (App + Gerät
/// echt?). Alles andere (F-Droid, iOS/Web, Fehler, Timeouts) liefert
/// null – der Aufrufer fällt dann auf die manuelle Queue zurück.
///
/// Wichtig: Clientseitig wird NICHTS entschieden. Token + Nonce gehen
/// an verify-account/action "auto", wo der Server das Verdict bei
/// Google prüft. Ein fehlgeschlagenes Verdict landet ebenfalls in
/// der manuellen Prüfung (fail-closed dorthin, nie harter Fehler).
class PlayIntegrityService {
  PlayIntegrityService._();

  static const MethodChannel _channel = MethodChannel('thestia/integrity');

  /// Darf diese Plattform überhaupt ein Token anfragen?
  ///
  /// Der Bildschirm braucht die Frage, bevor er die serverseitige Nonce
  /// holt (SECURITY-AUDIT 08.12.2026, H-4) - auf anderen Plattformen ist
  /// der ganze Weg sinnlos.
  static bool get plattformErlaubt =>
      !kIsWeb && Platform.isAndroid && !AppConstants.fdroidBuild;

  /// Fordert Token + Nonce an. Null = nicht verfügbar (kein harter
  /// Fehler, Aufrufer nutzt die manuelle Queue).
  ///
  /// [plattformErlaubt] überschreibt die Plattformfrage - der Test
  /// braucht den ganzen Weg (Nonce, Token, leere Antwort), läuft aber
  /// nicht auf Android. Ohne die Überschreibung gilt: nur Play-Builds
  /// auf Android fragen an (F-Droid, Web und Fehler nicht).
  ///
  /// [serverNonce] ist die serverseitig ausgegebene Nonce
  /// (SECURITY-AUDIT 08.12.2026, H-4): sie ist an den Nutzer gebunden
  /// und wird beim Auto-Aufruf einmalig verbraucht. Fehlt sie, erzeugt
  /// der Dienst eine lokale Nonce - der Server nimmt solche aber NICHT
  /// an, der Auto-Aufruf fällt dann in die manuelle Prüfung. Der
  /// Ersatz bleibt für Tests und alte Wege, er schafft kein Vertrauen.
  static Future<({String token, String nonce})?> requestToken({
    bool? plattformErlaubt,
    String? serverNonce,
  }) async {
    try {
      final erlaubt = plattformErlaubt ?? PlayIntegrityService.plattformErlaubt;
      if (!erlaubt) {
        return null;
      }
      final nonce = serverNonce ?? _newNonce();
      final token = await fetchViaChannel(nonce)
          .timeout(const Duration(seconds: 25), onTimeout: () => null);
      if (token == null || token.isEmpty) return null;
      return (token: token, nonce: nonce);
    } catch (_) {
      return null;
    }
  }

  /// Reiner Channel-Aufruf (testbar via gemocktem BinaryMessenger).
  static Future<String?> fetchViaChannel(String nonce) async {
    try {
      return await _channel.invokeMethod<String>('requestToken', {
        'nonce': nonce,
      });
    } on PlatformException catch (e) {
      appLog('[Integrity] nicht verfügbar: ${e.code}');
      return null;
    } catch (e) {
      appLog('[Integrity] Fehler: $e');
      return null;
    }
  }

  /// 32 Zufalls-Bytes, base64url (Nonce pro Verifizierung).
  static String _newNonce() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(32, (_) => rnd.nextInt(256));
    return base64UrlEncode(bytes);
  }
}
