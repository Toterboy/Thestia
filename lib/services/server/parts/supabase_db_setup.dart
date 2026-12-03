// Der Teil des Datenbank-Dienstes.
//
// DER WEG (01.12.2026): supabase_database_service.dart war über der
// Grenze von 1000 Zeilen (test/code_datei_groessen_test.dart). Die
// Teile sind Mixins über [SupabaseDbBasis] - die Methoden bleiben
// Methoden (Test-Attrappen können sie weiterhin überschreiben), und
// die privaten Namen bleiben im selben Bibliotheksraum.
//
// Der Test `code_datei_groessen_test` verhindert, dass die Hauptdatei
// wieder zu lang wird.
part of '../supabase_database_service.dart';

/// Standort, Profil-Schreiben und die Setup-Flags der Einrichtung.
mixin SupabaseDbSetup on SupabaseDbBasis {
  /// Schreibt die eigenen Koordinaten nach profile_locations.
  ///
  /// v0.10.0: Das ist der eigentliche Ort für die exakten Werte. Die
  /// Tabelle ist per RLS auf den Eigentümer begrenzt und hat seit
  /// Migration 137 einen BEFORE-Trigger, der lat/lng auf das 5-km-Raster
  /// setzt - unabhängig davon, was der Client schickt.
  ///
  /// Der Client snappt trotzdem vorher (LocationPrivacy.snapToGrid): die
  /// Anzeige soll sofort stimmen, und das Raster ist idempotent, der
  /// zweite Lauf ändert nichts.
  ///
  /// `upsert` statt insert/update: ein zweiter Speicher-Vorgang (z. B.
  /// GPS-Knopf im Profil-Edit) darf keine Duplikate erzeugen und keine
  /// Fehlermeldung, weil die Zeile schon existiert.
  ///
  /// Wirft [AppException], wenn nicht eingeloggt. Fehler aus dem Netz
  /// werden NICHT geschluckt: dann bleibt der alte Standort stehen und
  /// der Aufrufer kann das melden - ein still veralteter Standort wäre
  /// schlimmer als eine sichtbare Fehlermeldung.
  Future<void> saveOwnLocation(double lat, double lng) async {
    final userId = _currentUser?.id;
    if (userId == null) throw AppException('Nicht eingeloggt');

    await _client.from('profile_locations').upsert({
      'user_id': userId,
      'lat': lat,
      'lng': lng,
    });
  }

  /// Liegt dem Server bereits eine eigene Koordinatenzeile?
  ///
  /// BEFUND (03.12.2026, Betreiber-Liste Punkt 5: "Entfernung wird
  /// nicht angezeigt obwohl Feature an"): BEIDE Testkonten hatten
  /// `profiles.show_distance = true`, aber KEINE Zeile in
  /// `profile_locations`. Ohne Koordinaten liefert
  /// `profile_distance_km` dauerhaft null - die Anzeige bleibt leer,
  /// obwohl der Schalter an ist. Diese Abfrage macht den Zustand
  /// sichtbar, damit die App ihn selbst heilen kann.
  ///
  /// Liest ausschließlich die EIGENE Zeile (RLS: Eigentümer). Wirft
  /// bei Netzfehlern - der Aufrufer wertet das als "unbekannt".
  Future<bool> hasOwnLocation() async {
    final userId = _currentUser?.id;
    if (userId == null) return false;

    final row = await _client
        .from('profile_locations')
        .select('user_id')
        .eq('user_id', userId)
        .maybeSingle();
    // PostgREST liefert bei keinem Treffer [] -> null. Der Test-Fake
    // liefert stattdessen ein leeres Objekt - beides heißt hier:
    // nichts gespeichert.
    return row != null && row.isNotEmpty;
  }

  /// Aktualisiert das eigene Profil in der Supabase-Datenbank.
  ///
  /// Robust gegenüber unvollständigen Migrationen (v0.8.1): Liefert
  /// PostgREST "Could not find the 'X' column", wird X aus dem Body
  /// entfernt und erneut geschrieben - EINE fehlende Spalte (z. B.
  /// `photos` ohne Migration 077) darf nie den GESAMTEN Schreibvorgang
  /// auslösen (Name/Bio/Präferenzen wären sonst alle verloren).
  Future<void> updateOwnProfile(Map<String, dynamic> updates) async {
    final userId = _currentUser?.id;
    if (userId == null) throw AppException('Nicht eingeloggt');

    var body = Map<String, dynamic>.from(updates);
    for (var attempt = 0; attempt < 8 && body.isNotEmpty; attempt++) {
      try {
        await _client.from('profiles').update(body).eq('user_id', userId);
        return;
      } catch (e) {
        final missing = _missingColumnFromError(e);
        if (missing == null || !body.containsKey(missing)) rethrow;
        body = Map<String, dynamic>.from(body)..remove(missing);
      }
    }
  }

  /// Extrahiert aus einem PostgREST-Fehler die fehlende Spalte. Zwei
  /// Muster:
  ///  - "Could not find the 'photos' column of 'profiles' in the schema
  ///    cache" (PGRST204, neuere PostgREST-Versionen)
  ///  - "column profiles.photos does not exist" (Postgres 42703)
  static String? _missingColumnFromError(Object e) {
    final text = e.toString();
    final m = RegExp(
      r"Could not find the '([A-Za-z0-9_]+)' column",
    ).firstMatch(text);
    if (m != null) return m.group(1);
    final m2 = RegExp(
      r'column\s+([A-Za-z0-9_]+)\.([A-Za-z0-9_]+)\s+does not exist',
    ).firstMatch(text);
    return m2?.group(2);
  }

  /// Lädt die Setup-Flags des eigenen Profils (serverseitige Quelle,
  /// damit die Einrichtung nach Neuinstallation nicht erneut erscheint).
  ///
  /// Die SELECT-Liste enthält bewusst AUCH die gespiegelten Präferenz-/
  /// Anzeige-Spalten: [updateSetupFlagsAndVerify] liest zur Kontrolle
  /// gezielt nur die geschriebenen Schlüssel zurück, der Auth-Sync nutzt
  /// zusätzlich `dating_hour_intro_seen` + `theme_name` (Migration 071).
  ///
  /// Mit Fallback: Fehlen die 071-Spalten auf dem Server (unvollständige
  /// Migration), liefern wir trotzdem die Kern-Flags zurück - die
  /// Einrichtungs-/Intro-Logik hängt nicht an der neuesten Migration.
  Future<Map<String, dynamic>?> fetchSetupFlags() async {
    final userId = _currentUser?.id;
    if (userId == null) return null;

    try {
      return await _fetchSetupFlagsRaw(
        'one_time_settings_completed, community_guidelines_accepted, '
        'personality_test_completed, onboarding_done, '
        'dating_hour_intro_seen, theme_name, ui_prefs, '
        'paused, habits_dealbreaker',
      );
    } catch (e) {
      debugPrint(
        '[DB] Flags-Fetch (voll) fehlgeschlagen, Fallback auf '
        'Kern-Flags: $e',
      );
    }
    return _fetchSetupFlagsRaw(
      'one_time_settings_completed, community_guidelines_accepted, '
      'personality_test_completed, onboarding_done',
    );
  }

  Future<Map<String, dynamic>?> _fetchSetupFlagsRaw(String columns) async {
    final userId = _currentUser?.id;
    if (userId == null) return null;

    final response = await _client
        .from('profiles')
        .select(columns)
        .eq('user_id', userId)
        .maybeSingle();

    return response == null ? null : Map<String, dynamic>.from(response);
  }

  /// [fetchSetupFlags] mit Retry: Nach Neuinstallation/Login entscheidet
  /// dieses Ergebnis, ob die Einrichtung erneut erscheint. Ein transientes
  /// Netzwerk-Timeout (Handy-Netz, kalte TLS-Verbindung) darf die Flags
  /// nicht still als "nicht abgeschlossen" erscheinen lassen.
  ///
  /// Liefert `null`, wenn alle Versuche scheitern (Aufrufer fällt auf den
  /// lokalen Stand zurück).
  Future<Map<String, dynamic>?> fetchSetupFlagsWithRetry({
    int attempts = 3,
  }) async {
    Object? lastError;
    for (var i = 0; i < attempts; i++) {
      if (i > 0) {
        await Future<void>.delayed(Duration(seconds: 1 * i));
      }
      try {
        final flags = await fetchSetupFlags().timeout(
          const Duration(seconds: 8),
        );
        if (flags != null) return flags;
        // Sauberes "keine Zeile" (Profil gelöscht): nicht retryen.
        return null;
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? StateError('fetchSetupFlags fehlgeschlagen');
  }

  /// Schreibt Setup-Flags und VERIFIZIERT das Ergebnis per Zurücklesen.
  ///
  /// Hintergrund (Bug "Einrichtung erscheint nach Neuinstallation erneut"):
  /// Ein PostgREST-UPDATE gilt auch bei 0 betroffenen Zeilen (z. B. RLS-
  /// Strohfeuer, transientes Netzproblem) als erfolgreich - der Server
  /// behält `false`, ohne dass der Client einen Fehler sieht. Erst der
  /// Read-Back macht einen stillen Fehlschlag erkennbar. Bei Abweichung
  /// wird bis zu [attempts] mal erneut geschrieben.
  ///
  /// Der Vergleich ist TYPENSICHER: PostgREST liefert Listen als
  /// `List<dynamic>`, der Client schickt `List<String>` - ein nackter
  /// `!=`-Vergleich schlug für Spalten wie `gender_preferences` IMMER
  /// fehl (3 unnötige Schreibversuche + Fehlalarm beim Aufrufer, obwohl
  /// geschrieben war).
  ///
  /// Rückgabe: true = Flags stehen serverseitig wie gewünscht. Schlägt
  /// NUR die Verifikations-LESE fehl (Schema/Netz), gilt der Schreibvorgang
  /// als erfolgt (true, mit Log) - ein Leseproblem ist kein Schreibproblem.
  Future<bool> updateSetupFlagsAndVerify(
    Map<String, dynamic> flags, {
    int attempts = 3,
  }) async {
    Object? writeError;
    for (var i = 0; i < attempts; i++) {
      if (i > 0) {
        await Future<void>.delayed(Duration(seconds: 1 * i));
      }
      writeError = null;
      try {
        await updateOwnProfile(Map<String, dynamic>.from(flags));
      } catch (e) {
        writeError = e;
        continue; // Schreiben fehlgeschlagen -> erneut versuchen.
      }

      // Verifikation liest gezielt NUR die geschriebenen Schlüssel zurück
      // (statt der vollen Flags-Zeile) - fehlt auf dem Server eine einzelne
      // ANDERE Spalte (unvollständige Migration), blockiert das nicht
      // länger jeden Schreibvorgang.
      Map<String, dynamic>? readBack;
      try {
        final raw = await _client
            .from('profiles')
            .select(flags.keys.join(', '))
            .eq('user_id', _currentUser?.id ?? '')
            .maybeSingle()
            .timeout(const Duration(seconds: 8));
        readBack = raw == null ? null : Map<String, dynamic>.from(raw);
      } catch (e) {
        // Schreiben war erfolgreich; nur die Kontrolle ist nicht möglich
        // (fehlende Spalte bei unvollständiger Migration / Netz). Nicht
        // fälschlich als Schreibfehler melden.
        debugPrint(
          '[DB] Verify-Read nicht möglich (Schreiben galt als '
          'erfolgreich): $e',
        );
        return true;
      }

      if (readBack == null) continue; // Zeile weg? Erneut versuchen.
      var allMatch = true;
      for (final entry in flags.entries) {
        if (!_valuesMatch(readBack[entry.key], entry.value)) {
          allMatch = false;
        }
      }
      if (allMatch) return true;
    }
    if (writeError != null) {
      debugPrint('[DB] updateSetupFlagsAndVerify Schreibfehler: $writeError');
    }
    return false;
  }

  /// Typensicherer Vergleich PostgREST-Antwort vs. geschickter Wert.
  static bool _valuesMatch(dynamic serverValue, dynamic sentValue) {
    if (serverValue is List && sentValue is List) {
      if (serverValue.length != sentValue.length) return false;
      final a = serverValue.map((e) => e.toString()).toList()..sort();
      final b = sentValue.map((e) => e.toString()).toList()..sort();
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
      return true;
    }
    if (serverValue is num && sentValue is num) {
      return serverValue.toDouble() == sentValue.toDouble();
    }
    return serverValue == sentValue;
  }
}
