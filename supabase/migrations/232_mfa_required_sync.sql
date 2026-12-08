-- =============================================================================
-- 232_mfa_required_sync.sql
-- =============================================================================
-- SECURITY-AUDIT 08.12.2026, Teil 1 (Authentifizierung). BEFUND H-1:
-- Die Zwei-Faktor-Prüfung ist serverseitig nicht durchgesetzt - sie
-- existiert nur als Client-Gate.
--
-- VERIFIZIERTER ZUSTAND VORHER:
--   * 128_server_side_auth_strength.sql:42 legt profiles.mfa_required
--     an (DEFAULT false) und schaltet die AAL2-Pflicht in
--     session_meets_auth_requirements() (128:131-145) nur frei, wenn
--     diese Spalte true ist.
--   * 128:375-378 dachte an eine clientseitige Setzung ("Der Client
--     darf mfa_required nur fuer sich setzen").
--   * Gesucht ueber lib/, supabase/functions/, alle Migrationen und
--     tests: KEINE Stelle setzt die Spalte jemals auf true.
--
-- DIE WIRKUNG: Wer ein TOTP-Modell im Konto hat, glaubt geschuetzt zu
-- sein. Ein Angreifer mit dem Passwort ruft signInWithPassword direkt
-- gegen GoTrue auf, erhaelt einen gueltigen AAL1-JWT (GoTrue gibt bei
-- aktivem Faktor eine AAL1-Sitzung aus) und faehrt damit die gesamte
-- API: relay_store, Likes, Matches, Profil, Fotos. Die 2FA schuetzt
-- ausschliesslich den Router der Oberflaeche
-- (lib/routing/app_router.dart:357-371).
--
-- LOESUNG (zweifach, damit keiner der beiden Wege allein traegt):
--   1) Der Pruefpunkt session_meets_auth_requirements() fragt die
--      Faktoren DIREKT in auth.mfa_factors ab. Ein verifizierter Faktor
--      verlangt ab jetzt AAL2 - unabhaengig von jeder Spalte.
--   2) Ein Trigger auf auth.mfa_factors haelt profiles.mfa_required als
--      lesbaren Spiegel wahr (fuer die Anzeige und fuer alte Leser).
--      Die clientseitige Setzung bleibt moeglich: Wer die Spalte fuer
--      sich selbst auf true setzt, verlangt weiterhin AAL2, auch ohne
--      Faktor (128-Semantik bleibt erhalten).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) Spiegel: auth.mfa_factors -> profiles.mfa_required
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.sync_mfa_required()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user uuid;
  v_hat boolean;
BEGIN
  IF TG_OP = 'DELETE' THEN
    v_user := OLD.user_id;
  ELSE
    v_user := NEW.user_id;
  END IF;
  SELECT EXISTS (
    SELECT 1 FROM auth.mfa_factors f
     WHERE f.user_id = v_user AND f.status = 'verified'
  ) INTO v_hat;
  UPDATE public.profiles
     SET mfa_required = v_hat
   WHERE user_id = v_user;
  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.sync_mfa_required()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.sync_mfa_required() TO service_role;

DROP TRIGGER IF EXISTS trg_sync_mfa_required ON auth.mfa_factors;
CREATE TRIGGER trg_sync_mfa_required
  AFTER INSERT OR UPDATE OF status OR DELETE ON auth.mfa_factors
  FOR EACH ROW EXECUTE FUNCTION public.sync_mfa_required();

-- Bestand: Konten mit bereits verifizierten Faktoren nachziehen.
UPDATE public.profiles p
   SET mfa_required = EXISTS (
     SELECT 1 FROM auth.mfa_factors f
      WHERE f.user_id = p.user_id AND f.status = 'verified');

-- -----------------------------------------------------------------------------
-- 2) Der Pruefpunkt: verifizierter Faktor verlangt AAL2
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.session_meets_auth_requirements()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT
    -- Nicht angemeldet -> erfuellt nicht (RLS-Policies laufen auch fuer anon).
    auth.uid() IS NOT NULL
    AND (
      -- E-Mail-Bestaetigung
      coalesce(
        (SELECT value FROM public.app_config WHERE key = 'enforce_email_confirmed'),
        'on'
      ) <> 'on'
      OR EXISTS (
        SELECT 1 FROM public.profiles p
         WHERE p.user_id = auth.uid()
           AND p.email_verified_at IS NOT NULL
      )
    )
    AND (
      -- AAL2: sobald das Konto einen verifizierten Faktor hat ODER die
      -- Spalte es verlangt (128). Die Faktor-Abfrage ist die neue
      -- Wahrheitsquelle - die Spalte allein war der Audit-Befund H-1.
      coalesce(
        (SELECT value FROM public.app_config WHERE key = 'enforce_aal2'),
        'on'
      ) <> 'on'
      OR (
        NOT EXISTS (
          SELECT 1 FROM public.profiles p
           WHERE p.user_id = auth.uid() AND p.mfa_required
        )
        AND NOT EXISTS (
          SELECT 1 FROM auth.mfa_factors f
           WHERE f.user_id = auth.uid() AND f.status = 'verified'
        )
      )
      OR coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2'
    );
$$;

REVOKE ALL ON FUNCTION public.session_meets_auth_requirements()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.session_meets_auth_requirements()
  TO authenticated, service_role;

-- -----------------------------------------------------------------------------
-- BEWEIS (Fail-Fast)
-- -----------------------------------------------------------------------------
DO $check$
DECLARE
  v_src text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger
     WHERE tgname = 'trg_sync_mfa_required' AND NOT tgisinternal
  ) THEN
    RAISE EXCEPTION 'Sicherheitscheck fehlgeschlagen: trg_sync_mfa_required fehlt.';
  END IF;

  SELECT prosrc INTO v_src
    FROM pg_proc
   WHERE proname = 'session_meets_auth_requirements';
  IF v_src IS NULL
     OR v_src NOT LIKE '%auth.mfa_factors%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: session_meets_auth_requirements fragt die MFA-Faktoren nicht direkt ab.';
  END IF;
  IF v_src NOT LIKE '%aal2%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: der AAL2-Vergleich fehlt in session_meets_auth_requirements.';
  END IF;
END$check$;

COMMENT ON FUNCTION public.sync_mfa_required() IS
  'Haelt profiles.mfa_required als Spiegel von auth.mfa_factors '
  '(verifizierte Faktoren). Audit-Befund H-1 (08.12.2026): die Spalte '
  'wurde nie gesetzt, die AAL2-Pflicht war tot.';
COMMENT ON COLUMN public.profiles.mfa_required IS
  'Wenn true, verlangen die sensiblen Pfade serverseitig AAL2 (128). '
  'Seit 232 gespiegelt aus auth.mfa_factors (Trigger trg_sync_mfa_required) '
  'und zusaetzlich weiterhin clientsetzbar fuer sich selbst.';
