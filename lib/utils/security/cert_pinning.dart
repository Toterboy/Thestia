import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'package:thestia/utils/security/cert_pins.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Zertifikat-Pinning (DER-Hash, SHA-256) – fail-closed.
///
/// Schützt vor Man-in-the-Middle, selbst wenn ein Angreifer ein gültiges,
/// von einer vertrauenswürdigen CA ausgestelltes Zertifikat präsentieren
/// könnte. Wir vergleichen den SHA-256-Hash des gesamten X.509-Zertifikats
/// (DER-kodiert) des Servers mit unseren fest einkodierten, erwarteten Hashes.
///
/// Warum DER (nicht SPKI)?
///   - dart:io X509Certificate hat kein publicKey-Feld
///   - pointycastle X509Utils ist src/-only (kein öffentliches API)
///   - Manuelle DER-Parsing zur SPKI-Extraktion ist fragil und fehleranfällig
///     (siehe Commit-Historie: zwei Anläufe, beide mit Byte-Offset-Bugs)
///   - Let's Encrypt generiert bei jeder Erneuerung neue Keys → SPKI ändert
///     sich ebenso wie DER → kein praktischer Vorteil für Leaf-Zertifikate
///   - Intermediate + Root DER-Hashes sind für Jahre stabil
///
/// Die Pins selbst stehen in `cert_pins.dart` - das ist die EINE Quelle,
/// die auch das Rotations-Werkzeug liest (Audit 16.11.2026).
///
/// Pinning-Strategie (Audit 16.11.2026, überarbeitet):
///
/// DER BISHERIGE ZUSTAND (befund im Sicherheits-Audit vom 16.11.2026):
/// Der Rotations-Fallback war **dauerhaft** aktiv. Stimmt der Leaf-Pin
/// nicht, wurde auf CA-Ebene degradiert (Aussteller + Host + Gültigkeit).
/// Damit war der Leaf-Pin faktisch OPTIONAL: ein Kompromitt der CA
/// (Google Trust Services) wäre sofort MITM-fähig gewesen - genau das
/// Szenario, das die eMudhra-Lücke ausgelöst hat. Der Live-Test am
/// 16.11.2026 zeigte es deutlich: der gepinnte Leaf-Pin war seit dem
/// 24.10.2026 veraltet, die App lief deshalb nur noch über den
/// Fallback.
///
/// JETZT: Der Fallback gilt **nur im Rotationsfenster** um das Ablaufdatum
/// des gepinnten Leaf-Zertifikats (siehe `PinnedHost.rotationWindowOpen`).
/// Außerhalb dieses Fensters gilt: Leaf-Pin passt nicht → Verbindung
/// wird abgebrochen. Wer die App nicht aktualisiert, verliert nach dem
/// Ablauf den Zugang - das ist der gewollte Druck, die Pins zu pflegen.
///
/// Extraktion der DER-Hashes (unabhängig verifiziert via openssl + Node.js):
///
///   # 1. Zertifikatskette abrufen:
///   openssl s_client -connect jftuigjbmmuvrckbchqo.supabase.co:443 \
///     -showcerts 2>/dev/null > cert_chain.pem
///
///   # 2. Leaf (erstes Zertifikat):
///   awk '/BEGIN CERTIFICATE/,/END CERTIFICATE/' cert_chain.pem | head -22 | \
///     openssl x509 -outform der | openssl dgst -sha256 -binary | openssl base64
///
///   # 3. Intermediate (zweites Zertifikat): analog mit zweitem Block
///   # 4. Root (drittes Zertifikat): analog mit drittem Block
///
///   # Alternative (Node.js, falls openssl nicht verfügbar):
///   node -e "const tls=require('tls');const c=tls.connect({host:'...',port:443,
///   servername:'...',rejectUnauthorized:false},()=>{const r=c.getPeerCertificate(true);
///   const cr=require('crypto');[r,r.issuerCertificate,
///   r.issuerCertificate?.issuerCertificate].filter(Boolean).forEach(cert=>{
///   console.log(cr.createHash('sha256').update(Buffer.from(cert.raw,'base64'))
///   .digest('base64'));});c.end();});"
///
/// WICHTIG: `withTrustedRoots: false` + leerer Root-CA-Store erzwingt
/// den Callback für JEDE Verbindung — nicht nur bei CA-Fehlern.
class CertPinning {
  /// Standard-Host (Supabase), wenn kein Host explizit übergeben wird.
  static const String _defaultHost = kDefaultPinnedHost;

  /// Die gepinnten Hosts (die eine Quelle der Wahrheit - die Grundlage
  /// aus dem Code).
  static const Map<String, PinnedHost> _basis = kPinnedHosts;

