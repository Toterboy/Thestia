import 'dart:async';
import 'dart:io' show SocketException;

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Warum die Server-Daten für den Export nicht geholt werden konnten.
///
/// Die Gründe sind bewusst GROB: der Nutzer soll verstehen, was los ist
/// ("zu viele Exporte", "kein Netz"), nicht die Server-Interna.
enum DatenexportGrund {
  /// Die Bremse des Servers (5 Exporte pro Stunde und Konto,
  /// Migration 265) hat zugeschlagen - später wiederholen.
  bremse,

  /// Der Server antwortet nicht (503, Zeitüberschreitung).
  nichtErreichbar,

  /// Das Gerät ist nicht mit dem Internet verbunden.
  netz,

  /// Keine gültige Sitzung (nicht angemeldet oder abgelaufen).
  sitzung,

  /// Ein unerwarteter Fehler - die Ursache bleibt im Log.
  fehler,
}

/// Das Ergebnis des Server-Teils des Datenexports.
///
/// Entweder der Tabellen-Katalog der RPC `export_my_data` (Migration
/// 265, Schlüssel = Tabellenname, unverändert) - oder der Grund, warum
/// er nicht geholt werden konnte. Ein Fehlschlag ist KEIN Abbruch des
/// Exports: die Geräte-Daten werden immer geschrieben
/// (siehe lib/screens/privacy/parts/datenexport.dart).
class DatenexportErgebnis {
  /// Die Server-Daten sind da ([katalog] = Antwort der RPC).
  const DatenexportErgebnis.erhalten(this.katalog) : grund = null;

  /// Die Server-Daten fehlen - mit Grund.
  const DatenexportErgebnis.gefehlt(this.grund) : katalog = null;

  /// Der Katalog der Server-Daten (Tabellenname -> eigene Zeilen).
  final Map<String, dynamic>? katalog;

  /// Warum die Server-Daten fehlen (null bei Erfolg).
  final DatenexportGrund? grund;

  /// Sind die Server-Daten vollständig da?
  bool get istErhalten => katalog != null;
}

/// Holt die Server-Daten für den Datenexport.
///
/// DER WEG: Die SECURITY DEFINER-RPC `export_my_data(p_user uuid
/// DEFAULT NULL)` (Migration 265) liefert JEDE eigene Zeile der
/// nutzerbezogenen Tabellen als ein JSON-Objekt. Der Parameter `p_user`
/// ist für Clients gesperrt - er wird hier bewusst NICHT mitgeschickt:
/// der Export holt ausschließlich das eigene Konto.
///
/// FEHLERWEGE (M4): Die RPC kann scheitern (429 Bremse, 503, Netz weg,
/// Token abgelaufen). Dann liefert [serverDatenHolen] einen
/// [DatenexportGrund] - der Aufrufer schreibt trotzdem den lokalen
/// Export und meldet den Grund. Kein Absturz, kein Stillstand.
class DatenexportService {
  DatenexportService([SupabaseClient? client]) : _client = client;

  /// Der genutzte Client (Tests geben einen eigenen).
  final SupabaseClient? _client;

  /// Wie lange auf die Server-Daten gewartet wird (wie bei
  /// [SupabaseService.rufeEdgeFunktion]): ohne Zeitlimit bliebe der
  /// Export-Bildschirm bei einem hängenden Server stehen.
  static const Duration _zeitlimit = Duration(seconds: 20);

  /// Holt alle eigenen Server-Daten oder den Grund, warum es nicht ging.
  ///
  /// Wirft NICHTS: jeder Fehler wird zu einem [DatenexportGrund].
  Future<DatenexportErgebnis> serverDatenHolen() async {
    // Ohne Client oder ohne Sitzung gar nicht erst ins Netz gehen.
    final SupabaseClient client;
    if (_client != null) {
      client = _client;
    } else if (SupabaseService.isInitialized) {
      client = SupabaseService.client;
    } else {
      return const DatenexportErgebnis.gefehlt(DatenexportGrund.sitzung);
    }
    if (client.auth.currentUser == null) {
      return const DatenexportErgebnis.gefehlt(DatenexportGrund.sitzung);
    }

    try {
      // OHNE p_user: ein Client darf nur sein eigenes Konto exportieren
      // (die RPC weist jeden anderen Versuch ab - und die App versucht
      // ihn gar nicht erst).
      final roh = await client.rpc('export_my_data').timeout(_zeitlimit);
      if (roh is Map) {
        return DatenexportErgebnis.erhalten(Map<String, dynamic>.from(roh));
      }
      // Die RPC liefert immer ein Objekt - etwas anderes ist ein
      // unerwarteter Zustand (z. B. eine Fremd-Antwort eines Proxys).
      appLog('[DatenexportService] Unerwartete Antwort-Art: $roh');
      return const DatenexportErgebnis.gefehlt(DatenexportGrund.fehler);
    } on PostgrestException catch (e) {
      return DatenexportErgebnis.gefehlt(_einordnen(e));
    } on AuthRetryableFetchException {
      // Die Sitzung konnte nicht aktualisiert werden (Netz weg).
      return const DatenexportErgebnis.gefehlt(DatenexportGrund.netz);
    } on AuthException {
      return const DatenexportErgebnis.gefehlt(DatenexportGrund.sitzung);
    } on TimeoutException {
      return const DatenexportErgebnis.gefehlt(
        DatenexportGrund.nichtErreichbar,
      );
    } on SocketException {
      return const DatenexportErgebnis.gefehlt(DatenexportGrund.netz);
    } on http.ClientException {
      return const DatenexportErgebnis.gefehlt(DatenexportGrund.netz);
    } catch (e) {
      // SECURITY-AUDIT 08.12.2026 (L-22): Rohfehler nicht in die
      // Nutzeroberfläche - die Ursache bleibt im Log.
      appLog('[DatenexportService] Unerwarteter Fehler: $e');
      return const DatenexportErgebnis.gefehlt(DatenexportGrund.fehler);
    }
  }

  /// Ordnet einen Server-Fehler einem [DatenexportGrund] zu.
  ///
  /// Die RPC meldet ihre Bremsen und Sitzungsfehler als Text
  /// (`rate_limited`, `not_authenticated`, Migration 265) - ein
  /// Gateway davor kann statt der Antwort auch 429/503/401 liefern.
  /// Beides wird hier unterschieden.
  DatenexportGrund _einordnen(PostgrestException e) {
    final code = e.code ?? '';
    final meldung = e.message.toLowerCase();
    if (code == '429' || meldung.contains('rate_limited')) {
      return DatenexportGrund.bremse;
    }
    if (code == '503' || meldung.contains('unavailable')) {
      return DatenexportGrund.nichtErreichbar;
    }
    if (code == '401' ||
        code == 'PGRST301' ||
        meldung.contains('not_authenticated') ||
        meldung.contains('jwt')) {
      return DatenexportGrund.sitzung;
    }
    return DatenexportGrund.fehler;
  }
}
