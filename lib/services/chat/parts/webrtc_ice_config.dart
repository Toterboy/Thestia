// Der Teil des WebRTC-Dienstes.
//
// DER WEG (01.12.2026): webrtc_service.dart war über der Grenze
// von 1000 Zeilen (test/code_datei_groessen_test.dart). Die Teile
// sind Mixins über [WebRtcBasis] - die Methoden bleiben Methoden
// (Test-Attrappen können sie weiterhin überschreiben), und die
// privaten Namen bleiben im selben Bibliotheksraum.
//
// Der Test `code_datei_groessen_test` verhindert, dass die Hauptdatei
// wieder zu lang wird.
part of '../webrtc_service.dart';

/// Die ICE-Konfiguration: die Edge Function, der Cache, der Ersatz.
mixin WebRtcIceConfig on WebRtcBasis {
  /// Cache für die dynamisch geladene ICE-Konfiguration (H-03).
  List<Map<String, dynamic>>? _cachedIceServers;
  DateTime? _cacheExpiry;

  /// Lädt die ICE-Konfiguration von der ice-config Edge Function.
  ///
  /// Antwortformat: `{ "iceServers": [...], "ttlSeconds": 3600 }`.
  /// Die Antwort wird bis zum Ablauf von `ttlSeconds` gecacht; bei jedem
  /// Fehler (Netz, HTTP != 200, leere Liste) greift die statische
  /// EU-Fallback-Liste. Damit bleibt P2P auch ohne Edge Function nutzbar.
  @override
  Future<List<Map<String, dynamic>>> resolveIceServers() async {
    final now = DateTime.now();
    if (_cachedIceServers != null &&
        _cacheExpiry != null &&
        now.isBefore(_cacheExpiry!)) {
      return _cachedIceServers!;
    }

    try {
      // BUG-FIX (Server-Log: POST rest/v1/functions/v1/ice-config -> 401):
      // client.rest.url liefert "<Basis>/rest/v1" - mit suffixlosem
      // Zusammensetzen landeten ice-config-Calls im PostgREST-Pfad und
      // wurden vom Gateway mit 401 abgelehnt (Fallback STUN rettete die
      // Verbindung, aber die Config kam nie). Basis-URL sauber ableiten.
      final supabaseUrl = WebRTCService.deriveFunctionBaseUrl(
        Supabase.instance.client.rest.url,
      );
      final token = Supabase.instance.client.auth.currentSession?.accessToken;
      if (token == null) throw StateError('Keine aktive Session');
      // HARTES Timeout: Der Offer-Aufbau wartet hier drauf - ohne Limit
      // konnte eine langsame/nicht erreichbare Edge Function den kompletten
      // Verbindungsaufbau Minuten blockieren (ICE-Kandidaten laufen derweil
      // ins Leere).
      final res = await _httpClient
          .post(
            Uri.parse('$supabaseUrl/functions/v1/ice-config'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: '{}',
          )
          .timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) {
        throw StateError('ice-config Status ${res.statusCode}');
      }
      final servers = WebRTCService.parseIceConfig(res.body);
      final ttl = WebRTCService.effectiveTtl(res.body, servers);
      _cachedIceServers = servers;
      _cacheExpiry = now.add(Duration(seconds: ttl));
      if (kDebugMode) {
        debugPrint('[WebRTC] ICE-Server geladen: ${servers.length} Eintraege');
      }
      return servers;
    } catch (e) {
      if (kDebugMode) {
        _melde(
          'Die ICE-Konfiguration war nicht erreichbar (Ersatzliste aktiv).',
          e,
        );
      }
      return WebRTCService._fallbackIceServers;
    }
  }

  /// Test-Hook: [resolveIceServers] ohne echte Edge Function prüfen.
  @visibleForTesting
  void setIceServerCache(List<Map<String, dynamic>> servers, Duration ttl) {
    _cachedIceServers = servers;
    _cacheExpiry = DateTime.now().add(ttl);
  }
}
