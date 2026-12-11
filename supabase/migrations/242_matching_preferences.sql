-- =============================================================================
-- 242: Matching an die eigenen Einstellungen binden
-- =============================================================================
-- BEFUNDE (11.12.2026, Frage des Betreibers "Wie sieht der Algorithmus aus?"):
--
--   [REGRESSION] "Find your Spark" sortiert seit Migration 088 wieder
--     rein zufällig. Migration 074/076 (v0.8.0) hatten ein Scoring
--     eingeführt (40 % Distanz, 30 % gemeinsame Interessen, 30 % Musik-
--     Kompatibilität) - 088 hat die Funktion neu geschrieben und das
--     Scoring dabei verloren. Die Filter sind gut, die REIHENFOLGE
--     ignoriert aber alles, was der Nutzer eingestellt hat.
--
--   [MEDIUM] Der Zufallschat paart nur nach Alter und Wartezeit. Weder
--     die Gender-Präferenzen (sonst gilt "Ich suche Frauen" hier nicht)
--     noch gemeinsame Interessen spielen eine Rolle - dabei ist gerade
--     dort der Wunsch "herausfinden, was wir gemeinsam haben".
--
-- ÄNDERUNGEN:
--   1) get_find_match_candidates: Scoring aus 076 wieder her (auf dem
--      aktuellen Filterstand aus 234 - alle neueren Sicherheitsfilter
--      bleiben unverändert).
--   2) get_find_match_by_category: dasselbe Scoring als Reihenfolge.
--   3) random_chat_pair_allowed: Gender-Präferenzen beidseitig.
--   4) join_random_chat: unter passenden Wartenden werden die mit den
--      meisten gemeinsamen Interessen bevorzugt (Soft-Kriterium, ohne
--      Interessen bleibt es bei der Wartezeit).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) Find your Spark: Filter aus 234, Reihenfolge aus 076
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_find_match_candidates(p_limit int default 20)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_result jsonb;
BEGIN
  -- SECURITY-AUDIT 08.12.2026 (M-4): Drosselung gegen Profil-Scraping.
  IF NOT public.consume_rate_limit(
       'find_candidates:' || coalesce(auth.uid()::text, 'anon'), 60, 3600) THEN
    RAISE EXCEPTION 'rate_limited';
  END IF;
  -- Ohne Altersnachweis keine Vorschlagsliste (wie get_nearby_profiles).
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
     WHERE user_id = v_user AND is_verified
  ) THEN
    RETURN '[]'::jsonb;
  END IF;

  SELECT coalesce(jsonb_agg(row_to_json(t)
                            ORDER BY t.match_score DESC, t.random_order),
                  '[]'::jsonb)
    INTO v_result
    FROM (
      SELECT p.*,
             (select public.profile_distance_km(p.user_id)) as distance_km,
             random() as random_order,
             -- DAS SCORING (wiederhergestellt aus 076):
             -- 40 % Nähe, 30 % gemeinsame Interessen, 30 % Musik.
             -- Wer eingestellt hat, was ihm wichtig ist, bekommt die
             -- passenden Leute zuerst - Zufall nur noch als
             -- Gleichstands-Tiebreaker.
             round(
               0.40 * greatest(0, 100 - coalesce(
                 (select public.profile_distance_km(p.user_id)), 100.0))
               + 0.30 * least(100, 20 * coalesce((
                   select count(*)
                     from jsonb_array_elements_text(
                            coalesce(p.interests, '[]'::jsonb)) xi
                    where xi.value = any(array(
                            select jsonb_array_elements_text(
                                     coalesce(me.interests, '[]'::jsonb))))
                 ), 0))
               + 0.30 * least(100, greatest(0,
                   50
                   + 15 * least(4, coalesce((
                       select count(*)
                         from unnest(coalesce(p.music_liked, '{}'::text[])) g
                        where g = any(coalesce(me.music_liked, '{}'::text[]))
                     ), 0))
                   - 12 * least(4, coalesce((
                       select count(*)
                         from unnest(coalesce(p.music_disliked, '{}'::text[])) g
                        where g = any(coalesce(me.music_liked, '{}'::text[]))
                     ), 0)
                        + coalesce((
                       select count(*)
                         from unnest(coalesce(me.music_disliked, '{}'::text[])) g
                        where g = any(coalesce(p.music_liked, '{}'::text[]))
                     ), 0))))
             )::int as match_score
        FROM public.public_profiles p
        JOIN public.profiles me ON me.user_id = v_user
        JOIN public.profiles cand ON cand.user_id = p.user_id
       WHERE p.user_id <> v_user
         AND (p.intro_text <> '' OR p.intro_audio_path IS NOT NULL)
         AND coalesce(cand.is_verified, false)
         AND NOT EXISTS (
               SELECT 1 FROM public.likes l
                WHERE (l.user_id = v_user AND l.liked_user_id = p.user_id)
                   OR (l.user_id = p.user_id AND l.liked_user_id = v_user))
         AND NOT EXISTS (
               SELECT 1 FROM public.matches m
                WHERE (m.user_one_id = v_user AND m.user_two_id = p.user_id)
                   OR (m.user_one_id = p.user_id AND m.user_two_id = v_user))
         AND (me.gender_preferences IS NULL
              OR me.gender_preferences = '{}'::text[]
              OR p.gender = ANY(me.gender_preferences))
         AND public.profile_effective_age(cand.birth_date, cand.verified_age)
               BETWEEN me.age_range_min AND me.age_range_max
         AND (cand.gender_preferences IS NULL
              OR cand.gender_preferences = '{}'::text[]
              OR me.gender = ANY(cand.gender_preferences))
         AND public.profile_effective_age(me.birth_date, me.verified_age)
             BETWEEN cand.age_range_min AND cand.age_range_max
         AND public.age_compatible_bidirectional_ages(
               public.profile_effective_age(me.birth_date, me.verified_age),
               public.profile_effective_age(cand.birth_date, cand.verified_age))
         AND (me.smoking IS NULL OR me.smoking = ''
              OR coalesce(public._habitude_rank(p.smoking), 0)
                 <= public._habitude_rank(me.smoking))
         AND (me.alcohol IS NULL OR me.alcohol = ''
              OR coalesce(public._habitude_rank(p.alcohol), 0)
                 <= public._habitude_rank(me.alcohol))
         AND (me.drugs IS NULL OR me.drugs = ''
              OR coalesce(public._habitude_rank(p.drugs), 0)
                 <= public._habitude_rank(me.drugs))
         AND ((coalesce(me.relationship_type, 'other') = 'friends')
              = (coalesce(cand.relationship_type, 'other') = 'friends'))
       ORDER BY match_score DESC, random()
       LIMIT least(greatest(coalesce(p_limit, 20), 1), 50)
    ) t;
  RETURN v_result;
