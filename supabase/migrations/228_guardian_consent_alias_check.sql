-- =============================================================================
-- 228_guardian_consent_alias_check.sql
-- =============================================================================
-- Sicherheitspruefung vom 01.12.2026, Fund S6 (Elternfreigabe).
--
-- DAS LIMIT (ehrlich): Bei einer reinen E-Mail-Einwilligung kann der
-- Nachweis "ist diese Person die Sorgeberechtigte?" fehlen, wenn der
-- Anfragende SELBST beide Postfaecher kontrolliert. Ein
-- Zweitfaktor mit echter Identitaet (Ausweis, Video, Telefon) braucht
-- einen Kanal ausserhalb der App - das ist die rechtliche Entscheidung
-- aus docs/technik/offene-entscheidungen.md.
--
-- WAS DIESE MIGRATION ZUSAETZLICH MACHT (die haerteste Stufe, die der
-- E-Mail-Kanal hergibt):
--
-- 1) ALIAS-SPERRE in request_guardian_consent: gleicher lokaler Teil
--    (kind@web.de gegen kind+eltern@web.de, kind@gmail gegen
--    kind@yahoo) wird abgewiesen - derselbe Mensch mit anderer Domain
--    ist nicht Sorgeberechtigte(r). Wer zwei ECHTE Postfaecher hat,
--    braucht zwei verschiedene Namen. Fehlercode 'same_mailbox_alias'
--    (die App zeigt einen eigenen Text).
--
-- 2) FORENSIK: Beide Domains stehen jetzt im Audit - beim Anfordern
--    (Konto- UND Eltern-Domain plus same_domain) und beim Bestaetigen
--    (beide Domains, same_domain, same_mailbox_alias und die Sekunden
--    zwischen Anfrage und Bestaetigung). Die Zahlen sperrn nichts -
--    sie machen das Muster des Selbst-Bestaetigens sichtbar, das der
--    Betreiber nachschauen kann (guardian_consent_audit, nur
--    service_role lesbar).
--
-- GLEICHES POSTFACH ANDEREN NAMENS: bleibt erlaubt - das ist der
-- uebliche Familien-Fall (kind@gmail.com und mutti@gmail.com, beide
-- getrennte Namen auf derselben Provider-Domain). Genau deshalb wird
-- der lokale Teil geprueft, nicht die Domain.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.request_guardian_consent(
  p_guardian_email text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid        uuid := auth.uid();
  v_email      text := lower(trim(coalesce(p_guardian_email, '')));
  v_own_email  text;
  v_age        int;
  v_token      text;
  v_consent_id uuid;
  v_secret     text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;

  IF v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' THEN
    RAISE EXCEPTION 'invalid_email';
  END IF;

  -- Massstab ist das VERIFIZIERTE Alter (Migration 155). Die Alters-
  -- angabe im Profil allein genuegt nicht - sonst koennte ein 14-Jaehriger
  -- eine Freigabe fuer 16/17 anlegen.
  v_age := public.guardian_eligible_age(v_uid);
  IF v_age IS NULL OR v_age < 16 OR v_age > 17 THEN
    RAISE EXCEPTION 'not_eligible';
  END IF;

  -- Die Elternadresse muss eine ANDERE sein als die Kontoadresse.
  -- Sonst "bestaetigt" sich der Jugendliche selbst - das waere die
  -- einfachste Art, die ganze Aufsicht zu umgehen.
  SELECT lower(coalesce(u.email, '')) INTO v_own_email
    FROM auth.users u WHERE u.id = v_uid;
  IF v_own_email = '' THEN
    v_own_email := lower(coalesce(auth.jwt() ->> 'email', ''));
  END IF;
  IF v_email <> '' AND v_email = v_own_email THEN
    RAISE EXCEPTION 'same_email';
  END IF;

  -- ZWEITE SCHANZE (Sicherheitspruefung 01.12.2026, S6): gleicher
  -- lokaler Teil - z.B. kind@web.de und kind+eltern@web.de, oder
  -- kind@gmail und kind@yahoo. Das sind Postfach-Aliasse desselben
  -- Menschen; wer ZWEI echte Postfaecher hat, braucht zwei
  -- verschiedene Namen. Der eigene Alias reicht nicht - ohne diese
  -- Regel bestaetigt sich ein Jugendlicher mit dem Alias seines
  -- eigenen Kontos selbst.
  IF split_part(v_email, '@', 1) = split_part(v_own_email, '@', 1) THEN
    RAISE EXCEPTION 'same_mailbox_alias';
  END IF;


  -- Rate-Limit: 5 Anfragen pro Stunde und Konto.
  IF NOT public.consume_rate_limit(
       'guardian_consent:' || v_uid::text, 5, 3600) THEN
    RAISE EXCEPTION 'rate_limited';
  END IF;

  -- Token: 32 Zufallsbytes. Gespeichert wird nur der SHA-256-Hash.
  v_token := encode(extensions.gen_random_bytes(32), 'hex');

  SELECT id INTO v_consent_id
    FROM public.guardian_consents
   WHERE child_user_id = v_uid
     AND status IN ('pending','active')
   ORDER BY requested_at DESC
   LIMIT 1;

  IF v_consent_id IS NULL THEN
    INSERT INTO public.guardian_consents
      (child_user_id, guardian_email, status, token_hash, token_expires_at)
    VALUES
      (v_uid, v_email, 'pending',
       encode(sha256(convert_to(v_token, 'UTF8')), 'hex'),
       now() + interval '24 hours')
    RETURNING id INTO v_consent_id;
  ELSE
    -- Eine bestehende Freigabe wird erneuert: neue Adresse, neuer Token,
    -- zurueck auf "pending" (die alte Bestaetigung gilt fuer die alte
    -- Adresse nicht mehr).
    UPDATE public.guardian_consents
       SET guardian_email   = v_email,
           status           = 'pending',
           token_hash       = encode(sha256(convert_to(v_token, 'UTF8')), 'hex'),
           token_expires_at = now() + interval '24 hours',
           requested_at     = now(),
           confirmed_at     = NULL,
           revoked_at       = NULL,
           revoked_by       = NULL,
           updated_at       = now()
     WHERE id = v_consent_id;
  END IF;

  UPDATE public.profiles
     SET supervised           = true,
         consent_state        = 'pending',
         consent_parent_ref   = v_consent_id,
         consent_revoked_at   = NULL,
         updated_at           = now()
   WHERE user_id = v_uid;

  INSERT INTO public.guardian_consent_audit
    (consent_id, child_user_id, actor, action, detail)
  VALUES
    (v_consent_id, v_uid, 'youth', 'requested',
     jsonb_build_object(
       'domain',         split_part(v_email, '@', 2),
       'account_domain', split_part(v_own_email, '@', 2),
       -- TRUE, wenn Eltern- und Kontoadresse dieselbe Domain haben
       -- (z.B. beide @gmail.com): kein Beleg fuer Kindsmissbrauch,
       -- aber der Signatur-Merkmal fuer die Nachschau.
       'same_domain',
         split_part(v_email, '@', 2) = split_part(v_own_email, '@', 2)));

  -- Mail an den Elternteil. Der Klartext-Token geht ueber HTTPS an die
  -- Edge Function ( internes Secret ) und von dort in die Mail. Der
  -- Trigger laeuft asynchron - die Anfrage ist auch dann erfolgreich,
  -- wenn der Versand spaeter scheitert.
  BEGIN
    SELECT decrypted_secret INTO v_secret
      FROM vault.decrypted_secrets
     WHERE name = 'thestia_internal_secret'
     LIMIT 1;
  EXCEPTION WHEN OTHERS THEN
    v_secret := NULL;
  END;

  IF v_secret IS NOT NULL AND v_secret <> '' THEN
    PERFORM net.http_post(
      url := 'https://jftuigjbmmuvrckbchqo.supabase.co/functions/v1/guardian-consent',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-thestia-internal', v_secret
      ),
      body := jsonb_build_object(
        'action',         'send_consent_mail',
        'consentId',      v_consent_id,
        'childUserId',    v_uid,
        'guardianEmail',  v_email,
        'token',          v_token
      )
    );
  ELSE
    RAISE WARNING
      'request_guardian_consent: Secret thestia_internal_secret fehlt - '
      'keine Mail versendet.';
  END IF;

  RETURN jsonb_build_object(
    'consentId',     v_consent_id,
    'status',        'pending',
    'guardianEmail', v_email
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.confirm_guardian_consent(
  p_token text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_row        record;
  v_own_email  text;
  v_secret     text;
BEGIN
  IF p_token IS NULL OR length(p_token) < 16 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'invalid_token');
  END IF;

  SELECT * INTO v_row
    FROM public.guardian_consents
   WHERE token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex')
     AND status = 'pending'
     AND token_expires_at > now()
   LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'invalid_token');
  END IF;

  SELECT lower(coalesce(u.email, '')) INTO v_own_email
    FROM auth.users u WHERE u.id = v_row.child_user_id;


  UPDATE public.guardian_consents
     SET status       = 'active',
         confirmed_at = now(),
         updated_at   = now()
   WHERE id = v_row.id;

  UPDATE public.profiles
     SET supervised           = true,
         consent_state        = 'granted',
         consent_parent_ref   = v_row.id,
         consent_verified_at  = now(),
         updated_at           = now()
   WHERE user_id = v_row.child_user_id;

  INSERT INTO public.guardian_consent_audit
    (consent_id, child_user_id, actor, action, detail)
  VALUES
    (v_row.id, v_row.child_user_id, 'guardian', 'confirmed',
     jsonb_build_object(
       'guardian_domain',        split_part(v_row.guardian_email, '@', 2),
       'account_domain',         split_part(v_own_email, '@', 2),
       'same_domain',
         split_part(v_row.guardian_email, '@', 2)
           = split_part(v_own_email, '@', 2),
       'same_mailbox_alias',
         split_part(v_row.guardian_email, '@', 1)
           = split_part(v_own_email, '@', 1),
       -- Wie schnell wurde bestaetigt? Sofort-Bestaetigung ist das
       -- Muster des Selbst-Bestaetigens - die Zahl steht fuer die
       -- Nachschau im Audit, sie sperrt nichts.
       'seconds_since_request',
         floor(extract(epoch FROM (now() - v_row.requested_at)))::int));

  -- Der Jugendliche soll es wissen: eine Bestaetigung ist ein
  -- sichtbares Ereignis, kein stiller Vorgang.
  BEGIN
    SELECT decrypted_secret INTO v_secret
      FROM vault.decrypted_secrets
     WHERE name = 'thestia_internal_secret'
     LIMIT 1;
  EXCEPTION WHEN OTHERS THEN
    v_secret := NULL;
  END;

  IF v_secret IS NOT NULL AND v_secret <> '' THEN
    PERFORM net.http_post(
      url := 'https://jftuigjbmmuvrckbchqo.supabase.co/functions/v1/guardian-consent',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-thestia-internal', v_secret
      ),
      body := jsonb_build_object(
        'action',      'send_confirmed_notice',
        'consentId',   v_row.id,
        'childUserId', v_row.child_user_id
      )
    );
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'consentId', v_row.id,
    'childUserId', v_row.child_user_id,
    'guardianEmail', v_row.guardian_email
  );
END;
$$;

-- BEWEIS (Fail-Fast): Die Sperre und die Forensik muessen in den
-- aktiven Definitionen stehen. Eine spaetere Migration, die eine der
-- beiden Funktionen ersetzt und die Pruefung dabei vergisst, wird
-- hier abgefangen - und erneut von check_security_invariants.py.
DO $$
DECLARE
  src text;
BEGIN
  SELECT p.prosrc INTO src
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'request_guardian_consent';
  IF src IS NULL OR src NOT ILIKE '%same_mailbox_alias%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: request_guardian_consent weist Postfach-Aliasse nicht ab.';
  END IF;
  IF src NOT ILIKE '%account_domain%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: request_guardian_consent schreibt die Konto-Domain nicht ins Audit.';
  END IF;

  SELECT p.prosrc INTO src
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'confirm_guardian_consent';
  IF src IS NULL OR src NOT ILIKE '%seconds_since_request%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: confirm_guardian_consent dokumentiert den Bestaetigungs-Abstand nicht.';
  END IF;
  IF src NOT ILIKE '%guardian_domain%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: confirm_guardian_consent dokumentiert die Domains nicht.';
  END IF;
END;
$$;
