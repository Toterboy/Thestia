-- =============================================================================
-- 260_photo_hash_retention.sql
-- =============================================================================
-- BEFUND (Sicherheits-Review 20.12.2026, F3):
--
--   Die Foto-Wiedererkennung (Migration 251) haelt in
--   profile_photo_hashes die SHA-256-Hashes der Profilbilder und in
--   profile_photo_reuse die Wiederverwendungen. Beide Tabellen haengen
--   an auth.users NUR als Zahlentyp - es gibt keinen Fremdschluessel.
--
--   Zwei Folgen:
--
--     * Die Zuordnung "welches Bild gehoert zu welchem Konto" UEBERLEBT
--       die Kontoloeschung. Genau dafuer gibt es den Tombstone: das
--       Konto ist weg, die Bilder-Zuordnung bleibt. Das ist
--       personenbezogen (ein Gesicht-Hash mit Kontokennung) und wird
--       nirgends geloescht.
--     * Fuer die Ausnahmefrist gibt es keinen Job - nichts raeumt auf.
--
--   Die Loeschkette (delete-account, delete-user-data) erwischt die
--   Tabellen bisher ebenfalls nicht.
--
-- AENDERUNGEN:
--
--   1) Fremdschluessel mit ON DELETE CASCADE auf auth.users(id) - fuer
--      profile_photo_hashes.user_id und beide Nutzerspalten von
--      profile_photo_reuse. Damit geht die Zuordnung mit dem Konto.
--      (Orphan-Zeilen werden VORHER entfernt - sonst scheitert die
--      Anlage des Schluessels an den Altbestand.)
--   2) Ein Bestands-Cron: Zeilen aelter als 365 Tage und Zeilen ohne
--      lebendes Konto werden taeglich entfernt. Auch DAS ist eine
--      Frist: die Wiedererkennung braucht ein Jahr nicht.
--   3) Die Edge Functions delete-account und delete-user-data loeschen
--      die Zeilen zusaetzlich ausdruecklich (die Migration traegt die
--      Kaskade nach, der Funktionsteil steht in den Functions).
-- =============================================================================

BEGIN;

-- =============================================================================
-- 1) Altbestand bereinigen, dann die Fremdschluessel
-- =============================================================================
-- Ohne Konto keine Zuordnung: genau das verlangt die Kontoloeschung.
DELETE FROM public.profile_photo_hashes h
 WHERE NOT EXISTS (
   SELECT 1 FROM auth.users u WHERE u.id = h.user_id
 );

DELETE FROM public.profile_photo_reuse r
 WHERE NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = r.first_user)
    OR NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = r.second_user);

ALTER TABLE public.profile_photo_hashes
  DROP CONSTRAINT IF EXISTS profile_photo_hashes_user_fk;
ALTER TABLE public.profile_photo_hashes
  ADD CONSTRAINT profile_photo_hashes_user_fk
  FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;

ALTER TABLE public.profile_photo_reuse
  DROP CONSTRAINT IF EXISTS profile_photo_reuse_first_user_fk;
ALTER TABLE public.profile_photo_reuse
  ADD CONSTRAINT profile_photo_reuse_first_user_fk
  FOREIGN KEY (first_user) REFERENCES auth.users(id) ON DELETE CASCADE;

ALTER TABLE public.profile_photo_reuse
  DROP CONSTRAINT IF EXISTS profile_photo_reuse_second_user_fk;
ALTER TABLE public.profile_photo_reuse
  ADD CONSTRAINT profile_photo_reuse_second_user_fk
  FOREIGN KEY (second_user) REFERENCES auth.users(id) ON DELETE CASCADE;

COMMENT ON TABLE public.profile_photo_hashes IS
  'SHA-256 der Profilbilder (Klartext vor der Verschluesselung) zur '
  'Wiedererkennung gestohlener Gesichter (Migration 251). Seit '
  'Migration 260: ON DELETE CASCADE auf auth.users - die Zuordnung '
  'ueberlebt die Kontoloeschung nicht mehr - und eine Frist von 365 '
  'Tagen (Cron cleanup-profile-photo-hashes).';

COMMENT ON TABLE public.profile_photo_reuse IS
  'Wiederverwendete Profilbilder (Audit 4, M11): dasselbe Foto bei zwei '
  'Personen ist das klassische Fake-Profil-Muster. Seit Migration 260: '
  'ON DELETE CASCADE in BEIDE Nutzer-Richtungen, Frist 365 Tage.';

-- =============================================================================
-- 2) Bestands-Cron: Altbestand und Frist
-- =============================================================================
CREATE OR REPLACE FUNCTION public.cleanup_profile_photo_hashes()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_alt integer := 0;
  v_wdh integer := 0;
  v_neu integer := 0;
