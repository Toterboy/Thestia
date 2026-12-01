-- =============================================================================
-- 229_usage_time_raise_korrektur.sql
-- =============================================================================
-- Sicherheitspruefung vom 01.12.2026, Nachtrag zu 176 und 227.
--
-- DAS PROBLEM: `RAISE EXCEPTION 'm' USING ... MESSAGE = 'm2'` ist in
-- PostgreSQL unzulaessig - die Positional-Meldung und die
-- MESSAGE-Option schliessen sich aus; das Statement wirft "RAISE
-- option already specified: MESSAGE".
--
-- WO: in der Dating-Hour-Bremse seit Migration 176 (und dadurch in
-- Migration 227, die das Muster uebernommen hat). Die Bremse BLOCKT
-- auch so - der fehlerhafte RAISE selbst bricht den Aufruf ab -, aber
-- App und Logs sehen einen internen Fehler statt 'usage_time_exceeded',
-- und der ERRCODE 'check_violation' kommt nie an.
--
-- DIE KORREKTUR: eine einzige Positional-Meldung, die den Schluessel
-- UND den Klartext traegt, plus ERRCODE. Uebernommen werden die
-- JEWEILS LETZTEN Definitionen aus dem Repo (angewandte Dateien
-- werden nie umgeschrieben):
--
--   * match_proximity_spark aus 227_usage_time_transit_likes_relay.sql
--   * send_soft_ping aus 227_usage_time_transit_likes_relay.sql
--   * transit_presence_heartbeat aus 227_usage_time_transit_likes_relay.sql
--   * accept_soft_ping aus 227_usage_time_transit_likes_relay.sql
--   * create_match_if_mutual aus 227_usage_time_transit_likes_relay.sql
--   * relay_store aus 227_usage_time_transit_likes_relay.sql
--   * join_dating_hour aus 176_email_timezone_usage_time.sql
--
-- BEWUSST UNVERAENDERT (kein Nutzungszeit-Gate, siehe 227):
-- transit_presence_leave, block_user, unblock_user, relay_fetch.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.match_proximity_spark(p_tokens text[], p_tags text[] DEFAULT '{}'::text[], p_mode text DEFAULT 'transit'::text, p_self_tags text[] DEFAULT '{}'::text[], p_self_note text DEFAULT NULL::text, p_self_token text DEFAULT NULL::text, p_place_kind text DEFAULT NULL::text, p_place_text text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_me public.profiles;
  v_clean text[];
  v_tags text[];
  v_self text[];
  v_note text;
  v_self_token text;
  v_cutoff timestamptz := now() - interval '45 minutes';
  v_other record;
  -- BEFUND (09.11.2026): True, wenn mit der gefundenen Person
  -- BEREITS ein Funke bestand. Wird VOR dem Match-INSERT geprueft.
  v_already_spark boolean;
  -- BEFUND (11.11.2026): Der ungefaehre Ort, den der Nutzer SELBST nennt
  -- ("Zug, Wagen 3"). Frei eingegeben - das ist kein Standort.
  v_place_kind text;
  v_place_text text;
  v_allowed text[];
BEGIN
  -- Serverseitige Nutzungszeit (Sicherheitspruefung 01.12.2026, S5;
  -- Muster wie Migration 176). KORREKTUR in Migration 229: die
  -- MESSAGE-Option der alten Fassung schloss sich mit der
  -- Positional-Meldung aus - PostgreSQL warf "RAISE option already
  -- specified: MESSAGE", und die Bremse meldete einen internen
  -- Fehler statt 'usage_time_exceeded'.
  IF auth.uid() IS NOT NULL
     AND NOT public.guardian_usage_time_allows(auth.uid()) THEN
    RAISE EXCEPTION 'usage_time_exceeded: Die erlaubte Nutzungszeit ist gerade nicht aktiv.'
      USING ERRCODE = 'check_violation';
  END IF;

  -- Serverseitige Nutzungszeit ausserhalb der Dating Hour
  -- (Sicherheitspruefung 01.12.2026, S5; Muster wie Migration 176).
  -- OHNE diese Bremse liefen Transit-Spark, Likes und Relay auch dann
  -- weiter, wenn das elterliche Zeitfenster gerade zu ist - sichtbar
  -- nur fuer jemanden mit gepatchtem Client.
  -- NULL-uid heisst: serverseitiger Aufrufr (Cron/Edge) - die
  -- Personengrenze trifft nur einen ANGEMELDETE(n) Client, und der
  -- hat immer eine uid (auch ein gepatchter).
  IF auth.uid() IS NOT NULL
     AND NOT public.guardian_usage_time_allows(auth.uid()) THEN
    RAISE EXCEPTION 'usage_time_exceeded: Die erlaubte Nutzungszeit ist gerade nicht aktiv.'
      USING ERRCODE = 'check_violation';
  END IF;

  v_allowed := ARRAY(
    SELECT DISTINCT u.t FROM (
      SELECT c.slug AS t FROM public.transit_tag_catalog c
      UNION
      SELECT c.slug || ':' || col AS t FROM public.transit_tag_catalog c
      CROSS JOIN LATERAL unnest(c.allowed_colors) AS col
      -- DIE DRITTE ART (Migration 187): "slug:wert" aus der Werteliste.
      -- Beispiel: "hair_style:lockig".
      UNION
      SELECT c.slug || ':' || val AS t FROM public.transit_tag_catalog c
      CROSS JOIN LATERAL unnest(c.allowed_values) AS val
    ) u WHERE u.t IS NOT NULL
  );
  v_allowed := coalesce(v_allowed, '{}'::text[]);

  IF v_uid IS NULL THEN RAISE EXCEPTION 'Nicht eingeloggt'; END IF;
  SELECT * INTO v_me FROM public.profiles WHERE user_id = v_uid;
  IF v_me.user_id IS NULL THEN RAISE EXCEPTION 'Kein Profil'; END IF;
  IF NOT public.transit_spark_adult(v_uid) THEN
    RAISE EXCEPTION 'transit_age_restricted: Transit Spark ist nur ab 18 Jahren nutzbar.';
  END IF;

  IF p_self_token IS NULL OR btrim(p_self_token) = '' THEN
    RAISE EXCEPTION 'transit_own_token_missing: Bitte die App aktualisieren - der Radar muss zuerst ein Signal senden.';
  END IF;
  v_self_token := lower(btrim(p_self_token));
  IF v_self_token !~ '^[0-9a-f]{20}$' THEN
    RAISE EXCEPTION 'transit_own_token_invalid: Das eigene Signal ist noch nicht bereit.';
  END IF;

  SELECT array_agg(DISTINCT t) INTO v_clean FROM (
    SELECT left(substring(t from '[0-9a-fA-F-]{8,64}'), 64) AS t
    FROM unnest(COALESCE(p_tokens, '{}'::text[])) AS t
  ) sub WHERE t IS NOT NULL AND length(t) >= 8;
  IF v_clean IS NULL OR array_length(v_clean, 1) IS NULL THEN
    RAISE EXCEPTION 'Keine gueltigen Tokens';
  END IF;
  v_clean := (SELECT array_agg(x) FROM
    (SELECT t AS x FROM unnest(v_clean) t LIMIT 100) c);

  SELECT array_agg(DISTINCT t) INTO v_tags
    FROM unnest(COALESCE(p_tags, '{}'::text[])) AS t WHERE t = ANY (v_allowed);
  IF v_tags IS NULL OR array_length(v_tags, 1) IS NULL
     OR array_length(v_tags, 1) < 2 OR array_length(v_tags, 1) > 8 THEN
    RAISE EXCEPTION 'Bitte 2-8 Merkmale waehlen';
  END IF;

  -- Je Kategorie nur ein Wert - auch bei den Merkmalen mit Werteliste
  -- ("Haarlaenge: lang" UND "Frisur: lockig" sind verschiedene
  -- Kategorien und duerfen beide gewaehlt werden, "Haarlaenge: lang"
  -- und "Haarlaenge: kurz" aber natuerlich nicht).
  IF EXISTS (
       SELECT 1
         FROM unnest(v_tags) AS t
         JOIN public.transit_tag_catalog c
           ON c.slug = split_part(t, ':', 1)
        GROUP BY c.category
       HAVING count(*) > 1
     ) THEN
    RAISE EXCEPTION 'Je Kategorie nur ein Merkmal waehlen';
  END IF;

  SELECT array_agg(DISTINCT t) INTO v_self
    FROM unnest(COALESCE(p_self_tags, '{}'::text[])) AS t WHERE t = ANY (v_allowed);
  IF array_length(coalesce(v_self, '{}'::text[]), 1) > 8 THEN
    RAISE EXCEPTION 'Bitte maximal 8 Merkmale zu dir selbst waehlen';
  END IF;

  IF EXISTS (
       SELECT 1
         FROM unnest(coalesce(v_self, '{}'::text[])) AS t
         JOIN public.transit_tag_catalog c
           ON c.slug = split_part(t, ':', 1)
        GROUP BY c.category
       HAVING count(*) > 1
     ) THEN
    RAISE EXCEPTION 'Je Kategorie nur ein Merkmal waehlen';
  END IF;
  v_self := coalesce(v_self, '{}'::text[]);

  v_note := nullif(trim(regexp_replace(coalesce(p_self_note, ''), '[\r\n\t]+', ' ', 'g')), '');
  IF v_note IS NOT NULL AND length(v_note) > 140 THEN
    v_note := left(v_note, 140);
  END IF;

  -- BEFUND (11.11.2026): Der ungefaehre Ort. Die Art ist eine kurze
  -- Kennung ("zug", "messe", ...), der Text frei (max. 60 Zeichen).
  -- KEIN Standort - der Nutzer nennt selbst, was er nennen will.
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

  IF EXISTS (SELECT 1 FROM public.transit_signals
              WHERE user_id = v_uid AND created_at > now() - interval '2 minutes') THEN
    RAISE EXCEPTION 'Kurz durchatmen: Bitte kurz warten.';
  END IF;

  FOR v_other IN
    SELECT s.id, s.user_id, s.tokens, s.tags, s.self_tags, s.self_note, s.created_at
      FROM public.transit_signals s
      JOIN public.profiles p ON p.user_id = s.user_id
     WHERE s.user_id <> v_uid
       AND s.status = 'pending'
       AND s.created_at > v_cutoff
       AND s.self_token = ANY (v_clean)
       AND v_self_token = ANY (s.tokens)
       AND (s.self_tags && v_tags OR v_self && s.tags OR s.tags && v_tags)
       AND public.transit_spark_adult(s.user_id)
       AND public.age_compatible(
             (SELECT public.profile_age(me.birth_date) FROM public.profiles me
               WHERE me.user_id = v_uid),
             date_part('year', age(coalesce(p.birth_date, '2000-01-01'::date)))::int)
       AND NOT EXISTS (
             SELECT 1 FROM public.blocked_users b
              WHERE (b.blocker = v_uid AND b.blocked = s.user_id)
                 OR (b.blocker = s.user_id AND b.blocked = v_uid))
      -- Eindeutige Reihenfolge (BEFUND 09.11.2026): Bei zwei Personen
      -- mit GLEICHEN Eigenschaften entschied sonst die Zeilenreihenfolge
      -- des Plans. Mit s.id als zweitem Schluessel ist die Auswahl
      -- deterministisch - und immer dieselbe Person.
      ORDER BY s.created_at DESC, s.id
      LIMIT 1
      -- DIE SPERRE (BEFUND 09.11.2026): Ohne sie konnten zwei
      -- gleichzeitige Aufrufe DIESELBE Person beanspruchen - sie
      -- bekam dann zwei Funken. SKIP LOCKED ueberspringt gesperrte
      -- Zeilen: der zweite Aufruf nimmt den naechsten Kandidaten.
      FOR UPDATE OF s SKIP LOCKED
  LOOP
    -- DIE BEANSPRUCHUNG (BEFUND 09.11.2026): Sie ist BEDINGT - nur wer
    -- zuerst war, bekommt die Person. Wer zu spaet kommt, greift ins
    -- Leere (die Zeile ist dann nicht mehr 'pending') und der Treffer
    -- wird verworfen - statt einen zweiten Funken zu erzeugen.
    UPDATE public.transit_signals
       SET status = 'matched', matched_with = v_other.user_id
     WHERE id = v_other.id
       AND status = 'pending';

    -- BEFUND (09.11.2026): Gab es mit dieser Person SCHON einen
    -- Funke? Das wird VOR dem Match-INSERT festgehalten - der
    -- Nutzer soll erfahren, dass es dieselbe Person ist.
    SELECT EXISTS (
      SELECT 1 FROM public.matches m
       WHERE (m.user_one_id = least(v_uid, v_other.user_id)
              AND m.user_two_id = greatest(v_uid, v_other.user_id))
          OR (m.user_one_id = greatest(v_uid, v_other.user_id)
              AND m.user_two_id = least(v_uid, v_other.user_id))
    ) INTO v_already_spark;
    INSERT INTO public.transit_signals
      (user_id, tokens, tags, self_tags, self_note, mode, status, matched_with, created_at, self_token, self_place_kind, self_place_text)
    VALUES (v_uid, v_clean, v_tags, v_self, v_note,
            CASE WHEN p_mode IN ('transit', 'convention') THEN p_mode ELSE 'transit' END,
            'matched', v_other.user_id, now(), v_self_token, v_place_kind, v_place_text);
    INSERT INTO public.likes (user_id, liked_user_id, source)
    VALUES (v_uid, v_other.user_id, 'transit'), (v_other.user_id, v_uid, 'transit') ON CONFLICT DO NOTHING;
    -- DER MATCH (BEFUND 07.11.2026: "Der Funke entsteht, aber es ist
    -- nichts sichtbar."): Ein Match entsteht ausschliesslich durch einen
    -- INSERT in public.matches - den macht nur create_match_if_mutual.
    -- Diese Funktionen legen aber nur LIKES an; die App liest ihre
    -- Chatliste aus public.matches. Ohne diese Zeile bleibt der Funke
    -- fuer beide unsichtbar.
    --
    -- Dieselben Regeln wie create_match_if_mutual: ON CONFLICT DO NOTHING
    -- (es bleibt EIN Match je Paar), und die Reihenfolge ist dieselbe
    -- (least/greatest), damit der Unique-Index greift.
    INSERT INTO public.matches (user_one_id, user_two_id)
    VALUES (least(v_uid, v_other.user_id), greatest(v_uid, v_other.user_id))
    ON CONFLICT (user_one_id, user_two_id) DO NOTHING;

    -- BEFUND (07.11.2026, Betreiber): "Der Funke entsteht, aber es ist
    -- nichts sichtbar." Bis hierher war der Fund nur auf der SENDER-
    -- seite sichtbar: der Absender bekam 'matched: true' und einen
    -- Dialog, die GEGENSEITE bekam nichts - kein Soft-Ping, keine
    -- Meldung. Der Match lag zwar in der Datenbank (die Likes), aber
    -- ohne Realtime (die Publication ist leer) blieb die Chatliste der
    -- Gegenseite alt, bis sie neu geoeffnet wurde.
    --
    -- Deshalb legt die Paarung jetzt fuer die Gegenseite einen
    -- Soft-Ping an - so, wie es bei einem ausdruecklichen "Zuzwinken"
    -- passiert. Der Eingang des Transit-Radars pollt alle 15 Sekunden:
    -- der Funke ist damit binnen Sekunden sichtbar, und "annehmen"
    -- erzeugt die Likes idempotent (ON CONFLICT DO NOTHING).
    --
    -- Der eigene Token dient als Encounter-Token: der Unique-Index
    -- uq_soft_ping_once_per_token (sender, encounter_token) sorgt dafuer,
    -- dass es pro Radar-Signal hoechstens einen Ping gibt.
    INSERT INTO public.transit_soft_pings
    (sender, recipient, encounter_token, message_key, custom_line, expires_at)
    VALUES
    (v_uid, v_other.user_id, v_self_token, 'wave', v_note,
     now() + interval '48 hours')
    ON CONFLICT (sender, encounter_token) DO NOTHING;
    RETURN jsonb_build_object('matched', true, 'partner', v_other.user_id,
    'partnerNote', v_other.self_note,
    -- BEFUND (09.11.2026): Gab es den Funke schon? Dann ist es kein
    -- NEUER Funke - der Client weist darauf hin.
    'alreadySpark', coalesce(v_already_spark, false),
    'match_id', (SELECT id FROM public.matches
       WHERE user_one_id = least(v_uid, v_other.user_id)
         AND user_two_id = greatest(v_uid, v_other.user_id)));
  END LOOP;

  DELETE FROM public.transit_signals WHERE user_id = v_uid AND status = 'pending';
  INSERT INTO public.transit_signals
    (user_id, tokens, tags, self_tags, self_note, mode, status, self_token, self_place_kind, self_place_text)
  VALUES (v_uid, v_clean, v_tags, v_self, v_note,
            CASE WHEN p_mode IN ('transit', 'convention') THEN p_mode ELSE 'transit' END,
            'pending', v_self_token, v_place_kind, v_place_text);
  RETURN jsonb_build_object('matched', false);
END;
$$;
CREATE OR REPLACE FUNCTION public.send_soft_ping(p_token text, p_message_key text, p_custom_line text, p_recipient uuid DEFAULT NULL, p_place_kind text DEFAULT NULL, p_place_text text DEFAULT NULL, p_tags text[] DEFAULT '{}'::text[], p_self_tags text[] DEFAULT '{}'::text[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $$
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
  v_place_kind text;
  v_place_text text;
  v_signal record;
BEGIN
  -- Serverseitige Nutzungszeit (Sicherheitspruefung 01.12.2026, S5;
  -- Muster wie Migration 176). KORREKTUR in Migration 229: die
  -- MESSAGE-Option der alten Fassung schloss sich mit der
  -- Positional-Meldung aus - PostgreSQL warf "RAISE option already
  -- specified: MESSAGE", und die Bremse meldete einen internen
  -- Fehler statt 'usage_time_exceeded'.
  IF auth.uid() IS NOT NULL
     AND NOT public.guardian_usage_time_allows(auth.uid()) THEN
    RAISE EXCEPTION 'usage_time_exceeded: Die erlaubte Nutzungszeit ist gerade nicht aktiv.'
      USING ERRCODE = 'check_violation';
  END IF;

  -- Serverseitige Nutzungszeit ausserhalb der Dating Hour
  -- (Sicherheitspruefung 01.12.2026, S5; Muster wie Migration 176).
  -- OHNE diese Bremse liefen Transit-Spark, Likes und Relay auch dann
  -- weiter, wenn das elterliche Zeitfenster gerade zu ist - sichtbar
  -- nur fuer jemanden mit gepatchtem Client.
  -- NULL-uid heisst: serverseitiger Aufrufr (Cron/Edge) - die
  -- Personengrenze trifft nur einen ANGEMELDETE(n) Client, und der
  -- hat immer eine uid (auch ein gepatchter).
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
  IF length(v_clean_token) < 8 THEN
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
  -- (b) Ueber die Kandidatenliste (p_recipient). DANN prueft der Server
  --     die Naehe selbst: der Empfaenger muss ein frisches Signal mit
  --     passender Beschreibung haben. Ohne diese Pruefung waere ein Ping
  --     an JEDE Person im System moeglich - das waere eine Rechte-
  --     ausweitung (und Spam).
  IF p_recipient IS NOT NULL THEN
    SELECT p.* INTO v_recipient
      FROM public.profiles p
     WHERE p.user_id = p_recipient
       AND p.user_id <> v_uid
       AND public.transit_spark_adult(p.user_id)
       AND public.age_compatible(
             (SELECT public.profile_age(me.birth_date)
                FROM public.profiles me
               WHERE me.user_id = v_uid),
             date_part('year', age(coalesce(p.birth_date, '2000-01-01'::date)))::int);

    IF v_recipient.user_id IS NULL THEN
      RAISE EXCEPTION 'Person nicht erreichbar.';
    END IF;

    -- DIE NAEHE-PRUEFUNG: ein frisches Signal (45 min) mit einer
    -- passenden Beschreibung. Ohne sie kein Ping.
    SELECT s.id, s.user_id INTO v_signal
      FROM public.transit_signals s
     WHERE s.user_id = p_recipient
       AND s.status = 'pending'
       AND s.created_at > now() - interval '45 minutes'
       AND (s.tags && coalesce(p_tags, '{}'::text[])
            OR s.self_tags && coalesce(p_self_tags, '{}'::text[]))
     ORDER BY s.created_at DESC
     LIMIT 1;

    IF v_signal.user_id IS NULL THEN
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

  -- Rate-Limit: max. 1 ausgehender Ping pro 30 Minuten.
  -- BEFUND (11.11.2026): "die Moeglichkeit hat auch mehrere
  -- anzuschreiben". Vorher war auf EINEN Ping je 30 Minuten begrenzt.
  -- Jetzt sind es fuenf - der Schutz gegen Spam bleibt.
  IF (SELECT count(*) FROM public.transit_soft_pings
       WHERE sender = v_uid AND created_at > now() - interval '30 minutes') >= 5 THEN
    RAISE EXCEPTION 'Kurz durchatmen: Bitte spaeter erneut.';
  END IF;

  -- Ein Ping pro Encounter-Token (Unique-Index); Zeitfenster 48 h.
  INSERT INTO public.transit_soft_pings
    (sender, recipient, encounter_token, message_key, custom_line, expires_at,
     place_kind, place_text)
  VALUES
    (v_uid, v_recipient.user_id, v_clean_token, p_message_key, v_clean_line,
     now() + interval '48 hours',
     v_place_kind, v_place_text)
  ON CONFLICT (sender, encounter_token) DO NOTHING;
END;
$$;
CREATE OR REPLACE FUNCTION public.transit_presence_heartbeat(p_token text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_clean text;
BEGIN
  -- Serverseitige Nutzungszeit (Sicherheitspruefung 01.12.2026, S5;
  -- Muster wie Migration 176). KORREKTUR in Migration 229: die
  -- MESSAGE-Option der alten Fassung schloss sich mit der
  -- Positional-Meldung aus - PostgreSQL warf "RAISE option already
  -- specified: MESSAGE", und die Bremse meldete einen internen
  -- Fehler statt 'usage_time_exceeded'.
  IF auth.uid() IS NOT NULL
     AND NOT public.guardian_usage_time_allows(auth.uid()) THEN
    RAISE EXCEPTION 'usage_time_exceeded: Die erlaubte Nutzungszeit ist gerade nicht aktiv.'
      USING ERRCODE = 'check_violation';
  END IF;

  -- Serverseitige Nutzungszeit ausserhalb der Dating Hour
  -- (Sicherheitspruefung 01.12.2026, S5; Muster wie Migration 176).
  -- OHNE diese Bremse liefen Transit-Spark, Likes und Relay auch dann
  -- weiter, wenn das elterliche Zeitfenster gerade zu ist - sichtbar
  -- nur fuer jemanden mit gepatchtem Client.
  -- NULL-uid heisst: serverseitiger Aufrufr (Cron/Edge) - die
  -- Personengrenze trifft nur einen ANGEMELDETE(n) Client, und der
  -- hat immer eine uid (auch ein gepatchter).
  IF auth.uid() IS NOT NULL
     AND NOT public.guardian_usage_time_allows(auth.uid()) THEN
    RAISE EXCEPTION 'usage_time_exceeded: Die erlaubte Nutzungszeit ist gerade nicht aktiv.'
      USING ERRCODE = 'check_violation';
  END IF;

  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Nicht eingeloggt';
  END IF;
  -- Minderjaehrige / Profil ohne Geburtsdatum: kein Radar.
  IF NOT public.transit_spark_adult(v_uid) THEN
    RAISE EXCEPTION 'transit_age_restricted: Transit Spark ist nur ab 18 Jahren nutzbar.';
  END IF;
  v_clean := left(substring(COALESCE(p_token, '') from '[0-9a-fA-F-]{8,64}'), 64);
  IF length(v_clean) < 8 THEN
    RAISE EXCEPTION 'Ungueltiges Token';
  END IF;
  DELETE FROM public.transit_presence WHERE user_id = v_uid;
  INSERT INTO public.transit_presence (user_id, token, updated_at)
  VALUES (v_uid, v_clean, now());
END;
$$;
CREATE OR REPLACE FUNCTION public.accept_soft_ping(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_sender uuid;
  v_match_id bigint;
BEGIN
  -- Serverseitige Nutzungszeit (Sicherheitspruefung 01.12.2026, S5;
  -- Muster wie Migration 176). KORREKTUR in Migration 229: die
  -- MESSAGE-Option der alten Fassung schloss sich mit der
  -- Positional-Meldung aus - PostgreSQL warf "RAISE option already
  -- specified: MESSAGE", und die Bremse meldete einen internen
  -- Fehler statt 'usage_time_exceeded'.
  IF auth.uid() IS NOT NULL
     AND NOT public.guardian_usage_time_allows(auth.uid()) THEN
    RAISE EXCEPTION 'usage_time_exceeded: Die erlaubte Nutzungszeit ist gerade nicht aktiv.'
      USING ERRCODE = 'check_violation';
  END IF;

  -- Serverseitige Nutzungszeit ausserhalb der Dating Hour
  -- (Sicherheitspruefung 01.12.2026, S5; Muster wie Migration 176).
  -- OHNE diese Bremse liefen Transit-Spark, Likes und Relay auch dann
  -- weiter, wenn das elterliche Zeitfenster gerade zu ist - sichtbar
  -- nur fuer jemanden mit gepatchtem Client.
  -- NULL-uid heisst: serverseitiger Aufrufr (Cron/Edge) - die
  -- Personengrenze trifft nur einen ANGEMELDETE(n) Client, und der
  -- hat immer eine uid (auch ein gepatchter).
  IF auth.uid() IS NOT NULL
     AND NOT public.guardian_usage_time_allows(auth.uid()) THEN
    RAISE EXCEPTION 'usage_time_exceeded: Die erlaubte Nutzungszeit ist gerade nicht aktiv.'
      USING ERRCODE = 'check_violation';
  END IF;

  SELECT sender INTO v_sender
    FROM public.transit_soft_pings
   WHERE id = p_id
     AND recipient = v_uid
     AND status = 'pending'
     AND expires_at > now();

  IF v_sender IS NULL THEN
    RAISE EXCEPTION 'Ping nicht mehr gueltig';
  END IF;

  -- Blockier-Schutz.
  IF EXISTS (
    SELECT 1 FROM public.blocked_users b
     WHERE (b.blocker = v_uid AND b.blocked = v_sender)
        OR (b.blocker = v_sender AND b.blocked = v_uid)
  ) THEN
    RAISE EXCEPTION 'Nicht moeglich.';
  END IF;

  UPDATE public.transit_soft_pings
     SET status = 'accepted'
   WHERE id = p_id;

  -- Gegenseitige Likes anlegen (neue Beziehung).
  -- Technische Transit-Likes (kein Profil-Like) - siehe
  -- notify_push_trigger: sie erzeugen KEINE "Du hast ein neues Like!".
  INSERT INTO public.likes (user_id, liked_user_id, source)
  VALUES (v_uid, v_sender, 'transit'), (v_sender, v_uid, 'transit')
  ON CONFLICT (user_id, liked_user_id) DO NOTHING;
  -- DER MATCH (BEFUND 07.11.2026: "Der Funke entsteht, aber es ist
  -- nichts sichtbar."): Ein Match entsteht ausschliesslich durch einen
  -- INSERT in public.matches - den macht nur create_match_if_mutual.
  -- Diese Funktionen legen aber nur LIKES an; die App liest ihre
  -- Chatliste aus public.matches. Ohne diese Zeile bleibt der Funke
  -- fuer beide unsichtbar.
  --
  -- Dieselben Regeln wie create_match_if_mutual: ON CONFLICT DO NOTHING
  -- (es bleibt EIN Match je Paar), und die Reihenfolge ist dieselbe
  -- (least/greatest), damit der Unique-Index greift.
  INSERT INTO public.matches (user_one_id, user_two_id)
  VALUES (least(v_uid, v_sender), greatest(v_uid, v_sender))
  ON CONFLICT (user_one_id, user_two_id) DO NOTHING;

  -- BESTEHENDEN gekühlten Funken reaktivieren (Fix: "Funke verschwindet
  -- bei Annahme"). Der Funke kommt sofort wieder in die aktive Liste,
  -- ohne dass eine neue Session nötig ist.
  UPDATE public.matches
     SET status = 'active',
         resparked_at = now()
   WHERE status = 'cooled'
     AND ((user_one_id = v_uid AND user_two_id = v_sender)
       OR (user_one_id = v_sender AND user_two_id = v_uid));

  RETURN jsonb_build_object('matched', true, 'partner', v_sender,
    'match_id', (SELECT id FROM public.matches
       WHERE user_one_id = least(v_uid, v_sender)
         AND user_two_id = greatest(v_uid, v_sender)));
END;
$$;
CREATE OR REPLACE FUNCTION public.create_match_if_mutual(p_liked_user_id uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_existing_like boolean := false;
  v_match_id bigint;
  v_user_one uuid;
  v_user_two uuid;
BEGIN
  -- Serverseitige Nutzungszeit (Sicherheitspruefung 01.12.2026, S5;
  -- Muster wie Migration 176). KORREKTUR in Migration 229: die
  -- MESSAGE-Option der alten Fassung schloss sich mit der
  -- Positional-Meldung aus - PostgreSQL warf "RAISE option already
  -- specified: MESSAGE", und die Bremse meldete einen internen
  -- Fehler statt 'usage_time_exceeded'.
  IF auth.uid() IS NOT NULL
     AND NOT public.guardian_usage_time_allows(auth.uid()) THEN
    RAISE EXCEPTION 'usage_time_exceeded: Die erlaubte Nutzungszeit ist gerade nicht aktiv.'
      USING ERRCODE = 'check_violation';
  END IF;

  -- Serverseitige Nutzungszeit ausserhalb der Dating Hour
  -- (Sicherheitspruefung 01.12.2026, S5; Muster wie Migration 176).
  -- OHNE diese Bremse liefen Transit-Spark, Likes und Relay auch dann
  -- weiter, wenn das elterliche Zeitfenster gerade zu ist - sichtbar
  -- nur fuer jemanden mit gepatchtem Client.
  -- NULL-uid heisst: serverseitiger Aufrufr (Cron/Edge) - die
  -- Personengrenze trifft nur einen ANGEMELDETE(n) Client, und der
  -- hat immer eine uid (auch ein gepatchter).
  IF auth.uid() IS NOT NULL
     AND NOT public.guardian_usage_time_allows(auth.uid()) THEN
    RAISE EXCEPTION 'usage_time_exceeded: Die erlaubte Nutzungszeit ist gerade nicht aktiv.'
      USING ERRCODE = 'check_violation';
  END IF;

  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;

  IF v_user_id = p_liked_user_id THEN
    RAISE EXCEPTION 'self_like_not_allowed';
  END IF;

  IF NOT public.consume_rate_limit(
    'likes_hourly:' || v_user_id::text, 30, 3600) THEN
    RAISE EXCEPTION 'like_rate_limited_hourly';
  END IF;
  IF NOT public.consume_rate_limit(
    'likes_daily:' || v_user_id::text, 100, 86400) THEN
    RAISE EXCEPTION 'like_rate_limited_daily';
  END IF;

  -- Alters-Schutz (Audit K-1).
  PERFORM public.assert_age_compatible(v_user_id, p_liked_user_id);

  IF EXISTS (
    SELECT 1 FROM public.blocked_users b
    WHERE (b.blocker = v_user_id AND b.blocked = p_liked_user_id)
       OR (b.blocker = p_liked_user_id AND b.blocked = v_user_id)
  ) THEN
    RAISE EXCEPTION 'blocked';
  END IF;

  -- Der Match entsteht VOR dem eigenen Like (BEFUND 08.11.2026: keine
  -- doppelten Benachrichtigungen fuer das Selbe). Dadurch sieht der
  -- Like-Trigger, dass es schon einen Funke gibt, und schickt keine
  -- zweite Meldung. Die Pruefung auf den gegenseitigen Like ist von
  -- der eigenen Like-Zeile unabhaengig - die Reihenfolge aendert also
  -- nichts am Ergebnis.
  SELECT EXISTS(
    SELECT 1 FROM public.likes
    WHERE user_id = p_liked_user_id AND liked_user_id = v_user_id
  ) INTO v_existing_like;

  IF v_existing_like THEN
    v_user_one := least(v_user_id, p_liked_user_id);
    v_user_two := greatest(v_user_id, p_liked_user_id);

    INSERT INTO public.matches (user_one_id, user_two_id)
    VALUES (v_user_one, v_user_two)
    ON CONFLICT (user_one_id, user_two_id) DO NOTHING
    RETURNING id INTO v_match_id;

    IF v_match_id IS NULL THEN
      SELECT id INTO v_match_id
      FROM public.matches
      WHERE user_one_id = v_user_one AND user_two_id = v_user_two;
    END IF;

    INSERT INTO public.likes (user_id, liked_user_id)
    VALUES (v_user_id, p_liked_user_id)
    ON CONFLICT (user_id, liked_user_id) DO NOTHING;

    RETURN json_build_object('is_match', true, 'match_id', v_match_id);
  END IF;

  INSERT INTO public.likes (user_id, liked_user_id)
  VALUES (v_user_id, p_liked_user_id)
  ON CONFLICT (user_id, liked_user_id) DO NOTHING;

  RETURN json_build_object('is_match', false, 'match_id', null);
END;
$$;
CREATE OR REPLACE FUNCTION public.relay_store(p_receiver uuid, p_ciphertext text, p_msg_type integer DEFAULT 3, p_kind text DEFAULT 'text'::text)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_msg_type int;
  v_kind text;
  v_seen record;
  v_id bigint;
BEGIN
  -- Serverseitige Nutzungszeit (Sicherheitspruefung 01.12.2026, S5;
  -- Muster wie Migration 176). KORREKTUR in Migration 229: die
  -- MESSAGE-Option der alten Fassung schloss sich mit der
  -- Positional-Meldung aus - PostgreSQL warf "RAISE option already
  -- specified: MESSAGE", und die Bremse meldete einen internen
  -- Fehler statt 'usage_time_exceeded'.
  IF auth.uid() IS NOT NULL
     AND NOT public.guardian_usage_time_allows(auth.uid()) THEN
    RAISE EXCEPTION 'usage_time_exceeded: Die erlaubte Nutzungszeit ist gerade nicht aktiv.'
      USING ERRCODE = 'check_violation';
  END IF;

  -- Serverseitige Nutzungszeit ausserhalb der Dating Hour
  -- (Sicherheitspruefung 01.12.2026, S5; Muster wie Migration 176).
  -- OHNE diese Bremse liefen Transit-Spark, Likes und Relay auch dann
  -- weiter, wenn das elterliche Zeitfenster gerade zu ist - sichtbar
  -- nur fuer jemanden mit gepatchtem Client.
  -- NULL-uid heisst: serverseitiger Aufrufr (Cron/Edge) - die
  -- Personengrenze trifft nur einen ANGEMELDETE(n) Client, und der
  -- hat immer eine uid (auch ein gepatchter).
  IF auth.uid() IS NOT NULL
     AND NOT public.guardian_usage_time_allows(auth.uid()) THEN
    RAISE EXCEPTION 'usage_time_exceeded: Die erlaubte Nutzungszeit ist gerade nicht aktiv.'
      USING ERRCODE = 'check_violation';
  END IF;

  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Nicht eingeloggt';
  END IF;

  -- NEU (128): E-Mail-Bestaetigung + ggf. AAL2 serverseitig.
  IF NOT public.session_meets_auth_requirements() THEN
    RAISE EXCEPTION USING
      ERRCODE = '42501',
      MESSAGE = 'auth_strength_insufficient';
  END IF;

  IF length(p_ciphertext) > 32768 THEN
    RAISE EXCEPTION 'ciphertext_too_large';
  END IF;

  IF length(p_ciphertext) < 8 THEN
    RAISE EXCEPTION 'ciphertext_too_short';
  END IF;

  IF p_receiver = v_user THEN
    RAISE EXCEPTION 'self_send';
  END IF;

  -- Beziehung in beide Richtungen: Match ODER aktive Zufallschat-Session
  -- ODER aktive Dating-Hour-Session (106).
  SELECT true INTO v_seen
    FROM public.matches m
   WHERE (m.user_one_id = v_user AND m.user_two_id = p_receiver)
      OR (m.user_two_id = v_user AND m.user_one_id = p_receiver);

  IF v_seen IS NULL THEN
    SELECT true INTO v_seen
      FROM public.random_chat_sessions s
     WHERE s.status = 'active'
       AND ((s.user_a = v_user AND s.user_b = p_receiver)
         OR (s.user_a = p_receiver AND s.user_b = v_user));

    IF v_seen IS NULL THEN
      SELECT true INTO v_seen
        FROM public.dating_hour_session s
       WHERE s.ended_at IS NULL
         AND ((s.user_a = v_user AND s.user_b = p_receiver)
           OR (s.user_b = v_user AND s.user_a = p_receiver));
    END IF;
  END IF;

  IF v_seen IS NULL THEN
    RAISE EXCEPTION 'no_relationship';
  END IF;

  v_msg_type := CASE
    WHEN p_msg_type IS NULL OR p_msg_type < 0 THEN 0
    WHEN p_msg_type > 7 THEN 7
    ELSE p_msg_type
  END;

  v_kind := CASE
    WHEN p_kind IS NULL OR p_kind = '' THEN 'text'
    WHEN p_kind IN ('text', 'icebreaker', 'image', 'voice', 'file') THEN p_kind
    ELSE 'text'
  END;

  INSERT INTO public.direct_message_relay
    (sender_id, receiver_id, ciphertext, msg_type, kind)
  VALUES
    (v_user, p_receiver, p_ciphertext, v_msg_type, v_kind)
  RETURNING id INTO v_id;

  -- DIE ID zurueckgeben (v0.10.0, Migration 196): Ein blosses
  -- "RETURNING id;" ist in PL/pgSQL KEIN RETURN - die Funktion
  -- lieferte keinen Wert und der Aufruf scheiterte mit
  -- "query has no destination for result data". Damit wurde jede
  -- ueber das Relay gesendete Nachricht verworfen.
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.join_dating_hour(
  p_event_id uuid,
  p_preferences jsonb DEFAULT '{}'::jsonb
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  -- Serverseitige Nutzungszeit (v0.10.0, Migration 176).
  IF NOT public.guardian_usage_time_allows(auth.uid()) THEN
    RAISE EXCEPTION 'usage_time_exceeded: Die erlaubte Nutzungszeit ist gerade nicht aktiv.'
      USING ERRCODE = 'check_violation';
  END IF;
  PERFORM public.join_dating_hour_ohne_nutzungszeit(p_event_id, p_preferences);
END;
$$;

-- BEWEIS (Fail-Fast): Das unzulaessige MESSAGE-Muster steht nirgends
-- mehr, und die Bremse sitzt weiterhin in allen sieben Funktionen.
DO $$
DECLARE
  fn  text;
  src text;
BEGIN
  FOREACH fn IN ARRAY ARRAY[
    'match_proximity_spark', 'send_soft_ping', 'transit_presence_heartbeat',
    'accept_soft_ping', 'create_match_if_mutual', 'relay_store',
    'join_dating_hour'
  ] LOOP
    SELECT p.prosrc INTO src
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = fn;
    IF src IS NULL THEN
      RAISE EXCEPTION 'Sicherheitscheck fehlgeschlagen: % fehlt.', fn;
    END IF;
    IF src NOT ILIKE '%guardian_usage_time_allows%' THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: % ist nicht mit der Nutzungszeit begrenzt.',
        fn;
    END IF;
    IF position('MESSAGE = ''Die erlaubte Nutzungszeit' IN src) > 0 THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: % setzt MESSAGE doppelt (fehlerhafter RAISE).',
        fn;
    END IF;
  END LOOP;
END;
$$;
