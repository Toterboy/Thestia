-- =============================================================================
-- 259_storage_cleanup_via_api.sql
-- =============================================================================
-- BEFUND (Sicherheits-Review 20.12.2026, F1 + F2b):
--
--   Die vier Aufraeum-Crons fuer Speicherobjekte loeschten mit
--   `DELETE FROM storage.objects` direkt in der Datenbank (Migration 152
--   Zeile 41, 160:83, 171:110, 256:58 und 256:107). Zwei Folgen:
--
--     * Die aktuelle Supabase-Version weist die Anweisung ab ("Use the
--       Storage API instead") - der Lauf bricht ab.
--     * Aeltere Versionen loeschten die METADATEN-Zeile, aber nicht die
--       eigentlichen Bytes im Bucket (Orphan-Dateien).
--
--   Damit wurden die zugesagten Fristen NICHT eingehalten: die
--   20-Minuten-Klartextvorschauen des Verifikationsvideos, die
--   30-/90-Tage-Frist fuer die Verifikationsvideos selbst und die
--   Aufbewahrung der gemeldeten Bilder.
--
--   Und (F2b): der Cron fuer gemeldete Bilder hing an einem JOIN ueber
--   photo_moderation. Die Zeile kann ueber ON DELETE CASCADE weg sein -
--   dann fand der Lauf das Objekt nie mehr und die 365-Tage-Grenze
--   griff nicht.
--
-- DIE LOESUNG (dieses Muster, begruendet):
--
--   Speicherobjekte lassen sich NUR ueber die Storage-API loeschen
--   (storage.from(...).remove(...)). Die ist aus SQL nicht erreichbar.
--   Deshalb teilen sich die beiden Seiten die Arbeit:
--
--     * SQL waehlt weiter die KANDIDATEN aus (storage.objects kann
--       gelesen werden - nur das Schreiben ist untersagt). Dort liegen
--       die Regeln: Objektalter, Namensfilter, Freigabe-Zeitpunkt.
--     * Eine kleine Edge Function `storage-cleanup` fuehrt das Loeschen
--       aus (service_role + Storage-API) und raeumt die Nebenwirkungen
--       nur fuer WIRKLICH entfernte Objekte auf (Video-Schluessel,
--       Bild-Pfad in der Meldungs-Zeile).
--     * Der Weg dazwischen ist pg_net (net.http_post) mit dem internen
--       Secret aus dem Vault - genau das Muster des taeglichen
--       Security-Digest (Migration 258).
--
--   Warum die Nebenwirkungen in der Function und nicht im Cron: pg_net
--   ist ASYNCHRON. Der SQL-Cron sieht die HTTP-Antwort nicht. Wuerde er
--   die Schluessel-Zeilen direkt nach dem Aufruf loeschen, ginge im
--   Fehlerfall der Schluessel verloren, waehrend das Chiffrat liegen
--   bliebe - die wertvollere Haelfte des Paares waere dann tot. Die
--   Function loescht die Schluessel erst, wenn remove() wirklich
--   gemeldet hat, dass die Datei weg ist.
--
-- MISSERFOLGE MUESSEN AUFFALLEN (F1):
--
--   1) Sofort: fehlt das Vault-Secret, ist pg_net nicht da oder schlaegt
--      net.http_post selbst fehl, traegt der Lauf ein SICHERHEITS-
--      EREIGNIS ein (public.log_security_event, Migration 254) und
--      bricht mit RAISE EXCEPTION ab - der Lauf steht dann als
--      fehlgeschlagen in cron.job_run_details. Der taegliche
--      Security-Digest (Migration 258) meldet das Ereignis dem Betreiber.
--   2) Zum naechsten Lauf: weil die Antwort asynchron kommt, wird die
--      WIRKUNG geprueft. Objekte, die schon im VORHERIGEN Lauf ueber
--      der Frist lagen und noch da sind, sind ein gescheiterter Lauf -
--      ebenfalls Sicherheits-Ereignis plus RAISE WARNING.
--
-- ERSETZTE JOBS (gleiche Namen, damit die Bedienung bekannt bleibt):
--   cleanup-verification-previews (5 Min.), cleanup-verification-videos
--   (taeglich), cleanup-reported-images (taeglich).
-- =============================================================================

BEGIN;

