-- =============================================================================
-- 244: Rohtext-Uploads nur noch über die prüfende Funktion
-- =============================================================================
-- BEFUND (Security-Audit Teil 3, M-14): Der avatars-Bucket vergleicht
-- nur den vom Client deklarierten MIME-Type. Die beiden Rohtext-Pfade
--
--     <uid>/appeals/<millis>.jpg   (Einspruchs-Bild)
--     <uid>/intro.m4a              (Vorstellungs-Audio)
--
-- konnten damit beliebige Bytes unter einer Typbehauptung ablegen.
--
-- Ab jetzt führt für diese Pfade nur noch ein Weg: die Edge Function
-- `storage-upload` prüft die Magic Bytes, leitet den Typ aus den BYTES
-- ab, zieht das Rate-Limit und schreibt mit der Service-Rolle. Diese
-- Migration sperrt die Pfade für DIREKTE Client-Writes (RLS) - wer sie
-- befüllen will, kommt an der Funktion nicht vorbei.
--
-- Die verschlüsselten Pfade (<uid>/avatar.jpg, <uid>/photos/*) bleiben
-- direkte Uploads: das sind AES-Blobs OHNE Typbehauptung - weder kann
-- der Server darin lesen, noch wird dort ein MIME-Typ behauptet.
-- =============================================================================

DROP POLICY IF EXISTS "Users can upload own avatar" ON storage.objects;
CREATE POLICY "Users can upload own avatar"
  ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = auth.uid()::text
    -- NUR die verschlüsselten Pfade sind direkte Uploads erlaubt.
    AND (name = auth.uid()::text || '/avatar.jpg'
         OR name LIKE auth.uid()::text || '/photos/%')
    AND (
      SELECT count(*) FROM storage.objects o
       WHERE o.bucket_id = 'avatars'
         AND (storage.foldername(o.name))[1] = auth.uid()::text
    ) < 15
  );

-- Dasselbe für UPDATE: ein upsert auf einem Rohtext-Pfad darf nicht
-- über die Update-Schiene hereinschlüpfen.
DROP POLICY IF EXISTS "Users can update own avatar" ON storage.objects;
CREATE POLICY "Users can update own avatar"
  ON storage.objects
  FOR UPDATE
  TO authenticated
  USING (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = auth.uid()::text
    AND (name = auth.uid()::text || '/avatar.jpg'
         OR name LIKE auth.uid()::text || '/photos/%')
  )
  WITH CHECK (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = auth.uid()::text
    AND (name = auth.uid()::text || '/avatar.jpg'
         OR name LIKE auth.uid()::text || '/photos/%')
  );
