-- =============================================================================
-- 261_ip_retention_crons.sql
-- =============================================================================
-- BEFUND (Sicherheits-Review 20.12.2026, F5):
--
--   Zwei Tabellen sammeln sicherheitsrelevante Restdaten OHNE jede
--   Frist:
--
--     * security_events (Migration 254) haelt Fehlversuche und
--       abgelehnte Anfragen - mit der IP-Adresse des Absenders. Die
--       Tabelle ist fuer das Alerting gedacht (taeglicher Digest,
--       Migration 258), nicht als Langzeitarchiv. Jede IP darin ist
--       ein personenbezug, der nach abgeschlossener Auswertung nicht
--       mehr gebraucht wird.
--     * rate_limit_hits (Migration 042) zaehlt Zugriffe je Bucket und
--       Fenster. Die Buckets tragen Nutzer-IDs und E-Mail-Adressen im
--       Schluessel. Operational noetig sind sie nur fuer die laufende
--       Bremse (Fenster im Minuten-/Stundenbereich).
--
--   Beides war bis hierher unbegrenzt: je gescheitertem Login eine
--   Zeile, je Anfrage ein Zaehler - dauerhaft, mit IP.
--
-- ENTSCHEIDUNG DES NUTZERS (20.12.2026): die Aufbewahrung wird
-- KUERZER als bisher gedacht:
--
--     * security_events: 30 Tage
--     * rate_limit_hits: 7 Tage (global, nicht nur je Nutzer)
--
-- Beide Fristen sind in der Datenschutzerklaerung nachzutragen
-- (docs/recht/DATENSCHUTZ.md, Abschnitt 2) und stehen dort ab jetzt
-- auch so.
-- =============================================================================

BEGIN;

-- =============================================================================
-- 1) security_events: 30 Tage
-- =============================================================================
CREATE OR REPLACE FUNCTION public.cleanup_security_events()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_anzahl integer := 0;
BEGIN
  DELETE FROM security_events
   WHERE created_at < now() - interval '30 days';
  GET DIAGNOSTICS v_anzahl = ROW_COUNT;

  RAISE NOTICE 'security_events: % Eintrag(e) aelter als 30 Tage entfernt.',
    v_anzahl;
  RETURN v_anzahl;
END;
$$;

COMMENT ON FUNCTION public.cleanup_security_events() IS
  'Frist fuer die Sicherheits-Ereignisse (inkl. IP-Adresse): 30 Tage '
  '(Migration 261, BEFUND 20.12.2026 F5, Entscheidung des Nutzers). '
  'Danach reicht der taegliche Digest als Auswertung.';

REVOKE ALL ON FUNCTION public.cleanup_security_events()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_security_events()
  TO service_role;

-- =============================================================================
-- 2) rate_limit_hits: 7 Tage (global)
-- =============================================================================
-- GLOBAL heisst hier: alle Zaehler, nicht nur die des eigenen Kontos.
-- Die Schluessel tragen Nutzer-IDs und E-Mail-Adressen - nach sieben
-- Tagen ist kein Fenster mehr aktiv (die laengsten Fenster sind eine
-- Stunde), und was danach liegt, ist nur noch Altlast.
CREATE OR REPLACE FUNCTION public.cleanup_rate_limit_hits()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_anzahl integer := 0;
BEGIN
  DELETE FROM public.rate_limit_hits
   WHERE window_start < now() - interval '7 days';
  GET DIAGNOSTICS v_anzahl = ROW_COUNT;

  RAISE NOTICE 'rate_limit_hits: % Zaehler-Fenster aelter als 7 Tage entfernt.',
    v_anzahl;
  RETURN v_anzahl;
END;
$$;

COMMENT ON FUNCTION public.cleanup_rate_limit_hits() IS
  'Frist fuer die Rate-Limit-Zaehler (Schluessel mit Nutzer-ID/E-Mail): '
  '7 Tage global (Migration 261, BEFUND 20.12.2026 F5, Entscheidung des '
  'Nutzers).';

REVOKE ALL ON FUNCTION public.cleanup_rate_limit_hits()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_rate_limit_hits()
  TO service_role;

-- =============================================================================
-- 3) Die Cron-Jobs (taeglich, in den Nachtlauf)
-- =============================================================================
DO $schedule$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_extension WHERE extname = 'pg_cron'
  ) THEN
    RAISE WARNING
      'pg_cron fehlt - die Fristen fuer security_events und '
      'rate_limit_hits werden NICHT eingehalten. Bitte manuell pruefen.';
    RETURN;
  END IF;

  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'cleanup-security-events') THEN
    PERFORM cron.unschedule('cleanup-security-events');
  END IF;
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'cleanup-rate-limit-hits') THEN
    PERFORM cron.unschedule('cleanup-rate-limit-hits');
  END IF;

  PERFORM cron.schedule(
    'cleanup-security-events',
    '40 4 * * *',
    $job$ SELECT public.cleanup_security_events(); $job$
  );
  PERFORM cron.schedule(
    'cleanup-rate-limit-hits',
    '45 4 * * *',
    $job$ SELECT public.cleanup_rate_limit_hits(); $job$
  );
END;
$schedule$;

-- =============================================================================
-- 4) Selbsttest (fail-fast)
-- =============================================================================
DO $check$
DECLARE
  v_jobs integer;
BEGIN
  IF has_function_privilege('anon', 'public.cleanup_security_events()', 'EXECUTE')
     OR has_function_privilege(
       'authenticated', 'public.cleanup_security_events()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.cleanup_rate_limit_hits()', 'EXECUTE')
     OR has_function_privilege(
       'authenticated', 'public.cleanup_rate_limit_hits()', 'EXECUTE') THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: die Frist-Jobs duerfen fuer '
      'Clients nicht ausfuehrbar sein.';
  END IF;

  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    SELECT count(*) INTO v_jobs
      FROM cron.job
     WHERE jobname IN ('cleanup-security-events', 'cleanup-rate-limit-hits');
    IF v_jobs <> 2 THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: % der beiden Frist-Crons sind '
        'angelegt (erwartet 2) - ohne sie bleiben IP-Adressen und '
        'Zaehler unbegrenzt liegen.', v_jobs;
    END IF;
  ELSE
    RAISE WARNING
      'pg_cron fehlt: die Fristen fuer security_events/rate_limit_hits '
      'werden nicht eingehalten.';
  END IF;

  RAISE NOTICE
    'IP-Fristen: security_events 30 Tage, rate_limit_hits 7 Tage '
    '(Selbsttest 261 ok)';
END;
$check$;

COMMIT;
