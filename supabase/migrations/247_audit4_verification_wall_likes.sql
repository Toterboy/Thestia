-- =============================================================================
-- 247: Verifikations-Wall auf dem Like-Pfad (Security-Audit Teil 4: H7/M3)
-- =============================================================================
-- BEFUNDE (12.12.2026):
--
--   [HIGH] H7: Die Discovery-Flaechen werben mit "nur verifizierte
--     Profile" (get_find_match_candidates, get_nearby_profiles,
--     Dating Hour 161, Transit 131 pruefen is_verified) - aber der
--     Like-/Match-Pfad nicht. like_user, create_match_if_mutual und
--     respond_to_like pruefen Rate-Limit, Alter und Blocks, aber KEINE
--     Verifikation. Ueber QR-Code/Kurzcode (find_user_by_code gibt die
--     UUID ohne Sichtbarkeitsfilter preis) liken damit unverifizierte
--     Massen-Fake-Konten gewaehlte Opfer - die verifizierten Opfer
--     sehen sie im "Erhalten"-Stapel. Genau der Erwachsenen-erreicht-
--     Minderjaehrige-Weg, den die Verifikations-Gates verhindern sollen.
--
--   [MEDIUM] M3 (Push-Teil): Der Like-Trigger (notify_push_trigger)
--     feuert auf JEDEM Like-Insert. Like-Loeschen + erneutes Liken
--     (direkter DELETE + like_user, ungedrosselt) klingelte das
--     Zielgert damit im Dauer-Takt.
--
-- ÄNDERUNGEN:
--   1) like_user, create_match_if_mutual, respond_to_like: Aufrufer
--      muss verifiziert sein (verification_granted, fail-closed) -
--      dasselbe Gate wie join_dating_hour (161:145).
--   2) notify_push_trigger: Like-Meldungen auf eine je Paar und 24 h
--      dedupliziert (likepush:).
--
-- BEWUSST UNVERAENDERT: Die Zielperson wird NICHT auf Verifikation
--   geprueft - wer einen echten Menschen aus dem realen Leben per QR
--   scannt, darf den auch dann liken, wenn das Gegenueber die
--   Video-Verifikation noch nicht gemacht hat. Der Missbrauchweg war
--   das SENDEN durch Fake-Konten, nicht das Empfangen.
-- =============================================================================

BEGIN;

-- =============================================================================
-- 1) like_user: Verifikations-Gate für den Aufrufer (H7)
-- =============================================================================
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

  -- AUDIT 4 (H7): Ohne Verifikation kein Like - die Discovery zeigt
  -- nur verifizierte Profile, der Like-Pfad muss dasselbe gelten.
  -- Sonst liken unverifizierte Fake-Konten per QR-Code gewaehlte Opfer.
  IF NOT public.verification_granted(v_user) THEN
    RAISE EXCEPTION 'verification_required: Erst die Verifikation abschliessen.'
      USING ERRCODE = 'check_violation';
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

-- =============================================================================
-- 2) create_match_if_mutual: dasselbe Gate (H7)
-- =============================================================================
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

  -- AUDIT 4 (H7): Ohne Verifikation kein Like/Match - dieselbe Regel
  -- wie in like_user (siehe dort).
  IF NOT public.verification_granted(v_user_id) THEN
    RAISE EXCEPTION 'verification_required: Erst die Verifikation abschliessen.'
      USING ERRCODE = 'check_violation';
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