-- =============================================================================
-- 1) Der Ausfuehrer: ruft die Edge Function storage-cleanup auf
-- =============================================================================
CREATE OR REPLACE FUNCTION public.storage_cleanup_ausfuehren(
  p_job text,
  p_pfade text[]
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_secret text;
  v_pfade  text[];
BEGIN
  -- Nur die Jobs, die es auch gibt. Die Whitelist steht ZWEIMAL: hier
  -- (der Aufrufer) und in der Edge Function (der Ausfuehrer). Zwei
  -- Schloesser fuer dieselbe Tuer sind billig.
  IF p_job NOT IN ('verification-previews', 'verification-videos',
                   'reported-images') THEN
    RAISE EXCEPTION 'storage_cleanup: unbekannter Job %', p_job;
  END IF;

  v_pfade := coalesce(p_pfade, '{}'::text[]);
  IF array_length(v_pfade, 1) IS NULL THEN
    RETURN 0;
  END IF;

  -- Die Edge Function nimmt hoechstens 200 Pfade je Aufruf (MAX_PFADE,
  -- damit kein Lauf in die Zeitlupe laeuft). Was ueberbleibt, nimmt der
  -- naechste Lauf mit - die Crons laufen oft genug. Ohne diese Kuerzung
  -- wuerde ein grosser Rueckstand EINEN gescheiterten Aufruf erzeugen
  -- (zu_viele_pfade) und damit einen Fehlalarm.
  IF array_length(v_pfade, 1) > 200 THEN
    v_pfade := v_pfade[1:200];
  END IF;

  BEGIN
    SELECT decrypted_secret INTO v_secret
      FROM vault.decrypted_secrets
     WHERE name = 'thestia_internal_secret'
     LIMIT 1;
  EXCEPTION WHEN OTHERS THEN
    v_secret := NULL;
  END;

  IF v_secret IS NULL OR v_secret = '' THEN
    -- MISSERFOLG-MELDUNG: ohne Secret loescht nichts mehr - und das
    -- darf nicht still bleiben (F1).
    BEGIN
      PERFORM public.log_security_event(
        'storage_cleanup_ohne_secret',
        'storage_cleanup_ausfuehren: ' || p_job,
        NULL);
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
    RAISE EXCEPTION
      'storage_cleanup: Secret thestia_internal_secret fehlt - die Frist '
      'wird nicht eingehalten.';
  END IF;

  BEGIN
    PERFORM net.http_post(
      url := 'https://jftuigjbmmuvrckbchqo.supabase.co/functions/v1/storage-cleanup',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-thestia-internal', v_secret
      ),
      body := jsonb_build_object(
        'job', p_job,
        'paths', to_jsonb(v_pfade)
      )
    );
  EXCEPTION WHEN OTHERS THEN
    BEGIN
      PERFORM public.log_security_event(
        'storage_cleanup_fehlgeschlagen',
        'net.http_post: ' || p_job,
        NULL);
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
    RAISE EXCEPTION
      'storage_cleanup: der Aufruf der Storage-API ist fehlgeschlagen (%).',
      SQLERRM;
  END;

  RETURN coalesce(array_length(v_pfade, 1), 0);
END;
$$;

COMMENT ON FUNCTION public.storage_cleanup_ausfuehren(text, text[]) IS
  'Ruft die Edge Function storage-cleanup mit dem internen Secret auf '
  '(net.http_post) und loescht damit Speicherobjekte ueber die '
  'Storage-API. Ohne Secret oder ohne pg_net bricht der Lauf mit RAISE '
  'EXCEPTION ab und traegt ein Sicherheits-Ereignis ein (Migration 259, '
  'BEFUND 20.12.2026 F1).';

REVOKE ALL ON FUNCTION public.storage_cleanup_ausfuehren(text, text[])
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.storage_cleanup_ausfuehren(text, text[])
  TO service_role;

