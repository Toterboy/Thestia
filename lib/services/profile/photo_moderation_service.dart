import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:thestia/models/verification/photo_moderation_models.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/services/server/huggingface_service.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Service für die Moderations-VERWALTUNG (Admin-Queue, Bild-Meldungen).
///
/// STAND (Audit 4, H8): Die AKTIVE Foto-Moderation läuft on-device bei
/// der Bildauswahl (ImageSafetyService, ONNX) - flaggte Bilder verlassen
/// das Gerät nicht, der Einspruch-Flow holt die Admin-Freigabe ein.
/// Der Hugging-Face-Pfad ([checkNudityContent]) ist DORMANT
/// (Feature-Flag `nsfwModerationEnabled` aus, Betreiber-Entscheidung:
/// Nutzerbilder nicht an Dritte). Die Queue (photo_moderation) füllt
/// die Edge Function report-image bei Chat-Bild-Meldungen (seit Audit 4,
/// H5 wieder zuverlässig - der Insert-Trigger war service-blind).
class PhotoModerationService {
  PhotoModerationService(this._supabase);

  final SupabaseClient _supabase;

  static const int _maxViolationsIn24h = 3;
  static const Duration _violationWindow = Duration(hours: 24);

  /// Prüft ein Bild auf Nacktinhalt.
  ///
  /// Feature-Flag (Betreiber-Entscheidung): Ist die NSFW-Moderation
  /// deaktiviert (AppConstants.nsfwModerationEnabled = false), wird das
  /// Bild sofort freigegeben – OHNE Prüfung und OHNE photo_moderation-
  /// DB-Eintrag (keine Admin-Warteschlange, keine Datenhoarder-Einträge).
  Future<ModerationResult> checkNudityContent({
    required String userId,
    required Uint8List imageBytes,
  }) async {
    if (!AppConstants.nsfwModerationEnabled) {
      return const ModerationResult(approved: true);
    }

    final hash = sha256.convert(imageBytes).toString();

    final result = await HuggingFaceService.checkImage(imageBytes);

    // In Supabase persistieren.
    try {
      await _supabase.from('photo_moderation').insert({
        'user_id': userId,
        'photo_hash': hash,
        'status': result.isSafe
            ? 'approved'
            : (result.needsReview ? 'pending_review' : 'rejected'),
        'hf_categories': jsonEncode(result.categories),
        'hf_label': result.label,
      });
    } catch (e) {
      appLog('[PhotoModeration] DB-Insert fehlgeschlagen: $e');
    }

    if (result.isSafe) {
      return const ModerationResult(approved: true);
    }

    if (result.needsReview) {
      return const ModerationResult(
        approved: false,
        needsReview: true,
        reason: 'Moderation temporär nicht verfügbar, Foto wird geprüft.',
        type: PhotoModerationType.otherViolation,
      );
    }

    // NSFW erkannt → Verwarnung zählen.
    final shouldBan = await _recordViolation(userId);

    if (shouldBan) {
      return const ModerationResult(
        approved: false,
        reason: 'Wiederholter Verstoß: Konto gesperrt.',
        type: PhotoModerationType.nudityContent,
      );
    }

    return const ModerationResult(
      approved: false,
      reason: 'Unangemessener Inhalt erkannt. Bei wiederholten Verstößen wird dein Konto gesperrt.',
      type: PhotoModerationType.nudityContent,
    );
  }

  /// Zählt einen Verstoß und prüft, ob Auto-Bann greift (3× in 24h).
  Future<bool> _recordViolation(String userId) async {
    final now = DateTime.now();
    final cutoff = now.subtract(_violationWindow);

    try {
      final response = await _supabase
          .from('photo_moderation')
          .select('id')
          .eq('user_id', userId)
          .eq('status', 'rejected')
          .gte('created_at', cutoff.toIso8601String());

      final violationCount = (response as List<dynamic>).length + 1;
      return violationCount >= _maxViolationsIn24h;
    } catch (e) {
      appLog('[PhotoModeration] Violation-Count fehlgeschlagen: $e');
      return false;
    }
  }

  // =========================================================================
  // FaceMatch (noch nicht implementiert)
  // =========================================================================

  /// NICHT IMPLEMENTIERT: FaceMatch benötigt FaceNet/ArcFace + Embedding-DB
  /// und ist ein eigenständiges Projekt. Kein Hugging-Face-Modell bietet
  /// Face-Matching als Hosted-Service an.
  ///
  /// Fail-closed (Audit M9): Gibt `false` zurück, bis eine echte
  /// Implementierung existiert. Der frühere Mock (`return true`) hätte
  /// eine nicht vorhandene Verifizierung vorgetäuscht.
  Future<bool> checkFaceMatch({
    required String userId,
    required String photoUrl,
    required String verificationVideoPath,
  }) async {
    return false; // Kein automatisches Bestehen ohne echte Prüfung.
  }