-- =============================================================================
-- 3) respond_to_like: dasselbe Gate für den Annehmenden (H7)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.respond_to_like(p_like_id bigint, p_accept boolean)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_liker uuid;
  v_one uuid;
  v_two uuid;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Nicht authentifiziert';
  END IF;

  -- AUDIT 4 (H7): Auch das Annehmen setzt Verifikation voraus - sonst
  -- erreicht ein unverifiziertes Fake-Konto den Match ueber die
  -- Antwort auf einen Like (z. B. nach QR-Code-Scan durch das Opfer).
  IF NOT public.verification_granted(v_user) THEN
    RAISE EXCEPTION 'verification_required: Erst die Verifikation abschliessen.'
      USING ERRCODE = 'check_violation';
  END IF;

  -- Rate-Limit: 60 Antworten/Stunde. Ohne das war die Funktion ein
  -- Match-Generator: jeder erzeugte Match löst serverseitig zwei
  -- FCM-Pushes aus (notify_push_trigger, 040:57-82).
  IF NOT public.consume_rate_limit('respond_like:' || v_user::text, 60, 3600) THEN
    RAISE EXCEPTION 'rate_limited';
  END IF;

  SELECT l.user_id
    INTO v_liker
    FROM public.likes l
   WHERE l.id = p_like_id
     AND l.liked_user_id = v_user
     AND l.status = 'pending';

  IF v_liker IS NULL THEN
    RAISE EXCEPTION 'Like nicht gefunden oder bereits beantwortet';
  END IF;

  -- Blockier-Schutz in beide Richtungen (wie 105:43-49 fuer like_user).
  IF EXISTS (
    SELECT 1 FROM public.blocked_users b
     WHERE (b.blocker = v_user AND b.blocked = v_liker)
        OR (b.blocker = v_liker AND b.blocked = v_user)
  ) THEN
    RAISE EXCEPTION 'blocked';
  END IF;

  -- Jugendschutz (fehlte voellig - der Like-Versand prueft ihn in 105:40,
  -- das Annehmen bisher nicht).
  PERFORM public.assert_age_compatible(v_user, v_liker);

  IF p_accept THEN
    v_one := least(v_liker, v_user);
    v_two := greatest(v_liker, v_user);

    -- Kein Ueberschreiben bei Konflikt: created_via gehoert dem ERSTEN Match
    -- (created_via = 'find_match' beim Like). Ein spaeteres Annahme-Rennen
    -- darf den Typ eines bestehenden Zufallschat-/Dating-Hour-Matches nicht
    -- rueckwirkend ueberschreiben.
    INSERT INTO public.matches (user_one_id, user_two_id, created_via)
    VALUES (v_one, v_two, 'find_match')
    ON CONFLICT (user_one_id, user_two_id) DO NOTHING;

    UPDATE public.likes
       SET status = 'accepted', responded_at = now()
     WHERE id = p_like_id;
  ELSE
    UPDATE public.likes
       SET status = 'rejected', responded_at = now()
     WHERE id = p_like_id;
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.respond_to_like(bigint, boolean) TO authenticated;

-- =============================================================================
-- 4) notify_push_trigger: Like-Pushes dedupliziert (M3)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.notify_push_trigger()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_url text;
  v_secret text := NULL;
