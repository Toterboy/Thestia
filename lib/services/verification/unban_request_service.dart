import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/services/auth/auth_exception.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Service für Entsperrungsanträge gesperrter E-Mail-Adressen.
///
/// Sendet den Antrag an die Edge Function `request-unban`, die ihrerseits
/// die Brevo-API aufruft. Der Nutzer ist bewusst NICHT eingeloggt (Konto
/// gesperrt) – die Funktion akzeptiert nur E-Mails, die wirklich in
/// public.banned_emails stehen, und ist serverseitig gedrosselt.
class UnbanRequestService {
  UnbanRequestService._();

  /// Sendet einen Entsperrungsantrag für [email] mit [reason].
  ///
  /// Wirft [AppException] bei Fehlern (ungültige Eingabe, Rate-Limit,
  /// Netzwerk/Server).
  Future<void> submitUnbanRequest({
    required String email,
    required String reason,
  }) async {
    try {
      // MIT ZEITLIMIT (15.11.2026): ohne Grenze blieb der Aufruf
      // stehen und der Nutzer wartete auf eine Antwort, die nicht kam.
      final response = await SupabaseService.rufeEdgeFunktion(
        'request-unban',
        body: {'email': email.trim(), 'reason': reason.trim()},
      );

      if (response.status == 200) {
        appLog('[UNBAN] Entsperrungsantrag akzeptiert.');
        return;
      }

      final error = response.data is Map
          ? (response.data as Map)['error'] ?? 'Unbekannter Fehler'
          : 'Unbekannter Fehler';
      appLog('[UNBAN] Entsperrungsantrag abgelehnt: $error');
      throw AppException(error.toString());
    } on AppException {
      rethrow;
    } catch (e) {
      appLog('[UNBAN] Entsperrungsantrag fehlgeschlagen: $e');
      throw AppException(
        'Der Antrag konnte nicht gesendet werden. '
        'Bitte versuche es später erneut.',
      );
    }
  }
}

/// Provider für den Entsperrungsantrag-Service.
final unbanRequestServiceProvider = Provider<UnbanRequestService>((ref) {
  return UnbanRequestService._();
});
