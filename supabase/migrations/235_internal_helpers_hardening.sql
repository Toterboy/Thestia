-- =============================================================================
-- 235_internal_helpers_hardening.sql
-- =============================================================================
-- SECURITY-AUDIT 08.12.2026, Teil 1 - die Nachzuegler aus den
-- Befunden L-13 bis L-17.
--
-- L-13 guardian_eligible_age/transit_spark_adult waren Alters- und
--      Existenz-Orakel fuer beliebige User-IDs (nur intern gebraucht).
-- L-14 admin_review_verification pruefte die Admin-ID aus dem
--      PARAMETER, nicht den Aufrufer - ein Zeitbomben-Defekt.
-- L-15 check_email_ban_status limitierte pro E-Mail, nicht pro
--      Quelle - unbegrenzte Listen-Enumeration.
-- L-16 revoke_guardian_consent glaubte p_actor - Jugendliche konnten
--      den Forensik-Trail als "guardian" faelschen.
-- L-17 Die Schreibschutz-Trigger liefen nur vor UPDATE - bei
--      fehlender Profilzeile waren is_admin/verified_age per INSERT
--      setzbar.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.admin_review_verification(
  p_admin_id       uuid,
  p_target_user_id uuid,
  p_is_verified    boolean,
  p_verified_age   int
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_is_admin boolean;
  v_rate_ok  boolean;
  v_age      int;
BEGIN
  IF p_admin_id IS NULL OR p_target_user_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'invalid_request');
  END IF;

  -- Der Admin wird IN DER DATENBANK geprueft, nicht nur in der Edge
  -- Function. Das ist der Unterschied: die Edge Function kann ein
  -- Programmierfehler sein, die Datenbank nicht.
  SELECT is_admin INTO v_is_admin
    FROM public.profiles
   WHERE user_id = p_admin_id;

  IF NOT FOUND OR v_is_admin IS NOT TRUE THEN
    RETURN jsonb_build_object('ok', false, 'error', 'not_admin');
  END IF;

  -- SECURITY-AUDIT 08.12.2026 (L-14): Der AUFRUFER muss der
  -- genannte Admin sein. Vorher genuegte es, die ID eines
  -- Admins zu NENNEN - bei je erweitertem Grant koennte jeder
  -- Freigaben im Namen eines Admins erteilen. Service-Role-
  -- Aufrufe (Edge Functions) haben keine auth.uid() und
  -- bleiben moeglich; dort hat die Edge Function den Admin
  -- bereits serverseitig geprueft.
  IF auth.uid() IS NOT NULL AND auth.uid() <> p_admin_id THEN
    RETURN jsonb_build_object('ok', false, 'error', 'caller_mismatch');
  END IF;

  -- 60 Reviews pro Admin und Stunde. Ein Admin arbeitet nicht
  -- schneller - und ein geleaktes Token kann nicht massenhaft
  -- Freigaben erteilen.
  v_rate_ok := public.consume_rate_limit(
    'admin-review:' || p_admin_id::text, 60, 3600);
  IF NOT COALESCE(v_rate_ok, false) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'rate_limited');
  END IF;

  -- Das Alter: der Wert, den der Admin (und die KI-Schaetzung)
  -- festgelegt hat. Beim Ablehnen wird es wieder geloescht.
  v_age := CASE WHEN p_is_verified THEN p_verified_age ELSE NULL END;

  UPDATE public.profiles
     SET is_verified              = p_is_verified,
         verification_status      = CASE WHEN p_is_verified
                                         THEN 'approved' ELSE 'rejected' END,
         verified_age             = v_age,
         verification_approved_at = CASE WHEN p_is_verified
                                         THEN now() ELSE NULL END,
         -- BEFUND 04.11.2026 (Migration 181): Bei einer Ablehnung wird
         -- der Videopfad geloescht. Die Edge Function loescht die Datei
         -- im Storage - ohne diese Zeile zeigte die Spalte weiterhin
         -- auf eine Datei, die es nicht mehr gibt.
         verification_video_path  = CASE WHEN p_is_verified
                                         THEN verification_video_path
                                         ELSE NULL END
   WHERE user_id = p_target_user_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'target_not_found');
  END IF;

  -- Der Audit-Eintrag. Er entsteht in derselben Transaktion wie die
  -- Aenderung - ein Review ohne Spur ist nicht moeglich.
  INSERT INTO public.admin_action_audit
    (actor_id, action, target_user_id, detail)
  VALUES
    (p_admin_id, 'verification_review', p_target_user_id,
     jsonb_build_object('is_verified', p_is_verified,
                        'verified_age', v_age));

  RETURN jsonb_build_object('ok', true, 'is_verified', p_is_verified);
END;
$$;