BEGIN
  -- Secret aus Vault lesen. Falls Vault/das Secret fehlt, wird KEIN Push
  -- versendet (fail-closed fuer das Feature, sicher gegen Missbrauch).
  BEGIN
    SELECT decrypted_secret INTO v_secret
    FROM vault.decrypted_secrets
    WHERE name = 'thestia_internal_secret'
    LIMIT 1;
  EXCEPTION WHEN OTHERS THEN
    v_secret := NULL;
  END;

  IF v_secret IS NULL OR v_secret = '' THEN
    RAISE WARNING 'notify_push_trigger: Secret thestia_internal_secret fehlt in Vault - kein Push-Versand.';
    RETURN NEW;
  END IF;

  v_url := 'https://jftuigjbmmuvrckbchqo.supabase.co/functions/v1/notify-user';

  IF TG_TABLE_NAME = 'matches' THEN
    PERFORM net.http_post(
      url := v_url,
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-thestia-internal', v_secret
      ),
      body := jsonb_build_object(
        'kind', 'matches',
        'target_user_id', NEW.user_one_id,
        'title', 'Neuer Funke!',
        'body', 'Du hast einen neuen Funken - schau in deine Funken!'
      )
    );
    PERFORM net.http_post(
      url := v_url,
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-thestia-internal', v_secret
      ),
      body := jsonb_build_object(
        'kind', 'matches',
        'target_user_id', NEW.user_two_id,
        'title', 'Neuer Funke!',
        'body', 'Du hast einen neuen Funken - schau in deine Funken!'
      )
    );
    RETURN NEW;
  END IF;

  IF TG_TABLE_NAME = 'likes' THEN
    -- BEFUND (08.11.2026, Betreiber): "Keine doppelten Benachrichtigungen
    -- fuer das Selbe." Live gemessen: EIN Transit-Funke erzeugte 4
    -- Push-Aufrufe - beide Seiten bekamen je zwei Meldungen
    -- ("Du hast ein neues Like!" und "Neuer Funke!"). Live gemessen
    -- mit tool/measure_push_duplicates.sql.
    --
    -- REGEL 1: Nur echte Profil-Likes erzeugen eine Meldung. Der
    -- Transit-Weg legt Like-Zeilen an, die KEIN Profil-Like sind (es
    -- wurde kein Profil geliked, sondern im Radar gefunkt). Die sind
    -- ueber likes.source = 'transit' markiert.
    IF NEW.source IS DISTINCT FROM 'profile' THEN
      RETURN NEW;
    END IF;

    -- REGEL 2: Ist aus dem Like schon ein Funke geworden, informiert
    -- der Funke-Push (matches) beide Seiten. Der Like-Push waere dann
    -- die zweite Meldung fuer dasselbe Ereignis.
    IF EXISTS (
      SELECT 1 FROM public.matches m
       WHERE (m.user_one_id = NEW.user_id AND m.user_two_id = NEW.liked_user_id)
          OR (m.user_two_id = NEW.user_id AND m.user_one_id = NEW.liked_user_id)
    ) THEN
      RETURN NEW;
    END IF;

    -- REGEL 3 (AUDIT 4, M3): Hoechstens EINE Like-Meldung je Paar und
    -- 24 Stunden. Vorher klingelte Like-Loeschen + erneutes Liken
    -- (direkter DELETE + like_user) das Zielgert im Dauer-Takt -
    -- die Meldung war ja anonym ("Jemand hat deine Vorstellung
    -- entdeckt"), also ohne Wiedererkennungswert beim zweiten Mal.
    IF NOT public.consume_rate_limit(
         'likepush:' || NEW.user_id || ':' || NEW.liked_user_id, 1, 86400) THEN
      RETURN NEW;
    END IF;

    PERFORM net.http_post(
      url := v_url,
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-thestia-internal', v_secret
      ),
      body := jsonb_build_object(
        'kind', 'likes',
        'target_user_id', NEW.liked_user_id,
        'title', 'Thestia',
        'body', 'Jemand hat deine Vorstellung entdeckt.'
      )
    );
    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

-- =============================================================================
-- Selbsttest (fail-fast)
-- =============================================================================
DO $$
DECLARE
  v_src text;
  v_name text;
BEGIN
  FOREACH v_name IN ARRAY ARRAY['like_user', 'create_match_if_mutual',
                                'respond_to_like']
  LOOP
    SELECT prosrc INTO v_src
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = v_name;
    IF v_src IS NULL OR v_src NOT LIKE '%verification_granted(%' THEN
      RAISE EXCEPTION 'Selbsttest fehlgeschlagen: % ohne Verifikations-Gate.', v_name;
    END IF;
  END LOOP;

  SELECT prosrc INTO v_src
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'notify_push_trigger';
  IF v_src IS NULL OR v_src NOT LIKE '%likepush:%' THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: Like-Pushes werden nicht dedupliziert.';
  END IF;

  RAISE NOTICE 'Selbsttest 247 bestanden: Like-Pfad ist verifizierungspflichtig, Like-Pushes dedupliziert.';
END;
$$;

COMMIT;
