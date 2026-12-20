-- =============================================================================
-- 262_profiles_age_audit_retention.sql
-- =============================================================================
-- BEFUND (Sicherheits-Review 20.12.2026, F12):
--
--   profiles_age_audit (Migration 246) protokolliert jede Aenderung von
--   birth_date/verified_age - als Nachweis fuer den Jugendschutz, wer
--   wann welches Alter gesetzt hat. Dafuer ist die Spur wichtig. Ohne
--   Frist wachst sie aber unbegrenzt und haelt Geburtsdaten-Veraende-
--   rungen mit Zeitstempel dauerhaft vor.
--
--   Fehlend war bisher genau das: eine Loeschung. Es gibt weder eine
--   Frist noch einen Pfad, der alte Zeilen entfernt.
--
-- ENTSCHEIDUNG: 180 Tage. Das deckt die Spanne ab, in der eine
--   Alters-Aenderung fuer Moderation und Nachfragen ueberhaupt
--   relevant ist (Verifikationslauf, Jugendschutz-Faelle) - und ist
--   zugleich die kuerzeste Frist, die den Nachweis fuer einen ganzen
--   Verifikations- und Beschwerdezyklus erhaelt.
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.cleanup_profiles_age_audit()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_anzahl integer := 0;
BEGIN
  DELETE FROM public.profiles_age_audit
   WHERE created_at < now() - interval '180 days';
  GET DIAGNOSTICS v_anzahl = ROW_COUNT;

  RAISE NOTICE 'profiles_age_audit: % Eintrag(e) aelter als 180 Tage entfernt.',
    v_anzahl;
  RETURN v_anzahl;
END;
$$;

COMMENT ON FUNCTION public.cleanup_profiles_age_audit() IS
  'Frist fuer den Alters-Aenderungs-Nachweis: 180 Tage (Migration 262, '
  'BEFUND 20.12.2026 F12). Danach bleibt die Spur nicht mehr benoetigt.';

REVOKE ALL ON FUNCTION public.cleanup_profiles_age_audit()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_profiles_age_audit()
  TO service_role;

DO $schedule$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_extension WHERE extname = 'pg_cron'
  ) THEN
    RAISE WARNING
      'pg_cron fehlt - die Frist fuer profiles_age_audit wird nicht '
      'eingehalten. Bitte manuell pruefen.';
    RETURN;
  END IF;

  IF EXISTS (
    SELECT 1 FROM cron.job WHERE jobname = 'cleanup-profiles-age-audit'
  ) THEN
    PERFORM cron.unschedule('cleanup-profiles-age-audit');
  END IF;

  PERFORM cron.schedule(
    'cleanup-profiles-age-audit',
    '50 4 * * *',
    $job$ SELECT public.cleanup_profiles_age_audit(); $job$
  );
END;
$schedule$;

DO $check$
DECLARE
  v_jobs integer;
BEGIN
  IF has_function_privilege('anon', 'public.cleanup_profiles_age_audit()', 'EXECUTE')
     OR has_function_privilege(
       'authenticated', 'public.cleanup_profiles_age_audit()', 'EXECUTE') THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: der Alters-Audit-Cleanup darf '
      'fuer Clients nicht ausfuehrbar sein.';
  END IF;

  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    SELECT count(*) INTO v_jobs
      FROM cron.job WHERE jobname = 'cleanup-profiles-age-audit';
    IF v_jobs <> 1 THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: der Cron-Job '
        'cleanup-profiles-age-audit fehlt - die 180-Tage-Frist wuerde '
        'nicht eingehalten.';
    END IF;
  END IF;

  RAISE NOTICE 'profiles_age_audit: 180-Tage-Frist aktiv (Selbsttest 262 ok)';
END;
$check$;

COMMIT;
