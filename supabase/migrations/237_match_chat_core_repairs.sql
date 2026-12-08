-- =============================================================================
-- 237_match_chat_core_repairs.sql
-- =============================================================================
-- SECURITY-AUDIT 08.12.2026, Teil 2 (Kernlogik) - die Befunde aus dem
-- Lauf zu Matching, Chat und Blockieren:
--
-- F1  Verlorener Funke bei gleichzeitigem beidseitigem Like (Race,
--     READ COMMITTED): jetzt paarweise serialisiert
--     (pg_advisory_xact_lock, gleicher Schluessel fuer beide
--     Richtungen).
-- F3  Ein blockierter Nutzer konnte weiter Nachrichten zustellen:
--     block_user beendet jetzt Zufallschat- und Dating-Hour-Sitzungen,
--     relay_store weist Blockierte ab.
-- F5  Nach "Funke beenden" waren Relay, Bucket-List und Sync-Date
--     weiter beschreibbar: die Pfade filtern jetzt auf
--     status <> 'ended'.
-- F8  Ein erneutes Like setzte 'rejected'/'ignored' zurueck auf
--     'pending' - abgelehnte Likes tauchten wieder auf. Absagen
--     bleiben Absagen.
-- F10 Das Relay-Cap (100 unzugestellte Zeilen je Paar) ging bei der
--     128-Neufassung verloren - ohne es saettigte ein Paar das
--     Abruffenster und sperrte andere Partner.
-- =============================================================================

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

  -- SECURITY-AUDIT 08.12.2026 (F3): Blockiert? Dann ist Schluss.
  -- Vorher konnte ein Blockierter weiter Nachrichten zustellen -
  -- die Sessions liefen weiter und relay_store pruefte nicht.
  IF EXISTS (
    SELECT 1 FROM public.blocked_users b
     WHERE (b.blocker = v_user AND b.blocked = p_receiver)
        OR (b.blocker = p_receiver AND b.blocked = v_user)) THEN
    RAISE EXCEPTION 'blocked';
  END IF;

  -- Beziehung in beide Richtungen: Match ODER aktive Zufallschat-Session
  -- ODER aktive Dating-Hour-Session (106).
  SELECT true INTO v_seen
    FROM public.matches m
   WHERE ((m.user_one_id = v_user AND m.user_two_id = p_receiver)
       OR (m.user_two_id = v_user AND m.user_one_id = p_receiver))
     -- SECURITY-AUDIT 08.12.2026 (F5): Ein beendeter Funke ist keine
     -- Beziehung mehr - die Ex-Partner duerfen einander nicht mehr
     -- zustellen (die anderen Pfade pruefen das schon lange).
     AND coalesce(m.status, 'active') <> 'ended';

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

  -- SECURITY-AUDIT 08.12.2026 (F10): Das Cap aus 093/098/106 war bei
  -- der 128-Neufassung verloren gegangen. Ohne Bremse wuchsen
  -- unzugestellte Zeilen eines Paares, bis das Abruffenster (100
  -- Zeilen) dauerhaft gesaettigt war - Nachrichten anderer Partner
  -- verschwanden bis zum Aufraeum-Cron.
  IF (SELECT count(*) FROM public.direct_message_relay
       WHERE sender_id = v_user AND receiver_id = p_receiver
         AND delivered = false) >= 100 THEN
    RAISE EXCEPTION 'relay_full';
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

