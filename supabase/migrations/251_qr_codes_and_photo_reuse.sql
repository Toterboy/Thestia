-- =============================================================================
-- 251: QR-Kurzcode rotierend + Foto-Wiedererkennung (Audit 4: L1/M11)
-- =============================================================================
-- BEFUNDE (12.12.2026):
--
--   [LOW] L1: Der QR-Code zeigte die PERMANENTE User-UUID
--     (thestia://user/<uuid>) und der manuelle Kurzcode war deren
--     erstes UUID-Präfix (find_user_by_code verglich genau das).
--     Zwei Folgen: (a) ein fotografierter QR machte die Person über
--     andere Flaechen korrelierbar (Transit ist seit 248 pseudonym,
--     der QR war die Restverbindung); (b) jeder konnte CODES des
--     Opfers nachbauen (thesia://user/<uuid> drucken) und Likes auf
--     es umlenken.
--
--   [MEDIUM] M11: Keine Foto-Wiedererkennung - zweihert Fake-Profile
--     konnten dasselbe gestohlene Gesicht zeigen, ohne dass jemand
--     die Zusammengehoerigkeit sah. (received_image_hash deckte nur
--     Chat-Bild-Meldungen ab.)
--
-- ÄNDERUNGEN:
--   1) qr_share_codes: tagesstabiler Zufallscode je Person, der die
--      UUID nie zeigt. find_user_by_code loest NUR noch diese Codes
--      auf - das UUID-Präfix-Oracle ist tot. Der Code rotiert taeglich.
--   2) profile_photo_hashes + profile_photo_reuse: SHA-256 der
--      Klartext-Bilder beim Upload, Wiederverwendungen werden
--      registriert und sind fuer Admins sichtbar.
-- =============================================================================

BEGIN;