CREATE OR REPLACE FUNCTION public.check_email_ban_status(p_email text)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_banned boolean := false;
BEGIN
  IF p_email IS NULL OR btrim(p_email) = '' THEN
    RETURN jsonb_build_object('banned', false);
  END IF;

  -- SECURITY-AUDIT 08.12.2026 (L-15): Das Limit hing nur an
  -- der E-Mail - damit war die komplette Ban-Liste pro Stunde
  -- abfragbar (eine Adresse nach der anderen). Jetzt zaehlt
  -- die QUELLE mit, und die E-Mail wird knapper gemessen. Bei
  -- erreichtem Limit kommt 'banned: false' - kein eigener
  -- Fehler mehr, der das Abtasten leichter machte.
  IF NOT public.consume_rate_limit(
       'ban_check_ip:' || coalesce(
         nullif(current_setting('request.headers', true), '')::json->>'x-forwarded-for',
         'na'),
       120, 3600)
     OR NOT public.consume_rate_limit(
       'ban_check:' || lower(btrim(p_email)), 5, 3600) THEN
    RETURN jsonb_build_object('banned', false);
  END IF;

  SELECT true INTO v_banned
    FROM public.banned_emails
   WHERE email = lower(btrim(p_email));

  -- NUR das Flag. Vorher wurde zusaetzlich `reason` (interner
  -- Moderations-Freitext, bis 1000 Zeichen) zurueckgegeben - eine
  -- Informationsleckage an unauthentifizierte Aufrufer.
  RETURN jsonb_build_object('banned', coalesce(v_banned, false));
END;
$$;

