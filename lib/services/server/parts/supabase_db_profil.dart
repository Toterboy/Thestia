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

/// Profil, Präferenzen, Schalter und der Profilbild-Einspruch.
mixin SupabaseDbProfil on SupabaseDbBasis {
  // =========================================================================
  // Profile (profiles-Tabelle)
  // =========================================================================

  /// Lädt das eigene Profil aus der Supabase-Datenbank.
  ///
  /// Es werden nur die für die App benötigten Spalten selektiert; sensible
  /// Felder wie der Standort stehen nicht in profiles (v0.10.0), sondern in
  /// profile_locations und werden nur bei Bedarf über [fetchDistanceKm]
  /// abgefragt - nie im eigenen Profil.
  Future<UserProfile?> fetchOwnProfile() async {
    final userId = _currentUser?.id;
    if (userId == null) return null;

    // Retry: Ein transienter Netzfehler darf das Profil nicht leer lassen
    // (Name, Bio usw. würden nach Neuinstallation sonst fehlen). Ein
    // sauberes "keine Zeile" (Account serverseitig gelöscht) wird NICHT
    // retryed, sondern direkt zurückgegeben.
    //
    // ZWEISTUFIG (v0.8.1-Fix "App merkt sich nichts mehr"): Zuerst MIT
    // `photos` (Migration 077); schlägt das fehl, wird OHNE diese Spalte
    // geladen. Eine fehlende neue Spalte darf NIE das komplette Profil
    // leeren (Name/Bio/Theme wären sonst nach App-Start weg).
    Object? lastError;
    // favorite_song, favorite_band und birthday_style MUSSTEN hier
    // stehen (v0.10.0, Security-Audit).
    //
    // BUG (Datenverlust): Diese drei Felder wurden nicht gelesen. Der
    // lokale Secure-Store wurde beim Login mit `setProfile` KOMPLETT
    // überschrieben - der Serverwert fehlte im Leseergebnis, also
    // auch im lokalen Profil. Nach dem ersten Neustart war der
    // Lieblingssong weg und der Geburtstagsstil auf dem Default. Und
    // weil das Profil-Edit den (leeren) lokalen Wert zurückschreibt,
    // wurde der SERVERwert dabei gleich mit überschrieben.
    const columnsWithPhotos =
        'user_id, name, gender, gender_preferences, birth_date, bio, '
        'interests, photos, personality_type, max_distance_km, '
        'age_range_min, age_range_max, smoking, alcohol, drugs, '
        'is_verified, is_location_suspicious, state, country, '
        'intro_text, intro_audio_path, '
        'favorite_song, favorite_band, birthday_style, '
        'created_at, updated_at, music_liked, music_disliked';
    const columnsWithoutPhotos =
        'user_id, name, gender, gender_preferences, birth_date, bio, '
        'interests, personality_type, max_distance_km, age_range_min, '
        'age_range_max, smoking, alcohol, drugs, is_verified, '
        'is_location_suspicious, state, country, intro_text, '
        'intro_audio_path, favorite_song, favorite_band, birthday_style, '
        'created_at, updated_at, music_liked, music_disliked';
    for (final columns in [columnsWithPhotos, columnsWithoutPhotos]) {
      for (var attempt = 0; attempt < 2; attempt++) {
        if (attempt > 0) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        try {
          final response = await _client
              .from('profiles')
              .select(columns)
              .eq('user_id', userId)
              .maybeSingle();

          if (response == null) return null;

          // REST-Antwort (snake_case) in das lokale JSON-Format (camelCase)
          // mappen – UserProfile.fromJson erwartet das lokale Format und
          // würde sonst (z. B. fehlendes "id") eine Exception werfen.
          final prefs =
              (response['gender_preferences'] as List?)
                  ?.whereType<String>()
                  .toList() ??
              [];
          final allSelected =
              prefs.length >= kAllGenderValues.length &&
              kAllGenderValues.every(prefs.contains);
          final mapped = <String, dynamic>{
            'id': response['user_id'],
            'name': response['name'],
            'bio': response['bio'],
            'interests': response['interests'],
            'photos': response['photos'],
            'gender': response['gender'],
            'genderPreference': allSelected || prefs.isEmpty
                ? 'all'
                : prefs.first,
            // PostgREST liefert DATE als "YYYY-MM-DD"-String –
            // DateTime.tryParse versteht das Format.
            'birthDate': response['birth_date'] == null
                ? null
                : response['birth_date'] as String,
            'personalityType': response['personality_type'],
            'is_verified': response['is_verified'],
            'is_location_suspicious': response['is_location_suspicious'],
            // v0.10.0: city wird nicht mehr gelesen. Die Spalte ist mit
            // Migration 138 aus profiles entfernt.
            'state': response['state'],
            'country': response['country'] ?? 'Deutschland',
            'introText': response['intro_text'] ?? '',
            'introAudioPath': response['intro_audio_path'],
            // v0.10.0: diese drei Felder wurden gelesen, aber nie
            // GESPEICHERT. Beim Login wurde der lokale Secure-Store
            // komplett überschrieben - der Serverwert fehlte im
            // Leseergebnis, also auch im lokalen Profil. Ergebnis:
            // Lieblingssong, Lieblingsband und Geburtstagsstil waren
            // nach dem ersten Neustart weg, und weil das Profil-Edit
            // den leeren lokalen Wert zurückschreibt, wurde der
            // SERVERwert dabei gleich mit überschrieben.
            'favoriteSong': response['favorite_song'] ?? '',
            'favoriteBand': response['favorite_band'] ?? '',
            'birthdayStyle': response['birthday_style'] ?? 'classic',
            'smoking': response['smoking'],
            'alcohol': response['alcohol'],
            'drugs': response['drugs'],
            'music_liked': response['music_liked'],
            'music_disliked': response['music_disliked'],
            // Steht seit langem in der Spaltenliste, wurde aber nie
            // gelesen. Wird für den Hinweis "neuer Account" gebraucht.
            'createdAt': response['created_at'],
          };
          return UserProfile.fromJson(mapped);
        } catch (e) {
          debugPrint(
            '[DB] Profil-Fetch (Spaltensatz mit photos=${columns == columnsWithPhotos}) fehlgeschlagen: $e',
          );
          lastError = e;
        }
      }
    }
    throw lastError ?? StateError('fetchOwnProfile fehlgeschlagen');
  }

  /// Lädt die serverseitig gespiegelten Präferenzen des eigenen Profils
  /// (Entfernung, Altersspanne, Geschlechts-Filter, "Ich suche",
  /// Bundesland, Ort). Wird nach Login/Session-Restore genutzt, damit
  /// nach einer Neuinstallation KEINE Präferenz verloren geht.
  ///
  /// Mit Fallback: Fehlt die erweiterte Auswahl eine Spalte (z. B.
  /// `theme_name` aus Migration 071 noch nicht eingespielt), wird die
  /// Kern-Migration-066-Auswahl ohne `theme_name` geladen - die
  /// Präferenz-Wiederherstellung hängt nicht an der neuesten Migration.
  /// Lädt die Schalter, die in eigenen Spalten liegen (v0.10.0).
  ///
  /// BETROFFEN: show_distance (Entfernungsanzeige) und die fünf
  /// Push-Spalten. Diese standen bisher nur in `ui_prefs` bzw. wurden
  /// gar nicht zurückgelesen - dadurch zeigte der Schalter nach einer
  /// Neuinstallation "aus", während der Server weiter true hatte.
  ///
  /// Liest ausschließlich die EIGENE Zeile. Mit der verengten
  /// profiles-Policy (Migration 144) ist das genau die Zeile, die der
  /// angemeldete Nutzer sehen darf.
  Future<Map<String, dynamic>?> fetchOwnSwitches() async {
    final userId = _currentUser?.id;
    if (userId == null) return null;
    // DER WEG (22.11.2026): Die Spaltenliste wird stufenweise probiert.
    // FEHLER: Ein fehlender Spaltenname macht die GANZE Abfrage kippen -
    // dann kam kein einziger Schalter an (und der Nutzer glaubte, die
    // Entfernung sei verborgen, obwohl der Server sie weiter zeigte).
    // Deshalb: mit allen Spalten versuchen, bei einem Fehler ohne die
    // neueren Spalten erneut.
    const stufen = <String>[
      // Alles (Migration 222 + 230: Vorstellungs-Schalter).
      'show_intro, show_distance, notifications_enabled, notify_matches, '
          'notify_likes, notify_messages, notify_dating_hour, '
          'transit_show_name, transit_show_name_set, show_music_liked, '
          'show_music_disliked, show_favorite_song, show_favorite_band, '
          'show_habits_smoking, show_habits_alcohol, show_habits_drugs',
      // Ohne die Schalter vom 10./22.11.2026 (und ohne show_intro).
      'show_distance, notifications_enabled, notify_matches, notify_likes, '
          'notify_messages, notify_dating_hour, transit_show_name, '
          'transit_show_name_set',
      // Nur die alten Push-Schalter (vor Migration 208).
      'show_distance, notifications_enabled, notify_matches, notify_likes, '
          'notify_messages, notify_dating_hour',
    ];
    for (final spalten in stufen) {
      try {
        final response = await _client
            .from('profiles')
            .select(spalten)
            .eq('user_id', userId)
            .maybeSingle();
        if (response == null) return null;
        return Map<String, dynamic>.from(response);
      } catch (e) {
        // Spalte fehlt (alter Serverstand) - die nächste Stufe ohne
        // die neueren Spalten versuchen.
        if (kDebugMode) {
          debugPrint('[DB] Schalter nicht lesbar: $e');
        }
      }
    }
    return null;
  }

  Future<Map<String, dynamic>?> fetchOwnPreferences() async {
    final userId = _currentUser?.id;
    if (userId == null) return null;

    // Vierstufig (v0.8.1/v0.9.1): Der ausgewachsenste Spaltensatz zuerst,
    // bei Fehler jeweils WITHOUT die neuesten Spalten weiterprobieren. Eine
    // fehlende Migration darf nie die GESAMTE Präferenz-Wiederherstellung
    // (inkl. Theme) auslöschen. WICHTIG: Die erste Stufe muss ALLE
    // Radius-Felder enthalten (max_distance_km + distance_filter_mode +
    // preferred_state) - sonst bleibt der Modus (Km/Bundesland/Land) beim
    // Restore still auf dem Default (v0.9.1-Fix).
    for (final columns in const [
      'max_distance_km, age_range_min, age_range_max, '
          'gender_preferences, relationship_type, preferred_state, '
          'distance_filter_mode, theme_name',
      'max_distance_km, age_range_min, age_range_max, '
          'gender_preferences, relationship_type, preferred_state, '
          'theme_name',
      'max_distance_km, age_range_min, age_range_max, '
          'gender_preferences, distance_filter_mode',
      'max_distance_km, age_range_min, age_range_max, '
          'gender_preferences',
    ]) {
      try {
        return await _fetchOwnPreferencesRaw(columns);
      } catch (e) {
        debugPrint(
          '[DB] Präferenz-Fetch (Spaltensatz) fehlgeschlagen, '
          'Fallback-Stufe: $e',
        );
      }
    }
    // Letzte Stufe ist bereits probiert - fehlgeschlagen (Rechte/Netz).
    throw StateError(
      'fetchOwnPreferences: alle Fallback-Stufen fehlgeschlagen',
    );
  }

  Future<Map<String, dynamic>?> _fetchOwnPreferencesRaw(String columns) async {
    final userId = _currentUser?.id;
    if (userId == null) return null;

    final response = await _client
        .from('profiles')
        .select(columns)
        .eq('user_id', userId)
        .maybeSingle();

    return response == null ? null : Map<String, dynamic>.from(response);
  }

  /// Lädt alle serverseitig gespiegelten Präferenzen des eigenen Profils
  /// (siehe [fetchOwnPreferences]). Wirft bei Fehler - der Aufrufer
  /// entscheidet über Retry/Fallback.
  Future<Map<String, dynamic>?> fetchOwnPreferencesWithRetry({
    int attempts = 2,
  }) async {
    Object? lastError;
    for (var i = 0; i < attempts; i++) {
      if (i > 0) {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      try {
        final prefs = await fetchOwnPreferences().timeout(
          const Duration(seconds: 8),
        );
        return prefs;
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? StateError('fetchOwnPreferences fehlgeschlagen');
  }

  // =========================================================================
  // Profilbild-Einspruch (v0.8.1, Migration 079)
  // =========================================================================

  /// Reicht ein abgelehntes Profilbild zur manuellen Prüfung ein
  /// (Bild liegt bereits unter {uid}/appeals/ im Storage).
  Future<void> submitPhotoAppeal({
    required String path,
    required String label,
    required double score,
  }) async {
    await _client.rpc(
      'submit_photo_appeal',
      params: {'p_path': path, 'p_label': label, 'p_score': score},
    );
  }

  /// Eigener Einspruchs-Status (pending/approved/rejected) oder null.
  Future<Map<String, dynamic>?> getMyPhotoAppeal() async {
    try {
      final res = await _client.rpc('get_my_photo_appeal');
      if (res == null) return null;
      return Map<String, dynamic>.from(res);
    } catch (e) {
      debugPrint('[DB] getMyPhotoAppeal fehlgeschlagen: $e');
      return null;
    }
  }

  /// Entscheidung quittieren (nach Anzeige/Finalisierung).
  Future<void> acknowledgePhotoAppeal(String id) async {
    try {
      await _client.rpc('acknowledge_photo_appeal', params: {'p_id': id});
    } catch (e) {
      debugPrint('[DB] acknowledgePhotoAppeal fehlgeschlagen: $e');
    }
  }

  /// Admin: alle Einsprüche listen.
  Future<List<Map<String, dynamic>>> adminListPhotoAppeals() async {
    final res = await _client.rpc('admin_list_photo_appeals');
    return List<Map<String, dynamic>>.from(res as List<dynamic>);
  }

  /// Admin: Einspruch freigeben/ablehnen.
  Future<void> adminDecidePhotoAppeal({
    required String id,
    required bool approve,
  }) async {
    await _client.rpc(
      'admin_decide_photo_appeal',
      params: {'p_id': id, 'p_approve': approve},
    );
  }
}
