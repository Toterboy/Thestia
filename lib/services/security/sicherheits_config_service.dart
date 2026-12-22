// Das Holen, Prüfen und Anwenden der Sicherheits-Konfiguration
// (Nutzerwunsch 15.12.2026: "Sicherheitsupdates in der App statt jedes
// Mal ein neues Release").
//
// DER WEG: Die Konfiguration liegt in der app_config-Tabelle (genau
// wie min_app_version_build - derselbe Kanal, den die App schon seit
// 0.9.0 liest). Zwei Zeilen:
//   * `security_config`      - der Klartext (kanonisches JSON),
//   * `security_config_sig`  - die ML-DSA-65-Signatur darüber.
// Beim Start prüft die App im Hintergrund, ob eine NEUERE, gültige
// Konfiguration vorliegt - nicht sichtbar, bis sie da ist (der
// Nutzerwunsch: "beim Appstart nach einem Update suchen (nicht
// angezeigt)"). Ist eine da, kommt EIN Popup ("Sicherheitsupdate"),
// und der Nutzer entscheidet. Erst danach ändert sich etwas.
//
// FAIL-CLOSED: ohne gültige Signatur passiert NICHTS. Ein Fehler
// beim Lesen bleibt folgenlos (die angewandte Konfiguration gilt
// weiter, der nächste Start fragt wieder).
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/services/chat/protokoll_version.dart';
import 'package:thestia/services/security/sicherheits_config.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/utils/security/cert_pinning.dart';
import 'package:thestia/utils/security/sicherheits_config_trust.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Das Holen und Anwenden von Sicherheits-Updates.
class SicherheitsConfigService {
  SicherheitsConfigService({this.lesen, this.oeffentlich});

  /// Das Lesen der Config-Zeilen (Schlüssel -> Wert). Im Test ersetzt.
  ///
  /// Standard: die app_config-Tabelle über Supabase (fail-closed bei
  /// Fehler - siehe [holeGeprueft]).
  final Future<Map<String, String>> Function()? lesen;

  /// Der Vertrauensanker (Standard: der in die App eingebaute).
  final String? oeffentlich;

  /// Die Schlüssel in der app_config-Tabelle.
  static const String configKey = 'security_config';
  static const String signaturKey = 'security_config_sig';

  /// Der lokale Merker für die zuletzt ANGEWENDETE Version.
  static const String angewendetCacheKey = 'security_config_angewendet';

  /// Die zuletzt angewendete Version (0 = noch nie).
  static Future<int> angewendeteVersion() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(angewendetCacheKey) ?? 0;
  }

  /// Holt und prüft die Konfiguration.
  ///
  /// `null` heißt: keine da, nicht konfiguriert, Signatur falsch oder
  /// Fehler - in JEDEM Fall ändert sich nichts (fail-closed).
  Future<SicherheitsConfig?> holeGeprueft() async {
    final oeffentlich = this.oeffentlich ?? kSicherheitsConfigOeffentlich;
    if (oeffentlich.isEmpty) return null;
    try {
      final zeilen = await (lesen ?? _ausDerTabelle)();
      final rohtext = zeilen[configKey];
      final signatur = zeilen[signaturKey];
      if (rohtext == null || rohtext.isEmpty) return null;
      if (signatur == null || signatur.isEmpty) return null;
      return SicherheitsConfig.pruefe(
        rohtext: rohtext,
        signaturBase64: signatur,
        oeffentlichBase64: oeffentlich,
      );
    } catch (e) {
      // Ein Fehler beim Lesen oder Prüfen bleibt ohne Folgen - die
      // angewandte Konfiguration gilt weiter. Die Ursache ist für die
      // Diagnose sichtbar, für den Nutzer nicht.
      // ignore: avoid_print
      appLog('[SicherheitsConfig] Prüfung fehlgeschlagen: $e');
      return null;
    }
  }

  /// Gibt das verfügbare Update zurück - oder `null`, wenn keins da ist.
  ///
  /// Verglichen wird mit der zuletzt ANGEWENDETEN Version: eine
  /// Konfiguration, die der Nutzer schon bestätigt hat, kommt nicht
  /// wieder.
  Future<SicherheitsConfig?> holeVerfuegbaresUpdate() async {
    final config = await holeGeprueft();
    if (config == null) return null;
    final angewendet = await angewendeteVersion();
    return config.version > angewendet ? config : null;
  }

  /// Wendet die Konfiguration an und merkt sie sich.
  ///
  /// Was passiert: die Zertifikats-Pins werden ersetzt (sie gelten für
  /// jede ab jetzt aufgebauten Verbindung), die Protokoll-Version wird
  /// angehoben, die Version wird gemerkt. Der Rückgabewert sagt, ob
  /// ein Neustart nötig ist (die Konfiguration verlangt ihn).
  Future<bool> wendeAn(SicherheitsConfig config) async {
    if (config.certPins.isNotEmpty) {
      CertPinning.setzeLaufzeitPins(config.certPins);
    }
    SignalProtokollVersion.setze(config.protokollVersion);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(angewendetCacheKey, config.version);
    return config.brauchtNeustart;
  }

  /// Das Lesen aus der app_config-Tabelle (fail-closed bei Fehler).
  static Future<Map<String, String>> _ausDerTabelle() async {
    if (!SupabaseService.isInitialized) return const <String, String>{};
    final antwort = await SupabaseService.client
        .from('app_config')
        .select('key, value')
        .inFilter('key', <String>[configKey, signaturKey])
        .timeout(const Duration(seconds: 6));
    return <String, String>{
      for (final zeile in antwort)
        if (zeile['key'] is String && zeile['value'] is String)
          zeile['key'] as String: zeile['value'] as String,
    };
  }
}
