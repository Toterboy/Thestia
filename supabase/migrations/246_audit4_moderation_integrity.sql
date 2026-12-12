-- =============================================================================
-- 246: Moderations-Integrität (Security-Audit Teil 4: C2/H5/H6/M9/M13/M17)
-- =============================================================================
-- BEFUNDE (12.12.2026):
--
--   [CRITICAL] C2: register_received_chat_image_hash prüft nur
--     "nicht ich selbst" und ein Rate-Limit. Jeder kann Hash-Zeilen mit
--     beliebiger Absender-Angabe anlegen - report-image wertet diese
--     Zeilen als HERKUNFTSBEWEIS (index.ts:271-306). Damit kann jeder
--     jeden mit beliebigen Bildern framen, inklusive der
--     Kinderschutz-Eskalationspipeline.
--
--   [HIGH] H5: report-image schreibt photo_moderation per service_role.
--     Der Trigger force_photo_moderation_user_id (016) überschreibt
--     user_id wahlweise mit auth.uid() - beim Service-JWT ist das NULL
--     -> NOT-NULL-Verletzung -> der Insert scheitert STILL. Jede
--     Bild-Meldung erzeugt damit KEINEN Moderations-Eintrag: keine
--     Admin-Warteschlange, kein KI-Ergebnis, keine Evidenz. Eigene
--     Warnung in 016:7-9 wurde nie befolgt.
--
--   [HIGH] H6: user_reports (Harassment, wrongAge, fakeProfile,
--     childSafety) erzeugen KEINERLEI Benachrichtigung - kein Trigger,
--     kein Push, keine Mail. Die Zusage "gesondert und vorrangig
--     bearbeitet" (kinderschutz.html) ist nur eine Sortierung in einem
--     Bildschirm, den niemand öffnen muss.
--
--   [MEDIUM] M9: Der Gemeldete kann über die eigene-Zeile-SELECT-Policy
--     (008) die Spalten reporter_id/report_reason/report_details lesen -
--     der Freitext des Meldenden ist damit für den Gemeldeten sichtbar
--     (Rückschluss auf die Identität, Vergeltung). Die Zusage aus 064
--     ("nur service-role lesbar") war nie durchgesetzt.
--
--   [MEDIUM] M13: Kein Audit-Trail für Altersänderungen
--     (birth_date/verified_age) außerhalb der Admin-Review (181). Im
--     Jugendschutzprodukt muss "wer hat wann das effektive Alter
--     geändert" rekonstruierbar sein.
--
--   [MEDIUM] M17: Tote RPCs mit GRANT EXECUTE: get_spice_questions,
--     answer_spice_question (039 - die Spice-Fragen kommen aus einem
--     lokalen Katalog, lib/data/icebreaker_catalog.dart), sowie
--     admin_get/set_dating_hour_min_participants (094 - ohne Aufrufer).
--     Aufrufbare, aber ungenutzte Funktionen sind reine Angriffsfläche.
--
-- ÄNDERUNGEN:
--   1) chat_pair_has_history(): Beziehungsnachweis-Helper (Match,
--      Zufallschat, Dating Hour, Relay-Zustellung) - gleiche
--      Abdeckung wie relay_store (098).
--   2) Beide Hash-Registrationen verlangen diese Beziehung (C2).
--   3) force_photo_moderation_user_id: nur bei vorhandenem auth.uid()
--      überschreiben, service-Inserts mit eigener user_id zulassen (H5).
--   4) Spaltenweiser SELECT-Entzug + admin_list_photo_moderation als
--      einziger Lese-Weg für die Report-Spalten (M9).
--   5) profiles_age_audit + Trigger auf birth_date/verified_age (M13).
--   6) user_reports_notify_trigger -> notify-moderation (H6).
--   7) DROP der toten RPCs (M17).
-- =============================================================================

BEGIN;

-- =============================================================================
-- 1) Beziehungsnachweis-Helper (C2)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.chat_pair_has_history(p_a uuid, p_b uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.matches m
     WHERE (m.user_one_id = p_a AND m.user_two_id = p_b)
        OR (m.user_one_id = p_b AND m.user_two_id = p_a)
  ) OR EXISTS (
    SELECT 1 FROM public.random_chat_sessions s
     WHERE ((s.user_a = p_a AND s.user_b = p_b)
         OR (s.user_b = p_a AND s.user_a = p_b))
  ) OR EXISTS (
    SELECT 1 FROM public.dating_hour_session d
     WHERE (d.user_a = p_a AND d.user_b = p_b)
        OR (d.user_a = p_b AND d.user_b = p_a)
  ) OR EXISTS (
    SELECT 1 FROM public.direct_message_relay r
     WHERE (r.sender_id = p_a AND r.receiver_id = p_b)
        OR (r.sender_id = p_b AND r.receiver_id = p_a)
  );