-- =============================================================================
-- 2) Gemeinsame Meldung fuer "der Lauf hat nichts bewegt"
-- =============================================================================
-- Zwei Ebenen, weil pg_net asynchron ist: der HTTP-Aufruf meldet den
-- Versand, nicht das Ergebnis. Was nach einem Lauf weiterhin ueber der
-- Frist liegt, ist ein gescheiterter Lauf - und genau das wird hier
-- sichtbar gemacht (Sicherheits-Ereignis fuer den Digest + WARNING fuer
-- das Datenbank-Log).
CREATE OR REPLACE FUNCTION public.storage_cleanup_misslungene_frist(
  p_job text,
  p_anzahl bigint,
  p_toleranz interval
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF coalesce(p_anzahl, 0) <= 0 THEN
    RETURN;
  END IF;
  BEGIN
    PERFORM public.log_security_event(
      'storage_cleanup_wirkungslos',
      left(p_job || ': ' || p_anzahl::text
           || ' Objekt(e) ueber der Frist, Lauf ohne Wirkung', 300),
      NULL);
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;
  RAISE WARNING
    'storage_cleanup (%) : % Objekt(e) ueber der Frist + % - der '
    'vorherige Lauf hat sie nicht entfernt.',
    p_job, p_anzahl, p_toleranz;
END;
$$;

COMMENT ON FUNCTION public.storage_cleanup_misslungene_frist(text, bigint, interval) IS
  'Meldet Objekte, die laenger als Frist + Toleranz ueber der Frist '
  'liegen: ein Aufraeumlauf ohne Wirkung (Migration 259). '
  'Sicherheits-Ereignis + RAISE WARNING.';

REVOKE ALL ON FUNCTION public.storage_cleanup_misslungene_frist(text, bigint, interval)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.storage_cleanup_misslungene_frist(text, bigint, interval)
  TO service_role;

-- =============================================================================
-- 3) Die drei Aufraeumlaeufe
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 3a) Klartextvorschauen des Verifikationsvideos: 20 Minuten (Migration 152)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.cleanup_verification_previews()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_pfade text[];
  v_alt   bigint := 0;
BEGIN
  SELECT coalesce(array_agg(t.name), '{}'::text[]),
         count(*) FILTER (WHERE t.seit < now() - interval '1 hour')
    INTO v_pfade, v_alt
    FROM (
      SELECT o.name,
             o.created_at + interval '20 minutes' AS seit
        FROM storage.objects o
       WHERE o.bucket_id = 'verification-videos'
         AND o.name LIKE '%/preview.mp4'
    ) t
   WHERE t.seit < now();

  -- Ein Objekt, das seit ueber einer Stunde ueber der Frist liegt, war
  -- in mindestens einem der 5-Minuten-Laeufe schon Kandidat - und ist
  -- noch da. Das ist ein gescheiterter Lauf.
  PERFORM public.storage_cleanup_misslungene_frist(
    'verification-previews', v_alt, interval '1 hour');

  IF array_length(v_pfade, 1) IS NULL THEN
    RAISE NOTICE 'Keine alten Vorschauen zum Loeschen.';
    RETURN 0;
  END IF;

  RETURN public.storage_cleanup_ausfuehren('verification-previews', v_pfade);
END;
$$;

COMMENT ON FUNCTION public.cleanup_verification_previews() IS
  'Loescht die entschluesselten Klartextvorschauen '
  '(<nutzer>/preview.mp4) nach 20 Minuten - ueber die Storage-API '
  '(Migration 259, vorher DELETE FROM storage.objects in Migration 152).';

REVOKE ALL ON FUNCTION public.cleanup_verification_previews()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_verification_previews()
  TO service_role;

-- -----------------------------------------------------------------------------
-- 3b) Verifikationsvideos: 30 Tage ab Freigabe / 30 ab Upload bei Ablehnung /
--     90 Tage Sicherheitsnetz (Regeln aus Migration 171, unveraendert).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.cleanup_verification_videos()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_pfade text[];
  v_alt   bigint := 0;
BEGIN
  SELECT coalesce(array_agg(t.name), '{}'::text[]),
         count(*) FILTER (WHERE t.seit < now() - interval '1 day')
    INTO v_pfade, v_alt
    FROM (
      SELECT o.name,
             CASE
               -- 1) Freigegeben: 30 Tage ab der GENEHMIGUNG.
               WHEN p.verification_approved_at IS NOT NULL
                 THEN p.verification_approved_at + interval '30 days'
               -- 2) Abgelehnt: 30 Tage ab dem Upload.
               WHEN p.is_verified = false
                    AND p.verification_approved_at IS NULL
                    AND p.verification_status IN
                        ('rejected', 'failed', 'expired')
                 THEN o.created_at + interval '30 days'
               -- 3) Sicherheitsnetz: 90 Tage ohne Entscheidung - und
               --    auch dann, wenn gar kein Profil mehr da ist (das
               --    Objekt darf seine Frist niemals ueberleben).
               ELSE o.created_at + interval '90 days'
             END AS seit
        FROM storage.objects o
        LEFT JOIN public.profiles p
          ON p.user_id = (
               substring(o.name FROM
                 '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}')
             )::uuid
       WHERE o.bucket_id = 'verification-videos'
         AND o.name LIKE '%/video.mp4.enc'
    ) t
   WHERE t.seit < now();

  PERFORM public.storage_cleanup_misslungene_frist(
    'verification-videos', v_alt, interval '1 day');

  IF array_length(v_pfade, 1) IS NULL THEN
    RAISE NOTICE 'Keine Verifikations-Videos ueber der Frist.';
    RETURN 0;
  END IF;

  -- Die Schluessel zu den Chiffraten loescht die Edge Function - und
  -- nur fuer die Videos, die wirklich entfernt wurden.
  RETURN public.storage_cleanup_ausfuehren('verification-videos', v_pfade);
