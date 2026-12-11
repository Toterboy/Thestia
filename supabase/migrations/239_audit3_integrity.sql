-- =============================================================================
-- 239: Security-Audit Teil 3 - Datenbank-Integrität, Indizes, Orphans
-- =============================================================================
-- Befunde aus der Datenbank-Prüfung (11.12.2026):
--
--   [HIGH]   matches.user_two_id ohne Index (Hot Path: relay_store prüft bei
--            jeder Nachricht beide Richtungen)
--   [HIGH]   match_bucket_list.match_id als Fremdschlüssel ohne Index
--   [HIGH]   verification_integrity_nonces ohne FK und ohne Löschung
--            (Orphans nach Kontolöschung, unbegrenztes Wachstum)
--   [HIGH]   guardian_consent_audit.child_user_id ohne FK (Orphans)
--   [MEDIUM] create_match_if_mutual zählt auch abgelehnte Likes als
--            gegenseitigen Like (Absagen wurden zu Funken)
--   [MEDIUM] create_match_if_mutual reaktiviert gekühlte Funken nicht und
--            meldet bei beendeten Funken "is_match" (Absagen bleiben Absagen)
--   [MEDIUM] block_user ohne Paar-Lock (Wettlauf mit like_user) und lässt
--            Relay-Zeilen des Paares liegen
--   [MEDIUM] random_chat_sessions ohne Retention (Paarungs-Historie)
--   [LOW]    matches-Zähler ohne CHECK (>= 0)
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) Fehlende Indizes
-- -----------------------------------------------------------------------------
-- matches: UNIQUE(user_one_id, user_two_id) deckt nur user_one_id als Präfix.
-- relay_store, RLS und die Client-Abfragen suchen aber in BEIDEN Richtungen.
CREATE INDEX IF NOT EXISTS idx_matches_user_two
  ON public.matches (user_two_id, user_one_id);

-- match_bucket_list: FK match_id ohne Index - match_bucket_add zählt pro
-- Eintrag die Zeilen des Funkens über einen Seq-Scan.
CREATE INDEX IF NOT EXISTS idx_match_bucket_list_match
  ON public.match_bucket_list (match_id);

-- transit_signals: jeder Soft-Ping und jedes Signal prüft user_id + Status.
CREATE INDEX IF NOT EXISTS idx_transit_signals_user
  ON public.transit_signals (user_id, status, created_at);

-- user_reports: Purge nach reported_user_id, Client-Liste nach reporter_id,
-- Duplikat-Check nach reporter_id + Zeitfenster.
CREATE INDEX IF NOT EXISTS idx_user_reports_reporter
  ON public.user_reports (reporter_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_user_reports_reported
  ON public.user_reports (reported_user_id);

-- direct_message_relay: der Empfang ist über (receiver_id, ...) indexiert,
-- die Sender-Seite (Purge, Kontrolle) war es nicht.
CREATE INDEX IF NOT EXISTS idx_dmr_sender
  ON public.direct_message_relay (sender_id, delivered);


-- -----------------------------------------------------------------------------
-- 2) verification_integrity_nonces: FK + Aufräumen
-- -----------------------------------------------------------------------------
-- Erst die Altlasten: Zeilen abgelaufener Noncen und Zeilen schon gelöschter
-- Konten. Danach hält der Fremdschlüssel beides fern.
DELETE FROM public.verification_integrity_nonces WHERE expires_at < now();
DELETE FROM public.verification_integrity_nonces n
 WHERE NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = n.user_id);

ALTER TABLE public.verification_integrity_nonces
  ADD CONSTRAINT vin_user_fk FOREIGN KEY (user_id)
  REFERENCES auth.users(id) ON DELETE CASCADE;

-- Regelmäßiges Aufräumen: die Noncen laufen nach fünf Minuten ab, verbraucht
-- werden sie einmalig. Was liegen bleibt, gehört weg.
SELECT cron.schedule(
  'cleanup_expired_integrity_nonces',
  '7 * * * *',
  $$ DELETE FROM public.verification_integrity_nonces
     WHERE expires_at < now() $$
);