$$;

REVOKE ALL ON FUNCTION public.chat_pair_has_history(uuid, uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.chat_pair_has_history(uuid, uuid)
  TO authenticated, service_role;

COMMENT ON FUNCTION public.chat_pair_has_history(uuid, uuid) IS
  'Gab es zwischen beiden Personen jemals eine echte Chat-Beziehung '
  '(Match, Zufallschat, Dating Hour oder Relay-Zustellung)? Wird fuer '
  'den Herkunftsnachweis von Chat-Bildern gebraucht (Audit 4, C2) - '
  'ohne ihn kann jeder Hash-Zeilen mit beliebiger Absender-Angabe '
  'faelschen und andere Nutzer mit fremden Bildern rahmen.';

-- =============================================================================
-- 2) Hash-Registrationen: Herkunft nur mit Beziehungsnachweis (C2)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.register_chat_image_hash(
  p_receiver_id uuid,
  p_photo_hash text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;
  IF p_receiver_id = auth.uid() THEN
    RAISE EXCEPTION 'self_register';
  END IF;

  IF NOT public.consume_rate_limit(
    'imghash:' || auth.uid()::text, 50, 3600
  ) THEN
    RAISE EXCEPTION 'rate_limited';
  END IF;

  -- AUDIT 4 (C2): Hash-Zeilen sind Herkunfts-Beweise fuer Bild-Meldungen.
  -- Ohne Beziehungsnachweis kann ein Angreifer beliebige (Empfaenger,
  -- Hash)-Paare anlegen. Jetzt gilt: nur mit echter Beziehung.
  IF NOT public.chat_pair_has_history(auth.uid(), p_receiver_id) THEN
    RAISE EXCEPTION 'no_relationship';
  END IF;

  INSERT INTO public.chat_image_hashes (sender_id, receiver_id, photo_hash)
  VALUES (auth.uid(), p_receiver_id, lower(trim(p_photo_hash)))
  ON CONFLICT (sender_id, receiver_id, photo_hash) DO NOTHING;
END;
$$;

REVOKE ALL ON FUNCTION public.register_chat_image_hash(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.register_chat_image_hash(uuid, text)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.register_received_chat_image_hash(
  p_sender_id uuid,
  p_photo_hash text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;
  IF p_sender_id = auth.uid() THEN
    RAISE EXCEPTION 'self_register';
  END IF;

  IF NOT public.consume_rate_limit(
    'imghash:' || auth.uid()::text, 50, 3600
  ) THEN
    RAISE EXCEPTION 'rate_limited';
  END IF;

  -- AUDIT 4 (C2): Der behauptete Absender muss dem Empfaenger gegenueber
  -- wirklich als Absender in Erscheinung getreten sein (Match,
  -- Zufallschat, Dating Hour oder Relay-Zustellung). Sonst kann jeder
  -- fremde Bilder "als haetten sie der Gemeldete geschickt" registrieren
  -- - genau der Framing-Weg, den report-image mit den Hash-Zeilen
  -- eigentlich verhindern will.
  IF NOT public.chat_pair_has_history(p_sender_id, auth.uid()) THEN
    RAISE EXCEPTION 'no_relationship';
  END IF;

  INSERT INTO public.chat_image_hashes (sender_id, receiver_id, photo_hash)
  VALUES (p_sender_id, auth.uid(), lower(trim(p_photo_hash)))
  ON CONFLICT (sender_id, receiver_id, photo_hash) DO NOTHING;
END;
$$;

REVOKE ALL ON FUNCTION public.register_received_chat_image_hash(uuid, text)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.register_received_chat_image_hash(uuid, text)
  TO authenticated;

-- =============================================================================
-- 3) photo_moderation: Trigger rollenbewusst (H5)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.force_photo_moderation_user_id()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  -- AUDIT 4 (H5): Früher überschrieb der Trigger user_id IMMER mit
  -- auth.uid(). Ein Insert per service_role (Edge Function
  -- report-image) hat aber KEINE auth.uid() - der Wert wurde NULL, der
  -- NOT-NULL-Constraint schlug an, supabase-js schluckte den Fehler:
  -- jede Bild-Meldung landete ohne Moderations-Eintrag.
  --
  -- Jetzt gilt: Client-Inserts bekommen weiterhin ihre eigene user_id
  -- erzwungen (kein Vortäuschen fremder Zeilen), Service-Inserts
  -- behalten die mitgelieferte.
  IF auth.uid() IS NOT NULL THEN
    NEW.user_id := auth.uid();
  END IF;
  IF NEW.user_id IS NULL THEN
    RAISE EXCEPTION 'photo_moderation ohne user_id ist nicht erlaubt.'
      USING ERRCODE = '23502';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS force_photo_moderation_user_id_trigger ON public.photo_moderation;
CREATE TRIGGER force_photo_moderation_user_id_trigger
  BEFORE INSERT ON public.photo_moderation
  FOR EACH ROW
  EXECUTE FUNCTION public.force_photo_moderation_user_id();

-- =============================================================================
-- 4) M9: Report-Spalten nur noch für Admins lesbar
-- =============================================================================
-- Die eigene-Zeile-Policy aus 008 deckte ALLE Spalten ab - der Gemeldete
-- konnte Freitext und Reporter-Identität seiner eigenen Meldung lesen.
-- Die Zusage aus 064 ("nur service-role lesbar") wird jetzt per
-- spaltenweisem Entzug erzwungen. Lese-Weg für Admins: die RPC
-- admin_list_photo_moderation (prüft is_current_user_admin).
REVOKE SELECT (reporter_id, report_reason, report_details, escalated,
               escalated_at, hf_categories, hf_label)
  ON public.photo_moderation FROM authenticated;

CREATE OR REPLACE FUNCTION public.admin_list_photo_moderation(
  p_limit int DEFAULT 50
)
RETURNS TABLE (
  id              bigint,
  user_id         uuid,
  photo_hash      text,
  status          text,
  hf_categories   jsonb,
  hf_label        text,
  violation_count int,
  created_at      timestamptz,
  reviewed_at     timestamptz,
  reviewed_by     uuid,
  reporter_id     text,
  report_reason   text,
  report_details  text,
  escalated       boolean,
  escalated_at    timestamptz,
  user_name       text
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
         pm.escalated, pm.escalated_at, p.name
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
  '(Audit 4, M9). Die Spalten sind fuer authenticated spaltenweise '
  'entzogen - der Gemeldete darf Freitext und Identität des Meldenden '
  'nicht lesen. Nur fuer Admins (is_current_user_admin).';

-- =============================================================================
-- 5) M13: Audit-Trail für Altersänderungen
-- =============================================================================
CREATE TABLE IF NOT EXISTS public.profiles_age_audit (
  id               bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id          uuid NOT NULL,
  old_birth_date   date,
  new_birth_date   date,
  old_verified_age int,
  new_verified_age int,
  changed_by       text NOT NULL,
  changed_role     text,
  created_at       timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.profiles_age_audit ENABLE ROW LEVEL SECURITY;

-- Keine Policies = kein Client-Zugriff. Lesbar nur für service_role
-- (Admin-Auswertung, Forensik).
REVOKE ALL ON public.profiles_age_audit FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.profiles_age_audit TO service_role;

CREATE OR REPLACE FUNCTION public.audit_profile_age_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NEW.birth_date IS DISTINCT FROM OLD.birth_date
     OR NEW.verified_age IS DISTINCT FROM OLD.verified_age THEN
    INSERT INTO public.profiles_age_audit
      (user_id, old_birth_date, new_birth_date,
       old_verified_age, new_verified_age, changed_by, changed_role)
    VALUES
      (NEW.user_id, OLD.birth_date, NEW.birth_date,
       OLD.verified_age, NEW.verified_age,
       coalesce(auth.uid()::text, 'system'),
       coalesce(nullif(current_setting('request.jwt.claim.role', true), ''),
                'direct'));
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS profiles_age_audit_trigger ON public.profiles;
CREATE TRIGGER profiles_age_audit_trigger
  AFTER UPDATE OF birth_date, verified_age ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.audit_profile_age_change();

COMMENT ON TABLE public.profiles_age_audit IS
  'Wer hat wann birth_date/verified_age geaendert (Audit 4, M13)? '
  'Im Jugendschutzprodukt muss das rekonstruierbar sein - auch fuer '
  'service-role-Schreibweisen (Auto-Verifikation), die bisher ohne '
  'Spur liefen. Kein Client-Zugriff.';

-- =============================================================================
-- 6) H6: user_reports meldet den Betreiber - Kinderschutz vorrangig
-- =============================================================================
CREATE OR REPLACE FUNCTION public.notify_user_report_trigger()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_url text;
  v_secret text := NULL;
BEGIN
  -- Secret aus Vault (gleiches Muster wie 200/079, fail-closed).
  BEGIN
    SELECT decrypted_secret INTO v_secret
    FROM vault.decrypted_secrets
    WHERE name = 'thestia_internal_secret'
    LIMIT 1;
  EXCEPTION WHEN OTHERS THEN
    v_secret := NULL;
  END;
  IF v_secret IS NULL OR v_secret = '' THEN
    RAISE WARNING 'notify_user_report_trigger: Secret thestia_internal_secret fehlt in Vault - keine Moderations-Mail.';
    RETURN NEW;
  END IF;

  v_url := 'https://jftuigjbmmuvrckbchqo.supabase.co/functions/v1/notify-moderation';

  PERFORM net.http_post(
    url := v_url,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-thestia-internal', v_secret
    ),
    body := jsonb_build_object(
      'report_id', NEW.id,
      'report_type', NEW.report_type,
      'reported_user_id', NEW.reported_user_id,
      'reporter_id', NEW.reporter_id,
      'description', left(coalesce(NEW.description, ''), 2000),
      'created_at', NEW.created_at
    )
  );
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS user_reports_notify_trigger ON public.user_reports;
CREATE TRIGGER user_reports_notify_trigger
  AFTER INSERT ON public.user_reports
  FOR EACH ROW
  EXECUTE FUNCTION public.notify_user_report_trigger();

