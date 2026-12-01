-- =============================================================================
-- 225_guardian_columns_client_schutz.sql
-- =============================================================================
-- Sicherheitspruefung vom 01.12.2026, Fund F2. ZWEITER ANLAUF.
--
-- DER BEFUND: Die sechs Guardian-Spalten auf profiles waren clientseitig
-- beschreibbar:
--
--   supervised, consent_state, consent_parent_ref, consent_verified_at,
--   consent_revoked_at, guardian_transition_done
--
-- Die Update-Policy von profiles erlaubt es `authenticated`, jede Spalte
-- der EIGENEN Zeile zu schreiben, und der Schutz-Trigger der
-- Verifikationsfelder (Migration 156) deckt nur is_verified,
-- is_location_suspicious, birth_date, verification_status,
-- verification_estimated_age und verified_age ab. Ein Minderjaehriger
-- konnte also per Data API `consent_state = 'granted'` oder
-- `supervised = false` selbst setzen - entgegen dem Kommentar in
-- Migration 165 ("der Wert wird nur serverseitig gesetzt"). Die
-- massgebliche Freigabe in `guardian_consents` blieb davon unberuehrt,
-- aber `get_my_guardian_status()` liest `profiles.consent_state` und
-- gibt es an die App zurueck - die App und Admin-Ansichten wurden
-- belogen.
--
-- DER ERSTE ANLAUF UND WARUM ER GESCHEITERT IST (gemessen am Live-
-- Server, Fail-Fast-Block hat ihn abgefangen, Historie blieb bei 224):
-- spaltenweises `REVOKE UPDATE (...)`. profiles hat einen
-- TABELLENWEITEN Grant (`authenticated=arwdDxtm`), und ein
-- Spalten-REVOQUE wirkt gegen einen tabellenweiten Grant NICHT - die
-- Privileg-Pruefung meldete "consent_state ist clientseitig
-- beschreibbar" und brach das Einspielen ab. Genau so war der
-- Fail-Fast gedacht: er haut das Schiff lieber an den Strand, bevor es
-- ohne Schutz weiterfaehrt.
--
-- Die Alternative zum Trigger - den tabellenweiten Grant aufheben und
-- alle Spalten AUSSER diesen sechs einzeln zurueckerteilen - waere
-- verworfen, weil jede SPAETER neu angelegte Spalte dann still
-- unbeschreibbar geworden waere, bis jemand den Grant mitpflegt. Genau
-- der stille Bruch, den dieses Projekt nicht will.
--
-- DER WEG JETZT: ein Trigger wie bei den Verifikationsfeldern, nur mit
-- `current_user` statt JWT-Role-Claim:
--
--   * direktes Client-UPDATE (PostgREST): current_user ist
--     `authenticated` oder `anon` -> RAISE EXCEPTION;
--   * die Freigabe-RPCs (request_guardian_consent,
--     confirm_guardian_consent, revoke_guardian_consent,
--     revoke_guardian_consent_by_token, set_guardian_access_policy,
--     mark_guardian_transition_done) sind alle SECURITY DEFINER mit
--     Eigentuemer postgres - waehrend sie schreiben, ist current_user
--     der Eigentuemer, und sie duerfen schreiben;
--   * service_role (Edge Functions) und der Cron duerfen schreiben.
--
-- WARUM NICHT WIEDER DER JWT-ROLE-CLAIM (wie in 156): In einer
-- SECURITY DEFINER-Funktion bleibt das JWT der Sitzung erhalten - ein
-- Claim-Trigger wuerde die eigenen Freigabe-RPCs abblocken, die
-- genau diese Spalten schreiben. current_user unterscheidet hier
-- exakt.
--
-- WARUM DER TRIGGER BEWUSST SECURITY INVOKER IST: bei SECURITY
-- DEFINER waere current_user IMMER der Eigentuemer (postgres) - die
-- Pruefung waere fail-open und nie ausgeloest. Der Fail-Fast unten
-- prueft genau das mit prosecdef.
-- =============================================================================

-- 1) Der Schutz-Trigger (INVOKER, kein JWT, nur current_user).
CREATE OR REPLACE FUNCTION public.prevent_client_update_guardian_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
BEGIN
  IF (NEW.supervised IS DISTINCT FROM OLD.supervised
      OR NEW.consent_state IS DISTINCT FROM OLD.consent_state
      OR NEW.consent_parent_ref IS DISTINCT FROM OLD.consent_parent_ref
      OR NEW.consent_verified_at IS DISTINCT FROM OLD.consent_verified_at
      OR NEW.consent_revoked_at IS DISTINCT FROM OLD.consent_revoked_at
      OR NEW.guardian_transition_done IS DISTINCT FROM OLD.guardian_transition_done)
  THEN
    IF current_user IN ('authenticated', 'anon') THEN
      RAISE EXCEPTION
        'Geschuetzte Guardian-Felder (supervised, consent_*, guardian_transition_done) sind clientseitig nicht aenderbar.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

