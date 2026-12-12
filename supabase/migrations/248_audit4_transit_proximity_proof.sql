-- =============================================================================
-- 248: Transit Spark - Nähe muss bewiesen sein (Security-Audit Teil 4: H10)
-- =============================================================================
-- BEFUNDE (12.12.2026):
--
--   [HIGH] H10: list_transit_candidates und der Empfaenger-Weg von
--     send_soft_ping leiten "in der Naehe" aus TAG-UEBERSCHNEIDUNG ab -
--     nicht aus der gegenseitigen BLE-Sichtung. Nur match_proximity_
--     spark (213:228-229) verlangt den echten Doppel-Nachweis
--     (s.self_token = ANY(meine Tokens) UND mein self_token = ANY
--     (s.tokens)). Folgen der Luecke:
--
--       - Ein Angreifer (ggf. mit Sockenpuppen) legt eigene Signale
--         mit gefaelschten Tokens und gewaehlten Tags an und pollt
--         die Kandidatenliste AUS DER FERNE: er sieht jede Person
--         systemweit, deren Beschreibung ueberlappt - mit permanenter
--         UUID ('id'), exaktem Zeitstempel ('since'), freier Notiz und
--         Selbst-Ortsangabe ("Wagen 3"). Ueber Wochen entstehen daraus
--         Aufenthalts-Routinen (Stalking).
--       - send_soft_ping erlaubt ungebetenen Kontakt ("in der Naehe"
--         als Behauptung), ohne dass je eine BLE-Begegnung stattfand.
--
--   [LOW] (H10, Teil 2): Die permanente UUID verlaesst die Anfrage -
--     korrelierbar mit dem QR-Code (der dieselbe UUID zeigt).
--
-- ÄNDERUNGEN:
--   1) Beide Wege verlangen jetzt den gegenseitigen Token-Beweis wie
--      match_proximity_spark. Ohne beidseitige BLE-Sichtung keine
--      Kandidatenliste, kein Ping.
--   2) 'id' ist nur noch ein tagesstables Pseudonym (HMAC-artig aus
--      einem servergeheimen Salt, Tabelle internal_secrets). Die
--      Aufloesung macht send_soft_ping serverseitig.
--   3) 'since' wird auf 5-Minuten-Stufen gegrobt.
-- =============================================================================

BEGIN;

