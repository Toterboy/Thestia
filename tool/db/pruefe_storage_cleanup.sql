-- LEBENSPRÜFUNG: die Speicher-Aufräumkette (Migration 259)
--
-- ZWECK: der statische Test (test/server/storage_cleanup_crons_test.dart)
-- zeigt, dass die Kette richtig VERDRAHTET ist. Hier steht der
-- Lebendnachweis, dass sie auch LÄUFT - inklusive des Nachweises, dass
-- der Testlauf nichts ungefragt löscht.
--
-- DER ZWEI-TRANSAKTIONS-TRICK (wie tool/db/measure_push_duplicates.sql):
-- der Aufruf von net.http_post() schreibt einen Auftrag in die
-- Warteschlange des pg_net-Workers. Innerhalb einer Transaktion sieht
-- der Worker uncommittede Zeilen NICHT - er kann sie also nicht
-- losschicken. ROLLBACK macht alles rückgängig. Der Lauf ist damit
-- gefahrlos, OHNE dass eine einzige Datei angefasst wird.
--
-- Aufruf (psql auf dem Projekt):
--   psql "$SUPABASE_DB_URL" -f tool/db/pruefe_storage_cleanup.sql
--
-- ERWARTET: jeder Abschnitt meldet "OK". Ein "FEHLER" ist ein Befund.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1) Verdrahtung: Funktionen, Jobs, Secret
-- ---------------------------------------------------------------------------
DO $pruef$
DECLARE
  v_jobs integer;
BEGIN
  IF (SELECT count(*) FROM pg_proc p
        JOIN pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'public'
         AND p.proname IN ('cleanup_verification_previews',
                           'cleanup_verification_videos',
                           'cleanup_reported_images',
                           'storage_cleanup_ausfuehren')) <> 4 THEN
    RAISE EXCEPTION 'FEHLER: nicht alle vier Funktionen sind angelegt.';
  END IF;

  SELECT count(*) INTO v_jobs FROM cron.job
   WHERE jobname IN ('cleanup-verification-previews',
                     'cleanup-verification-videos',
                     'cleanup-reported-images');
  IF v_jobs <> 3 THEN
    RAISE EXCEPTION 'FEHLER: nur % der drei Cron-Jobs sind angelegt.', v_jobs;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM vault.decrypted_secrets
                  WHERE name = 'thestia_internal_secret') THEN
    RAISE EXCEPTION
      'FEHLER: das Vault-Secret thestia_internal_secret fehlt - die '
      'Aufruf-Kette kann nicht funktionieren.';
  END IF;

  RAISE NOTICE 'OK: Funktionen, Cron-Jobs und Secret sind vorhanden.';
END;
$pruef$;

-- ---------------------------------------------------------------------------
-- 2) Der alte Weg ist weg
-- ---------------------------------------------------------------------------
DO $pruef$
DECLARE
  v_quelle text;
  v_name text;
BEGIN
  FOREACH v_name IN ARRAY ARRAY['cleanup_verification_previews',
                                'cleanup_verification_videos',
                                'cleanup_reported_images']
  LOOP
    SELECT prosrc INTO v_quelle FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = v_name;
    IF v_quelle ILIKE '%DELETE FROM storage.objects%' THEN
      RAISE EXCEPTION
        'FEHLER: % löscht noch direkt in storage.objects.', v_name;
    END IF;
  END LOOP;

  IF EXISTS (SELECT 1 FROM cron.job
              WHERE command ILIKE '%DELETE FROM storage.objects%') THEN
    RAISE EXCEPTION
      'FEHLER: ein Cron-Job löscht noch mit DELETE FROM storage.objects.';
  END IF;

  RAISE NOTICE 'OK: kein direktes Löschen in storage.objects mehr.';
END;
$pruef$;

-- ---------------------------------------------------------------------------
-- 3) Der Aufruf selbst: geht ein Auftrag raus, mit Secret?
-- ---------------------------------------------------------------------------
DO $pruef$
DECLARE
  v_anzahl integer;
BEGIN
  PERFORM public.cleanup_verification_previews();

  -- Die Warteschlange heißt in aktuellen pg_net-Versionen
  -- net.http_request_queue (ältere: net._http_queue).
  SELECT count(*) INTO v_anzahl
    FROM net.http_request_queue
   WHERE url LIKE '%/functions/v1/storage-cleanup'
     AND headers ? 'x-thestia-internal';
  IF v_anzahl < 1 THEN
    RAISE EXCEPTION
      'FEHLER: der Lauf hat keinen Auftrag an storage-cleanup erzeugt '
      '(oder ohne internes Secret).';
  END IF;

  RAISE NOTICE
    'OK: % Auftrag/Auftraege an storage-cleanup - mit internem Secret. '
    'ROLLBACK haelt sie zurueck, es wurde nichts geloescht.', v_anzahl;
END;
$pruef$;

ROLLBACK;

-- ---------------------------------------------------------------------------
-- 4) Wirkungskontrolle von Hand (ohne ROLLBACK - nur Lesezugriff)
-- ---------------------------------------------------------------------------
-- Objekte, die laenger als Frist + Toleranz ueber der Frist liegen,
-- meldet der Cron selbst als Sicherheits-Ereignis. Hier sieht man sie
-- direkt:
BEGIN;
SELECT o.bucket_id,
       o.name,
       o.created_at,
       now() - o.created_at AS alt
  FROM storage.objects o
 WHERE (o.bucket_id = 'verification-videos' AND o.name LIKE '%/preview.mp4'
        AND o.created_at < now() - interval '1 hour')
    OR (o.bucket_id = 'verification-videos' AND o.name LIKE '%/video.mp4.enc'
        AND o.created_at < now() - interval '91 days')
    OR (o.bucket_id = 'reported-images'
        AND o.created_at < now() - interval '366 days')
 ORDER BY o.created_at;
ROLLBACK;

-- Zusätzlich lohnt der Blick in die Sicherheits-Ereignisse:
BEGIN;
SELECT created_at, kind, detail
  FROM security_events
 WHERE kind LIKE 'storage_cleanup%'
 ORDER BY created_at DESC
 LIMIT 20;
ROLLBACK;
