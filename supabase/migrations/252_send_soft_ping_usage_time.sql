-- =============================================================================
-- 252: send_soft_ping - elterliche Nutzungszeit wieder drin (Audit 4, Nachtrag)
-- =============================================================================
-- BEFUND (12.12.2026, CI-Gate "Security-Invarianten"):
--
--   Migration 248 hat send_soft_ping neu geschrieben (Pseudonym +
--   BLE-Nachweis) - auf Basis des 215-Stands. Die NACHTRAEGLICH
--   ergaenzte elterliche Nutzungszeit-Bremse (Migration 227/229, S5)
--   fehlte in dieser Fassung: ein Kind im geschlossenen Zeitfenster
--   konnte weiter per Transit-Spark zuzwinkern (fuer einen gepatchten
--   Client sichtbar). Das Gate muss in der NEUESTEN Definition stehen -
--   genau das prueft der Invarianten-Checker.
--
--   Der 229-Stand war sonst NICHT besser: er hatte den Token-Check
--   wieder bedingungslos gemacht (215 hatte ihn fuer den
--   Empfaenger-Weg geoeffnet) und die Naehe-Pruefung wieder an
--   CLIENT-Tags gekoppelt (215 hatte sie auf den Serverstand
--   umgestellt). Beides bleibt wie in 248 - nur die Bremse kommt dazu.
--
-- ÄNDERUNG: der S5-Block (guardian_usage_time_allows) am Funktionskopf,
-- in der korrigierten RAISE-Form aus 229 (keine doppelte
-- MESSAGE-Option - die alte Form warf "RAISE option already
-- specified" und ersetzte die Bremse durch einen internen Fehler).
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.send_soft_ping(text, text, text, uuid, text, text, text[], text[]);

create or replace function public.send_soft_ping(
  p_token text,
  p_message_key text,
  p_custom_line text,
  p_recipient text DEFAULT NULL,
  p_place_kind text DEFAULT NULL,
  p_place_text text DEFAULT NULL,
  p_tags text[] DEFAULT '{}'::text[],
  p_self_tags text[] DEFAULT '{}'::text[]
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
DECLARE
  v_uid uuid := auth.uid();
  v_me public.profiles;
  v_clean_token text;
  v_clean_line text;
  v_recipient record;
  v_allowed text[] := ARRAY['wave', 'again', 'coffee'];
  v_place_kind text;
  v_place_text text;
  -- DIE BESCHREIBUNG UND DER TOKEN-NACHWEIS DES ABSENDERS - serverseitig
  -- (BEFUND 13.11.2026, Audit 4 H10).
  v_own_tags text[];
  v_own_self text[];
  v_own_beacon text;
  v_own_seen text[];
BEGIN
  -- Serverseitige Nutzungszeit (S5, Migrationen 227/229; hier wieder
  -- drin, siehe Kopf der Migration). RAISE in der korrigierten Form
  -- aus 229: ohne MESSAGE-Option, sonst "RAISE option already
  -- specified" und die Bremse meldete einen internen Fehler.
  IF auth.uid() IS NOT NULL
     AND NOT public.guardian_usage_time_allows(auth.uid()) THEN
    RAISE EXCEPTION 'usage_time_exceeded: Die erlaubte Nutzungszeit ist gerade nicht aktiv.'
      USING ERRCODE = 'check_violation';
  END IF;

  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Nicht eingeloggt';
  END IF;

  SELECT * INTO v_me FROM public.profiles WHERE user_id = v_uid;
  IF v_me.user_id IS NULL THEN
    RAISE EXCEPTION 'Kein Profil';
  END IF;

  -- Minderjaehrige / Profil ohne Geburtsdatum: keine Kontaktaufnahme.
  IF NOT public.transit_spark_adult(v_uid) THEN
    RAISE EXCEPTION 'transit_age_restricted: Transit Spark ist nur ab 18 Jahren nutzbar.';
  END IF;

  v_clean_token := left(substring(COALESCE(p_token, '') from '[0-9a-fA-F-]{8,64}'), 64);

  -- BEFUND (11.11.2026): Der Token ist nur im Token-Weg die Eingangsgroesse.
  -- Im Empfaenger-Weg loest der Server den Begegnungs-Token selbst auf.
  IF p_recipient IS NULL AND length(v_clean_token) < 8 THEN
    RAISE EXCEPTION 'Ungueltiges Token';
  END IF;

  IF NOT (COALESCE(p_message_key, '') = ANY (v_allowed)) THEN
    RAISE EXCEPTION 'Ungueltige Nachricht';
  END IF;

  -- Eigene Zeile: optional, maximal 140 Zeichen, Steuerzeichen raus.
  v_clean_line := NULL;
  IF p_custom_line IS NOT NULL AND length(trim(p_custom_line)) > 0 THEN
    v_clean_line := left(
      regexp_replace(p_custom_line, '[\x00-\x1f\x7f]', '', 'g'), 140);
  END IF;

  -- BEFUND (11.11.2026): Der Ort, den der Absender nennt (frei, max. 60).
  v_place_kind := nullif(trim(coalesce(p_place_kind, '')), '');
  IF v_place_kind IS NOT NULL THEN
    v_place_kind := left(regexp_replace(v_place_kind, '[^a-zA-Z0-9_\-]', '', 'g'), 20);
    IF v_place_kind = '' THEN
      v_place_kind := NULL;
    END IF;
  END IF;
  v_place_text := nullif(trim(regexp_replace(coalesce(p_place_text, ''), '[\r\n\t]+', ' ', 'g')), '');
  IF v_place_text IS NOT NULL AND length(v_place_text) > 60 THEN
    v_place_text := left(v_place_text, 60);
  END IF;
  IF v_place_text IS NULL THEN
    v_place_kind := NULL;
  END IF;

  -- BEFUND (11.11.2026): Zwei Wege zum Empfaenger.
  --
  -- (a) Ueber das BLE-Token (wie bisher) - der Empfangernachweis.
  -- (b) Ueber die Kandidatenliste (p_recipient, seit 248 Pseudonym).
  --     DANN prueft der Server die Naehe selbst: gegenseitige
  --     BLE-Sichtung UND passende Beschreibung (Audit 4, H10).
  IF p_recipient IS NOT NULL THEN
    -- Das eigene Signal: Beschreibung und Token-Beweis (wie die Liste).
    select s.tags, s.self_tags, s.self_token, s.tokens
      into v_own_tags, v_own_self, v_own_beacon, v_own_seen
      from public.transit_signals s
     where s.user_id = v_uid
       and s.status = 'pending'
       and s.created_at > now() - interval '45 minutes'
     order by s.created_at desc
     limit 1;

    IF v_own_tags IS NULL AND v_own_self IS NULL THEN
      RAISE EXCEPTION 'Kein eigenes Signal - erst "Blicke getauscht" senden.';
    END IF;

    -- DIE NAEHE-PRUEFUNG (Audit 4, H10): das Pseudonym wird ueber die
    -- frischen Signale MIT Token-Beweis aufgeloest.
    SELECT p.*, s.self_token, s.id AS signal_id
      INTO v_recipient
      FROM public.transit_signals s
      JOIN public.profiles p ON p.user_id = s.user_id
     WHERE s.status = 'pending'
       AND s.created_at > now() - interval '45 minutes'
       AND s.user_id <> v_uid
       AND public.transit_pseudonym(s.user_id, v_uid, current_date) = p_recipient
       AND (s.tags && coalesce(v_own_tags, '{}'::text[])
            OR s.self_tags && coalesce(v_own_tags, '{}'::text[])
            OR s.tags && coalesce(v_own_self, '{}'::text[])
            OR s.self_tags && coalesce(v_own_self, '{}'::text[]))
       -- Gegenseitige BLE-Sichtung (wie die Kandidatenliste).
       AND s.self_token IS NOT NULL
       AND s.self_token = ANY(coalesce(v_own_seen, '{}'::text[]))
       AND v_own_beacon IS NOT NULL
       AND v_own_beacon = ANY(coalesce(s.tokens, '{}'::text[]))
       AND public.transit_spark_adult(s.user_id)
       AND public.age_compatible(
             (SELECT public.profile_age(me.birth_date)
                FROM public.profiles me
               WHERE me.user_id = v_uid),
             date_part('year', age(coalesce(p.birth_date, '2000-01-01'::date)))::int)
     ORDER BY s.created_at DESC
     LIMIT 1;

    IF v_recipient.user_id IS NULL THEN
      RAISE EXCEPTION 'Person ist nicht (mehr) in der Naehe.';
    END IF;

    -- DER BEGEGNUNGS-TOKEN (BEFUND 11.11.2026): Er ist NOT NULL. Im
    -- Empfaenger-Weg kommt er nicht ueber den Aufruf - der Server loest
    -- ihn selbst auf.
    SELECT pr.token INTO v_clean_token
      FROM public.transit_presence pr
     WHERE pr.user_id = v_recipient.user_id
       AND pr.updated_at > now() - interval '45 minutes'
     ORDER BY pr.updated_at DESC
     LIMIT 1;

    IF v_clean_token IS NULL OR length(v_clean_token) < 8 THEN
      v_clean_token := v_recipient.self_token;
    END IF;
    IF v_clean_token IS NULL OR length(v_clean_token) < 8 THEN
      RAISE EXCEPTION 'Person ist nicht (mehr) in der Naehe.';
    END IF;
  ELSE
    -- Empfaenger ueber das frische Presence-Token aufloesen.
    -- Zusaetzlich 18+-Gate: ein Erwachsener darf keinen Minderjaehrigen
    -- ueber Transit Spark anschreiben.
    SELECT p.* INTO v_recipient
      FROM public.transit_presence pr
      JOIN public.profiles p ON p.user_id = pr.user_id
     WHERE pr.token = v_clean_token
       AND pr.updated_at > now() - interval '45 minutes'
       AND pr.user_id <> v_uid
       AND public.transit_spark_adult(pr.user_id)
       AND public.age_compatible(
             (SELECT public.profile_age(me.birth_date)
                FROM public.profiles me
               WHERE me.user_id = v_uid),
             date_part('year', age(coalesce(p.birth_date, '2000-01-01'::date)))::int)
     LIMIT 1;

    IF v_recipient.user_id IS NULL THEN
      RAISE EXCEPTION 'Person nicht mehr erreichbar (Radar veraltet).';
    END IF;
  END IF;

  -- Blockier-Schutz in beide Richtungen.
  IF EXISTS (
    SELECT 1 FROM public.blocked_users b
     WHERE (b.blocker = v_uid AND b.blocked = v_recipient.user_id)
        OR (b.blocker = v_recipient.user_id AND b.blocked = v_uid)
  ) THEN
    RAISE EXCEPTION 'Nicht moeglich.';
  END IF;

  -- Rate-Limit: BEFUND (11.11.2026) - fuenf Pings je 30 Minuten.
  IF (SELECT count(*) FROM public.transit_soft_pings
       WHERE sender = v_uid AND created_at > now() - interval '30 minutes') >= 5 THEN
    RAISE EXCEPTION 'Kurz durchatmen: Bitte spaeter erneut.';
  END IF;

  -- Ein Ping pro Begegnungs-Token (Unique-Index); Zeitfenster 48 h.
  INSERT INTO public.transit_soft_pings
    (sender, recipient, encounter_token, message_key, custom_line, expires_at,
     place_kind, place_text)
  VALUES
    (v_uid, v_recipient.user_id, v_clean_token, p_message_key, v_clean_line,
     now() + interval '48 hours', v_place_kind, v_place_text)
  ON CONFLICT (sender, encounter_token) DO NOTHING;
END;
$$;

comment on function public.send_soft_ping(text, text, text, text, text, text, text[], text[]) is
  '083/215: Sanftes Zuwinken. 248: Pseudonym statt UUID, gegenseitiger '
  'BLE-Token-Beweis. 252: die elterliche Nutzungszeit-Bremse (S5) wieder '
  'drin - 248 hatte sie beim Neubau verloren.';

revoke all on function public.send_soft_ping(text, text, text, text, text, text, text[], text[]) from public, anon;
grant execute on function public.send_soft_ping(text, text, text, text, text, text, text[], text[]) to authenticated, service_role;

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
   WHERE n.nspname = 'public' AND p.proname = 'send_soft_ping';
  IF v_src IS NULL
     OR v_src NOT LIKE '%guardian_usage_time_allows%'
     OR v_src NOT LIKE '%transit_pseudonym(%' THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: send_soft_ping ohne Nutzungszeit-Bremse oder ohne Pseudonym-Aufloesung.';
  END IF;

  RAISE NOTICE 'Selbsttest 252 bestanden: send_soft_ping ist wieder vollstaendig (Bremse + Pseudonym + BLE-Beweis).';
END;
$$;

COMMIT;