COMMENT ON FUNCTION public.prevent_client_update_guardian_fields() IS
  'Verhindert, dass Clients die Guardian-Spalten auf profiles selbst '
  'setzen (Migration 225). Erlaubt sind die serverseitigen '
  'SECURITY DEFINER-RPCs, service_role und der Cron. Die Pruefung liest '
  'current_user, NICHT den JWT-Role-Claim - die Freigabe-RPCs tragen '
  'weiterhin das JWT des Aufrufers. Der Trigger ist deshalb bewusst '
  'SECURITY INVOKER: mit SECURITY DEFINER waere current_user immer der '
  'Eigentuemer und die Pruefung wirkungslos (fail-open).';

DROP TRIGGER IF EXISTS prevent_client_update_guardian_fields_trigger
  ON public.profiles;
CREATE TRIGGER prevent_client_update_guardian_fields_trigger
BEFORE UPDATE ON public.profiles
FOR EACH ROW
EXECUTE FUNCTION public.prevent_client_update_guardian_fields();

-- 2) Die Dokumentation der Grenze an den Spalten.
COMMENT ON COLUMN public.profiles.consent_state IS
  'Stand der elterlichen Einwilligung: none | pending | granted | revoked '
  '(v0.10.0, Migration 165). SCHUTZ (Migration 225): Trigger - direkte '
  'Client-Updates werden abgelehnt; nur serverseitige RPCs und '
  'service_role duerfen schreiben.';
COMMENT ON COLUMN public.profiles.supervised IS
  'Das Konto steht unter Aufsicht der Sorgeberechtigten (v0.10.0, '
  'Migration 165). SCHUTZ (Migration 225): Trigger, nur serverseitig '
  'beschreibbar.';
COMMENT ON COLUMN public.profiles.consent_parent_ref IS
  'Verweis auf den Einwilligungsdatensatz in guardian_consents - KEIN '
  'Konto des Elternteils (v0.10.0, Migration 165). SCHUTZ (Migration 225): '
  'Trigger, nur serverseitig beschreibbar.';
COMMENT ON COLUMN public.profiles.consent_verified_at IS
  'Zeitpunkt der bestaetigten elterlichen Einwilligung (v0.10.0, Migration '
  '165). SCHUTZ (Migration 225): Trigger, nur serverseitig beschreibbar.';
COMMENT ON COLUMN public.profiles.consent_revoked_at IS
  'Zeitpunkt des Widerrufs der elterlichen Einwilligung (v0.10.0, Migration '
  '165). SCHUTZ (Migration 225): Trigger, nur serverseitig beschreibbar.';
COMMENT ON COLUMN public.profiles.guardian_transition_done IS
  'Der Screen zum 18. Geburtstag wurde gesehen. Bis dahin bleibt der '
  'Elternzugriff bestehen; danach entscheidet der Jugendliche '
  '(v0.10.0, Migration 165). SCHUTZ (Migration 225): Trigger, nur '
  'serverseitig beschreibbar.';

-- 3) BEWEIS (Fail-Fast): Der Block prueft die Konstruktion der
--    Schutzfunktion und den Trigger, bevor die Migration gilt.
DO $$
DECLARE
  v_src text;
  v_definer boolean;
  v_spalte text;
BEGIN
  SELECT p.prosrc, p.prosecdef
    INTO v_src, v_definer
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public'
     AND p.proname = 'prevent_client_update_guardian_fields';

  IF v_src IS NULL THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: prevent_client_update_guardian_fields() fehlt.';
  END IF;
  IF v_definer THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: der Guardian-Trigger ist SECURITY '
      'DEFINER - dort ist current_user immer der Eigentuemer, die Pruefung '
      'waere wirkungslos (fail-open).';
  END IF;
  IF v_src NOT ILIKE '%current_user%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: der Guardian-Trigger prueft nicht '
      'current_user.';
  END IF;
  IF v_src ILIKE '%request.jwt.claims%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: der Guardian-Trigger liest den '
      'JWT-Role-Claim - in SECURITY DEFINER-RPCs traegt die Sitzung das '
      'JWT des Aufrufers weiter, die eigenen Freigabe-RPCs wuerden '
      'sich selbst blockieren.';
  END IF;

  FOREACH v_spalte IN ARRAY ARRAY[
    'supervised', 'consent_state', 'consent_parent_ref',
    'consent_verified_at', 'consent_revoked_at', 'guardian_transition_done'
  ] LOOP
    IF position(v_spalte IN v_src) = 0 THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: die Spalte profiles.% wird nicht '
        'durch den Guardian-Trigger geprueft.', v_spalte;
    END IF;
  END LOOP;

  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger
     WHERE tgname = 'prevent_client_update_guardian_fields_trigger'
       AND tgrelid = 'public.profiles'::regclass
  ) THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: der Guardian-Trigger haengt nicht an profiles.';
  END IF;
END;
$$;
