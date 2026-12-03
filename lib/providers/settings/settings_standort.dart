// Die Standort-Selbstheilung für die Entfernungs-Anzeige (Punkt 5).
//
// DER WEG: eigene Datei, weil settings_provider.dart sonst über die
// 1000-Zeilen-Grenze käme (test/code_datei_groessen_test.dart).
part of 'settings_provider.dart';

/// Holt die eigenen Koordinaten nach, wenn der Entfernungs-Schalter an
/// ist und dem Server die Zeile in `profile_locations` fehlt.
///
/// BEFUND (03.12.2026, Betreiber-Liste Punkt 5: "Entfernung wird
/// nicht angezeigt obwohl Feature an"): Beide Testkonten hatten
/// `show_distance = true`, aber KEINE Koordinatenzeile. Die App hatte
/// sie nur an zwei Stellen je geschrieben - am Ende der Einrichtung
/// und beim Speichern des Profil-Editors mit Standort-Entdeckung. Wer
/// den Schritt übersprang oder die App vor v0.10.0 installierte,
/// bekam nie eine Zeile - und `profile_distance_km` liefert ohne sie
/// dauerhaft null.
///
/// REGEL FÜR DIE BERECHTIGUNG: Ohne bereits erteilte Standort-
/// Berechtigung wird hier NICHTS angefragt - vor der ersten Anfrage
/// gehört die Offenlegung vor den Systemdialog (Google Play), und die
/// zeigt der Nutzer im Datenschutz-Screen selbst (Knopf "Standort
/// jetzt speichern"). Wer die Berechtigung längst hat, wird ohne
/// Nachfrage geheilt.
Future<void> heileStandortFuerEntfernungsAnzeige(
  Ref ref, {
  required bool schalterAn,
}) async {
  try {
    if (!schalterAn || !SupabaseService.isInitialized) return;

    final db = SupabaseDatabaseService(SupabaseService.client);
    if (await db.hasOwnLocation()) return;

    final dienst = ref.read(locationVerificationServiceProvider);
    if (!await dienst.hasLocationPermission()) return;

    final position = await dienst.getCurrentLocation();
    if (position == null) return;
    // Derselbe Plausibilitäts-Check wie im Profil-Editor: ein Standort,
    // der gegen die bisherigen Werte dieses Geräts verstößt, wird
    // nicht gespeichert.
    if (await dienst.isLocationSuspicious(position)) return;

    await db.saveOwnLocation(position.latitude, position.longitude);
    if (kDebugMode) {
      debugPrint('[Settings] Standort für die Entfernungs-Anzeige nachgeholt');
    }
  } catch (e) {
    if (kDebugMode) {
      debugPrint('[Settings] Standort nachholen fehlgeschlagen: $e');
    }
  }
}
