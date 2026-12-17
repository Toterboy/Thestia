-- 255: Gemeldete Bilder für die Admin-Sichtung (Nutzerwunsch 17.12.2026)
--
-- BISHER prüfte die Edge Function `report-image` gemeldete Chat-Bilder
-- gegen einen Cloud-NSFW-Klassifikator (HuggingFace). Das ist entfallen:
-- Nutzerbilder gehen nicht mehr an Dritte - die NSFW-Prüfung erfolgt
-- LOKAL beim Betreiber im Admin-Screen (On-Device-Modell des
-- Admin-Geräts).
--
-- DAMIT DER BETREIBER DAS BILD ÜBERHAUPT PRÜFEN KANN, wird es jetzt
-- serverseitig abgelegt:
--   * report-image lädt die Bytes in den PRIVATEN Bucket
--     `reported-images` (Pfad `<gemeldete-user-id>/<sha256><endung>`).
--   * Der Pfad steht als neue Spalte `reported_image_path` in der
--     photo_moderation-Zeile.
--   * Der Admin sieht das Bild über die Edge Function
--     `admin-reported-image` (JWT + profiles.is_admin, service_role
--     holt die Bytes) - genau das Muster von verification-media.
--
-- DER BUCKET IST NUR FUER SERVICE_ROLE
-- ------------------------------------
-- In PostgreSQL gilt: ohne Policy kein Zugriff, unabhängig von GRANT.
-- Es wird hier bewusst KEINE storage.objects-Policy angelegt - dann
-- kommt weder anon noch authenticated an die Bytes, auch nicht an die
-- eigenen. Der Client des Meldenden sieht sein Bild ohnehin im Chat,
-- der Gemeldete darf seine Meldung nicht als Beweismittel abrufen.
-- Der einzige Lese-Weg ist die Edge Function `admin-reported-image`
-- über service_role mit serverseitigem is_admin-Check.
--
-- REPORT-SPALTE (Audit 4, M9)
-- ---------------------------
-- `reported_image_path` ist eine Report-Spalte wie reporter_id und
-- report_reason: der Gemeldete darf sie nicht lesen. Konsequenterweise
-- steht sie auch in der Admin-RPC `admin_list_photo_moderation` (dem
-- einzigen offiziellen Lese-Weg) und wird authenticated spaltenweise
-- entzogen - wie 246 es für die übrigen Report-Spalten getan hat.
--
-- AUFBEWAHRUNG (Retention / Aufräum-Hinweis)
-- ------------------------------------------
-- Die Bilder sind EVIDENZ für Moderationsentscheidungen (DSA Art. 17
-- verlangt nachvollziehbare Begründungen) und zugleich personenbezogene
-- Daten der abgebildeten Person. Beides zusammen heißt:
--   * SO LANGE aufbewahren, wie gegen die Entscheidung Einspruch
--     möglich ist (die Einspruchsfrist der Nutzungsbedingungen), plus
--     Sicherheitspuffer für Rechtsstreitigkeiten - als Faustregel
--     90 Tage nach Abschluss der Moderationsprüfung.
--   * DANACH löschen. Der Aufräum-Lauf gehört als Cron analog zu
--     152_cleanup_verification_previews.sql gebaut: alte Objekte über
--     storage.objects suchen und entfernen (der Cron dort ist die
--     Vorlage - hier mit längeren Fristen, die Frist gehört in die
--     Diskussion mit dem Betreiber, bevor der Cron aktiviert wird).
--   * Der Bucket darf NICHT wachsen wie ein Datenarchiv: jede
--     Bild-Meldung legt genau eine Datei ab (upsert auf Hash-Basis),
--     Meldungen ohne abgelegtes Bild (Upload-Fehler) haben null als
--     Pfad und erzeugen keine Datei.
--
-- Bis der Aufräum-Cron existiert, gilt: Der Betreiber löscht alte
-- Einträge manuell (Bucket-Inhalt + Spalte) - der Hinweis steht hier,
-- damit er nicht vergessen wird.

BEGIN;

-- 1) Spalte auf photo_moderation
ALTER TABLE public.photo_moderation
  ADD COLUMN IF NOT EXISTS reported_image_path text;