CREATE OR REPLACE FUNCTION public.revoke_guardian_consent(
  p_actor text DEFAULT 'youth'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid        uuid := auth.uid();
  v_row        record;
  -- SECURITY-AUDIT 08.12.2026 (L-16): Der Akteur wird NICHT
  -- aus dem Parameter gelesen. Aufrufer dieser Funktion ist
  -- immer der Jugendliche (die Abfrage haengt an
  -- child_user_id = auth.uid()) - p_actor='guardian' faelschte
  -- den Forensik-Trail in guardian_consent_audit. Der
  -- Parameter bleibt aus Kompatibilitaetsgruenden, wird aber
  -- nicht mehr geglaubt.
  v_actor      text := 'youth';
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;

  IF p_actor NOT IN ('youth','guardian') THEN
    RAISE EXCEPTION 'invalid_actor';
  END IF;

  SELECT * INTO v_row
    FROM public.guardian_consents
   WHERE child_user_id = v_uid
     AND status IN ('pending','active')
   ORDER BY requested_at DESC
   LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', true, 'changed', false);
  END IF;

  UPDATE public.guardian_consents
     SET status     = 'revoked',
         revoked_at = now(),
         revoked_by = v_actor,
         -- NUTZERWUNSCH 04.11.2026: Mit dem Ende der Freigabe wird
         -- auch die E-Mail-Adresse des Elternteils geloescht. Sie wird
         -- fuer nichts mehr gebraucht - und das Ende der Freigabe
         -- heisst: keine Daten des Elternteils mehr aufbewahren.
         guardian_email  = NULL,
         email_deleted_at = now(),
         updated_at = now()
   WHERE id = v_row.id;

  UPDATE public.profiles
     SET supervised         = false,
         consent_state      = 'revoked',
         consent_revoked_at = now(),
         updated_at         = now()
   WHERE user_id = v_uid;

  INSERT INTO public.guardian_consent_audit
    (consent_id, child_user_id, actor, action, detail)
  VALUES
    (v_row.id, v_uid, v_actor, 'revoked', '{}'::jsonb);

  RETURN jsonb_build_object('ok', true, 'changed', true);
END;
$$;

-- =============================================================================
-- L-17: Die Schreibschutz-Trigger decken jetzt auch INSERT ab
-- =============================================================================
-- BISHER: prevent_client_update_admin_flag und
-- prevent_client_update_verification_fields liefen nur als BEFORE
-- UPDATE. Fehlt die eigene Profilzeile (Defekt in handle_new_user,
-- Restore-Luecke), konnte ein Client seine Zeile mit is_admin: true,
-- verification_status: 'approved' und verified_age selbst anlegen.
--
-- BEI INSERT werden die gesicherten Felder NEUTRALISIERT (nicht
-- abgelehnt): ein Client darf seine Zeile anlegen, aber ohne
-- Rechte-Felder. birth_date bleibt dabei SETZBAR - dieselbe
-- Vertrauensstufe wie bei der Registrierung, wo handle_new_user den
-- Wert aus dem Formular uebernimmt; der UPDATE-Schutz greift danach
-- wie gehabt.
CREATE OR REPLACE FUNCTION public.prevent_client_update_admin_flag()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_role text := coalesce(
    nullif(current_setting('request.jwt.claims', true), '')::json->>'role',
    '');
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF v_role IN ('authenticated', 'anon') THEN
      NEW.is_admin := false;
    END IF;
    RETURN NEW;
  END IF;
  IF (NEW.is_admin IS DISTINCT FROM OLD.is_admin) THEN
    IF v_role IN ('authenticated', 'anon') THEN
      RAISE EXCEPTION 'Änderungen an is_admin sind nicht erlaubt.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS prevent_client_update_admin_flag_trigger
  ON public.profiles;
CREATE TRIGGER prevent_client_update_admin_flag_trigger
  BEFORE INSERT OR UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.prevent_client_update_admin_flag();

CREATE OR REPLACE FUNCTION public.prevent_client_update_verification_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_role text := coalesce(
    nullif(current_setting('request.jwt.claims', true), '')::json->>'role',
    '');
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF v_role IN ('authenticated', 'anon') THEN
      NEW.is_verified := false;
      NEW.is_location_suspicious := false;
      NEW.verification_status := 'none';
      NEW.verification_estimated_age := NULL;
      NEW.verified_age := NULL;
    END IF;
    RETURN NEW;
  END IF;
  IF (NEW.is_verified IS DISTINCT FROM OLD.is_verified
      OR NEW.is_location_suspicious IS DISTINCT FROM OLD.is_location_suspicious
      OR NEW.birth_date IS DISTINCT FROM OLD.birth_date
      OR NEW.verification_status IS DISTINCT FROM OLD.verification_status
      OR NEW.verification_estimated_age IS DISTINCT FROM
           OLD.verification_estimated_age
      OR NEW.verified_age IS DISTINCT FROM OLD.verified_age)
  THEN
    IF v_role IN ('authenticated', 'anon') THEN
      RAISE EXCEPTION
        'Gesicherte Profil-Felder (birth_date, verification) sind clientseitig nicht aenderbar.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS prevent_client_update_verification_fields_trigger
  ON public.profiles;
CREATE TRIGGER prevent_client_update_verification_fields_trigger
  BEFORE INSERT OR UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_client_update_verification_fields();

-- -----------------------------------------------------------------------------
-- L-13: Alters-Orakel schliessen
--
-- guardian_eligible_age(uuid) gab das EXAKTE Alter beliebiger
-- Nutzer zurueck, transit_spark_adult(uuid) die 18+-Klasse - beide
-- umgehen den Sichtbarkeitsfilter der Discovery-Projektionen und
-- bestaetigen die Existenz pausierter Konten. Beide sind reine
-- INTERNE Helfer (aufgerufen von SECURITY-DEFINIERER-Funktionen) -
-- Client-Rechte waren nie noetig.
-- -----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.guardian_eligible_age(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.guardian_eligible_age(uuid)
  TO service_role;

REVOKE ALL ON FUNCTION public.transit_spark_adult(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.transit_spark_adult(uuid)
  TO service_role;

-- -----------------------------------------------------------------------------
-- BEWEIS (Fail-Fast)
-- -----------------------------------------------------------------------------
DO $check$
DECLARE
  v_src text;
BEGIN
  IF has_function_privilege('authenticated',
       'public.guardian_eligible_age(uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated',
       'public.transit_spark_adult(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: Alters-Orakel sind fuer Client-Rollen ausfuehrbar.';
  END IF;

  SELECT prosrc INTO v_src FROM pg_proc
   WHERE proname = 'admin_review_verification';
  IF v_src IS NULL OR v_src NOT LIKE '%caller_mismatch%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: admin_review_verification prueft den Aufrufer nicht.';
  END IF;

  SELECT prosrc INTO v_src FROM pg_proc
   WHERE proname = 'check_email_ban_status';
  IF v_src IS NULL OR v_src NOT LIKE '%ban_check_ip:%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: check_email_ban_status drosselt nicht pro Quelle.';
  END IF;

  SELECT prosrc INTO v_src FROM pg_proc
   WHERE proname = 'revoke_guardian_consent';
  IF v_src IS NULL OR v_src LIKE '%revoked_by = p_actor%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: revoke_guardian_consent glaubt weiterhin p_actor.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger
     WHERE tgname = 'prevent_client_update_admin_flag_trigger'
       AND tgtype & 4 = 4   -- BEFORE
       AND tgtype & 2 = 2   -- ROW
       AND NOT tgisinternal)
     OR NOT EXISTS (
    SELECT 1 FROM pg_trigger
     WHERE tgname = 'prevent_client_update_verification_fields_trigger'
       AND tgtype & 4 = 4
       AND tgtype & 2 = 2
       AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'Sicherheitscheck fehlgeschlagen: Schreibschutz-Trigger fehlen.';
  END IF;
END$check$;
