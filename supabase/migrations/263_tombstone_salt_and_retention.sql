-- =============================================================================
-- 263_tombstone_salt_and_retention.sql
-- =============================================================================
-- BEFUND (Sicherheits-Review 20.12.2026, F13):
--
--   Der Tombstone fuer geloeschte Konten (public.deleted_users, Migration
--   038) war in Kommentar und Code uneins:
--
--     * 038:10 beschreibt einen SHA-256-Hash der Kontokennung,
--     * 038:40 schrieb md5(OLD.id::text),
--     * 040:376 hat den Code auf SHA-256 umgestellt - aber weiter OHNE
--       Salt. Ein ungesalzener Hash einer UUID ist ratbar: wer eine
--       Kontokennung vermutet, rechnet den Hash nach und weiss, dass
--       DIESES Konto geloescht wurde (Zuordnung ueber den Hash).
--     * Die Datenschutzerklaerung spricht weiter vom MD5 und sagt
--       "bleibt dauerhaft bestehen" - beides stimmt nicht mehr.
--
--   Und es gibt keine Frist: die Zeilen bleiben unbegrenzt liegen.
--
-- AENDERUNGEN (Muster aus Migration 248, transit_pseudonym):
--
--   1) Ein servergeheimer Salt in public.internal_secrets
--      ('deleted_users_salt'). Der Salt verlaesst die Datenbank nie,
--      wird bei fehlendem Salt angelegt und ist fuer Clients
--      unerreichbar (REVOKE ALL, wie 248).
--   2) Der Trigger schreibt SHA-256(salt || kontokennung) - Kommentar
--      und Code sagen jetzt dasselbe. Alte Zeilen (md5 bzw. SHA-256
--      ohne Salt) bleiben liegen und laufen ueber die Frist aus - ein
--      Re-Hash ist bei Einweg-Hashes nicht moeglich.
--   3) Frist fuer deleted_users: 365 Tage (Cron).
-- =============================================================================

BEGIN;

-- =============================================================================
-- 1) Der Salt (servergeheim)
-- =============================================================================
DO $salt$
BEGIN
  INSERT INTO public.internal_secrets (key, value)
  VALUES (
    'deleted_users_salt',
    encode(
      sha256((random()::text || clock_timestamp()::text
              || gen_random_uuid()::text)::bytea)
      || sha256((gen_random_uuid()::text || random()::text)::bytea),
      'hex')
  )
  ON CONFLICT (key) DO NOTHING;
END;
$salt$;

-- =============================================================================
-- 2) Der Tombstone: SHA-256 MIT Salt
-- =============================================================================
CREATE OR REPLACE FUNCTION public.record_deleted_user_tombstone()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_salt text;
BEGIN
  SELECT value INTO v_salt
    FROM public.internal_secrets
   WHERE key = 'deleted_users_salt';

  IF v_salt IS NULL OR v_salt = '' THEN
    -- Ohne Salt kein Tombstone. Ein ungesalzener Hash waere wieder
    -- ratbar - und ein "gar kein Eintrag" ist der kleinere Schaden
    -- als ein nachrechenbarer.
    RAISE WARNING
      'record_deleted_user_tombstone: deleted_users_salt fehlt - kein '
      'Tombstone geschrieben.';
    RETURN OLD;
  END IF;

  INSERT INTO public.deleted_users (user_id_hash)
  VALUES (
    encode(sha256(convert_to(v_salt || OLD.id::text, 'UTF8')), 'hex')
  )
  ON CONFLICT (user_id_hash) DO NOTHING;
  RETURN OLD;
END;
$$;

COMMENT ON FUNCTION public.record_deleted_user_tombstone() IS
  'Tragt beim Loeschen eines Kontos einen Tombstone ein: SHA-256(server-'
  'geheimer Salt || Kontokennung), keine personenbezogenen Angaben '
  '(Migration 263, BEFUND 20.12.2026 F13 - vorher md5 bzw. SHA-256 ohne '
  'Salt, der Kommentar sprach von SHA-256). Ohne Salt wird kein '
  'Eintrag geschrieben.';

-- =============================================================================
-- 3) Frist: 365 Tage
-- =============================================================================
CREATE OR REPLACE FUNCTION public.cleanup_deleted_users()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_anzahl integer := 0;
BEGIN
  DELETE FROM public.deleted_users
   WHERE deleted_at < now() - interval '365 days';
  GET DIAGNOSTICS v_anzahl = ROW_COUNT;

  RAISE NOTICE 'deleted_users: % Tombstone(s) aelter als 365 Tage entfernt.',
    v_anzahl;
  RETURN v_anzahl;
END;
$$;

COMMENT ON FUNCTION public.cleanup_deleted_users() IS
  'Frist fuer die Tombstones geloeschter Konten: 365 Tage (Migration '
  '263, BEFUND 20.12.2026 F13). Danach bleibt kein Merkzeichen mehr '
  'liegen - auch in der Datenschutzerklaerung steht ab jetzt diese '
  'Frist.';

REVOKE ALL ON FUNCTION public.cleanup_deleted_users()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_deleted_users()
  TO service_role;

DO $schedule$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_extension WHERE extname = 'pg_cron'
  ) THEN
    RAISE WARNING
      'pg_cron fehlt - die Frist fuer deleted_users wird nicht '
      'eingehalten. Bitte manuell pruefen.';
    RETURN;
  END IF;

  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'cleanup-deleted-users') THEN
    PERFORM cron.unschedule('cleanup-deleted-users');
  END IF;

  PERFORM cron.schedule(
    'cleanup-deleted-users',
    '55 4 * * *',
    $job$ SELECT public.cleanup_deleted_users(); $job$
  );
END;
$schedule$;

-- =============================================================================
-- 4) Selbsttest (fail-fast)
-- =============================================================================
DO $check$
DECLARE
  v_quelle text;
  v_jobs   integer;
BEGIN
  SELECT prosrc INTO v_quelle
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public'
     AND p.proname = 'record_deleted_user_tombstone';

  IF v_quelle IS NULL
     OR v_quelle NOT LIKE '%internal_secrets%'
     OR v_quelle NOT LIKE '%sha256%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: der Tombstone rechnet nicht '
      'SHA-256 mit Salt (Muster 248).';
  END IF;
  IF v_quelle LIKE '%md5(%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: der Tombstone nutzt wieder md5 - '
      'Kommentar und Code muessen uebereinstimmen.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.internal_secrets WHERE key = 'deleted_users_salt'
  ) THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: deleted_users_salt fehlt.';
  END IF;

  IF has_function_privilege('anon', 'public.cleanup_deleted_users()', 'EXECUTE')
     OR has_function_privilege(
       'authenticated', 'public.cleanup_deleted_users()', 'EXECUTE') THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: der Tombstone-Cleanup darf fuer '
      'Clients nicht ausfuehrbar sein.';
  END IF;

  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    SELECT count(*) INTO v_jobs
      FROM cron.job WHERE jobname = 'cleanup-deleted-users';
    IF v_jobs <> 1 THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: der Cron-Job '
        'cleanup-deleted-users fehlt - die 365-Tage-Frist wuerde nicht '
        'eingehalten.';
    END IF;
  END IF;

  RAISE NOTICE
    'Tombstone: SHA-256 mit Salt, Frist 365 Tage (Selbsttest 263 ok)';
END;
$check$;

COMMIT;
