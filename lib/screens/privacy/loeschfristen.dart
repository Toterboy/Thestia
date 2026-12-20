// Die Aufbewahrungsfristen für Transparenz-Seite und Löschprotokoll.
//
// BELEGBAR STATT NUR VORHANDEN (20.12.2026, DSGVO-Nachrüstung): Jede
// Zahl in den Texten zu "Bleibt befristet" und auf der
// Transparenz-Seite steht auch hier - und hier steht dazu, WO sie im
// Code belegt ist. Der Test
// `test/privacy/loeschfristen_belege_test.dart` hält drei Dinge
// gegeneinander:
//   1. die Konstante hier,
//   2. die genannte Quelle (Migration, Edge Function, Modul),
//   3. die Texte in `lib/l10n/strings/` (DE und EN) - die
//      Fristen-Texte der Transparenz-Seite in `transparenz.dart`.
//
// Was hier NICHT steht, hat keine belegte Frist - dann darf auch kein
// Text eine Zahl behaupten. Die Sperrliste (banned_emails) hat z. B.
// bewusst KEINE feste Frist (Migration 129, Kommentar zur Tabelle):
// sie wird deshalb ohne Zahl genannt.
///
/// Die Quellen sind als Datei + Suchtext notiert, damit der Test sie
/// wiederfindet, ohne die Migrations interpretieren zu müssen.
library;

/// Eine belegte Frist: [wert] in der Einheit [einheit], belegt in
/// [quelle] durch den Text [fundstelle].
typedef FristBeleg = ({
  String name,
  int wert,
  String einheit,
  String quelle,
  String fundstelle,
});

abstract final class Loeschfristen {
  /// Standort-Koordinaten: 30 Tage nach der letzten Prüfung.
  /// Quelle: Migration 129 (`location_retention_days` = 30, Cron
  /// `purge_stale_locations`).
  static const int standortTage = 30;

  /// Verifikations-Video: 30 Tage ab der GENEHMIGUNG der Verifizierung
  /// (bei Ablehnung 30 Tage ab Einreichung).
  /// Quelle: Migration 171 (`verification_approved_at < now() - interval
  /// '30 days'`).
  static const int videoTage = 30;

  /// Verifikations-Video ohne Entscheidung: Sicherheitsnetz 90 Tage.
  /// Quelle: Migration 171 (`o.created_at < now() - interval '90 days'`).
  static const int videoSicherheitsnetzTage = 90;

  /// Entschlüsselte Kopie des Verifikations-Videos bei der Sichtung
  /// durch die Administration: 20 Minuten.
  /// Quelle: Migration 152 (Cron `cleanup-verification-previews`).
  static const int videoVorschauMinuten = 20;

  /// Meldungen über andere (inkl. beigefügter Nachrichten): 180 Tage.
  /// Quelle: Migration 060 (Cron `cleanup_old_user_reports`).
  static const int meldungenTage = 180;

  /// Ereignisse der Elternfreigabe (Anfrage, Bestätigung, Widerruf):
  /// 180 Tage.
  /// Quelle: Migration 239 (Cron `cleanup_old_guardian_consent_audit`).
  static const int elternEreignisseTage = 180;

  /// Bestätigungs-Link der Elternfreigabe: 24 Stunden gültig (gespeichert
  /// war davon nur ein Hash).
  /// Quelle: Migration 179 (`token_expires_at = now() + interval
  /// '24 hours'`).
  static const int elternLinkStunden = 24;

  /// Nachweis, wer ein Ausweis-Video zur Prüfung geöffnet hat:
  /// 90 Tage.
  /// Quelle: Migration 220 (Cron auf `verification_media_access_log`).
  static const int ausweisZugriffeTage = 90;

  /// Nachrichten im Server-Zwischenspeicher (Zustellung über den Relay):
  /// 30 Tage.
  /// Quelle: Migration 106 (Cron `cleanup_old_relay_rows`).
  static const int relayTage = 30;

