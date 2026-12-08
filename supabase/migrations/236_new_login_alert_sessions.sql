-- =============================================================================
-- 236_new_login_alert_sessions.sql
-- =============================================================================
-- SECURITY-AUDIT 08.12.2026 (M-8): Der Neuanmelde-Alarm war umgehbar.
--
-- VERIFIZIERTER ZUSTAND VORHER:
--   * 170 haengte den Alarm an AFTER INSERT auf auth_devices.
--   * device_id ist clientgeneriert (dev-$microseconds-$rand) und wird
--     per Upsert geschrieben. Zwei Umgehungswege:
--     (1) Der Angreifer arbeitet per API und legt NIE eine
--         Geraete-Zeile an - die Warnmail kommt nie.
--     (2) Der Angreifer liest eine bekannte device_id aus
--         (fetchOwnDevices) und schreibt per Upsert (ON CONFLICT DO
--         UPDATE) - kein INSERT, kein Trigger, kein Alarm.
--
-- LOESUNG (dreifach):
--   1) Der Alarm haengt jetzt ZUSAETZLICH an auth.sessions: jede
--      echte Anmeldung legt eine Sitzung an - auch eine, bei der nie
--      eine Geraete-Zeile entsteht (Weg 1 ist damit zu).
--   2) Ein Dedup sorgt dafuer, dass Anmeldung UND Geraete-Registrierung
--      desselben Vorgangs nur EINE Mail ausloesen.
--   3) Geraete-Zeilen sind bis auf last_seen_at unveraenderlich (Weg 2
--      verliert seinen Nutzen: Name/Modell/Version lassen sich nicht
--      mehr ueberschreiben). Die Mail-Anreicherung uebernimmt
--      notify-new-login aus der Tabelle.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) Dedup in der Hilfsfunktion
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.notify_new_login_device(
  p_user_id uuid,
  p_device_id text,
  p_device_name text,
  p_device_model text,
  p_app_version text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_secret text := NULL;
  v_created timestamptz;
BEGIN
  -- 1) Ist das Konto aelter als 30 Minuten? Direkt nach der
  --    Registrierung gibt es keine Mail: die erste Anmeldung IST die
  --    Registrierung.
  SELECT u.created_at INTO v_created
    FROM auth.users u
   WHERE u.id = p_user_id;

  IF v_created IS NULL THEN
    RETURN;
  END IF;

  IF v_created > now() - interval '30 minutes' THEN
    RETURN;
  END IF;

  -- 2) Bremse: hoechstens 5 Mails pro Konto und Stunde. Das zaehlt die
  --    MAILS (nicht die Geraete-Zeilen) - sonst wuerde eine App, die
  --    sich haeufig neu registriert, jeden Alarm zum Schweigen bringen.
  IF NOT public.consume_rate_limit(
       'new_login_mail:' || p_user_id::text, 5, 3600) THEN
    RETURN;
  END IF;

  -- 2b) DEDUP (SECURITY-AUDIT 08.12.2026, M-8): Sitzung UND
  --     Geraete-Registrierung melden dasselbe Ereignis. Hier wird es
  --     zu einer Mail - der ERSTE Aufruf gewinnt (die Sitzung, sie
  --     entsteht bei der Anmeldung zuerst; die fehlenden Geraete-
  --     Details haelt notify-new-login aus der Tabelle nach).
  IF NOT public.consume_rate_limit(
       'new_login_dedupe:' || p_user_id::text, 1, 120) THEN
    RETURN;
  END IF;

  -- 3) Internes Secret fuer den Aufruf der Edge Function.
  BEGIN
    SELECT decrypted_secret INTO v_secret
      FROM vault.decrypted_secrets
     WHERE name = 'thestia_internal_secret'
     LIMIT 1;
  EXCEPTION WHEN OTHERS THEN
    v_secret := NULL;
  END;

  IF v_secret IS NULL OR v_secret = '' THEN
    RAISE WARNING
      'notify_new_login_device: Secret thestia_internal_secret fehlt - '
      'keine Mail versendet.';
    RETURN;
  END IF;

  -- 4) Die Mail anstossen. Der Aufruf ist asynchron (pg_net) - die
  --    Geraete-Registrierung darf nicht darauf warten.
  PERFORM net.http_post(
    url := 'https://jftuigjbmmuvrckbchqo.supabase.co/functions/v1/notify-new-login',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-thestia-internal', v_secret
    ),
    body := jsonb_build_object(
      'userId', p_user_id,
      'deviceId', p_device_id,
      'deviceName', p_device_name,
      'deviceModel', p_device_model,
      'appVersion', p_app_version
    )
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 2) Der Alarm haengt jetzt auch an auth.sessions
--
--    Jede echte Anmeldung erzeugt eine Sitzung - auch dann, wenn keine
--    Geraete-Zeile entsteht (API-Anmeldung ohne Registrierung, der
--    Fall aus dem Audit).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_auth_sessions_new_login()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  -- Fail-open: eine fehlgeschlagene Mail darf die Anmeldung NIE
  -- verhindern (dasselbe Versprechen wie beim Geraete-Trigger).
  BEGIN
    PERFORM public.notify_new_login_device(
      NEW.user_id,
      'session:' || NEW.id::text,
      '',
      '',
      ''
    );
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'trg_auth_sessions_new_login: %', SQLERRM;
  END;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_auth_sessions_new_login ON auth.sessions;