  // =========================================================================
  // Admin-Funktionen
  // =========================================================================

  /// Holt alle pending-review-Einträge für den Admin.
  Future<List<Map<String, dynamic>>> fetchPendingReviews() async {
    try {
      final response = await _supabase
          .from('photo_moderation')
          .select('*, user:profiles(name)')
          .eq('status', 'pending_review')
          .order('created_at', ascending: false)
          .limit(50);

      return (response as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    } catch (e) {
      appLog('[PhotoModeration] Admin-Fetch fehlgeschlagen: $e');
      return [];
    }
  }

  // =========================================================================
  // Admin: das gemeldete Bild (Nutzerwunsch 17.12.2026)
  // =========================================================================

  /// Bildbytes-Cache pro Moderations-Zeile.
  ///
  /// DER GRUND: Die Zeile zeigt das Bild UND einen KI-Prüf-Knopf - beide
  /// brauchen dieselben Bytes. Ohne Cache gingen pro Zeile zwei Abrufe
  /// an die Edge Function (jeder zählt gegen ihr Rate-Limit).
  final Map<int, Future<Uint8List?>> _gemeldeteBilder =
      <int, Future<Uint8List?>>{};

  /// Holt die Bildbytes des gemeldeten Bildes (nur für Admins).
  ///
  /// Der Zugriff läuft bewusst NICHT über Storage-Signed-URLs: der
  /// Bucket `reported-images` ist ohne Policy gesperrt (nur
  /// service_role). Die Edge Function `admin-reported-image` prüft JWT
  /// + profiles.is_admin serverseitig und liefert die Bytes.
  ///
  /// Liefert `null`, wenn kein Bild hinterlegt ist oder der Abruf
  /// scheitert (Fehler werden geloggt). Fehlgeschlagene Abrufe werden
  /// NICHT gecacht - ein erneuter Versuch (z. B. nach einem Neuladen
  /// der Liste) soll greifen.
  Future<Uint8List?> fetchReportedImage(int moderationId) {
    final vorhanden = _gemeldeteBilder[moderationId];
    if (vorhanden != null) return vorhanden;
    final ladevorgang = _ladeGemeldetesBild(moderationId);
    _gemeldeteBilder[moderationId] = ladevorgang;
    return ladevorgang.then((bytes) {
      if (bytes == null) _gemeldeteBilder.remove(moderationId);
      return bytes;
    });
  }

  Future<Uint8List?> _ladeGemeldetesBild(int moderationId) async {
    try {
      final response = await SupabaseService.rufeEdgeFunktion(
        'admin-reported-image',
        body: {'moderationId': moderationId},
      );
      if (response.status != 200) {
        appLog(
          '[PhotoModeration] Gemeldetes Bild nicht abrufbar '
          '(Status ${response.status}).',
        );
        return null;
      }
      final data = (response.data as Map).cast<String, dynamic>();
      final b64 = data['imageBase64'] as String? ?? '';
      if (b64.isEmpty) return null;
      return Uint8List.fromList(base64Decode(b64));
    } catch (e) {
      appLog('[PhotoModeration] Gemeldetes Bild nicht abrufbar: $e');
      return null;
    }
  }

  /// Admin: Foto genehmigen.
  Future<void> approvePhoto(int moderationId, String adminUserId) async {
    await _supabase
        .from('photo_moderation')
        .update({
          'status': 'approved',
          'reviewed_at': DateTime.now().toIso8601String(),
          'reviewed_by': adminUserId,
        })
        .eq('id', moderationId);
  }

  /// Admin: Foto ablehnen.
  Future<void> rejectPhoto(int moderationId, String adminUserId) async {
    await _supabase
        .from('photo_moderation')
        .update({
          'status': 'rejected',
          'reviewed_at': DateTime.now().toIso8601String(),
          'reviewed_by': adminUserId,
        })
        .eq('id', moderationId);
  }
}

/// Ergebnis einer Moderations-Prüfung.
class ModerationResult {
  final bool approved;
  final bool needsReview; // Timeout → pending_review, kein sofortiger Send
  final String? reason;
  final PhotoModerationType? type;

  const ModerationResult({
    required this.approved,
    this.needsReview = false,
    this.reason,
    this.type,
  });
}

/// Provider für den PhotoModerationService.
final photoModerationServiceProvider = Provider<PhotoModerationService>((ref) {
  return PhotoModerationService(Supabase.instance.client);
});