END;
$$;

COMMENT ON FUNCTION public.cleanup_verification_videos() IS
  'Loescht Verifikations-Videos nach der Frist aus Abschnitt 7 der '
  'Datenschutzerklaerung (30 Tage nach der Freigabe, 30 Tage nach dem '
  'Upload bei Ablehnung, 90 Tage ohne Entscheidung) - ueber die '
  'Storage-API (Migration 259, vorher DELETE FROM storage.objects in '
  'Migration 171). Die Schluessel der entfernten Chiffrate raeumt die '
  'Edge Function storage-cleanup mit auf.';

REVOKE ALL ON FUNCTION public.cleanup_verification_videos()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_verification_videos()
  TO service_role;

-- -----------------------------------------------------------------------------
-- 3c) Gemeldete Bilder: 90 Tage nach Abschluss der Pruefung, 365 Tage
--     harte Grenze - OHNE Abhaengigkeit von photo_moderation (F2b).
-- -----------------------------------------------------------------------------
-- Die Regel ist ab jetzt eine Eigenschaft des OBJEKTS (Alter im Bucket),
-- nicht mehr eine der Meldungs-Zeile:
--
--   * Eine Zeile, die noch 'pending_review' ist, schuetzt das Bild bis
--     zur harten Grenze von 365 Tagen.
--   * Ist die Zeile weg (ON DELETE CASCADE) oder entschieden, faellt
--     das Bild 90 Tage nach Eingang - und zwar auch dann, wenn es die
--     Zeile gar nicht mehr gibt.
CREATE OR REPLACE FUNCTION public.cleanup_reported_images()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_pfade text[];
  v_alt   bigint := 0;
BEGIN
  SELECT coalesce(array_agg(t.name), '{}'::text[]),
         count(*) FILTER (WHERE t.seit < now() - interval '1 day')
    INTO v_pfade, v_alt
    FROM (
      SELECT o.name,
             CASE
               WHEN EXISTS (
                 SELECT 1 FROM public.photo_moderation m
                  WHERE m.reported_image_path = o.name
                    AND m.status = 'pending_review'
               ) THEN o.created_at + interval '365 days'
               ELSE o.created_at + interval '90 days'
             END AS seit
        FROM storage.objects o
       WHERE o.bucket_id = 'reported-images'
    ) t
   WHERE t.seit < now();

  PERFORM public.storage_cleanup_misslungene_frist(
    'reported-images', v_alt, interval '1 day');

  IF array_length(v_pfade, 1) IS NULL THEN
    RAISE NOTICE 'Keine abgelaufenen Meldungsbilder zum Loeschen.';
    RETURN 0;
  END IF;

  -- reported_image_path in der Meldungs-Zeile leert die Edge Function
  -- (nur fuer die wirklich entfernten Bilder) - die Zeile selbst bleibt
  -- als Nachweis der Meldung und der Entscheidung erhalten.
  RETURN public.storage_cleanup_ausfuehren('reported-images', v_pfade);
END;
$$;

COMMENT ON FUNCTION public.cleanup_reported_images() IS
  'Loescht gemeldete Bilder aus dem privaten Bucket reported-images: '
  '90 Tage nach Abschluss der Pruefung, haerte Grenze 365 Tage nach '
  'Eingang. OHNE Abhaengigkeit von photo_moderation - eine per CASCADE '
  'geloeschte Zeile darf die Frist nicht aushebeln (Migration 259, '
  'BEFUND 20.12.2026 F2b).';

REVOKE ALL ON FUNCTION public.cleanup_reported_images()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_reported_images()
  TO service_role;