CREATE TRIGGER trg_auth_sessions_new_login
  AFTER INSERT ON auth.sessions
  FOR EACH ROW EXECUTE FUNCTION public.trg_auth_sessions_new_login();

-- -----------------------------------------------------------------------------
-- 3) Geraete-Zeilen sind bis auf last_seen_at unveraenderlich
--
--    Weg 2 des Audits (Upsert auf eine bekannte device_id) soll nicht
--    mehr die Angaben eines fremden Geraetes ueberschreiben koennen.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.prevent_auth_devices_tamper()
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
  IF v_role IN ('authenticated', 'anon') THEN
    -- Der Client darf nur den Zeitstempel beruehren.
    NEW.device_id   := OLD.device_id;
    NEW.user_id     := OLD.user_id;
    NEW.device_name := OLD.device_name;
    NEW.device_model := OLD.device_model;
    NEW.app_version := OLD.app_version;
    NEW.created_at  := OLD.created_at;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.prevent_auth_devices_tamper()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_auth_devices_untamper ON public.auth_devices;
CREATE TRIGGER trg_auth_devices_untamper
  BEFORE UPDATE ON public.auth_devices
  FOR EACH ROW EXECUTE FUNCTION public.prevent_auth_devices_tamper();

-- -----------------------------------------------------------------------------
-- BEWEIS (Fail-Fast)
-- -----------------------------------------------------------------------------
DO $check$
DECLARE
  v_src text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger
     WHERE tgname = 'trg_auth_sessions_new_login' AND NOT tgisinternal)
     OR NOT EXISTS (
    SELECT 1 FROM pg_trigger
     WHERE tgname = 'trg_auth_devices_untamper' AND NOT tgisinternal) THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: Login-Alarm-Trigger fehlen.';
  END IF;

  SELECT prosrc INTO v_src FROM pg_proc
   WHERE proname = 'notify_new_login_device';
  IF v_src IS NULL OR v_src NOT LIKE '%new_login_dedupe:%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: der Login-Alarm dedupliziert nicht.';
  END IF;
END$check$;

COMMENT ON FUNCTION public.trg_auth_sessions_new_login() IS
  'M-8 (08.12.2026): Warn-Mail bei jeder echten Anmeldung - auch ohne '
  'Geraete-Registrierung. Vorher war der Alarm ueber die client-'
  'generierte device_id umgehbar.';