-- -----------------------------------------------------------------------------
-- 3) guardian_consent_audit: FK + Retention
-- -----------------------------------------------------------------------------
-- Die Ereignis-Historie der Elternaufsicht blieb nach Kontolöschung des
-- Kindes stehen (child_user_id ohne Fremdschlüssel). Mit dem FK räumt die
-- Kontolöschung selbst auf; die Retention begrenzt die Historie zusätzlich.
DELETE FROM public.guardian_consent_audit a
 WHERE a.child_user_id IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = a.child_user_id);

ALTER TABLE public.guardian_consent_audit
  ADD CONSTRAINT gca_child_fk FOREIGN KEY (child_user_id)
  REFERENCES auth.users(id) ON DELETE CASCADE;

SELECT cron.schedule(
  'cleanup_old_guardian_consent_audit',
  '45 5 * * *',
  $$ DELETE FROM public.guardian_consent_audit
     WHERE created_at < now() - interval '180 days' $$
);


-- -----------------------------------------------------------------------------
-- 4) random_chat_sessions: Retention
-- -----------------------------------------------------------------------------
-- Die Paarungs-Historie ("wer wurde wann mit wem gepaart") blieb unbegrenzt
-- liegen. Beendete Sitzungen sind nach 30 Tagen nicht mehr interessant.
SELECT cron.schedule(
  'cleanup_old_random_chat_sessions',
  '35 4 * * *',
  $$ DELETE FROM public.random_chat_sessions
     WHERE status = 'ended' AND ended_at < now() - interval '30 days' $$
);


-- -----------------------------------------------------------------------------
-- 5) block_user: Paar-Lock und Relay-Löschung
-- -----------------------------------------------------------------------------
-- BEFUND (M-9): block_user sperrte nicht paarweise. Ein gleichzeitiger Like
-- passierte die Block-Prüfung, bevor die Block-Zeile stand - danach löscht
-- block_user Likes und Funke, der Like-Insert committete aber danach: die
-- Zeilen des Blockierten waren wieder da. like_user und
-- create_match_if_mutual serialisieren über pg_advisory_xact_lock auf dem
-- Paar-Schlüssel - block_user zieht jetzt denselben.
--
-- BEFUND (M-10): die Relay-Nachrichten des Paares blieben liegen und wurden
-- weiterhin ausgeliefert.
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

  -- Paarweise serialisieren (wie like_user / create_match_if_mutual).
  PERFORM pg_advisory_xact_lock(
    hashtext(least(v_user::text, p_blocked::text)
             || greatest(v_user::text, p_blocked::text)));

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

  -- Offene Relay-Nachrichten des Paares mitnehmen.
  DELETE FROM public.direct_message_relay
  WHERE (sender_id = v_user AND receiver_id = p_blocked)
     OR (sender_id = p_blocked AND receiver_id = v_user);

  -- Offene Sitzungen beenden (Security-Audit 08.12.2026, F3).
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


-- -----------------------------------------------------------------------------
-- 6) create_match_if_mutual: Like-Status und Funke-Status
-- -----------------------------------------------------------------------------
-- BEFUND (M-7): die Prüfung auf den gegenseitigen Like fragte nicht nach dem
-- Like-Status. Ein ABGELEHNTER oder ausgeblendeter Like erzeugte damit einen
-- Funken - genau das, was "Absagen bleiben Absagen" verhindern soll.
-- like_user verlangt (seit 237) status IN ('pending','accepted').
--
-- BEFUND (M-11): ein vorhandener Funke wurde nicht reaktiviert (gekühlt) und
-- bei "ended" trotzdem als Funke gemeldet. Jetzt wie like_user: gekühlt wird
-- reaktiviert, beendet bleibt beendet.
--
-- Außerdem: der doppelte Nutzungszeit-Block aus 237 (identisch zweimal) ist
-- hier auf einen reduziert.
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
  v_match_status text;
  v_user_one uuid;
  v_user_two uuid;