COMMENT ON COLUMN public.photo_moderation.reported_image_path IS
  'Storage-Pfad des gemeldeten Bildes im privaten Bucket reported-images '
  '(Migration 255). NULL, wenn das Bild nicht abgelegt werden konnte '
  '(Upload-Fehler - die E-Mail mit Anhang bleibt die Evidenz). Report-'
  'Spalte wie reporter_id: der Gemeldete darf sie nicht lesen. Lese-Weg '
  'für Admins: Edge Function admin-reported-image bzw. die RPC '
  'admin_list_photo_moderation.';

-- Report-Spalte: spaltenweiser Entzug für den Client (M9, wie 246).
REVOKE SELECT (reported_image_path)
  ON public.photo_moderation FROM authenticated;

-- 2) Privater Bucket für die gemeldeten Bilder
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'reported-images',
  'reported-images',
  false,
  3145728, -- 3 MB - identisch zum Limit der Edge Function report-image
  array['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO UPDATE
  SET public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- KEINE Policies auf storage.objects für diesen Bucket. Das ist der
-- Schutz: ohne Policy kommt kein Client an die Bytes. (Nicht löschen
-- - es steht hier bewusst als Abwesenheit, damit niemand "vergessene
-- Policies" ergänzt.)

-- Gegenprobe: Der Bucket ist privat und für den Client unerreichbar.
DO $check$
BEGIN
  IF EXISTS (
    SELECT 1 FROM storage.buckets
     WHERE id = 'reported-images' AND public
  ) THEN
    RAISE EXCEPTION 'reported-images ist oeffentlich - das darf nicht sein '
      '(Migration 255).';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'storage' AND tablename = 'objects'
       AND (qual LIKE '%reported-images%' OR with_check LIKE '%reported-images%')
  ) THEN
    RAISE EXCEPTION 'reported-images hat eine Storage-Policy - der Bucket '
      'darf nur ueber service_role erreichbar sein (Migration 255).';
  END IF;
END;
$check$;

-- 3) Admin-RPC erweitern: reported_image_path als Teil der Report-Spalten.
--    (CREATE OR REPLACE kann die Ergebniszeile nicht ändern - deshalb
--    DROP + CREATE mit identischem Rumpf plus der neuen Spalte.)
DROP FUNCTION IF EXISTS public.admin_list_photo_moderation(int);

CREATE FUNCTION public.admin_list_photo_moderation(
  p_limit int DEFAULT 50
)
RETURNS TABLE (
  id                  bigint,
  user_id             uuid,
  photo_hash          text,
  status              text,
  hf_categories       jsonb,
  hf_label            text,
  violation_count     int,
  created_at          timestamptz,
  reviewed_at         timestamptz,
  reviewed_by         uuid,
  reporter_id         text,
  report_reason       text,
  report_details      text,
  escalated           boolean,
  escalated_at        timestamptz,
  user_name           text,
  reported_image_path text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT public.is_current_user_admin() THEN
    RAISE EXCEPTION 'not_admin';
  END IF;
  RETURN QUERY
  SELECT pm.id, pm.user_id, pm.photo_hash, pm.status, pm.hf_categories,
         pm.hf_label, pm.violation_count, pm.created_at, pm.reviewed_at,
         pm.reviewed_by, pm.reporter_id, pm.report_reason, pm.report_details,
         pm.escalated, pm.escalated_at, p.name, pm.reported_image_path
    FROM public.photo_moderation pm
    LEFT JOIN public.profiles p ON p.user_id = pm.user_id
   WHERE pm.status = 'pending_review'
   ORDER BY pm.created_at DESC
   LIMIT least(coalesce(p_limit, 50), 200);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_list_photo_moderation(int)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_photo_moderation(int)
  TO authenticated, service_role;

COMMENT ON FUNCTION public.admin_list_photo_moderation(int) IS
  'Einziger Lese-Weg zu den Report-Spalten von photo_moderation '
  '(Audit 4, M9; erweitert um reported_image_path, Migration 255). '
  'Nur fuer Admins (is_current_user_admin).';

COMMIT;
