import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/services/server/supabase_database_service.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Ob dem eigenen Konto auf dem Server eine Koordinatenzeile in
/// `profile_locations` liegt.
///
/// BEFUND (03.12.2026, Betreiber-Liste Punkt 5: "Entfernung wird
/// nicht angezeigt obwohl Feature an"): Beide Testkonten hatten den
/// Schalter `show_distance` an, aber KEINE Koordinatenzeile. Ohne die
/// Zeile liefert `profile_distance_km` dauerhaft null - die Entfernung
/// bleibt unsichtbar, obwohl das Feature eingeschaltet ist. Die App
/// kann das nur heilen, wenn sie den Zustand kennt: dieser Provider
/// ist diese Kenntnis.
///
/// `null` = unbekannt (kein Supabase, Netzfehler). Dann wird KEIN
/// Hinweis gezeigt - ohne Wissen wird nichts behauptet.
final standortAufServerProvider = FutureProvider<bool?>((ref) async {
  if (!SupabaseService.isInitialized) return null;
  try {
    return await SupabaseDatabaseService(SupabaseService.client)
        .hasOwnLocation();
  } catch (e) {
    if (kDebugMode) {
      appLog('[Standort] Pruefung fehlgeschlagen: $e');
    }
    return null;
  }
});
