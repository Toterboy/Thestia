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

/// Geräte, Admin-Listen, Matches, Likes und das Blockieren.
mixin SupabaseDbSozial on SupabaseDbBasis {
  // =========================================================================
  // Geräte & Sitzungen ("Wo bin ich eingeloggt?")
  // =========================================================================

  /// Alle registrierten Geräte des eigenen Kontos (neueste zuerst).
  ///
  /// Jede Zeile wurde vom Gerät selbst angelegt (RLS: nur eigene Zeilen).
  /// Fehler werden mit bereinigter Ursache geworfen - der Geräte-Screen
  /// zeigt sie an, damit "Migration fehlt" vs. "RLS" vs. "Netz"
  /// unterscheidbar sind.
  Future<List<Map<String, dynamic>>> fetchOwnDevices() async {
    try {
      final response = await _client
          .from('auth_devices')
          .select()
          .order('last_seen_at', ascending: false);
      return List<Map<String, dynamic>>.from(response);
    } catch (e) {
      throw AppException(_explainDeviceError(e));
    }
  }

  /// Registriert/aktualisiert das aktuelle Gerät (Upsert auf
  /// user_id + device_id, siehe Migration 071).
  Future<void> upsertOwnDevice({
    required String deviceId,
    required String deviceName,
    required String platform,
    String? appVersion,
    String? deviceModel,
  }) async {
    final userId = _currentUser?.id;
    if (userId == null) throw AppException('Nicht eingeloggt');

    try {
      await _client.from('auth_devices').upsert({
        'user_id': userId,
        'device_id': deviceId,
        'device_name': deviceName,
        'platform': platform,
        'app_version': appVersion,
        'device_model': deviceModel,
        'last_seen_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'user_id,device_id');
    } catch (e) {
      throw AppException(_explainDeviceError(e));
    }
  }

  /// Übersetzt PostgREST-/Netzwerkfehler der Geräte-Tabelle in kurze,
  /// handlungsorientierte Hinweise (keine Secrets, keine Lang-URLs).
  static String _explainDeviceError(Object e) {
    final text = e.toString().toLowerCase();
    // PGRST205: "Could not find the table ... schema cache".
    if (text.contains('pgrst205') ||
        (text.contains('relation') && text.contains('does not exist')) ||
        text.contains('schema cache')) {
      return 'Die Geräte-Tabelle existiert auf dem Server nicht. '
          'Bitte Migration 071 (auth_devices) in Supabase einspielen '
          'und die App neu starten.';
    }
    // 42501: RLS hat den Zugriff verweigert.
    if (text.contains('42501') || text.contains('row-level security')) {
      return 'Der Server hat den Zugriff auf die Geräte-Liste verweigert '
          '(RLS). Bitte Migration 071 vollständig einspielen '
          '(inkl. Policies).';
    }
    if (text.contains('20 geraete') || text.contains('maximal 20')) {
      return 'Maximal 20 Geräte pro Konto registrierbar. Melde dich von '
          'nicht mehr genutzten Geräten ab und entferne deren Einträge.';
    }
    if (text.contains('duplicate key') || text.contains('23505')) {
      return 'Dieses Gerät ist bereits registriert (Konflikt beim '
          'Speichern). Bitte erneut versuchen.';
    }
    if (text.contains('jwt') || text.contains('401')) {
      return 'Sitzung abgelaufen. Bitte neu einloggen.';
    }
    if (text.contains('socket') ||
        text.contains('timeout') ||
        text.contains('connection')) {
      return 'Keine Verbindung zum Server. Bitte Netz prüfen und erneut '
          'versuchen.';
    }
    return 'Serverfehler bei der Geräte-Liste. Bitte später erneut '
        'versuchen.';
  }

  /// Löscht ein einzelnes eigenes Gerät aus der Liste.
  Future<void> deleteOwnDevice(String deviceId) async {
    await _client.from('auth_devices').delete().eq('device_id', deviceId);
  }

  /// Löscht alle GERÄTE-Zeilen des eigenen Kontos AUSSER [keepDeviceId].
  ///
  /// Wird nach `signOut(scope: others)` aufgerufen: Die anderen Sitzungen
  /// sind dann serverseitig invalidiert, ihre Zeilen wandern aus der Liste.
  Future<void> deleteOtherOwnDevices(String keepDeviceId) async {
    final userId = _currentUser?.id;
    if (userId == null) throw AppException('Nicht eingeloggt');

    await _client
        .from('auth_devices')
        .delete()
        .eq('user_id', userId)
        .neq('device_id', keepDeviceId);
  }

  /// Holt öffentliche Profile anderer Nutzer (v0.9.0: RPC statt View -
  /// löst den security_definer_view-Befund auf). Whitelist + Jugendschutz
  /// serverseitig (Migration 080).
  Future<List<Map<String, dynamic>>> fetchPublicProfiles({
    int limit = 20,
  }) async {
    // Die RPC-Variante arbeitet auf ID-Listen; ohne Quell-IDs gibt es
    // hier nichts Sinnvolles - die Methode ist historisch ungenutzt und
    // liefert bewusst eine leere Liste statt einer DB-Weitabfrage.
    return [];
  }

  /// Holt ein einzelnes öffentliches Profil via RPC (v0.9.0, Migration
  /// 080 - Nachfolger der public_profiles-View). Null, wenn der Nutzer
  /// nicht existiert oder altersseitig nicht sichtbar ist.
  Future<Map<String, dynamic>?> fetchPublicProfile(String userId) async {
    final response = await _client.rpc(
      'get_public_profile',
      params: {'p_user_id': userId},
    );
    if (response == null) return null;
    return Map<String, dynamic>.from(response);
  }

  /// Abgerundete Distanz in km vom eigenen Profil zum Zielprofil
  /// (RPC `profile_distance_km`, 5-km-Schritte). Null ohne Koordinaten.
  Future<double?> fetchDistanceKm(String userId) async {
    try {
      final result = await _client.rpc(
        'profile_distance_km',
        params: {'p_other': userId},
      );
      if (result is num) return result.toDouble();
      return null;
    } catch (_) {
      // Distanz ist optional - Fehler still ignorieren.
      return null;
    }
  }

  // =========================================================================
  // Admin-Funktionen (alle RPCs prüfen is_current_user_admin serverseitig,
  // fail-closed - der Client-Check ist nur Kosmetik).
  // =========================================================================

  Future<List<Map<String, dynamic>>> _adminList(String rpc) async {
    final response = await _client.rpc(rpc);
    return List<Map<String, dynamic>>.from(response as List<dynamic>);
  }

  /// Alle Nutzer-Meldungen ("Nutzer melden").
  Future<List<Map<String, dynamic>>> fetchUserReports() =>
      _adminList('admin_list_user_reports');

  /// Die Mails für den Posteingang im Admin-Bereich.
  ///
  /// NUR LESEN: es gibt bewusst keine Antwortfunktion (Migration 168).
  /// Die RPC prüft serverseitig `is_current_user_admin` - ohne Admin
  /// liefert sie nichts.
  Future<List<Map<String, dynamic>>> fetchAdminMailMessages({
    String? category,
    int limit = 100,
  }) async {
    final params = <String, dynamic>{'p_limit': limit};
    // Ein null-Wert als Parameter wäre in PostgREST ein String
    // "null" - deshalb weglassen statt mitsenden.
    if (category != null && category.isNotEmpty) {
      params['p_category'] = category;
    }
    final response = await _client.rpc(
      'admin_list_mail_messages',
      params: params,
    );
    return List<Map<String, dynamic>>.from(response as List<dynamic>);
  }

  /// Meldung als bearbeitet markieren.
  Future<void> resolveUserReport(String reportId) async {
    await _client.rpc(
      'admin_resolve_user_report',
      params: {'p_report_id': reportId},
    );
  }

  /// Bug-Reports (DB-Kopie der per Email versendeten Reports).
  Future<List<Map<String, dynamic>>> fetchBugReports() =>
      _adminList('admin_list_bug_reports');

  /// Ausstehende Verifizierungen (Video wartet auf Freigabe).
  Future<List<Map<String, dynamic>>> fetchPendingVerifications() =>
      _adminList('admin_list_pending_verifications');

  /// Auto-Freigaben zur nachträglichen Stichprobe (v0.9.0,
  /// Manipulationsschutz): Wer das Badge per KI-Triage bekam, bleibt
  /// mit Video in dieser Liste, bis der Support bestätigt/entzogen
  /// hat. Fehlt die RPC (Migration 120 nicht deployed), wirft der
  /// Aufruf - der Aufrufer fängt das ab (Fail-open der Stichprobe).
  Future<List<Map<String, dynamic>>> fetchAutoVerifications() =>
      _adminList('admin_list_auto_verifications');

  /// Gebannte Email-Adressen (Anzeige).
  Future<List<Map<String, dynamic>>> fetchBannedEmails() =>
      _adminList('admin_list_banned_emails');

  /// Profile mit gesetztem Standort-Verdachtsflag (Anzeige, nur lesen).
  ///
  /// Das Flag `is_location_suspicious` wird seit Migration 180
  /// korrekt geschrieben, aber von KEINER Abfrage ausgewertet - es
  /// gibt keinen Filter, der einen auffälligen Nutzer aus der
  /// Discovery nimmt. Es ist ein Hinweis, kein Filter.
  ///
  /// Der Admin sieht hier, bei wem der Standort-Check aufgefallen ist
  /// (Sprung über 15 km oder mehr als 300 km/h). Das Verhalten der
  /// App ändert sich dadurch nicht - die Entscheidung des Nutzers
  /// (06.11.2026) war ausdrücklich: nur anzeigen.
  ///
  /// Die RPC prüft selbst, ob der Aufrufer Admin ist; ohne Admin
  /// liefert sie eine leere Liste.
  Future<List<Map<String, dynamic>>> fetchLocationChecks() =>
      _adminList('admin_list_location_checks');

  // =========================================================================

  /// Holt Matches des eingeloggten Nutzers.
  Future<List<Map<String, dynamic>>> fetchMatches() async {
    final userId = _currentUser?.id;
    if (userId == null) return [];

    final rows = await _client
        .from('matches')
        .select()
        .or('user_one_id.eq.$userId,user_two_id.eq.$userId')
        // BEFUND (Security-Audit Teil 3): kein unbegrenzter Abruf - die
        // Funken-Historie wächst sonst bei jedem Aufruf mit.
        .limit(500);

    return List<Map<String, dynamic>>.from(rows);
  }

  /// Legt ein Match an (beidseitig).
  ///
  /// HINWEIS (Audit K3): Der direkte Client-INSERT in `matches` ist seit
  /// Migration 040 serverseitig gesperrt – Matches entstehen ausschließlich
  /// über gegenseitige Likes (create_match_if_mutual) bzw. Dating-Hour.
  /// Diese Methode bleibt für den Demo-/Fallback-Pfad; am Server schlägt sie
  /// ohne bestehende Gegenseitigkeit fehl (RLS).
  Future<void> createMatch(String peerId) async {
    final userId = _currentUser?.id;
    if (userId == null) throw AppException('Nicht eingeloggt');
    if (!isValidPeerId(peerId)) throw AppException('Ungültiger Peer.');

    final userOneId = userId.compareTo(peerId) < 0 ? userId : peerId;
    final userTwoId = userId.compareTo(peerId) < 0 ? peerId : userId;

    await _client.from('matches').insert({
      'user_one_id': userOneId,
      'user_two_id': userTwoId,
      // BEFUND (Security-Audit Teil 3): kein created_at vom Client.
      // Die Geräteuhr floss hier in die DB - der Server vergibt now().
    });
  }

  /// Prüft, ob eine E-Mail-Adresse auf der Plattform gesperrt ist
  /// (Migration 045: public.banned_emails). Liefert den hinterlegten
  /// Sperr-Grund, falls vorhanden. Die RPC ist pre-auth (anon) aufrufbar
  /// und serverseitig gedrosselt.
  Future<({bool banned, String? reason})> checkEmailBanStatus(
    String email,
  ) async {
    final normalized = email.trim().toLowerCase();
    if (normalized.isEmpty) return (banned: false, reason: null);
    final result = await _client.rpc(
      'check_email_ban_status',
      params: {'p_email': normalized},
    );
    if (result is Map) {
      return (
        banned: result['banned'] == true,
        reason: result['reason'] as String?,
      );
    }
    return (banned: false, reason: null);
  }

  // =========================================================================
  // Likes (likes-Tabelle)
  // =========================================================================

  /// Like vergeben. Verwendet die serverseitige RPC [create_match_if_mutual],
  /// damit Like-Insert, Mutual-Check und Match-Insert atomar ablaufen.
  ///
  /// Rückgabe: Map mit 'is_match' (bool) und 'match_id' (int?).
  Future<Map<String, dynamic>?> insertLike(String likedUserId) async {
    final userId = _currentUser?.id;
    if (userId == null) throw AppException('Nicht eingeloggt');

    final result = await _client.rpc(
      'create_match_if_mutual',
      params: {'p_liked_user_id': likedUserId},
    );

    if (result is Map<String, dynamic>) {
      return result;
    }
    if (result is Map) {
      return result.cast<String, dynamic>();
    }
    return null;
  }

  /// Like zurückziehen.
  Future<void> deleteLike(String likedUserId) async {
    final userId = _currentUser?.id;
    if (userId == null) throw AppException('Nicht eingeloggt');

    await _client
        .from('likes')
        .delete()
        .eq('user_id', userId)
        .eq('liked_user_id', likedUserId);
  }

  // =========================================================================
  // Blockieren (Bot-/Spam-Schutz, Migration 043)
  // =========================================================================

  /// Blockiert einen Nutzer serverseitig (RPC `block_user`).
  ///
  /// Wirkung: Löscht Likes in beide Richtungen und bestehende Matches;
  /// künftige Likes/Matches/Dating-Hour-/Random-Chat-Paarungen mit diesem
  /// Nutzer werden serverseitig verhindert. Dauerhaft bis zum Unblock.
  Future<void> blockUser(String blockedUserId) async {
    if (!isValidPeerId(blockedUserId)) {
      throw AppException('Ungültiger Nutzer.');
    }
    await _client.rpc('block_user', params: {'p_blocked': blockedUserId});
  }

  /// Hebt eine Blockierung wieder auf (RPC `unblock_user`).
  Future<void> unblockUser(String blockedUserId) async {
    if (!isValidPeerId(blockedUserId)) {
      throw AppException('Ungültiger Nutzer.');
    }
    await _client.rpc('unblock_user', params: {'p_blocked': blockedUserId});
  }

  /// Liste der von mir blockierten Nutzer-IDs (für Einstellungen/Feedback).
  Future<List<String>> fetchBlockedUserIds() async {
    final response = await _client.from('blocked_users').select('blocked');
    return (response as List<dynamic>)
        .map((row) => (row as Map)['blocked'] as String)
        .toList();
  }

  /// "Meine Likes" — Profile, die ich geliked habe (v0.9.0: zweistufiger
  /// Fetch statt Embedded-Join auf die View - gleiche Ergebnis-Form:
  /// flaches Profil + 'liked_at'; Likes ohne sichtbares Profil (z. B.
  /// altersseitig) fallen weg, wie beim bisherigen INNER-Join).
  Future<List<Map<String, dynamic>>> fetchMyLikes() async {
    final userId = _currentUser?.id;
    if (userId == null) return [];

    final rows = await _client
        .from('likes')
        .select('liked_user_id, created_at')
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        // BEFUND (Security-Audit Teil 3): kein unbegrenzter Abruf - die
        // Like-Historie wächst sonst bei jedem Aufruf mit.
        .limit(200);

    final likeRows = List<Map<String, dynamic>>.from(rows as List<dynamic>);
    final ids = likeRows
        .map((r) => r['liked_user_id'] as String?)
        .whereType<String>()
        .toList();
    if (ids.isEmpty) return [];

    final profiles = await _fetchPublicProfilesByIds(ids);
    final byId = {for (final p in profiles) p['user_id'] as String: p};

    return likeRows.where((r) => byId.containsKey(r['liked_user_id'])).map((
      row,
    ) {
      return {
        ...byId[row['liked_user_id']] as Map<String, dynamic>,
        'liked_at': row['created_at'],
      };
    }).toList();
  }

  /// "Likes für mich" — Profile, die mich geliked haben (v0.9.0: siehe
  /// [fetchMyLikes] - identisches Antwort-Shape wie der frühere
  /// Embedded-Join auf die View).
  Future<List<Map<String, dynamic>>> fetchLikesForMe() async {
    final userId = _currentUser?.id;
    if (userId == null) return [];

    final rows = await _client
        .from('likes')
        .select('user_id, created_at')
        .eq('liked_user_id', userId)
        .order('created_at', ascending: false)
        // BEFUND (Security-Audit Teil 3): kein unbegrenzter Abruf - die
        // Like-Historie wächst sonst bei jedem Aufruf mit.
        .limit(200);

    final likeRows = List<Map<String, dynamic>>.from(rows as List<dynamic>);
    final ids = likeRows
        .map((r) => r['user_id'] as String?)
        .whereType<String>()
        .toList();
    if (ids.isEmpty) return [];

    final profiles = await _fetchPublicProfilesByIds(ids);
    final byId = {for (final p in profiles) p['user_id'] as String: p};

    return likeRows.where((r) => byId.containsKey(r['user_id'])).map((row) {
      return {
        ...byId[row['user_id']] as Map<String, dynamic>,
        'liked_at': row['created_at'],
      };
    }).toList();
  }

  /// Batch-Whitelist-Fetch über den 080er-RPC (max. 200 IDs pro Call,
  /// bei mehr wird gestaffelt).
  Future<List<Map<String, dynamic>>> _fetchPublicProfilesByIds(
    List<String> ids,
  ) async {
    final result = <Map<String, dynamic>>[];
    for (var i = 0; i < ids.length; i += 200) {
      final chunk = ids.sublist(i, i + 200 > ids.length ? ids.length : i + 200);
      final res = await _client.rpc(
        'get_public_profiles',
        params: {'p_ids': chunk},
      );
      if (res is List) {
        result.addAll(res.map((e) => Map<String, dynamic>.from(e as Map)));
      }
    }
    return result;
  }
}