CREATE OR REPLACE FUNCTION public.block_user(p_blocked uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_one uuid;
  v_two uuid;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;
  IF v_user = p_blocked THEN
    RAISE EXCEPTION 'self_block_not_allowed';
  END IF;

  INSERT INTO public.blocked_users (blocker, blocked)
  VALUES (v_user, p_blocked)
  ON CONFLICT (blocker, blocked) DO NOTHING;

  DELETE FROM public.likes
  WHERE (user_id = v_user AND liked_user_id = p_blocked)
     OR (user_id = p_blocked AND liked_user_id = v_user);

  v_one := least(v_user, p_blocked);
  v_two := greatest(v_user, p_blocked);
  DELETE FROM public.matches
  WHERE user_one_id = v_one AND user_two_id = v_two;

  -- SECURITY-AUDIT 08.12.2026 (F3): Offene Sitzungen beenden. Vorher
  -- liefen Zufallschat und Dating Hour weiter - der Blockierte konnte
  -- bis zum Sitzungsende weiter zustellen.
  UPDATE public.random_chat_sessions
     SET status = 'ended',
         ended_at = now()
   WHERE status IN ('waiting', 'active')
     AND ((user_a = v_user AND user_b = p_blocked)
       OR (user_a = p_blocked AND user_b = v_user));

  UPDATE public.dating_hour_session
     SET ended_at = now()
   WHERE ended_at IS NULL
     AND ((user_a = v_user AND user_b = p_blocked)
       OR (user_a = p_blocked AND user_b = v_user));
END;
$$;

CREATE OR REPLACE FUNCTION public.like_user(p_target uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_match_id bigint;
  v_funke_status text;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Nicht authentifiziert';
  END IF;
  IF p_target IS NULL OR p_target = v_user THEN
    RAISE EXCEPTION 'Ungueltiges Ziel';
  END IF;

  -- SECURITY-AUDIT 08.12.2026 (F1): Paarweise serialisieren. Zwei
  -- gleichzeitige Likes BEIDER Seiten sahen den Gegenlike noch nicht
  -- (READ COMMITTED) - es entstand kein Funke, und beide Seiten
  -- warteten auf die Entscheidung der anderen. Der Schluessel ist fuer
  -- (A,B) und (B,A) derselbe.
  PERFORM pg_advisory_xact_lock(
    hashtext(least(v_user::text, p_target::text)
             || greatest(v_user::text, p_target::text)));

  -- Rate-Limit (Audit M-8).
  IF NOT public.consume_rate_limit(
       'likes_hourly:' || v_user::text, 30, 3600) THEN
    RAISE EXCEPTION 'like_rate_limited_hourly';
  END IF;
  IF NOT public.consume_rate_limit(
       'likes_daily:' || v_user::text, 100, 86400) THEN
    RAISE EXCEPTION 'like_rate_limited_daily';
  END IF;

  -- Alters-Schutz (Audit K-1).
  PERFORM public.assert_age_compatible(v_user, p_target);

  -- Blockier-Schutz.
  IF EXISTS (
    SELECT 1 FROM public.blocked_users b
     WHERE (b.blocker = v_user AND b.blocked = p_target)
        OR (b.blocker = p_target AND b.blocked = v_user)
  ) THEN
    RAISE EXCEPTION 'blocked';
  END IF;

  -- Bestehender Funke?
  --
  -- BEFUND (07.11.2026, Betreiber): "Man kann nicht von einer Person
  -- einen Like haben, mit der man schon einen Funken hat." Bei einem
  -- bestehenden Funke tat die Funktion NICHTS - der Like wurde
  -- stillschweigend geschluckt, ohne jede Meldung.
  --
  -- Jetzt wird der Zustand GEFUNDEN und zurueckgegeben: der Aufrufer
  -- kann dem Nutzer sagen "Ihr habt schon einen Funken" (und muss
  -- nichts anzeigen, wenn es eben nicht stimmt).
  SELECT m.id, m.status INTO v_match_id, v_funke_status
    FROM public.matches m
   WHERE (m.user_one_id = v_user AND m.user_two_id = p_target)
      OR (m.user_two_id = v_user AND m.user_one_id = p_target)
   LIMIT 1;

  IF v_match_id IS NOT NULL THEN
    -- Gekuehlten Funken reaktivieren statt still nichts tun
    -- (Fix: Nutzer tippt Like, Funke bleibt aber unsichtbar).
    IF v_funke_status = 'cooled' THEN
      UPDATE public.matches
         SET status = 'active',
             resparked_at = now()
       WHERE id = v_match_id;
    END IF;
    RETURN jsonb_build_object(
      'is_match', true,
      'already_matched', true,
      'match_id', v_match_id
    );
  END IF;

  -- BEIDSEITIGER LIKE: jetzt entsteht der Funke.
  --
  -- BEFUND (07.11.2026, Betreiber): "Wenn beide sich liken entsteht
  -- kein Funke." Vorher blieb der Like liegen, bis die Gegenseite
  -- ihn von Hand annahm - ein beidseitiger Like hat aber nichts zu
  -- entscheiden.
  --
  -- Es geht genauso wie bei create_match_if_mutual: der Match wird
  -- angelegt (nur EINER je Paar), und beide Likes gelten als
  -- angenommen.
  IF EXISTS (
    SELECT 1 FROM public.likes l
     WHERE l.user_id = p_target
       AND l.liked_user_id = v_user
       AND l.status IN ('pending', 'accepted')
  ) THEN
    INSERT INTO public.matches (user_one_id, user_two_id)
    VALUES (least(v_user, p_target), greatest(v_user, p_target))
    ON CONFLICT (user_one_id, user_two_id) DO NOTHING
    RETURNING id INTO v_match_id;

    IF v_match_id IS NULL THEN
      SELECT id INTO v_match_id
        FROM public.matches
       WHERE user_one_id = least(v_user, p_target)
         AND user_two_id = greatest(v_user, p_target);
    END IF;

    -- Der eigene Like kommt JETZT (nach dem Match). Dadurch sieht der
    -- Like-Trigger (notify_push_trigger), dass es schon einen Funke
    -- gibt, und schickt KEINE zusaetzliche "Du hast ein neues Like!"-
    -- Meldung - der Funke-Push informiert beide Seiten.
    --
    -- BEFUND (08.11.2026, Betreiber): "Keine doppelten Benachrichtigungen
    -- fuer das Selbe." Live gemessen: der gegenseitige Like erzeugte 4
    -- Push-Aufrufe (2x Like, 2x Funke) - jetzt sind es 2 (je einer pro
    -- Seite, plus der Like, den die Gegenseite schon bekommen hat).
    INSERT INTO public.likes (user_id, liked_user_id, status)
    VALUES (v_user, p_target, 'pending')
    ON CONFLICT (user_id, liked_user_id) DO UPDATE
      SET status = 'pending', responded_at = NULL;

    UPDATE public.likes
       SET status = 'accepted',
           responded_at = now()
     WHERE ((user_id = v_user AND liked_user_id = p_target)
        OR (user_id = p_target AND liked_user_id = v_user))
       AND status = 'pending';

    RETURN jsonb_build_object(
      'is_match', true,
      'already_matched', false,
      'match_id', v_match_id
    );
  END IF;

  INSERT INTO public.likes (user_id, liked_user_id, status)
  VALUES (v_user, p_target, 'pending')
  ON CONFLICT (user_id, liked_user_id) DO UPDATE
    -- SECURITY-AUDIT 08.12.2026 (F8): Eine Absage bleibt Absage.
    -- Vorher setzte der Upsert 'rejected'/'ignored' zurueck auf
    -- 'pending' - die abgelehnte Person tauchte nach JEDEM erneuten
    -- Like wieder als offenes Like auf.
    SET status = CASE WHEN public.likes.status IN ('rejected', 'ignored')
                      THEN public.likes.status ELSE 'pending' END,
        responded_at = CASE
          WHEN public.likes.status IN ('rejected', 'ignored')
          THEN public.likes.responded_at ELSE NULL END;

  RETURN jsonb_build_object(
    'is_match', false,
    'already_matched', false,
    'match_id', null
  );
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

  -- SECURITY-AUDIT 08.12.2026 (F1): Paarweise serialisieren. Zwei
  -- gleichzeitige Likes BEIDER Seiten sahen den Gegenlike noch nicht
  -- (READ COMMITTED) - es entstand kein Funke, und beide Seiten
  -- warteten auf die Entscheidung der anderen. Der Schluessel ist fuer
  -- (A,B) und (B,A) derselbe.
  PERFORM pg_advisory_xact_lock(
    hashtext(least(v_user_id::text, p_liked_user_id::text)
             || greatest(v_user_id::text, p_liked_user_id::text)));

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

CREATE OR REPLACE FUNCTION public.match_bucket_add(p_match_id bigint, p_text text)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_id bigint;
  v_count int;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Nicht authentifiziert';
  END IF;

  -- 200 Eintraege pro Stunde (vorher unbegrenzt).
  IF NOT public.consume_rate_limit('bucket_add:' || v_uid::text, 200, 3600) THEN
    RAISE EXCEPTION 'rate_limited';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.matches m
     WHERE m.id = p_match_id
       AND (m.user_one_id = v_uid OR m.user_two_id = v_uid)
       -- SECURITY-AUDIT 08.12.2026 (F5): beendete Funken sind nicht
       -- mehr beschreibbar.
       AND coalesce(m.status, 'active') <> 'ended'
  ) THEN
    RAISE EXCEPTION 'Kein eigenes Match';
  END IF;

  -- Row-Cap je Match: 200 Eintraege. Ohne Cap konnte ein Client die Liste
  -- beliebig aufblaehen.
  SELECT count(*) INTO v_count
    FROM public.match_bucket_list WHERE match_id = p_match_id;

  IF v_count >= 200 THEN
    RAISE EXCEPTION 'bucket_full: Maximal 200 Eintraege pro Match';
  END IF;

  INSERT INTO public.match_bucket_list (match_id, created_by, text)
  VALUES (p_match_id, v_uid, left(trim(p_text), 200))
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.set_sync_date(
  p_match_id bigint,
  p_idea text DEFAULT NULL,
  p_start_at timestamptz DEFAULT NULL,
  p_accept boolean DEFAULT NULL,
  p_decline boolean DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_one  uuid;
  v_two  uuid;
  v_row  public.sync_dates%rowtype;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Nicht authentifiziert';
  END IF;

  SELECT m.user_one_id, m.user_two_id
    INTO v_one, v_two
    FROM public.matches m
   WHERE m.id = p_match_id
     -- SECURITY-AUDIT 08.12.2026 (F5): beendete Funken sind nicht
     -- mehr beschreibbar.
     AND coalesce(m.status, 'active') <> 'ended';

  IF v_one IS NULL THEN
    RAISE EXCEPTION 'Match nicht gefunden';
  END IF;

  IF v_user <> v_one AND v_user <> v_two THEN
    RAISE EXCEPTION 'Kein Zugriff auf dieses Match';
  END IF;

  -- ABSAGEN: Das Date loescht sich (beide sehen danach wieder keins).
  IF p_decline IS TRUE THEN
    DELETE FROM public.sync_dates WHERE match_id = p_match_id;
    RETURN NULL;
  END IF;

  -- VORSCHLAGEN: Die Idee und der Zeitpunkt muessen zusammen kommen.
  IF p_idea IS NOT NULL OR p_start_at IS NOT NULL THEN
    IF p_idea IS NULL OR p_start_at IS NULL THEN
      RAISE EXCEPTION 'Idee und Zeitpunkt gehoeren zusammen';
    END IF;
    IF p_start_at < (now() - interval '1 hour') THEN
      RAISE EXCEPTION 'Der Zeitpunkt liegt in der Vergangenheit';
    END IF;

    INSERT INTO public.sync_dates (match_id, idea, start_at, proposed_by)
    VALUES (p_match_id, p_idea, p_start_at, v_user)
    ON CONFLICT (match_id) DO UPDATE
      SET idea = excluded.idea,
          start_at = excluded.start_at,
          proposed_by = excluded.proposed_by,
          accepted_by = NULL,
          updated_at = now();
  END IF;

  -- ANNEHMEN: Wer annimmt, ist der Annehmer - der Vorschlagende muss
  -- auch annehmen (er hat ja selbst vorgeschlagen).
  IF p_accept IS TRUE THEN
    SELECT * INTO v_row
      FROM public.sync_dates
     WHERE match_id = p_match_id;

    IF v_row.match_id IS NULL THEN
      RAISE EXCEPTION 'Es gibt kein Date zum Annehmen';
    END IF;

    UPDATE public.sync_dates
       SET accepted_by = v_user,
           updated_at = now()
     WHERE match_id = p_match_id;
  END IF;

  RETURN public.get_sync_date(p_match_id);
END;
$$;

-- -----------------------------------------------------------------------------
-- BEWEIS (Fail-Fast)
-- -----------------------------------------------------------------------------
DO $check$
DECLARE
  v_src text;
BEGIN
  SELECT prosrc INTO v_src FROM pg_proc WHERE proname = 'relay_store';
  IF v_src IS NULL
     OR v_src NOT LIKE '%blocked_users%'
     OR v_src NOT LIKE '%relay_full%'
     OR v_src NOT LIKE '%<> ''ended''%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: relay_store (F3/F5/F10) unvollstaendig.';
  END IF;

  SELECT prosrc INTO v_src FROM pg_proc WHERE proname = 'block_user';
  IF v_src IS NULL OR v_src NOT LIKE '%random_chat_sessions%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: block_user beendet die Sitzungen nicht (F3).';
  END IF;

  SELECT prosrc INTO v_src FROM pg_proc WHERE proname = 'like_user';
  IF v_src IS NULL
     OR v_src NOT LIKE '%pg_advisory_xact_lock%'
     OR v_src NOT LIKE '%rejected%ignored%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: like_user (F1/F8) unvollstaendig.';
  END IF;

  SELECT prosrc INTO v_src FROM pg_proc WHERE proname = 'create_match_if_mutual';
  IF v_src IS NULL OR v_src NOT LIKE '%pg_advisory_xact_lock%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: create_match_if_mutual ohne Paar-Lock (F1).';
  END IF;

  SELECT prosrc INTO v_src FROM pg_proc WHERE proname = 'match_bucket_add';
  IF v_src IS NULL OR v_src NOT LIKE '%<> ''ended''%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: match_bucket_add schreibt in beendete Funken (F5).';
  END IF;

  SELECT prosrc INTO v_src FROM pg_proc WHERE proname = 'set_sync_date';
  IF v_src IS NULL OR v_src NOT LIKE '%<> ''ended''%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: set_sync_date schreibt in beendete Funken (F5).';
  END IF;
END$check$;