  /// Hinweis "für alle gelöscht" (ohne Inhalt): 180 Tage.
  /// Quelle: Migration 210 (Aufräumung der `match_message_events`).
  static const int loeschHinweisTage = 180;

  /// Gemeldete Bilder nach Abschluss der Prüfung: 90 Tage.
  /// Quelle: Migration 256 (`m.status <> 'pending_review' AND o.created_at
  /// < now() - interval '90 days'`).
  static const int gemeldeteBilderTage = 90;

  /// Gemeldete Bilder, harte Grenze auch ohne Sichtung: 365 Tage.
  /// Quelle: Migration 256 (`o.created_at < now() - interval '365 days'`).
  static const int gemeldeteBilderHoechstensTage = 365;

  /// Transit-Spark-Signale (Tokens, Merkmale): 24 Stunden.
  /// Quelle: Migration 081 (Cron auf `transit_signals`).
  static const int transitSignaleStunden = 24;

  /// Transit-Zuwinke (Soft-Pings): 48 Stunden.
  /// Quelle: Migration 083 (`expires_at = now() + interval '48 hours'`).
  static const int transitZuwinkeStunden = 48;

  /// Begegnungs-Token im Nahbereich: 45 Minuten gültig.
  /// Quelle: Migration 081 (`v_cutoff ... interval '45 minutes'`).
  static const int begegnungsTokenMinuten = 45;

  /// Lokale Begegnungshistorie auf dem Gerät: sichtbar 2 Stunden, danach
  /// automatisch verworfen.
  /// Quelle: `lib/models/transit/transit_models.dart`
  /// (`softRetention = Duration(hours: 2)`).
  static const int begegnungsHistorieStunden = 2;

  /// Basisperiode der BLE-Token-Rotation: 10 Minuten mit Zufallsversatz
  /// von 40 Prozent (also 6 bis 14 Minuten).
  /// Quelle: `lib/services/transit/transit_ble_privacy.dart`.
  static const int tokenRotationMinuten = 10;

  /// Zufallsversatz der Token-Rotation in Prozent.
  /// Quelle: `lib/services/transit/transit_ble_privacy.dart`.
  static const int tokenRotationToleranzProzent = 40;

  /// Sicherheits-Ereignisse (Fehlversuche, abgelehnte Anfragen,
  /// inklusive IP-Adressen): 30 Tage.
  /// Quelle: Betreiber-Vorgabe 20.12.2026, eingelöst durch den
  /// parallelen Arbeitsgang in Migration 261 (Cron
  /// `cleanup-security-events`, täglich).
  static const int securityEreignisseTage = 30;

  /// Rate-Limit-Mitschnitte (Schutz-Zähler, inklusive IP-Adressen):
  /// 7 Tage.
  /// Quelle: Betreiber-Vorgabe 20.12.2026, eingelöst durch Migration
  /// 261 (Cron `cleanup-rate-limit-hits`, täglich).
  static const int rateLimitMitschnitteTage = 7;