COMMENT ON FUNCTION public.notify_user_report_trigger() IS
  'Audit 4 (H6): Jede Nutzer-Meldung - auch childSafety/wrongAge - '
  'löst SOFORT eine Mail an die Moderations-Adresse aus (Edge Function '
  'notify-moderation). Vorher schrieb submit_report nur eine DB-Zeile: '
  'die Zusage "gesondert und vorrangig bearbeitet" hing allein davon '
  'ab, dass jemand den Admin-Screen öffnet.';

-- =============================================================================
-- 7) M17: Tote RPCs zurückziehen
-- =============================================================================
-- Spice-Fragen: der Client liest einen lokalen Katalog
-- (lib/data/icebreaker_catalog.dart) - die RPCs aus 039 haben keinen
-- Aufrufer mehr. admin_*_dating_hour_min_participants (094) ebenfalls
-- ohne Aufrufer (die interne Hilfsfunktion bleibt).
DROP FUNCTION IF EXISTS public.get_spice_questions(bigint);
DROP FUNCTION IF EXISTS public.answer_spice_question(bigint, int, text);
DROP FUNCTION IF EXISTS public.admin_get_dating_hour_min_participants();
DROP FUNCTION IF EXISTS public.admin_set_dating_hour_min_participants(int);

-- =============================================================================
-- Selbsttest (fail-fast)
-- =============================================================================
DO $$
DECLARE
  v_src text;
BEGIN
  SELECT prosrc INTO v_src
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'register_received_chat_image_hash';
  IF v_src IS NULL OR v_src NOT LIKE '%chat_pair_has_history(%' THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: register_received_chat_image_hash ohne Beziehungsnachweis.';
  END IF;

  SELECT prosrc INTO v_src
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'force_photo_moderation_user_id';
  IF v_src IS NULL OR v_src NOT LIKE '%auth.uid() IS NOT NULL%' THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: force_photo_moderation_user_id ist nicht rollenbewusst.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.proname IN ('get_spice_questions', 'answer_spice_question',
                         'admin_get_dating_hour_min_participants',
                         'admin_set_dating_hour_min_participants')
  ) THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: tote RPCs existieren noch.';
  END IF;

  RAISE NOTICE 'Selbsttest 246 bestanden: Herkunft erzwungen, Trigger rollenbewusst, tote RPCs weg.';
END;
$$;

COMMIT;
