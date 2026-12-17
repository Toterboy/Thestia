-- 256: Gemeldete Bilder nach der Sichtung aufraeumen (Retention)
--
-- Die Edge Function `report-image` legt gemeldete Chat-Bilder im
-- PRIVATEN Bucket `reported-images` ab (Migration 255), damit der
-- Betreiber sie im Admin-Screen sichten kann. Ohne diesen Cron blieben
-- die Bilder unbegrenzt liegen - das waere genau der Punkt, den der
-- Datenschutz-Hinweis der Migration 255 offen gelassen hat:
-- Evidenz fuer die Moderation JA, aber personenbezogene Daten nicht
-- laenger als noetig.
--
-- REGELN (aus dem Hinweis in 255 uebernommen):
--   * 90 Tage nach ABSCHLUSS der Pruefung (Status nicht mehr
--     'pending_review') wird das Bild geloescht und der Pfad in der
--     Zeile geleert - die Zeile selbst bleibt als Nachweis der
--     Meldung/Entscheidung erhalten.
--   * Harte Grenze: 365 Tage nach Eingang, auch wenn nie gesichtet
--     wurde (alte Meldungen duerfen den Bucket nicht dauerhaft
--     fuellen).
--   * Lauf: einmal taeglich.
--
-- Wie 152 (Verification-Vorschauen): geloescht wird ueber
-- storage.objects - die Zeit kommt aus dem Objekt, und der Pfad in
-- photo_moderation.reported_image_path wird mit geleert, damit die
-- Admin-Zeile nicht auf ein verschwundenes Bild zeigt.

BEGIN;

DO $cron$
DECLARE
  v_alte uuid[];
  v_anzahl int;
BEGIN
  -- Gesichtete Bilder aelter als 90 Tage ODER alles aelter als 365.
  SELECT coalesce(array_agg(o.id), '{}'::uuid[])
    INTO v_alte
    FROM storage.objects o
    JOIN photo_moderation m
      ON m.reported_image_path = o.name
   WHERE o.bucket_id = 'reported-images'
     AND (
       (m.status <> 'pending_review' AND o.created_at < now() - interval '90 days')
       OR o.created_at < now() - interval '365 days'
     );

  IF array_length(v_alte, 1) IS NULL THEN
    RAISE NOTICE 'Keine abgelaufenen Meldungsbilder zum Loeschen.';
    RETURN;
  END IF;

  -- Zuerst die Zeilen entkoppeln (kein Blick auf ein geloeschtes Bild),
  -- dann die Objekte selbst.
  UPDATE photo_moderation
     SET reported_image_path = NULL
   WHERE reported_image_path IN (
     SELECT name FROM storage.objects WHERE id = ANY(v_alte)
   );

  DELETE FROM storage.objects
   WHERE bucket_id = 'reported-images'
     AND id = ANY(v_alte);

  GET DIAGNOSTICS v_anzahl = ROW_COUNT;
  RAISE NOTICE '% Meldungsbild(er) geloescht.', v_anzahl;
END;
$cron$;

-- Der Job laeuft einmal taeglich (04:15 UTC).
DO $schedule$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_extension WHERE extname = 'pg_cron'
  ) THEN
    RAISE WARNING 'pg_cron fehlt - gemeldete Bilder werden nicht '
      'automatisch geloescht. Bitte manuell pruefen.';
    RETURN;
  END IF;

  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'cleanup-reported-images') THEN
    PERFORM cron.unschedule('cleanup-reported-images');
  END IF;

  PERFORM cron.schedule(
    'cleanup-reported-images',
    '15 4 * * *',
    $job$
      DO $inner$
      DECLARE
        v_alte uuid[];
      BEGIN
        SELECT coalesce(array_agg(o.id), '{}'::uuid[])
          INTO v_alte
          FROM storage.objects o
          JOIN photo_moderation m
            ON m.reported_image_path = o.name
         WHERE o.bucket_id = 'reported-images'
           AND (
             (m.status <> 'pending_review' AND o.created_at < now() - interval '90 days')
             OR o.created_at < now() - interval '365 days'
           );

        IF array_length(v_alte, 1) IS NOT NULL THEN
          UPDATE photo_moderation
             SET reported_image_path = NULL
           WHERE reported_image_path IN (
             SELECT name FROM storage.objects WHERE id = ANY(v_alte)
           );
          DELETE FROM storage.objects
           WHERE bucket_id = 'reported-images'
             AND id = ANY(v_alte);
        END IF;
      END;
      $inner$;
    $job$
  );
END;
$schedule$;

COMMIT;