  /// Die zur Laufzeit ERSATZTEN Pin-Einträge (Sicherheits-Update).
  ///
  /// DER WEG (Nutzerwunsch 15.12.2026, "Sicherheitsupdates in der App"):
  /// Zertifikate rotieren alle ~90 Tage - die Pins im Code sind damit
  /// ein Wartungsfall, und das jetzige Supabase-Pin läuft am
  /// 22.01.2027 ab. Eine SIGNIERTE Sicherheits-Konfiguration kann die
  /// Pins hier ersetzen, ohne dass ein neues Release nötig ist. Die
  /// Tabelle im Code bleibt die Grundlage (fail-closed: ohne beides
  /// wird nicht verbunden).
  static final Map<String, PinnedHost> _laufzeit = {};

  /// Der gültige Eintrag für [host]: der Laufzeit-Eintrag, sonst der
  /// aus dem Code.
  static PinnedHost? _pinFuer(String host) => _laufzeit[host] ?? _basis[host];

  /// Der geplante Termin der nächsten Pin-Rotation (UTC).
  ///
  /// DER WEG (17.12.2026, Nutzerwunsch "das Datum, wann die Rotation
  /// stattfinden soll - es soll sich immer mit aktualisieren"): das
  /// Rotationsfenster öffnet sich 30 Tage vor Ablauf des gepinnten
  /// Leaf-Zertifikats (dieselbe Grenze wie
  /// tool/checks/check_cert_pins.py) - daran lässt sich der Termin
  /// ABLESEN, ohne ihn zu speichern. Weil die Rotation über das
  /// Sicherheits-Update die Pins (und damit die Ablaufdaten) ersetzt,
  /// rückt der Termin nach jeder Rotation von selbst weiter.
  ///
  /// Gerechnet wird über die GÜLTIGEN Einträge (Laufzeit-Pins vor
  /// Code-Tabelle). `null`, wenn keine Einträge da sind.
  static DateTime? naechstePinRotation() {
    DateTime? fruehest;
    for (final host in <String>{..._laufzeit.keys, ..._basis.keys}) {
      final eintrag = _pinFuer(host);
      if (eintrag == null) continue;
      final fenster = eintrag.leafNotAfter.subtract(const Duration(days: 30));
      if (fruehest == null || fenster.isBefore(fruehest)) fruehest = fenster;
    }
    return fruehest;
  }

  /// Ersetzt Pin-Einträge zur Laufzeit (aus der geprüften
  /// Sicherheits-Konfiguration). Nicht gelistete Hosts behalten ihren
  /// Eintrag aus dem Code.
  static void setzeLaufzeitPins(Map<String, PinnedHost> ersatz) {
    _laufzeit
      ..clear()
      ..addAll(ersatz);
  }

  /// Für Tests: die Laufzeit-Einträge wieder leeren.
  @visibleForTesting
  static void zuruecksetzenLaufzeitPins() => _laufzeit.clear();

  /// Ob [host] ein gepinnter Host ist (exakter Vergleich, v0.9.0).
  static bool isPinnedHost(String host) {
    final needle = host.toLowerCase();
    return _basis.keys
        .followedBy(_laufzeit.keys)
        .any((h) => h.toLowerCase() == needle);
  }

  /// Prüft ein Zertifikat für [expectedHost] (reine Logik, v0.9.0):
  /// exakter Pin ODER – **nur im Rotationsfenster** – eng begrenzter
  /// Rotation-Fallback (Issuer + Host + Gültigkeit).
  static bool verifyCertificate({
    required String expectedHost,
    required X509Certificate cert,
    required String certHost,
    DateTime? now,
  }) {
    final pinned = _pinFuer(expectedHost);
    if (pinned == null) return false;
    final hash = base64Encode(sha256.convert(cert.der).bytes);
    if (pinned.pins.contains(hash)) return true;
    // DER FALLBACK NUR IM ROTATIONSFENSTER (Audit 16.11.2026).
    if (!pinMismatchAllowed(host: expectedHost, now: now)) return false;
    return pinned.issuerFallbackMatches(
      targetHost: expectedHost,
      cert: cert,
      certHost: certHost,
    );
  }

  /// Darf ein Leaf-Pin-Mismatch durch den Rotation-Fallback aufgefangen
  /// werden?
  ///
  /// DER GRUND (Audit 16.11.2026): Der Fallback war dauerhaft offen und
  /// hat den Leaf-Pin damit entwertet (ein Kompromitt der CA wäre sofort
  /// MITM-fähig). Jetzt gilt er nur im Rotationsfenster um das Ablaufdatum
  /// des gepinnten Leaf-Zertifikats.
  ///
  /// REINE LOGIK (ohne Zertifikat) - damit im Test prüfbar.
  @visibleForTesting
  static bool pinMismatchAllowed({required String host, DateTime? now}) {
    final pinned = _pinFuer(host);
    if (pinned == null) return false;
    return pinned.rotationWindowOpen(now ?? DateTime.now());
  }

