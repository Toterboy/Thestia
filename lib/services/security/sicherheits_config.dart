// Die signierte Sicherheits-Konfiguration (Nutzerwunsch 15.12.2026).
//
// DER WEG: Eine Sicherheits-Update ist eine JSON-Datei, die MIT DEM
// PRIVATEN SCHLÜSSEL DES BETREIBERS (ML-DSA-65) signiert wurde. Die
// App prüft die Signatur gegen den eingebauten Vertrauensanker
// (sicherheits_config_trust.dart) und erst DANN wendet sie etwas an.
//
// WAS EINE KONFIGURATION KANN:
//   * Zertifikats-Pins ersetzen (die rotieren alle ~90 Tage - ohne
//     diesen Kanal bräuchte jedes Pin-Update ein neues Release),
//   * die Protokoll-Version anheben (die Voraussetzung für jedes
//     "Signal-Protokoll-Update", z. B. PQXDH),
//   * Feature-Schalter setzen,
//   * einen Neustart verlangen.
//
// DIE KANONISCHE FORM: Signiert wird EXAKT der gespeicherte
// Klartext (UTF-8). Die App signiert oder verändert nie neu - sie
// verifiziert die rohen Bytes und parst erst danach. Damit kann eine
// Kanonisierungs-Diskrepanz die Prüfung nicht auseinanderbringen.
import 'dart:convert';
import 'dart:typed_data';

import 'package:pqcrypto/pqcrypto.dart';

import 'package:thestia/utils/security/cert_pins.dart';

/// Ein Fehler der Sicherheits-Konfiguration (Signatur, Form, Version).
class SicherheitsConfigFehler implements Exception {
  const SicherheitsConfigFehler(this.grund);

  /// Der Grund (für Log-Ausgaben, nicht für Nutzertexte).
  final String grund;

  @override
  String toString() => 'SicherheitsConfigFehler: $grund';
}

/// Eine geprüfte Sicherheits-Konfiguration.
class SicherheitsConfig {
  const SicherheitsConfig({
    required this.version,
    required this.protokollVersion,
    required this.minProtokollVersion,
    required this.certPins,
    required this.features,
    required this.brauchtNeustart,
  });

  /// Die Konfigurations-Nummer (monoton steigend).
  final int version;

  /// Die zu sprechende Protokoll-Version (Signal-Envelope).
  final int protokollVersion;

  /// Die niedrigste akzeptierte Protokoll-Version des Gegenübers.
  final int minProtokollVersion;

  /// Die ersetzten Zertifikats-Pins (Host -> Eintrag).
  final Map<String, PinnedHost> certPins;

  /// Feature-Schalter (Freiraum für kommende Abschaltungen).
  final Map<String, bool> features;

  /// Muss die App nach dem Anwenden neu gestartet werden?
  final bool brauchtNeustart;

  /// Prüft Signatur und Form des Klartexts [rohtext].
  ///
  /// [signaturBase64] ist die ML-DSA-65-Signatur über die UTF-8-Bytes
  /// von [rohtext], [oeffentlichBase64] der Vertrauensanker.
  /// Wirft [SicherheitsConfigFehler], wenn etwas nicht passt.
  static SicherheitsConfig pruefe({
    required String rohtext,
    required String signaturBase64,
    required String oeffentlichBase64,
  }) {
    if (oeffentlichBase64.isEmpty) {
      // FAIL-CLOSED: ohne eingebauten Schlüssel ist das Feature
      // inaktiv - ungeprüfte Konfigurationen dürfen nichts ändern.
      throw const SicherheitsConfigFehler('kein Vertrauensanker eingebaut');
    }
    final Uint8List nachricht = Uint8List.fromList(utf8.encode(rohtext));
    final Uint8List signatur;
    final Uint8List oeffentlich;
    try {
      signatur = base64Decode(signaturBase64);
      oeffentlich = base64Decode(oeffentlichBase64);
    } on FormatException catch (e) {
      throw SicherheitsConfigFehler('Base64 kaputt: $e');
    }
    final gueltig = MlDsa.verify(
      oeffentlich,
      nachricht,
      signatur,
      DilithiumParams.mlDsa65,
    );
    if (!gueltig) {
      throw const SicherheitsConfigFehler('Signatur stimmt nicht');
    }

    // Erst NACH der Signatur wird geparst.
    final dynamic daten;
    try {
      daten = jsonDecode(rohtext);
    } on FormatException catch (e) {
      throw SicherheitsConfigFehler('JSON kaputt: $e');
    }
    if (daten is! Map<String, dynamic>) {
      throw const SicherheitsConfigFehler('kein JSON-Objekt');
    }
    final version = daten['version'] as int?;
    if (version == null || version < 1) {
      throw const SicherheitsConfigFehler('Version fehlt oder ungültig');
    }
    return SicherheitsConfig(
      version: version,
      protokollVersion: (daten['protokollVersion'] as int?) ?? 1,
      minProtokollVersion: (daten['minProtokollVersion'] as int?) ?? 1,
      certPins: _lesePins(daten['certPins']),
      features: _leseFeatures(daten['features']),
      brauchtNeustart: daten['brauchtNeustart'] == true,
    );
  }

  /// Die Zertifikats-Pins aus dem JSON (tolerant gegen Müll).
  static Map<String, PinnedHost> _lesePins(dynamic roh) {
    final ergebnis = <String, PinnedHost>{};
    if (roh is! Map) return ergebnis;
    for (final eintrag in roh.entries) {
      final host = eintrag.key;
      final wert = eintrag.value;
      if (host is! String || wert is! Map) continue;
      final pins = <String>[
        if (wert['pins'] is List)
          for (final p in wert['pins'] as List)
            if (p is String && p.isNotEmpty) p,
      ];
      if (pins.isEmpty) continue;
      final issuer = <String>[
        if (wert['issuer'] is List)
          for (final i in wert['issuer'] as List)
            if (i is String && i.isNotEmpty) i,
      ];
      ergebnis[host] = PinnedHost(
        pins: pins,
        leafNotBeforeEpoch: (wert['leafNotBeforeEpoch'] as num?)?.toInt() ?? 0,
        leafNotAfterEpoch: (wert['leafNotAfterEpoch'] as num?)?.toInt() ?? 0,
        issuer: issuer,
      );
    }
    return ergebnis;
  }

  /// Die Feature-Schalter aus dem JSON (tolerant gegen Müll).
  static Map<String, bool> _leseFeatures(dynamic roh) {
    final ergebnis = <String, bool>{};
    if (roh is! Map) return ergebnis;
    for (final eintrag in roh.entries) {
      if (eintrag.key is String && eintrag.value is bool) {
        ergebnis[eintrag.key as String] = eintrag.value as bool;
      }
    }
    return ergebnis;
  }

  /// Die kanonische JSON-Form (sortierte Schlüssel, kein Leerraum).
  ///
  /// DER WEG: Das WERKZEUG signiert diese Form, die App speichert und
  /// prüft genau sie. Sortiert wird rekursiv - damit dieselbe
  /// Konfiguration immer dieselben Bytes hat.
  static String kanonisch(Map<String, dynamic> daten) =>
      jsonEncode(_sortiert(daten));

  static dynamic _sortiert(dynamic wert) {
    if (wert is Map) {
      final schluessel = wert.keys.map((k) => k.toString()).toList()..sort();
      return <String, dynamic>{
        for (final k in schluessel) k: _sortiert(wert[k]),
      };
    }
    if (wert is List) return [for (final w in wert) _sortiert(w)];
    return wert;
  }
}