-- =============================================================================
-- 4) Die Cron-Jobs: die alten (mit DELETE FROM storage.objects) ersetzen
-- =============================================================================
DO $schedule$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_extension WHERE extname = 'pg_cron'
  ) THEN
    RAISE WARNING
      'pg_cron fehlt - die Speicher-Fristen werden NICHT automatisch '
      'eingehalten. Bitte manuell pruefen.';
    RETURN;
  END IF;

  -- Die Namen bleiben: wer die Jobs kennt, erkennt sie wieder. Die
  -- alten Auftraege (inline-DO-Bloecke aus 152/160/171/256 mit
  -- DELETE FROM storage.objects) werden entfernt, sonst liefe der
  -- gescheiterte Altweg weiter.
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'cleanup-verification-previews') THEN
    PERFORM cron.unschedule('cleanup-verification-previews');
  END IF;
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'cleanup-verification-videos') THEN
    PERFORM cron.unschedule('cleanup-verification-videos');
  END IF;
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'cleanup-reported-images') THEN
    PERFORM cron.unschedule('cleanup-reported-images');
  END IF;

  PERFORM cron.schedule(
    'cleanup-verification-previews',
    '*/5 * * * *',
    $job$ SELECT public.cleanup_verification_previews(); $job$
  );
  PERFORM cron.schedule(
    'cleanup-verification-videos',
    '20 4 * * *',
    $job$ SELECT public.cleanup_verification_videos(); $job$
  );
  PERFORM cron.schedule(
    'cleanup-reported-images',
    '15 4 * * *',
    $job$ SELECT public.cleanup_reported_images(); $job$
  );
END;
$schedule$;

-- =============================================================================
-- 5) Selbsttest (fail-fast)
-- =============================================================================
DO $check$
DECLARE
  v_jobs    integer;
  v_name    text;
  v_quelle  text;
BEGIN
  -- Die drei Laeufe duerfen fuer den Client nicht erreichbar sein, der
  -- Ausfuehrer auch nicht (er ruft die Loesch-API auf).
  FOREACH v_name IN ARRAY ARRAY[
      'public.cleanup_verification_previews()',
      'public.cleanup_verification_videos()',
      'public.cleanup_reported_images()',
      'public.storage_cleanup_ausfuehren(text, text[])',
      'public.storage_cleanup_misslungene_frist(text, bigint, interval)']
  LOOP
    IF has_function_privilege('anon', v_name, 'EXECUTE')
       OR has_function_privilege('authenticated', v_name, 'EXECUTE') THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: % darf fuer Clients nicht '
        'ausfuehrbar sein.', v_name;
    END IF;
    IF NOT has_function_privilege('service_role', v_name, 'EXECUTE') THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: % ist fuer service_role nicht '
        'ausfuehrbar.', v_name;
    END IF;
  END LOOP;

  -- Der neue Weg darf den alten nicht mehr enthalten: kein direktes
  -- Loeschen in storage.objects (die aktuelle Supabase-Version weist
  -- das ab, aeltere hinterliessen Orphan-Bytes).
  FOREACH v_name IN ARRAY ARRAY[
      'cleanup_verification_previews',
      'cleanup_verification_videos',
      'cleanup_reported_images']
  LOOP
    SELECT coalesce(max(p.prosrc), '') INTO v_quelle
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.proname = v_name;
    IF v_quelle = '' THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: % fehlt.', v_name;
    END IF;
    IF v_quelle ILIKE '%DELETE FROM storage.objects%' THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: % loescht noch direkt in '
        'storage.objects - das ist der alte, gescheiterte Weg.', v_name;
    END IF;
  END LOOP;

  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    SELECT count(*) INTO v_jobs
      FROM cron.job
     WHERE jobname IN ('cleanup-verification-previews',
                       'cleanup-verification-videos',
                       'cleanup-reported-images');
    IF v_jobs <> 3 THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: % der drei Speicher-Crons '
        'sind angelegt (erwartet 3).', v_jobs;
    END IF;
    -- Der Altweg darf nicht mehr als eigener Job laufen.
    IF EXISTS (
      SELECT 1 FROM cron.job
       WHERE command ILIKE '%DELETE FROM storage.objects%'
    ) THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: ein Cron-Job loescht noch mit '
        'DELETE FROM storage.objects.';
    END IF;
  ELSE
    RAISE WARNING
      'pg_cron fehlt: die Speicher-Fristen werden nicht automatisch '
      'eingehalten.';
  END IF;

  RAISE NOTICE
    'Speicher-Crons: ueber die Storage-API, Fristen aktiv, Misserfolge '
    'werden gemeldet (Selbsttest 259 ok)';
END;
$check$;

COMMIT;