  /// Alle belegten Fristen mit ihrer Quelle - der Belege-Test
  /// (test/privacy/loeschfristen_belege_test.dart) hält sie gegen die
  /// Quell-Dateien UND gegen die Texte der Transparenz-Seite.
  static const List<FristBeleg> belege = [
    (
      name: 'standortTage',
      wert: standortTage,
      einheit: 'Tage',
      quelle: 'supabase/migrations/129_location_retention_and_privacy.sql',
      fundstelle: "location_retention_days', '30'",
    ),
    (
      name: 'videoTage',
      wert: videoTage,
      einheit: 'Tage',
      quelle: 'supabase/migrations/171_video_retention_from_approval.sql',
      fundstelle: "interval '30 days'",
    ),
    (
      name: 'videoSicherheitsnetzTage',
      wert: videoSicherheitsnetzTage,
      einheit: 'Tage',
      quelle: 'supabase/migrations/171_video_retention_from_approval.sql',
      fundstelle: "interval '90 days'",
    ),
    (
      name: 'videoVorschauMinuten',
      wert: videoVorschauMinuten,
      einheit: 'Minuten',
      quelle: 'supabase/migrations/152_cleanup_verification_previews.sql',
      fundstelle: "interval '20 minutes'",
    ),
    (
      name: 'meldungenTage',
      wert: meldungenTage,
      einheit: 'Tage',
      quelle: 'supabase/migrations/060_reports_quiz_retention.sql',
      fundstelle: "interval '180 days'",
    ),
    (
      name: 'elternEreignisseTage',
      wert: elternEreignisseTage,
      einheit: 'Tage',
      quelle: 'supabase/migrations/239_audit3_integrity.sql',
      fundstelle: "interval '180 days'",
    ),
    (
      name: 'elternLinkStunden',
      wert: elternLinkStunden,
      einheit: 'Stunden',
      quelle: 'supabase/migrations/179_guardian_email_purge_and_24h_token.sql',
      fundstelle: "interval '24 hours'",
    ),
    (
      name: 'ausweisZugriffeTage',
      wert: ausweisZugriffeTage,
      einheit: 'Tage',
      quelle: 'supabase/migrations/220_verification_media_access_log.sql',
      fundstelle: "interval '90 days'",
    ),
    (
      name: 'relayTage',
      wert: relayTage,
      einheit: 'Tage',
      quelle: 'supabase/migrations/106_relay_dating_hour_and_limits.sql',
      fundstelle: "interval '30 days'",
    ),
    (
      name: 'loeschHinweisTage',
      wert: loeschHinweisTage,
      einheit: 'Tage',
      quelle: 'supabase/migrations/210_match_message_counter_and_events.sql',
      fundstelle: "interval '180 days'",
    ),
    (
      name: 'gemeldeteBilderTage',
      wert: gemeldeteBilderTage,
      einheit: 'Tage',
      quelle: 'supabase/migrations/256_cleanup_reported_images.sql',
      fundstelle: "interval '90 days'",
    ),
    (
      name: 'gemeldeteBilderHoechstensTage',
      wert: gemeldeteBilderHoechstensTage,
      einheit: 'Tage',
      quelle: 'supabase/migrations/256_cleanup_reported_images.sql',
      fundstelle: "interval '365 days'",
    ),
    (
      name: 'transitSignaleStunden',
      wert: transitSignaleStunden,
      einheit: 'Stunden',
      quelle: 'supabase/migrations/081_transit_spark.sql',
      fundstelle: "interval '24 hours'",
    ),
    (
      name: 'transitZuwinkeStunden',
      wert: transitZuwinkeStunden,
      einheit: 'Stunden',
      quelle: 'supabase/migrations/083_transit_soft_ping.sql',
      fundstelle: "interval '48 hours'",
    ),
    (
      name: 'begegnungsTokenMinuten',
      wert: begegnungsTokenMinuten,
      einheit: 'Minuten',
      quelle: 'supabase/migrations/081_transit_spark.sql',
      fundstelle: "interval '45 minutes'",
    ),
    (
      name: 'begegnungsHistorieStunden',
      wert: begegnungsHistorieStunden,
      einheit: 'Stunden',
      quelle: 'lib/models/transit/transit_models.dart',
      fundstelle: 'softRetention = Duration(hours: 2)',
    ),
    // Diese beiden Fristen sind Betreiber-Vorgabe (20.12.2026) und
    // seit Migration 261 durch die Crons eingelöst. Solange eine
    // Quelle "BETREIBER-VORGABE" trägt, akzeptiert der Test das
    // ausdrücklich - hier tragen beide die echte Fundstelle.
    (
      name: 'securityEreignisseTage',
      wert: securityEreignisseTage,
      einheit: 'Tage',
      quelle: 'supabase/migrations/261_ip_retention_crons.sql',
      fundstelle: "interval '30 days'",
    ),
    (
      name: 'rateLimitMitschnitteTage',
      wert: rateLimitMitschnitteTage,
      einheit: 'Tage',
      quelle: 'supabase/migrations/261_ip_retention_crons.sql',
      fundstelle: "interval '7 days'",
    ),
  ];
}