-- =============================================================================
-- 1) Rotierender QR-Kurzcode
-- =============================================================================
CREATE TABLE IF NOT EXISTS public.qr_share_codes (
  user_id    uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  code       text NOT NULL UNIQUE,
  rotated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.qr_share_codes ENABLE ROW LEVEL SECURITY;

-- Eigener Code: lesbar für den Besitzer. Geschrieben wird nur über die
-- SECURITY DEFINER-Funktion (Rotation serverseitig).
DROP POLICY IF EXISTS "qr_share_codes_own_row" ON public.qr_share_codes;
CREATE POLICY "qr_share_codes_own_row"
  ON public.qr_share_codes FOR SELECT TO authenticated
  USING (user_id = auth.uid());

REVOKE ALL ON public.qr_share_codes FROM PUBLIC, anon;
GRANT SELECT ON public.qr_share_codes TO authenticated;

CREATE OR REPLACE FUNCTION public.my_qr_share_code()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_code text;
  v_rotated timestamptz;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;

  SELECT code, rotated_at INTO v_code, v_rotated
    FROM public.qr_share_codes
   WHERE user_id = v_user;

  -- Tagesrotation (Audit 4, L1): Ein fotografierter QR ist nur den
  -- einen Tag gültig - die Person bleibt über Tage nicht
  -- verfolgbar. Nach Ablauf gibt es einen neuen Code.
  IF v_code IS NOT NULL
     AND v_rotated > now() - interval '24 hours' THEN
    RETURN v_code;
  END IF;

  -- 12 Hex-Zeichen aus einem nicht erratbaren Hash (Zufall, Uhrzeit,
  -- Zufalls-UUID). Gegen Rate-Limit (30/h) und Tagesrotation ist ein
  -- Raten praktisch ausgeschlossen.
  v_code := left(encode(
    sha256((random()::text || clock_timestamp()::text
            || gen_random_uuid()::text)::bytea), 'hex'), 12);

  INSERT INTO public.qr_share_codes (user_id, code, rotated_at)
  VALUES (v_user, v_code, now())
  ON CONFLICT (user_id) DO UPDATE
    SET code = EXCLUDED.code, rotated_at = now();

  RETURN v_code;
END;
$$;

REVOKE ALL ON FUNCTION public.my_qr_share_code() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_qr_share_code() TO authenticated;

COMMENT ON FUNCTION public.my_qr_share_code() IS
  'Der eigene QR-Kurzcode (Audit 4, L1): tagesstabiler Zufallscode '
  'statt der permanenten UUID. Die UUID verlässt den QR-Pfad nicht mehr.';

-- find_user_by_code: NUR noch die rotierenden Codes auflösen.
-- Der alte UUID-Präfix-Vergleich war ein Oracle (8 Zeichen genügten,
-- um jede Person zu finden) und ermöglichte Code-Fälschung.
CREATE OR REPLACE FUNCTION public.find_user_by_code(p_code text)
returns table (user_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text;
begin
  -- Existenz-Oracle erschweren: max. 30 Code-Abfragen pro Stunde/Nutzer.
  if not public.consume_rate_limit(
       'find_user_by_code:' || coalesce(auth.uid()::text, 'anon'), 30, 3600) then
    raise exception 'rate_limited';
  end if;

  v_code := lower(trim(coalesce(p_code, '')));
  if length(v_code) < 8 or length(v_code) > 64 then
    return;
  end if;

  return query
  select c.user_id
    from public.qr_share_codes c
   where c.code = v_code
     -- Blockierte (beide Richtungen) bleiben unfindbar.
     and not exists (
       select 1 from public.blocked_users b
        where (b.blocker = c.user_id and b.blocked = auth.uid())
           or (b.blocker = auth.uid() and b.blocked = c.user_id)
     )
   limit 1;
end;
$$;

comment on function public.find_user_by_code(text) is
  '049: Kurzcode -> Nutzer. 251 (Audit 4, L1): nur noch die rotierenden '
  'QR-Codes aus qr_share_codes - der UUID-Präfix-Vergleich war ein '
  'Oracle und erlaubte gefälschte Codes.';

revoke all on function public.find_user_by_code(text) from public;
grant execute on function public.find_user_by_code(text) to authenticated;

-- =============================================================================
-- 2) Foto-Wiedererkennung (Audit 4, M11)
-- =============================================================================
CREATE TABLE IF NOT EXISTS public.profile_photo_hashes (
  photo_hash text PRIMARY KEY,
  user_id    uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.profile_photo_hashes ENABLE ROW LEVEL SECURITY;

-- Keine Policies: die Hash-Zeilen sind ein Moderationswerkzeug.
-- Geschrieben wird über die SECURITY DEFINER-Funktion, gelesen von
-- Admins über die Admin-RPC.
REVOKE ALL ON public.profile_photo_hashes FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.profile_photo_hashes TO service_role;

CREATE TABLE IF NOT EXISTS public.profile_photo_reuse (
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  photo_hash    text NOT NULL,
  first_user    uuid NOT NULL,
  second_user   uuid NOT NULL,
  detected_at   timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.profile_photo_reuse ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.profile_photo_reuse FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.profile_photo_reuse TO service_role;

-- Registriert den SHA-256 eines Profilbildes (Klartext vor der
-- Verschlüsselung, vom Client berechnet). Gibt true zurück, wenn das
-- Bild schon bei einer ANDEREN Person registriert war (Wiederverwendung).
CREATE OR REPLACE FUNCTION public.register_profile_photo_hash(
  p_photo_hash text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_hash text;
  v_besitzer uuid;
  v_wiederholt boolean := false;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;

  IF NOT public.consume_rate_limit(
       'photohash:' || v_user::text, 30, 3600) THEN
    RAISE EXCEPTION 'rate_limited';
  END IF;

  v_hash := lower(trim(coalesce(p_photo_hash, '')));
  IF length(v_hash) <> 64 THEN
    RAISE EXCEPTION 'invalid_hash';
  END IF;

  SELECT h.user_id INTO v_besitzer
    FROM public.profile_photo_hashes h
   WHERE h.photo_hash = v_hash;

  IF v_besitzer IS NOT NULL AND v_besitzer <> v_user THEN
    -- Wiederverwendung: für Admins sichtbar machen (Fake-Profile mit
    -- gestohlenen Gesichtern korrelieren).
    INSERT INTO public.profile_photo_reuse
      (photo_hash, first_user, second_user)
    VALUES (v_hash, v_besitzer, v_user);
    v_wiederholt := true;
  END IF;

  INSERT INTO public.profile_photo_hashes (photo_hash, user_id)
  VALUES (v_hash, v_user)
  ON CONFLICT (photo_hash) DO NOTHING;

  RETURN v_wiederholt;
END;
$$;

REVOKE ALL ON FUNCTION public.register_profile_photo_hash(text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_profile_photo_hash(text)
  TO authenticated;

-- Admin-Sicht auf die Wiederverwendungen.
CREATE OR REPLACE FUNCTION public.admin_list_photo_reuse(
  p_limit int DEFAULT 50
)
RETURNS TABLE (
  photo_hash  text,
  first_user  uuid,
  second_user uuid,
  detected_at timestamptz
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
  SELECT r.photo_hash, r.first_user, r.second_user, r.detected_at
    FROM public.profile_photo_reuse r
   ORDER BY r.detected_at DESC
   LIMIT least(coalesce(p_limit, 50), 200);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_list_photo_reuse(int)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_photo_reuse(int)
  TO authenticated, service_role;

COMMENT ON TABLE public.profile_photo_reuse IS
  'Wiederverwendete Profilbilder (Audit 4, M11): dasselbe Foto bei '
  'zwei Personen ist das klassische Fake-Profil-Muster (gestohlenes '
  'Gesicht). Sichtbar nur für Admins.';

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
   WHERE n.nspname = 'public' AND p.proname = 'find_user_by_code';
  IF v_src IS NULL OR v_src LIKE '%regexp_replace(p.user_id%' THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: find_user_by_code zeigt noch UUID-Präfixe auf.';
  END IF;
  IF v_src NOT LIKE '%qr_share_codes%' THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: find_user_by_code löst keine QR-Codes auf.';
  END IF;

  SELECT prosrc INTO v_src
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'register_profile_photo_hash';
  IF v_src IS NULL OR v_src NOT LIKE '%profile_photo_reuse%' THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: Foto-Wiedererkennung ohne Wiederverwendungs-Protokoll.';
  END IF;

  RAISE NOTICE 'Selbsttest 251 bestanden: QR-Codes rotieren, UUID-Oracle tot, Foto-Wiedererkennung aktiv.';
END;
$$;

COMMIT;
