-- =============================================================================
-- 241: Storage-Quota pro Nutzer (Security-Audit Teil 3, M-14)
-- =============================================================================
-- BEFUND: Die Buckets deckeln die DATEIGRÖSSE (file_size_limit) und den
-- MIME-Typ - aber nicht, wie VIELE Objekte ein Nutzer ablegt. Ein
-- gepatchter Client kann den Speicher des Projekts beliebig füllen
-- (Kosten-DoS), solange jede Datei klein genug ist.
--
-- Jetzt zählt die INSERT-Policy die Objekte im eigenen Ordner. Die
-- echten Höchststände: 1 Avatar + 3 Fotos + seltene Appeal-Fotos +
-- 1 Intro-Audio - 15 ist die großzügige Decke. Beim Verifizierungsvideo
-- sind es Video + seltene Vorschau: dort deckt 4.
--
-- OFFEN (dokumentiert): Der MIME-Typ wird weiterhin nur vom Client
-- deklariert verglichen (allowed_mime_types) - echte Magic-Bytes bräuchten
-- eine prüfende Edge Function vor dem Ablegen. Der Impact ist klein:
-- privater Bucket, RLS nur im eigenen Ordner, Anzeige ausschließlich in
-- der Flutter-App statt im Browser.
-- =============================================================================

-- avatars: Eigener Ordner PLUS Objektdeckel.
DROP POLICY IF EXISTS "Users can upload own avatar" ON storage.objects;
CREATE POLICY "Users can upload own avatar"
  ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = auth.uid()::text
    AND (
      SELECT count(*) FROM storage.objects o
       WHERE o.bucket_id = 'avatars'
         AND (storage.foldername(o.name))[1] = auth.uid()::text
    ) < 15
  );

-- verification-videos: dasselbe Muster, kleinere Decke.
DROP POLICY IF EXISTS "verification insert own" ON storage.objects;
CREATE POLICY "verification insert own"
  ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'verification-videos'
    AND (storage.foldername(name))[1] = auth.uid()::text
    AND (
      SELECT count(*) FROM storage.objects o
       WHERE o.bucket_id = 'verification-videos'
         AND (storage.foldername(o.name))[1] = auth.uid()::text
    ) < 4
  );