BEGIN
  -- Serverseitige Nutzungszeit (Sicherheitsprüfung 01.12.2026, S5).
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

  -- Paarweise serialisieren (wie like_user, Migration 237).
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

  -- Bestehender Funke? (gleiche Logik wie like_user)
  SELECT m.id, m.status INTO v_match_id, v_match_status
    FROM public.matches m
   WHERE (m.user_one_id = v_user_id AND m.user_two_id = p_liked_user_id)
      OR (m.user_two_id = v_user_id AND m.user_one_id = p_liked_user_id)
   LIMIT 1;

  IF v_match_id IS NOT NULL THEN
    IF v_match_status = 'cooled' THEN
      -- Gekühlten Funken reaktivieren (wie like_user).
      UPDATE public.matches
         SET status = 'active',
             resparked_at = now()
       WHERE id = v_match_id;
      RETURN json_build_object(
        'is_match', true, 'already_matched', true, 'match_id', v_match_id);
    END IF;
    IF v_match_status = 'ended' THEN
      -- Absagen bleiben Absagen: ein beendeter Funke wird durch einen
      -- neuen Like nicht wiederbelebt. Der Like wird NICHT gespeichert.
      RETURN json_build_object(
        'is_match', false, 'already_matched', false,
        'match_ended', true, 'match_id', v_match_id);
    END IF;
    RETURN json_build_object(
      'is_match', true, 'already_matched', true, 'match_id', v_match_id);
  END IF;

  -- Der Match entsteht VOR dem eigenen Like (keine doppelten
  -- Benachrichtigungen für dasselbe).
  --
  -- BEFUND (M-7): der Status zählt. Abgelehnte und ausgeblendete Likes sind
  -- Absagen und erzeugen keinen Funken.
  SELECT EXISTS(
    SELECT 1 FROM public.likes l
    WHERE l.user_id = p_liked_user_id
      AND l.liked_user_id = v_user_id
      AND l.status IN ('pending', 'accepted')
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


-- -----------------------------------------------------------------------------
-- 7) like_user: beendeter Funke bleibt beendet
-- -----------------------------------------------------------------------------
-- BEFUND (M-11): wie oben - "ended" meldete bisher "Ihr habt schon einen
-- Funken" und verschluckte den Like. Jetzt wird ehrlich gemeldet: beendet.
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

  -- Paarweise serialisieren (Security-Audit 08.12.2026, F1).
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
  SELECT m.id, m.status INTO v_match_id, v_funke_status
    FROM public.matches m
   WHERE (m.user_one_id = v_user AND m.user_two_id = p_target)
      OR (m.user_two_id = v_user AND m.user_one_id = p_target)
   LIMIT 1;

  IF v_match_id IS NOT NULL THEN
    IF v_funke_status = 'cooled' THEN
      -- Gekühlten Funken reaktivieren statt still nichts tun.
      UPDATE public.matches
         SET status = 'active',
             resparked_at = now()
       WHERE id = v_match_id;
      RETURN jsonb_build_object(
        'is_match', true,
        'already_matched', true,
        'match_id', v_match_id
      );
    END IF;
    IF v_funke_status = 'ended' THEN
      -- BEFUND (M-11): Absagen bleiben Absagen. Kein "Ihr habt schon
      -- einen Funken" für einen beendeten - und der Like bleibt draußen.
      RETURN jsonb_build_object(
        'is_match', false,
        'already_matched', false,
        'match_ended', true,
        'match_id', v_match_id
      );
    END IF;
    RETURN jsonb_build_object(
      'is_match', true,
      'already_matched', true,
      'match_id', v_match_id
    );
  END IF;

  -- Beidseitiger Like: jetzt entsteht der Funke.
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

    -- Der eigene Like kommt nach dem Match (keine doppelte
    -- Benachrichtigungen für dasselbe). Beide Richtungen gelten danach
    -- als angenommen.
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
    -- Eine Absage bleibt Absage (Security-Audit 08.12.2026, F8):
    -- 'rejected'/'ignored' werden nicht auf 'pending' zurückgesetzt.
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


-- -----------------------------------------------------------------------------
-- 8) matches: Zähler dürfen nicht negativ werden
-- -----------------------------------------------------------------------------
ALTER TABLE public.matches
  ADD CONSTRAINT messages_nonneg
  CHECK (messages_from_one >= 0 AND messages_from_two >= 0);