BEGIN
  -- a) Frist: die Wiedererkennung braucht kein Archiv. 365 Tage decken
  --    die Spanne ab, in der Fake-Profile mit gestohlenen Gesichtern
  --    auffallen - laenger aufbewahren bringt nichts mehr.
  DELETE FROM public.profile_photo_hashes
   WHERE created_at < now() - interval '365 days';
  GET DIAGNOSTICS v_alt = ROW_COUNT;

  DELETE FROM public.profile_photo_reuse
   WHERE detected_at < now() - interval '365 days';
  GET DIAGNOSTICS v_wdh = ROW_COUNT;

  -- b) Orphans (Altbestand ohne Konto): die Kaskade greift erst ab
  --    Migration 260 fuer NEUE Loeschungen.
  DELETE FROM public.profile_photo_hashes h
   WHERE NOT EXISTS (
     SELECT 1 FROM auth.users u WHERE u.id = h.user_id
   );
  GET DIAGNOSTICS v_neu = ROW_COUNT;
  v_alt := v_alt + v_neu;

  DELETE FROM public.profile_photo_reuse r
   WHERE NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = r.first_user)
      OR NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = r.second_user);
  GET DIAGNOSTICS v_neu = ROW_COUNT;
  v_wdh := v_wdh + v_neu;

  RAISE NOTICE 'Foto-Hashes: % Hash-Zeile(n), % Wiederverwendung(en) entfernt.',
    v_alt, v_wdh;
  RETURN v_alt + v_wdh;
END;
$$;

COMMENT ON FUNCTION public.cleanup_profile_photo_hashes() IS
  'Frist fuer die Foto-Wiedererkennung: Hashes und Wiederverwendungen '
  'aelter als 365 Tage, dazu Zeilen ohne lebendes Konto (Migration 260, '
  'BEFUND 20.12.2026 F3).';

REVOKE ALL ON FUNCTION public.cleanup_profile_photo_hashes()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_profile_photo_hashes()
  TO service_role;

DO $schedule$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_extension WHERE extname = 'pg_cron'
  ) THEN
    RAISE WARNING
      'pg_cron fehlt - die Foto-Hash-Frist wird nicht automatisch '
      'eingehalten. Bitte manuell pruefen.';
    RETURN;
  END IF;

  IF EXISTS (
    SELECT 1 FROM cron.job WHERE jobname = 'cleanup-profile-photo-hashes'
  ) THEN
    PERFORM cron.unschedule('cleanup-profile-photo-hashes');
  END IF;

  -- 04:35 UTC - neben den uebrigen Nachtlaeufen (04:15, 04:20).
  PERFORM cron.schedule(
    'cleanup-profile-photo-hashes',
    '35 4 * * *',
    $job$ SELECT public.cleanup_profile_photo_hashes(); $job$
  );
END;
$schedule$;

-- =============================================================================
-- 3) Selbsttest (fail-fast)
-- =============================================================================
DO $check$
DECLARE
  v_kon integer;
  v_jobs integer;
BEGIN
  -- Die Schluessel muessen da sein - und CASCADE heissen.
  SELECT count(*) INTO v_kon
    FROM pg_constraint
   WHERE conrelid IN ('public.profile_photo_hashes'::regclass,
                      'public.profile_photo_reuse'::regclass)
     AND contype = 'f'
     AND confdeltype = 'c';
  IF v_kon <> 3 THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: % der 3 Fremdschluessel mit '
      'ON DELETE CASCADE auf auth.users sind angelegt - die Foto-Hash-'
      'Zuordnung wuerde die Kontoloeschung ueberleben.', v_kon;
  END IF;

  IF has_function_privilege('anon', 'public.cleanup_profile_photo_hashes()', 'EXECUTE')
     OR has_function_privilege(
       'authenticated', 'public.cleanup_profile_photo_hashes()', 'EXECUTE') THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: der Foto-Hash-Cleanup darf fuer '
      'Clients nicht ausfuehrbar sein.';
  END IF;

  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    SELECT count(*) INTO v_jobs
      FROM cron.job WHERE jobname = 'cleanup-profile-photo-hashes';
    IF v_jobs <> 1 THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: der Cron-Job '
        'cleanup-profile-photo-hashes fehlt - die Frist wuerde nicht '
        'eingehalten.';
    END IF;
  END IF;

  RAISE NOTICE
    'Foto-Hashes: CASCADE + 365-Tage-Frist (Selbsttest 260 ok)';
END;
$check$;

COMMIT;
