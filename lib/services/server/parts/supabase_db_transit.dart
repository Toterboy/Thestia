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

/// Transit Spark: Funken, Soft-Pings und die Radar-Präsenz.
mixin SupabaseDbTransit on SupabaseDbBasis {
  // =========================================================================
  // Transit Spark (v0.9.0, Migration 081)
  // =========================================================================

  /// "Blicke getauscht": frische Encounter-Tokens + 1-3 Merkmal-Tags
  /// senden. Match = beidseitiges Signal MIT gemeinsamem Merkmal
  /// (Bestandspipeline erzeugt den Funke), sonst 45 Minuten vorgehalten.
  ///
  /// BEFUND (07.11.2026, Betreiber): "Beide Geräte suchen eine Person
  /// bei Transit Spark ... aber gibt keinen Funken." Die RPC verglich
  /// zwei Sichtungslisten - und die sind bei zwei Personen, die nur
  /// einander sehen, disjunkt. Mit genau zwei Geräten war ein Match
  /// mathematisch unmöglich.
  ///
  /// [selfToken] ist deshalb PFLICHT: der eigene Token des Absenders.
  /// Damit lässt sich "hat der andere mich gesehen?" beantworten
  /// (Migration 185). Fehlt er, wird nicht gesendet - ein Versuch ohne
  /// ihn kann keinen Match finden und würde den Nutzer mit einem
  /// stillen "kein Match" im Glauben lassen, es sei niemand in der
  /// Nähe.
  Future<Map<String, dynamic>> matchProximitySpark({
    required List<String> tokens,
    required List<String> tags,
    required String mode,
    List<String> selfTags = const [],
    String? selfNote,
    String? selfToken,
    String? placeKind,
    String? placeText,
  }) async {
    final params = SupabaseDatabaseService.buildTransitSparkParams(
      tokens: tokens,
      tags: tags,
      mode: mode,
      selfTags: selfTags,
      selfNote: selfNote,
      selfToken: selfToken,
      placeKind: placeKind,
      placeText: placeText,
    );
    // Fallback-Kette (v0.9.0/091/097): Der Server kann je nach
    // Migrationsstand die 6-Parameter- (185, +self_token), 5-Parameter-
    // (091, +self_note), 4-Parameter- (084), 3-Parameter- (082) oder
    // 1-Parameter- (081) Signatur haben.
    // PostgREST matcht nach benannten Argumenten - ein Aufruf mit zu
    // vielen Parametern scheitert mit PGRST202. Zusätzlich existierten
    // zeitweise MEHRERE Überladungen gleichzeitig (alte Signaturen wurden
    // nie gedroppt, erst 097) - dann antwortet PostgREST mit PGRST203
    // ("could not choose the best candidate"). Beides bedeutet: eine
    // Stufe absteigen.
    // p_self_note wird IMMER mitgeschickt (ggf. leer - serverseitig
    // nullif), damit der 5-Parameter-Aufruf auf 091er-Servern eindeutig
    // genau eine Überladung trifft.
    //
    // WICHTIG (v0.10.0, Migration 185): Die Kette beginnt mit der
    // Fassung MIT dem eigenen Token. Fällt der Server auf eine ältere
    // Fassung zurück, kann er keinen Match finden - dann wird das
    // dem Nutzer gesagt statt still nichts zu tun (PGRST202/203 =>
    // 'transit_server_too_old').
    final attempts = <Map<String, dynamic>>[
      params,
      {
        'p_tokens': tokens,
        'p_tags': tags,
        'p_mode': mode,
        'p_self_tags': selfTags,
        'p_self_note': selfNote?.trim() ?? '',
      },
      {'p_tokens': tokens, 'p_tags': tags, 'p_mode': mode},
      {'p_tokens': tokens},
    ];
    Object? lastError;
    var ersterVersuch = true;
    for (final params in attempts) {
      try {
        final res = await _client.rpc('match_proximity_spark', params: params);
        return Map<String, dynamic>.from(res);
      } catch (e) {
        lastError = e;
        // Echte Fachfehler (Rate-Limit, Jugendschutz etc.) nicht
        // verschlucken: Nur bei Signatur-Fehlmatch eine Stufe absteigen.
        if (!SupabaseDatabaseService.isRpcSignatureMismatch(e)) rethrow;
        // Der Server kennt die neue Fassung nicht. Eine ältere Fassung
        // kännte zwar aufgerufen werden - sie findet aber nie einen
        // Match. Das wäre ein stilles Scheitern; besser ist eine
        // klare Meldung.
        if (ersterVersuch) {
          throw StateError('transit_server_too_old');
        }
        ersterVersuch = false;
      }
    }
    throw lastError ?? StateError('match_proximity_spark fehlgeschlagen');
  }

  // =========================================================================
  // Transit Soft-Ping (v0.9.1, Migration 083)
  // =========================================================================

  /// Radar aktiv: eigenes Token serverseitig hinterlegen (Heartbeat).
  Future<void> transitPresenceHeartbeat(String token) async {
    await _client.rpc('transit_presence_heartbeat', params: {'p_token': token});
  }

  /// Radar aus: eigenes Token entfernen (Privacy).
  Future<void> transitPresenceLeave() async {
    await _client.rpc('transit_presence_leave');
  }

  /// Soft-Ping senden (1x pro Encounter-Token, 48 h Gültigkeit).
  Future<void> sendSoftPing({
    required String token,
    required String messageKey,
    String? customLine,
    String? recipientId,
    String? placeKind,
    String? placeText,
    List<String> tags = const [],
    List<String> selfTags = const [],
  }) async {
    await _client.rpc(
      'send_soft_ping',
      params: {
        'p_token': token,
        'p_message_key': messageKey,
        'p_custom_line': customLine,
        // BEFUND (11.11.2026): Der Empfänger kann direkt benannt werden
        // (die Kandidatenliste liefert die Person). Der Server prüft dann
        // die Nähe selbst - ein Ping an eine beliebige Person ist damit
        // nicht möglich.
        'p_recipient': recipientId,
        'p_place_kind': placeKind,
        'p_place_text': placeText,
        'p_tags': tags,
        'p_self_tags': selfTags,
      },
    );
  }

  /// Die Personen in der Nähe, deren Beschreibung passt.
  ///
  /// BEFUND (11.11.2026, Betreiber): "wenn es bei Transit Spark mehrere
  /// mit der selben Beschreibung geben sollte, dass man dann alle dafür
  /// vorgeschlagen bekommt".
  ///
  /// Die Liste ist pseudonym: Der Name erscheint nur, wenn die Person ihn
  /// freigegeben hat (`transit_show_name`).
  Future<List<Map<String, dynamic>>> listTransitCandidates({
    required List<String> tags,
    List<String> selfTags = const [],
  }) async {
    final res = await _client.rpc(
      'list_transit_candidates',
      params: {'p_tags': tags, 'p_self_tags': selfTags},
    );
    return List<Map<String, dynamic>>.from(res as List<dynamic>);
  }

  /// Eigene offene Soft-Pings (Empfänger-Sicht).
  Future<List<Map<String, dynamic>>> listMySoftPings() async {
    final res = await _client.rpc('list_my_soft_pings');
    return List<Map<String, dynamic>>.from(res as List<dynamic>);
  }

  /// Soft-Ping annehmen -> Funke über Bestandspipeline.
  Future<Map<String, dynamic>> acceptSoftPing(String id) async {
    final res = await _client.rpc('accept_soft_ping', params: {'p_id': id});
    return Map<String, dynamic>.from(res);
  }
}
