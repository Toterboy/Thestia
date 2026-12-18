-- 258: Security-Digest als Betreiber-Mail (Alerting, OWASP A09)
--
-- Die Tabelle security_events (Migration 254) protokolliert
-- Fehlversuche und abgelehnte Anfragen persistent - ohne jemanden,
-- der sie ansieht, bleibt das Protokoll folgenlos. Diese Migration
-- setzt das Alerting auf: einmal täglich fasst die Edge Function
-- `security-digest` die Ereignisse der letzten 24 Stunden zusammen
-- und schickt sie als Mail an den Betreiber. Gibt es keine Ereignisse,
-- geht keine Mail raus (Details in der Function).
--
-- DER WEG (genau das Muster der Digests aus Migration 165):
--   pg_cron -> run_security_digest() -> net.http_post mit dem
--   internen Secret aus dem Vault -> Edge Function security-digest.
-- Die Funktion liest das Secret aus vault.decrypted_secrets und ruft
-- die Function per HTTP auf - die Prüfung (x-thestia-internal) sitzt
-- in der Function selbst.
--
-- PII: Die Mail zeigt IPs nur gekürzt, Namen/Adressen/IDs kommen
-- nirgends vor (siehe den Kopf der Edge Function).

BEGIN;

CREATE OR REPLACE FUNCTION public.run_security_digest()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_secret text;
BEGIN
  BEGIN
    SELECT decrypted_secret INTO v_secret
      FROM vault.decrypted_secrets
     WHERE name = 'thestia_internal_secret'
     LIMIT 1;
  EXCEPTION WHEN OTHERS THEN
    v_secret := NULL;
  END;

  IF v_secret IS NULL OR v_secret = '' THEN
    RAISE WARNING
      'run_security_digest: Secret thestia_internal_secret fehlt - kein '
      'Versand.';
    RETURN 0;
  END IF;

  -- 24 Stunden: ein täglicher Lauf, immer der Zeitraum seit dem
  -- letzten Morgen. Die Function zählt selbst, sie bekommt hier nur
  -- den Rahmen.
  PERFORM net.http_post(
    url := 'https://jftuigjbmmuvrckbchqo.supabase.co/functions/v1/security-digest',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-thestia-internal', v_secret
    ),
    body := jsonb_build_object(
      'windowHours', 24
    )
  );

  RETURN 1;
END;
$$;

COMMENT ON FUNCTION public.run_security_digest() IS
  'Stösst den täglichen Security-Digest an (net.http_post mit dem '
  'internen Secret aus dem Vault). Nur service_role (Migration 258).';

REVOKE ALL ON FUNCTION public.run_security_digest() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.run_security_digest() TO service_role;

-- ===========================================================================
-- Der Cron-Job (UTC)
-- ===========================================================================
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'security-digest-daily') THEN
      PERFORM cron.unschedule('security-digest-daily');
    END IF;
    -- 06:20 UTC: früh am Morgen, aber nicht zur vollen Stunde - dort
    -- laufen die anderen Aufräum-Jobs (04:15, 08:00). Der Betreiber
    -- findet die Mail dann beim ersten Blick in den Posteingang.
    PERFORM cron.schedule(
      'security-digest-daily', '20 6 * * *',
      $cron$ SELECT public.run_security_digest(); $cron$
    );
  ELSE
    RAISE WARNING
      'security-digest-Cron konnte nicht eingerichtet werden (pg_cron '
      'fehlt) - best-effort, wie bei den uebrigen Cleanups.';
  END IF;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'security-digest-Cron konnte nicht eingerichtet werden (best-effort): %', SQLERRM;
END;
$$;

-- ===========================================================================
-- Selbsttest
-- ===========================================================================
DO $check$
DECLARE
  v_jobs integer;
BEGIN
  -- Die Funktion muss für service_role ausführbar sein ...
  IF NOT has_function_privilege(
       'service_role', 'public.run_security_digest()', 'EXECUTE') THEN
    RAISE EXCEPTION
      'run_security_digest kann von service_role nicht ausgeführt werden.';
  END IF;

  -- ... und für Clients gesperrt bleiben. Die Funktion holt das
  -- interne Secret - wer sie aufrufen darf, käme an den Alarm heran.
  IF has_function_privilege('anon', 'public.run_security_digest()', 'EXECUTE')
     OR has_function_privilege(
       'authenticated', 'public.run_security_digest()', 'EXECUTE') THEN
    RAISE EXCEPTION
      'run_security_digest darf für Clients nicht ausführbar sein.';
  END IF;

  -- Der Cron-Job muss angelegt sein (wenn pg_cron vorhanden ist).
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    SELECT count(*) INTO v_jobs
      FROM cron.job
     WHERE jobname = 'security-digest-daily';
    IF v_jobs <> 1 THEN
      RAISE EXCEPTION 'Cron-Job security-digest-daily fehlt.';
    END IF;
  END IF;

  RAISE NOTICE 'Security-Digest: Funktion gesperrt, Cron eingerichtet (Selbsttest ok)';
END;
$check$;

COMMIT;