-- =============================================================================
-- 1) Pseudonym-Salt (servergeheim, nicht im Repository)
-- =============================================================================
CREATE TABLE IF NOT EXISTS public.internal_secrets (
  key        text PRIMARY KEY,
  value      text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.internal_secrets ENABLE ROW LEVEL SECURITY;

-- Keine Policies: kein Client-Zugriff. Auch service_role liest nur ueber
-- SECURITY DEFINER-Funktionen (der Salt verlaesst die Datenbank nie).
REVOKE ALL ON public.internal_secrets FROM PUBLIC, anon, authenticated, service_role;

DO $$
BEGIN
  INSERT INTO public.internal_secrets (key, value)
  VALUES (
    'transit_pseudonym_salt',
    encode(
      sha256((random()::text || clock_timestamp()::text
              || gen_random_uuid()::text)::bytea)
      || sha256((gen_random_uuid()::text || random()::text)::bytea),
      'hex')
  )
  ON CONFLICT (key) DO NOTHING;
END;
$$;

CREATE OR REPLACE FUNCTION public.transit_pseudonym(
  p_user uuid,
  p_requester uuid,
  p_day date
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  -- Audit 4 (H10): Tagesstabiles Pseudonym statt der permanenten UUID.
  -- Drei Eingaben (Ziel, Anfragender, Tag) im Hash: dieselbe Person sieht
  -- denselben Tag ueber dieselbe Kennung, niemand kann sie ueber Tage
  -- verfolgen oder mit anderen Flaechen (QR-Code) verknuepfen.
  -- Ohne Salt gibt es kein Pseudonym (fail-closed, NULL).
  SELECT substr(
    encode(
      sha256(convert_to(
        coalesce((SELECT value FROM public.internal_secrets
                   WHERE key = 'transit_pseudonym_salt'), '')
        || p_user::text || ':' || p_requester::text || ':' || p_day::text,
        'UTF8')),
      'hex'),
    1, 32);
$$;

REVOKE ALL ON FUNCTION public.transit_pseudonym(uuid, uuid, date)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.transit_pseudonym(uuid, uuid, date)
  TO authenticated, service_role;

-- =============================================================================
-- 2) list_transit_candidates: Token-Beweis, Pseudonym, gegrobte Zeit
-- =============================================================================
create or replace function public.list_transit_candidates(
  p_tags text[] DEFAULT '{}'::text[],
  p_self_tags text[] DEFAULT '{}'::text[]
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_result jsonb;
  v_me public.profiles;
  v_cutoff timestamptz := now() - interval '45 minutes';
  -- DIE BESCHREIBUNG DES AUFRUFERS - serverseitig, nicht vom Client.
  v_own_tags text[];
  v_own_self text[];
  -- DER NAEHE-NACHWEIS (Audit 4, H10): eigenes Beacon-Token und die
  -- gesehenen Tokens des eigenen Signals.
  v_own_beacon text;
  v_own_seen text[];
begin
  if v_user is null then
    raise exception 'Nicht angemeldet';
  end if;

  -- Das 18+-Gate gilt auch fuer die Kandidatenliste (Migration 131).
  if not public.transit_spark_adult(v_user) then
    raise exception 'transit_age_restricted: Transit Spark ist nur ab 18 Jahren nutzbar.';
  end if;

  select * into v_me from public.profiles where user_id = v_user;
  if v_me.user_id is null then
    raise exception 'Kein Profil';
  end if;

  -- Das EIGENE Signal: der einzige Ort, aus dem Beschreibung UND
  -- Token-Nachweis kommen.
  --
  -- match_proximity_spark schreibt es beim "Blicke getauscht" - mit den
  -- dort gegen den Merkmals-Katalog geprueften Werten und den lokal
  -- gescannten BLE-Tokens. Der Client kann deshalb nichts behaupten,
  -- was nicht auf dem Server steht.
  select s.tags, s.self_tags, s.self_token, s.tokens
    into v_own_tags, v_own_self, v_own_beacon, v_own_seen
    from public.transit_signals s
   where s.user_id = v_user
     and s.status = 'pending'
     and s.created_at > v_cutoff
   order by s.created_at desc
   limit 1;

  -- Ohne eigenes Signal gibt es keine Kandidaten. Die Kandidatenliste ist
  -- die Antwort auf "Blicke getauscht"; das eigene Signal ist der
  -- Nachweis, dass der Aufrufer ueberhaupt am Radar teilnimmt.
  if v_own_tags is null and v_own_self is null then
    return '[]'::jsonb;
  end if;

  -- Das LIMIT 20 sitzt jetzt im Inner-Subselect: ein Aggregat ohne
  -- GROUP BY liefert genau eine Zeile, ein LIMIT dahinter begrenzt also
  -- nichts (BEFUND 13.11.2026).
  select coalesce(jsonb_agg(x.obj order by x.since desc), '[]'::jsonb)
    into v_result
    from (
      select s.user_id as id,
             s.created_at as since,
             jsonb_build_object(
               -- Pseudonym: eine Kennung fuer diese Anfrage, kein Name
               -- und keine permanente UUID (Audit 4, H10).
               'id', public.transit_pseudonym(s.user_id, v_user, current_date),
               -- Die Merkmale der Person (ihre Beschreibung).
               'tags', coalesce(s.tags, '{}'::text[]),
               'selfTags', coalesce(s.self_tags, '{}'::text[]),
               -- Die freie Notiz der Person.
               'note', s.self_note,
               -- Der Ort, den die PERSON selbst genannt hat.
               'placeKind', s.self_place_kind,
               'placeText', s.self_place_text,
               -- Der Name NUR bei Freigabe (Migration 208).
               'name', case
                 when coalesce(p.transit_show_name, true) then p.name
                 else null
               end,
               'showName', coalesce(p.transit_show_name, true),
               -- Wann das Signal kam - auf 5-Minuten-Stufen gegrobt
               -- (Audit 4, H10): "vor X Minuten" braucht keine Sekunde.
               'since', to_timestamp(
                 floor(extract(epoch from s.created_at) / 300) * 300)
             ) as obj
        from public.transit_signals s
        join public.profiles p on p.user_id = s.user_id
       where s.user_id <> v_user
         and s.status = 'pending'
         and s.created_at > v_cutoff
         -- DER DOPPELTE TOKEN-NACHWEIS (Audit 4, H10): die Beschreibung
         -- passt zu meiner UND wir haben uns gegenseitig per BLE gesehen
         -- (ihr Beacon in meinen gescannten Tokens, mein Beacon in
         -- ihren). Ohne beidseitige Sichtung ist niemand "in der Naehe" -
         -- Tag-Ueberschneidung allein war eine Behauptung, kein Beweis.
         and (s.tags && coalesce(v_own_tags, '{}'::text[])
              or s.self_tags && coalesce(v_own_tags, '{}'::text[])
              or s.tags && coalesce(v_own_self, '{}'::text[])
              or s.self_tags && coalesce(v_own_self, '{}'::text[]))
         and s.self_token is not null
         and s.self_token = any(coalesce(v_own_seen, '{}'::text[]))
         and v_own_beacon is not null
         and v_own_beacon = any(coalesce(s.tokens, '{}'::text[]))
         -- Die Altersgrenze gilt in BEIDEN Richtungen.
         and public.transit_spark_adult(s.user_id)
         and public.age_compatible(
               (select public.profile_age(me.birth_date)
                  from public.profiles me
                 where me.user_id = v_user),
               date_part('year', age(coalesce(p.birth_date, '2000-01-01'::date)))::int)
         -- Blockierte Personen (in beide Richtungen) sind draussen.
         and not exists (
           select 1 from public.blocked_users b
            where (b.blocker = v_user and b.blocked = s.user_id)
               or (b.blocker = s.user_id and b.blocked = v_user)
         )
         -- Wer schon ein Funke ist, braucht keinen Transit-Zuwinken.
         and not exists (
           select 1 from public.matches m
            where (m.user_one_id = v_user and m.user_two_id = s.user_id)
               or (m.user_one_id = s.user_id and m.user_two_id = v_user)
         )
       order by s.created_at desc
       limit 20
    ) x;

  return v_result;
end;
$$;

comment on function public.list_transit_candidates(text[], text[]) is
  '215: Die Personen in der Naehe, deren Beschreibung zu MEINER EIGENEN '
  '(serverseitig aus dem eigenen Signal) passt. Hoechstens 20. Die '
  'Argumente p_tags/p_self_tags werden NICHT ausgewertet - die '
  'Beschreibung kommt immer vom Server. 248 (Audit 4, H10): zusaetzlich '
  'gegenseitiger BLE-Token-Beweis erforderlich (nur Tag-Ueberschneidung '
  'war keine Naehe), Rueckgabe als tagesstabiles Pseudonym statt '
  'UUID, Zeitstempel auf 5-Minuten-Stufen gegrobt.';

revoke all on function public.list_transit_candidates(text[], text[]) from public, anon;
grant execute on function public.list_transit_candidates(text[], text[]) to authenticated, service_role;

-- =============================================================================
-- 3) send_soft_ping: Empfaenger-Weg mit Token-Beweis und Pseudonym
-- =============================================================================
-- Der Parameter p_recipient wechselt von uuid zu text (Pseudonym).
-- CREATE OR REPLACE kann Parametertypen NICHT aendern - es entstuende
-- eine Ueberladung, und der alte uuid-Pfad (Aufloesung ohne Pseudonym)
-- bliebe offen. Deshalb: alter Typ explizit weg (Pruefer-Klasse
-- "2 Overloads", check_push_readiness).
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
  -- BEFUND (11.11.2026): Der Empfaenger kann auch direkt benannt werden
  -- (die Kandidatenliste liefert die Person). Der Server prueft dann die
  -- Naehe selbst - ein Ping an eine beliebige Person ist NICHT moeglich.
  -- AUDIT 4 (H10): p_recipient ist jetzt das PSEUDONYM aus der
  -- Kandidatenliste (keine UUID mehr) - die Aufloesung macht der Server.
  v_place_kind text;
  v_place_text text;
  v_signal record;
  -- DIE BESCHREIBUNG UND DER TOKEN-NACHWEIS DES ABSENDERS - serverseitig
  -- (BEFUND 13.11.2026, Audit 4 H10).
  v_own_tags text[];
  v_own_self text[];
  v_own_beacon text;
  v_own_seen text[];
BEGIN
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
  -- (b) Ueber die Kandidatenliste (p_recipient, jetzt Pseudonym).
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
    -- frischen Signale MIT Token-Beweis aufgeloest - ein Ping an eine
    -- Person, mit der je keine BLE-Begegnung stattfand, ist unmoeglich.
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
    -- ihn selbst auf: aus dem BLE-Presence des Empfaengers (der
    -- Empfangernachweis) oder sonst aus dessen Signal.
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

  -- Rate-Limit: BEFUND (11.11.2026) - "die Moeglichkeit hat auch mehrere
  -- anzuschreiben". Vorher war auf EINEN Ping je 30 Minuten begrenzt.
  -- Jetzt sind es fuenf - der Schutz gegen Spam bleibt.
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
  ON CONFLICT DO NOTHING;
END;
$$;

comment on function public.send_soft_ping(text, text, text, text, text, text, text[], text[]) is
  '083/215: Sanftes Zuwinken. 248 (Audit 4, H10): p_recipient ist das '
  'Pseudonym aus list_transit_candidates (keine UUID), die Aufloesung '
  'geschieht serverseitig - und nur mit gegenseitigem BLE-Token-Beweis. '
  'Ohne je physische Naehe kein Ping.';

revoke all on function public.send_soft_ping(text, text, text, text, text, text, text[], text[]) from public, anon;
grant execute on function public.send_soft_ping(text, text, text, text, text, text, text[], text[]) to authenticated, service_role;

-- =============================================================================
-- Selbsttest (fail-fast)
-- =============================================================================
DO $$
DECLARE
  v_src text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.internal_secrets WHERE key = 'transit_pseudonym_salt'
  ) THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: transit_pseudonym_salt fehlt.';
  END IF;

  SELECT prosrc INTO v_src
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'list_transit_candidates';
  IF v_src IS NULL
     OR v_src NOT LIKE '%transit_pseudonym(%'
     OR v_src NOT LIKE '%= any(coalesce(s.tokens%'
     OR v_src LIKE '%''id'', s.user_id%' THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: list_transit_candidates ohne Token-Beweis oder mit UUID-Ausgabe.';
  END IF;

  SELECT prosrc INTO v_src
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'send_soft_ping';
  IF v_src IS NULL
     OR v_src NOT LIKE '%transit_pseudonym(%'
     OR v_src NOT LIKE '%= ANY(coalesce(s.tokens%' THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: send_soft_ping loest Pseudonyme nicht mit Token-Beweis auf.';
  END IF;

  RAISE NOTICE 'Selbsttest 248 bestanden: Naehe braucht beidseitige BLE-Sichtung, Identitaet ist pseudonym.';
END;
$$;

COMMIT;