  /// Für Tests: die aktuell konfigurierten DER-Hashes des Standard-Hosts.
  @visibleForTesting
  static List<String> get pinnedCertHashes =>
      _pinFuer(_defaultHost)?.pins ?? const <String>[];

  /// Für Tests: die DER-Hashes eines konkreten Hosts (leer = unbekannt).
  @visibleForTesting
  static List<String> pinnedCertHashesFor(String host) =>
      _pinFuer(host)?.pins ?? const <String>[];

  /// Für Tests/Werkzeuge: das Ablaufdatum des gepinnten Leaf-Zertifikats.
  @visibleForTesting
  static DateTime? pinnedLeafValidUntil(String host) =>
      _pinFuer(host)?.leafNotAfter;

  /// Für Tests/Werkzeuge: das Rotationsfenster des Hosts.
  @visibleForTesting
  static ({DateTime from, DateTime to})? rotationWindowFor(String host) {
    final pinned = _pinFuer(host);
    if (pinned == null) return null;
    final bis = pinned.leafNotAfter;
    return (
      from: bis.subtract(const Duration(days: kRotationLeadDays)),
      to: bis.add(const Duration(days: kRotationGraceDays)),
    );
  }

  /// Erzeugt einen [HttpClient] mit DER-Pinning für [host].
  ///
  /// - Gepinnte Hosts: exakter Leaf-Pin; bei Mismatch wird der
  ///   Rotation-Fallback **nur im Rotationsfenster** geprüft (Issuer +
  ///   Host + Gültigkeit).
  /// - Ungepinnte Hosts: **fail-closed** – leerer Root-Store, jeder
  ///   Zertifikatversuch wird abgelehnt. Vorher liefen diese Hosts über
  ///   den System-Trust-Store; damit hätte eine nachinstallierte
  ///   Fremd-CA (MDM, Stalkerware) das Pinning umgangen (Befund im
  ///   Audit vom 16.11.2026). Wer einen eigenen Supabase-Host
  ///   betreibt, MUSS dessen Pins eintragen (siehe
  ///   `tool/scripts/rotate_cert_pins.dart`).
  static HttpClient pinnedHttpClient([String? host]) {
    final targetHost = host ?? _defaultHost;
    final pinned = _pinFuer(targetHost);

    if (pinned == null) {
      // FAIL-CLOSED: kein Pin -> kein System-Trust.
      final client = HttpClient(
        context: SecurityContext(withTrustedRoots: false),
      );
      client.badCertificateCallback = (cert, certHost, port) {
        if (kDebugMode) {
          appLog(
            '[CERT_PINNING] Keine Pins für $certHost:$port konfiguriert - '
            'Verbindung abgelehnt (fail-closed).',
          );
        }
        return false;
      };
      return client;
    }

    final context = SecurityContext(withTrustedRoots: false);
    final client = HttpClient(context: context);
    client.badCertificateCallback = (cert, certHost, port) {
      // Strikte Stufe: Callback läuft IMMER (leerer Root-Store) -
      // auch bei systemseitig gültigen Zertifikaten (Schutz vor
      // nachinstallierten Fremd-CAs auf dem Gerät).
      if (verifyCertificate(
        expectedHost: targetHost,
        cert: cert,
        certHost: certHost,
      )) {
        return true;
      }

      if (kDebugMode) {
        appLog(
          '[CERT_PINNING] ACHTUNG: Zertifikat-Pin-Mismatch für '
          '$certHost:$port, möglicher MITM-Angriff! Verbindung abgelehnt.',
        );
      }
      return false;
    };
    return client;
  }
}

/// Der Aussteller-Fallback (nur im Rotationsfenster).
extension _PinnedHostFallback on PinnedHost {
  /// Prüft den Rotation-Fallback: Zertifikat muss
  /// 1. vom erwarteten Intermediate (exakter CN + Organisation, Audit M-9),
  /// 2. für den Ziel-Host und
  /// 3. innerhalb seines Gültigkeitszeitraums ausgestellt sein.
  bool issuerFallbackMatches({
    required String targetHost,
    required X509Certificate cert,
    required String certHost,
  }) {
    final hostOk = certHost.toLowerCase() == targetHost.toLowerCase();
    // Whitespace normalisieren, Kleinbuchstaben; ALLE Komponenten müssen
    // enthalten sein (CN des konkreten Intermediates + Organisation).
    final issuerNormalized = cert.issuer.toLowerCase().replaceAll(
      RegExp(r'\s+'),
      ' ',
    );
    final issuerOk = issuer.every(issuerNormalized.contains);
    final now = DateTime.now();
    final validityOk =
        cert.startValidity.isBefore(now) && cert.endValidity.isAfter(now);

    return hostOk && issuerOk && validityOk;
  }
}
