-- =============================================================================
-- 249: FCM-Tokens pro Gerät (Security-Audit Teil 4: M5)
-- =============================================================================
-- BEFUND (12.12.2026):
--
--   [MEDIUM] M5: profiles.fcm_token ist EINE Spalte. "Alle anderen
--     Geräte abmelden" (device_session_service) invalidiert die
--     GoTrue-Sessions und löscht die Geräte-Zeilen - den Push-Token
--     aber nicht. FCM-Zustellung braucht keine Session: das
--     widerrufene Gerät empfing weiter alle Konten-Pushes (und das
--     aktuelle Gerät hörte auf, welche zu bekommen, sobald ein zweites
--     Gerät seinen Token zuletzt synchronisierte).
--
-- ÄNDERUNG: fcm_tokens(user_id, device_id, token) - Token pro Gerät,
--   Registrierung und Widerruf je Gerät. notify-user bedient alle
--   Tokens eines Kontos (bis 5), die alte Ein-Spalten-Lösung dient
--   nur noch als Rückfallebene.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.fcm_tokens (
  user_id    uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  device_id  text NOT NULL,
  token      text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, device_id)
);

CREATE INDEX IF NOT EXISTS idx_fcm_tokens_user
  ON public.fcm_tokens (user_id);

ALTER TABLE public.fcm_tokens ENABLE ROW LEVEL SECURITY;

-- Eigene Geräte-Token: jede Person liest, schreibt und löscht NUR die
-- eigenen Zeilen (RLS). Fremde Tokens bleiben unlesbar.
DROP POLICY IF EXISTS "fcm_tokens_own_rows" ON public.fcm_tokens;
CREATE POLICY "fcm_tokens_own_rows"
  ON public.fcm_tokens FOR ALL TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

REVOKE ALL ON public.fcm_tokens FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.fcm_tokens TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.fcm_tokens TO service_role;

-- Bestandsdaten übernehmen: der bisherige Ein-Spalten-Token wird als
-- "legacy" gerätescharf weitergeführt (idempotent).
INSERT INTO public.fcm_tokens (user_id, device_id, token)
SELECT p.user_id, 'legacy', p.fcm_token
  FROM public.profiles p
 WHERE p.fcm_token IS NOT NULL AND p.fcm_token <> ''
ON CONFLICT (user_id, device_id) DO NOTHING;

COMMENT ON TABLE public.fcm_tokens IS
  'Push-Tokens je Gerät (Audit 4, M5). "Alle anderen abmelden" muss '
  'die Tokens der widerrufenen Geräte löschen - FCM-Zustellung '
  'braucht keine Session und lieferte sonst weiter an abgemeldete '
  'Geräte.';

-- =============================================================================
-- Selbsttest (fail-fast)
-- =============================================================================
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'fcm_tokens'
       AND policyname = 'fcm_tokens_own_rows'
  ) THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: fcm_tokens ohne eigene-Zeilen-Policy.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM information_schema.table_privileges
     WHERE table_name = 'fcm_tokens' AND grantee = 'anon'
  ) THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: anon darf fcm_tokens lesen.';
  END IF;
  RAISE NOTICE 'Selbsttest 249 bestanden: FCM-Tokens sind gerätescharf und nur eigene lesbar.';
END;
$$;

COMMIT;
