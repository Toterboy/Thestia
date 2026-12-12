-- =============================================================================
-- 243: Dating Hour - die bevorzugte Eigenschaft fließt ein
-- =============================================================================
-- BEFUND (12.12.2026, Wunsch des Betreibers): Die Einstellung "Was du an
-- anderen besonders magst" verspricht wörtlich "Dies fließt als weicher
-- Faktor bei den Funken-Vorschlägen ein" - die Paarung
-- (match_dating_hour_round) wertete sie aber NIE aus. Es wurde nach
-- Alter und Gender-Mix gepaart, der Rest war Zufall.
--
-- Jetzt ist die Eigenschaft ein WEICHER Faktor in der Reihenfolge:
--   +3 wer in seiner Vorstellung die gesuchte Eigenschaft nennt
--      ("Humor" gesucht -> die Vorstellung des Gegenübers erwähnt
--      Humor/humorvoll),
--   +1 wer dieselbe Eigenschaft sucht (gemeinsame Werte),
--   alles darüber bleibt Zufall (Gleichstand = random()).
--
-- Harte Regeln (Alter, Gender-Mix, Block, Verifikation, elterliche
-- Nutzungszeit) bleiben unverändert - der Trait verschiebt nur die
-- Reihenfolge unter den ohnehin passenden Kandidaten.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.match_dating_hour_round(p_event_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
DECLARE
  v_event public.dating_hour_event%rowtype;
  v_user record;
  v_pair record;
  v_user_birth date;
  v_user_gender text;
  v_user_prefs text[];
  v_user_trait text;
BEGIN
  SELECT * INTO v_event FROM public.dating_hour_event WHERE id = p_event_id;
  IF NOT FOUND OR v_event.status != 'active' THEN
    RETURN;
  END IF;

  -- Verifikationspflicht (v0.10.0, Migration 161) - NUR für den
  -- Aufrufer, der selbst handelt. Der Cron ruft OHNE JWT auf.
  IF auth.uid() IS NOT NULL
     AND NOT public.verification_granted(auth.uid()) THEN
    RAISE EXCEPTION 'verification_required';
  END IF;

  FOR v_user IN
    SELECT p.user_id, p.preferences
    FROM public.dating_hour_participant p
    WHERE p.event_id = p_event_id
      AND p.left_at IS NULL
      AND NOT EXISTS (
        SELECT 1 FROM public.dating_hour_session s
        WHERE s.event_id = p_event_id
          AND s.ended_at IS NULL
          AND (s.user_a = p.user_id OR s.user_b = p.user_id)
      )
      AND public.guardian_usage_time_allows(p.user_id)
    ORDER BY random()
  LOOP
    IF NOT public.verification_granted(v_user.user_id) THEN
      CONTINUE;
    END IF;

    SELECT birth_date INTO v_user_birth
      FROM public.profiles WHERE user_id = v_user.user_id;

    SELECT gender, gender_preferences
      INTO v_user_gender, v_user_prefs
      FROM public.profiles WHERE user_id = v_user.user_id;

    -- DIE GESUCHTE EIGENSCHAFT (weicher Faktor, siehe Kopfkommentar).
    v_user_trait := lower(coalesce(v_user.preferences->>'preferredTrait', ''));

    SELECT q.user_id INTO v_pair
    FROM public.dating_hour_participant q
    LEFT JOIN public.profiles qp ON qp.user_id = q.user_id
    WHERE q.event_id = p_event_id
      AND q.left_at IS NULL
      AND q.user_id <> v_user.user_id
      AND NOT EXISTS (
        SELECT 1 FROM public.dating_hour_session s
        WHERE s.event_id = p_event_id
          AND s.ended_at IS NULL
          AND (s.user_a = q.user_id OR s.user_b = q.user_id)
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.blocked_users b
        WHERE (b.blocker = v_user.user_id AND b.blocked = q.user_id)
           OR (b.blocker = q.user_id AND b.blocked = v_user.user_id)
      )
      AND public.age_compatible_bidirectional(v_user_birth, qp.birth_date)
      AND (
        v_user.preferences->>'ageMin' IS NULL
        OR public.profile_age(qp.birth_date) >= (v_user.preferences->>'ageMin')::int
      )
      AND (
        v_user.preferences->>'ageMax' IS NULL
        OR public.profile_age(qp.birth_date) <= (v_user.preferences->>'ageMax')::int
      )
      AND public.guardian_usage_time_allows(q.user_id)
      -- Geschlechtswahl beidseitig (Migration 216/217).
      AND public.dh_gender_compatible(
            v_user_gender, v_user_prefs, qp.gender, qp.gender_preferences)
      ORDER BY
        -- "ALLE" GEWAEHLT: offen - dann zuerst jemand des anderen
        -- Geschlechts (das Event soll gemischt sein).
        CASE
          WHEN array_length(public.dh_wanted_groups(v_user_prefs), 1) > 1
            THEN CASE
              WHEN public.dh_gender_group(qp.gender)
                   = CASE public.dh_gender_group(v_user_gender)
                       WHEN 'm' THEN 'w'
                       WHEN 'w' THEN 'm'
                       ELSE NULL
                     END
                THEN 0
              ELSE 1
            END
          ELSE 0
        END,
        -- DIE GESUCHTE EIGENSCHAFT (BEFUND 12.12.2026): die Einstellung
        -- versprach "fließt als weicher Faktor ein" - hier ist sie es.
        (CASE WHEN v_user_trait <> ''
               AND strpos(lower(coalesce(qp.intro_text, '')), v_user_trait) > 0
              THEN 3 ELSE 0 END)
        + (CASE WHEN v_user_trait <> ''
                 AND v_user_trait =
                     lower(coalesce(q.preferences->>'preferredTrait', ''))
                THEN 1 ELSE 0 END)
        DESC,
        random()
    LIMIT 1;

    IF v_pair.user_id IS NOT NULL THEN
      INSERT INTO public.dating_hour_session(
        event_id, user_a, user_b, expires_at, auto_match_at
      ) VALUES (
        p_event_id,
        least(v_user.user_id, v_pair.user_id),
        greatest(v_user.user_id, v_pair.user_id),
        -- 5 Minuten: bis hierher entscheidet man sich.
        now() + interval '5 minutes',
        -- 10 Minuten: ab hier gibt es den automatischen Funke, wenn
        -- niemand vorher entschieden oder beendet hat.
        now() + interval '10 minutes'
      )
      ON CONFLICT (event_id, user_a, user_b) WHERE (ended_at IS NULL) DO NOTHING;
    END IF;
  END LOOP;
END;
$$;