END;
$$;


-- -----------------------------------------------------------------------------
-- 2) Kategorien stöbern: dieselbe Reihenfolge (alle teilen die Kategorie,
--    entscheiden tun dann Nähe, weitere Überschneidungen und Musik)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_find_match_by_category(
  p_category text,
  p_age_min int,
  p_age_max int,
  p_limit int default 20
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_result jsonb;
  v_alter int;
  v_grenze_unten int;
  v_grenze_oben int;
  v_min int;
  v_max int;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Nicht authentifiziert';
  END IF;

  IF NOT public.consume_rate_limit(
       'find_candidates:' || v_user::text, 60, 3600) THEN
    RAISE EXCEPTION 'rate_limited';
  END IF;

  IF p_category IS NULL OR btrim(p_category) = '' THEN
    RAISE EXCEPTION 'Keine Kategorie angegeben';
  END IF;

  SELECT public.profile_effective_age(me.birth_date, me.verified_age)
    INTO v_alter
    FROM public.profiles me
   WHERE me.user_id = v_user;

  IF v_alter IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  v_grenze_unten := public.max_age_range_min(v_alter);
  IF v_alter < 18 THEN
    v_grenze_oben := 17;
  ELSE
    v_grenze_oben := 99;
  END IF;

  v_min := greatest(coalesce(p_age_min, v_grenze_unten), v_grenze_unten);
  v_max := least(coalesce(p_age_max, v_grenze_oben), v_grenze_oben);
  IF v_max < v_min THEN
    v_max := v_min;
  END IF;

  SELECT coalesce(jsonb_agg(row_to_json(t)
                            ORDER BY t.match_score DESC, t.random_order),
                  '[]'::jsonb)
    INTO v_result
    FROM (
      SELECT p.*,
             (select public.profile_distance_km(p.user_id)) as distance_km,
             random() as random_order,
             -- DAS SCORING wie in der Zufalls-Vorstellung (siehe oben).
             round(
               0.40 * greatest(0, 100 - coalesce(
                 (select public.profile_distance_km(p.user_id)), 100.0))
               + 0.30 * least(100, 20 * coalesce((
                   select count(*)
                     from jsonb_array_elements_text(
                            coalesce(p.interests, '[]'::jsonb)) xi
                    where xi.value = any(array(
                            select jsonb_array_elements_text(
                                     coalesce(me.interests, '[]'::jsonb))))
                 ), 0))
               + 0.30 * least(100, greatest(0,
                   50
                   + 15 * least(4, coalesce((
                       select count(*)
                         from unnest(coalesce(p.music_liked, '{}'::text[])) g
                        where g = any(coalesce(me.music_liked, '{}'::text[]))
                     ), 0))
                   - 12 * least(4, coalesce((
                       select count(*)
                         from unnest(coalesce(p.music_disliked, '{}'::text[])) g
                        where g = any(coalesce(me.music_liked, '{}'::text[]))
                     ), 0)
                        + coalesce((
                       select count(*)
                         from unnest(coalesce(me.music_disliked, '{}'::text[])) g
                        where g = any(coalesce(p.music_liked, '{}'::text[]))
                     ), 0))))
             )::int as match_score
        FROM public.public_profiles p
        JOIN public.profiles me ON me.user_id = v_user
        JOIN public.profiles cand ON cand.user_id = p.user_id
       WHERE p.user_id <> v_user
         AND (p.intro_text <> '' OR p.intro_audio_path IS NOT NULL)
         AND coalesce(p.interests, '[]'::jsonb)
             @> jsonb_build_array(p_category)
         -- ALTERS-SICHERHEIT (BEFUND, zu 234 nachgeholt): "Der Kandidat
         -- muss ebenfalls bestätigt sein - ein Konto ohne Altersnachweis
         -- darf in KEINER Vorschlagsliste auftauchen" - und das Alter
         -- zählt als EFFEKTIVES Alter (verifiziert zuerst), nicht als
         -- deklariertes. Sonst könnte ein Konto das Alter erfinden.
         AND coalesce(cand.is_verified, false)
         AND public.profile_effective_age(cand.birth_date, cand.verified_age)
             BETWEEN v_min AND v_max
         AND NOT EXISTS (
               SELECT 1 FROM public.likes l
                WHERE (l.user_id = v_user AND l.liked_user_id = p.user_id)
                   OR (l.user_id = p.user_id AND l.liked_user_id = v_user))
         AND NOT EXISTS (
               SELECT 1 FROM public.matches m
                WHERE (m.user_one_id = v_user AND m.user_two_id = p.user_id)
                   OR (m.user_one_id = p.user_id AND m.user_two_id = v_user))
         AND (me.gender_preferences IS NULL
              OR me.gender_preferences = '{}'::text[]
              OR p.gender = ANY(me.gender_preferences))
         AND (cand.gender_preferences IS NULL
              OR cand.gender_preferences = '{}'::text[]
              OR me.gender = ANY(cand.gender_preferences))
         AND public.profile_effective_age(me.birth_date, me.verified_age)
             BETWEEN cand.age_range_min AND cand.age_range_max
         AND (me.smoking IS NULL OR me.smoking = ''
              OR coalesce(public._habitude_rank(p.smoking), 0)
                 <= public._habitude_rank(me.smoking))
         AND (me.alcohol IS NULL OR me.alcohol = ''
              OR coalesce(public._habitude_rank(p.alcohol), 0)
                 <= public._habitude_rank(me.alcohol))
         AND (me.drugs IS NULL OR me.drugs = ''
              OR coalesce(public._habitude_rank(p.drugs), 0)
                 <= public._habitude_rank(me.drugs))
         AND ((coalesce(me.relationship_type, 'other') = 'friends')
              = (coalesce(cand.relationship_type, 'other') = 'friends'))
       ORDER BY match_score DESC, random()
       LIMIT least(greatest(coalesce(p_limit, 20), 1), 50)
    ) t;
  RETURN v_result;
END;
$$;


-- -----------------------------------------------------------------------------
-- 2b) Der Kategorien-Zähler bekommt dieselben Alters-Grenzen - sonst zeigt
--     die Übersicht mehr Personen, als die Liste liefert.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_find_match_categories(
  p_age_min int,
  p_age_max int
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_result jsonb;
  v_alter int;
  v_grenze_unten int;
  v_grenze_oben int;
  v_min int;
  v_max int;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Nicht authentifiziert';
  END IF;

  IF NOT public.consume_rate_limit(
       'find_candidates:' || v_user::text, 60, 3600) THEN
    RAISE EXCEPTION 'rate_limited';
  END IF;

  SELECT public.profile_effective_age(me.birth_date, me.verified_age)
    INTO v_alter
    FROM public.profiles me
   WHERE me.user_id = v_user;

  IF v_alter IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  v_grenze_unten := public.max_age_range_min(v_alter);
  IF v_alter < 18 THEN
    v_grenze_oben := 17;
  ELSE
    v_grenze_oben := 99;
  END IF;

  v_min := greatest(coalesce(p_age_min, v_grenze_unten), v_grenze_unten);
  v_max := least(coalesce(p_age_max, v_grenze_oben), v_grenze_oben);
  IF v_max < v_min THEN
    v_max := v_min;
  END IF;

  SELECT coalesce(
           jsonb_agg(jsonb_build_object('category', k.kategorie, 'cnt', k.anzahl)
                     ORDER BY k.anzahl DESC, k.kategorie),
           '[]'::jsonb)
    INTO v_result
    FROM (
      SELECT je.kategorie, count(DISTINCT p.user_id) AS anzahl
        FROM public.public_profiles p
        JOIN public.profiles me ON me.user_id = v_user
        JOIN public.profiles cand ON cand.user_id = p.user_id
        CROSS JOIN LATERAL jsonb_array_elements_text(
          coalesce(p.interests, '[]'::jsonb)) je(kategorie)
       WHERE p.user_id <> v_user
         AND (p.intro_text <> '' OR p.intro_audio_path IS NOT NULL)
         -- ALTERS-SICHERHEIT (wie in 2b der Liste): verifiziert und
         -- effektives Alter - dieselben Kandidaten wie in der Liste.
         AND coalesce(cand.is_verified, false)
         AND public.profile_effective_age(cand.birth_date, cand.verified_age)
             BETWEEN v_min AND v_max
         AND NOT EXISTS (
               SELECT 1 FROM public.likes l
                WHERE (l.user_id = v_user AND l.liked_user_id = p.user_id)
                   OR (l.user_id = p.user_id AND l.liked_user_id = v_user))
         AND NOT EXISTS (
               SELECT 1 FROM public.matches m
                WHERE (m.user_one_id = v_user AND m.user_two_id = p.user_id)
                   OR (m.user_one_id = p.user_id AND m.user_two_id = v_user))
         AND (me.gender_preferences IS NULL
              OR me.gender_preferences = '{}'::text[]
              OR p.gender = ANY(me.gender_preferences))
         AND (cand.gender_preferences IS NULL
              OR cand.gender_preferences = '{}'::text[]
              OR me.gender = ANY(cand.gender_preferences))
         AND public.profile_effective_age(me.birth_date, me.verified_age)
             BETWEEN cand.age_range_min AND cand.age_range_max
         AND (me.smoking IS NULL OR me.smoking = ''
              OR coalesce(public._habitude_rank(p.smoking), 0)
                 <= public._habitude_rank(me.smoking))
         AND (me.alcohol IS NULL OR me.alcohol = ''
              OR coalesce(public._habitude_rank(p.alcohol), 0)
                 <= public._habitude_rank(me.alcohol))
         AND (me.drugs IS NULL OR me.drugs = ''
              OR coalesce(public._habitude_rank(p.drugs), 0)
                 <= public._habitude_rank(me.drugs))
         AND ((coalesce(me.relationship_type, 'other') = 'friends')
              = (coalesce(cand.relationship_type, 'other') = 'friends'))
       GROUP BY je.kategorie
    ) k;
  RETURN v_result;
END;
$$;


-- -----------------------------------------------------------------------------
-- 3) Zufallschat: Gender-Präferenzen gelten auch hier
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.random_chat_pair_allowed(p_a uuid, p_b uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT
    p_a IS NOT NULL
    AND p_b IS NOT NULL
    AND p_a <> p_b
    -- Nicht blockiert (in beide Richtungen).
    AND NOT EXISTS (
      SELECT 1
        FROM public.blocked_users b
       WHERE (b.blocker = p_a AND b.blocked = p_b)
          OR (b.blocker = p_b AND b.blocked = p_a)
    )
    -- Kein Funke-Partner (jeder Status zählt - die Person ist nicht "neu").
    AND NOT EXISTS (
      SELECT 1
        FROM public.matches m
       WHERE (m.user_one_id = p_a AND m.user_two_id = p_b)
          OR (m.user_one_id = p_b AND m.user_two_id = p_a)
    )
    -- GENDER-PRAEFERENZEN (BEFUND M-Wert): "Ich suche Frauen" galt im
    -- Zufallschat bisher NICHT - dort wurde nur nach Alter gepaart.
    -- Jetzt wie in Find your Spark: beidseitig, und leere Listen
    -- bedeuten "alles offen".
    AND EXISTS (
      SELECT 1
        FROM public.profiles pa, public.profiles pb
       WHERE pa.user_id = p_a
         AND pb.user_id = p_b
         AND (pa.gender_preferences IS NULL
              OR pa.gender_preferences = '{}'::text[]
              OR pb.gender = ANY(pa.gender_preferences))
         AND (pb.gender_preferences IS NULL
              OR pb.gender_preferences = '{}'::text[]
              OR pa.gender = ANY(pb.gender_preferences))
    );
$$;


-- -----------------------------------------------------------------------------
-- 4) Zufallschat: gemeinsame Interessen zuerst
-- -----------------------------------------------------------------------------
-- BEFUND: Der Wunsch des Betreibers - "herausfinden, was so die
-- gemeinsamen Interessen sind". Unter den passenden Wartenden gewinnt
-- jetzt, wer die meisten Überschneidungen hat. Ohne Interessen bleibt
-- es beim bisherigen Kriterium (ältester Wartender zuerst).
CREATE OR REPLACE FUNCTION public.join_random_chat()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_id uuid;
  v_partner uuid;
  v_status text;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Nicht authentifiziert';
  END IF;

  -- Verwaiste Wartesessions aufräumen (älter als das Matching-Fenster,
  -- nie gematcht): geben den Unique-Index für den frischen Join frei.
  UPDATE public.random_chat_sessions
     SET status = 'ended',
         ended_at = now()
   WHERE user_a = v_user
     AND status = 'waiting'
     AND user_b IS NULL
     AND created_at <= now() - interval '30 minutes';

  -- RECONNECT: Bestehende Session bevorzugen (30-Minuten-Fenster).
  SELECT s.id,
         CASE WHEN s.user_a = v_user THEN s.user_b ELSE s.user_a END,
         s.status
    INTO v_id, v_partner, v_status
    FROM public.random_chat_sessions s
   WHERE s.status IN ('waiting', 'active')
     AND (s.user_a = v_user OR s.user_b = v_user)
     AND s.created_at > now() - interval '30 minutes'
     AND public.random_chat_pair_allowed(v_user,
           CASE WHEN s.user_a = v_user THEN s.user_b ELSE s.user_a END)
   ORDER BY s.created_at DESC
   LIMIT 1;

  IF v_id IS NOT NULL THEN
    RETURN jsonb_build_object(
      'sessionId', v_id,
      'partnerId', v_partner,
      'status', v_status
    );
  END IF;

  -- Ältesten passenden Wartenden atomar übernehmen - aber unter den
  -- Passenden die Person mit den meisten GEMEINSAMEN INTERESSEN
  -- bevorzugen (Soft-Kriterium, Tiebreaker bleibt die Wartezeit).
  SELECT s.id, s.user_a
    INTO v_id, v_partner
    FROM public.random_chat_sessions s
    JOIN public.profiles me_p ON me_p.user_id = v_user
    JOIN public.profiles cand_p ON cand_p.user_id = s.user_a
   WHERE s.status = 'waiting'
     AND s.user_b IS NULL
     AND s.user_a <> v_user
     AND s.created_at > now() - interval '30 minutes'
     AND public.random_chat_pair_allowed(v_user, s.user_a)
     AND public.age_compatible_bidirectional(
           me_p.birth_date,
           cand_p.birth_date)
   ORDER BY
     (SELECT count(*)
        FROM jsonb_array_elements_text(
               coalesce(me_p.interests, '[]'::jsonb)) xi
       WHERE xi.value = ANY(array(
               SELECT jsonb_array_elements_text(
                        coalesce(cand_p.interests, '[]'::jsonb))))) DESC,
     s.created_at ASC
   LIMIT 1
   FOR UPDATE OF s SKIP LOCKED;

  IF v_id IS NOT NULL THEN
    UPDATE public.random_chat_sessions
       SET user_b = v_user,
           status = 'active',
           matched_at = now()
     WHERE id = v_id;

    RETURN jsonb_build_object(
      'sessionId', v_id,
      'partnerId', v_partner,
      'status', 'active'
    );
  END IF;

  -- Neue wartende Session (Unique-Index ist jetzt frei).
  --
  -- Auch die EIGENE Warteschlange ist gegen Funke-Partner und
  -- blockierte Personen geschützt - der Ausschluss passiert beim
  -- Paaren (der Wartende prüft `random_chat_pair_allowed`).
  INSERT INTO public.random_chat_sessions (user_a, status)
  VALUES (v_user, 'waiting')
  RETURNING id INTO v_id;

  RETURN jsonb_build_object(
    'sessionId', v_id,
    'partnerId', null,
    'status', 'waiting'
  );
END;
$$;
