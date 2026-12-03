-- 230_intro_visibility.sql
--
-- BETREIBER-LISTE (03.12.2026, Punkt 6): neue Einstellung "Ob andere
-- die Vorstellung sehen koennen".
--
-- WARUM AUF DEM SERVER: Der Client bekommt die Vorstellung ueber
-- Projektionen - ein Schalter nur im App-Geraet waere wertlos, auf dem
-- zweiten Gaerten (und fuer jeden anderen Nutzer) gaelte er nicht.
--
-- WAS passiert, wenn der Schalter AUS ist:
--   * profile_to_jsonb und die View liefern '' bzw. NULL fuer
--     intro_text/intro_audio_path - das deckt Profil-Detail,
--     Find-your-Spark-Karten, Likes und die Match-Liste ab,
--   * get_match_partner_profile maskiert die Freischalt-Stufe genauso,
--   * start_quiz_attempt zieht das Intro nicht mehr heran (die
--     Intro-Fragen entfallen, Bio faengt auf),
--   * WEIL die Kandidatenfilter die Intro-Spalten der View pruefen,
--     verschwindet ein verborgenes Intro auch aus den Vorschlaegen der
--     Kategorien und aus Find your Spark - mit Absicht: dort ist die
--     Vorstellung die Ware, eine leere Karte waere schlechter als
--     nichts.
-- Der EIGENE Text bleibt ueberall sichtbar (p.user_id = auth.uid()) -
-- der Schalter steuert ausschliesslich, was ANDERE sehen.
--
-- DEFAULT true: Bestandskonten aendern sich nicht (dieselbe Regel wie
-- in Migration 222).
--
-- Ausgaenge, die das Intro NICHT ueber diese Projektionen holen
-- (z. B. profile_discovery_visible als reine Existenz-Pruefung auf
-- profiles), bleiben unveraendert.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1) Die Spalte
-- ---------------------------------------------------------------------------
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS show_intro boolean NOT NULL DEFAULT true;

COMMENT ON COLUMN public.profiles.show_intro IS
  'true, wenn andere die Vorstellung (intro_text, intro_audio_path) '
  'sehen duerfen. Der Eigentuemer sieht seine eigene immer (Migration 230).';

-- ---------------------------------------------------------------------------
-- 2) Die Projektionen (Koerper aus den live geltenden Migrationen
--    kopiert - 222, 145, 141 - und an den Intro-Stellen maskiert)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.profile_to_jsonb(p_user_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object(
           'user_id', p.user_id,
           'name', p.name,
           'gender', coalesce(p.gender, 'unknown'),
           'bio', coalesce(p.bio, ''),
           'interests', coalesce(p.interests, '[]'::jsonb),
           'personality_type', coalesce(p.personality_type, 'INTJ'),
           -- Das Alter aus dem WIRKLICHEN Alter (Migration 155/156) - vor
           -- 219 stand hier das deklarierte Geburtsdatum (Jugendschutz!).
           'age', public.profile_effective_age(p.birth_date, p.verified_age),
           'created_at', coalesce(p.created_at, now()),
           'updated_at', coalesce(p.updated_at, now()),
           'mood', um.mood,
           -- PUNKT 6 (Migration 230): die Vorstellung nur, wenn
           -- der Schalter an ist - der Eigentuemer sieht seine
           -- eigene immer.
           'intro_text', CASE
             WHEN p.show_intro OR p.user_id = auth.uid()
               THEN coalesce(p.intro_text, '')
             ELSE '' END,
           'intro_audio_path', CASE
             WHEN p.show_intro OR p.user_id = auth.uid()
               THEN p.intro_audio_path
             ELSE NULL END,
           -- Die Gewohnheiten: nur wenn der Nutzer sie freigibt.
           'smoking', CASE WHEN p.show_habits_smoking THEN p.smoking ELSE NULL END,
           'alcohol', CASE WHEN p.show_habits_alcohol THEN p.alcohol ELSE NULL END,
           'drugs', CASE WHEN p.show_habits_drugs THEN p.drugs ELSE NULL END,
           -- Die Musik: nur wenn der Nutzer sie freigibt.
           'music_liked', CASE WHEN p.show_music_liked
                               THEN coalesce(p.music_liked, '{}'::text[])
                               ELSE '{}'::text[] END,
           'music_disliked', CASE WHEN p.show_music_disliked
                                 THEN coalesce(p.music_disliked, '{}'::text[])
                                 ELSE '{}'::text[] END,
           'paused', p.paused,
           'photos', coalesce(ph.cleaned, '{}'::text[]),
           'favorite_song', CASE WHEN p.show_favorite_song
                                 THEN coalesce(p.favorite_song, '')
                                 ELSE '' END,
           'birthday_style', coalesce(p.birthday_style, 'classic'),
           -- Der Geburtstag: nur bei eigener Beziehung (Audit 16.11.2026)
           -- UND in der Zeitzone des BETRACHTENDEN (Migration 195).
           'birthday_today', coalesce(
               public.profile_has_relationship(auth.uid(), p.user_id)
               AND p.birth_date IS NOT NULL
               AND date_part('month', p.birth_date) = date_part('month',
                     (now() AT TIME ZONE coalesce((
                       SELECT v.timezone FROM public.profiles v
                        WHERE v.user_id = auth.uid()
                          AND v.timezone IN (SELECT name FROM pg_timezone_names)
                     ), 'UTC'))::date)
               AND date_part('day', p.birth_date) = date_part('day',
                     (now() AT TIME ZONE coalesce((
                       SELECT v.timezone FROM public.profiles v
                        WHERE v.user_id = auth.uid()
                          AND v.timezone IN (SELECT name FROM pg_timezone_names)
                     ), 'UTC'))::date),
               false),
           'favorite_band', CASE WHEN p.show_favorite_band
                                 THEN coalesce(p.favorite_band, '')
                                 ELSE '' END,
           -- Verifikationsstatus (Migration 144) - in 219 verloren gegangen.
           'is_verified', coalesce(p.is_verified, false),
           'verification_state', CASE
             WHEN coalesce(p.is_verified, false) THEN 'verified'
             WHEN p.verification_status IN ('pending', 'pending_minor') THEN 'under_review'
             ELSE 'unverified'
           END
         )
    FROM public.profiles p
    LEFT JOIN LATERAL (
      SELECT mood FROM public.user_mood
       WHERE user_id = p.user_id AND mood_date = CURRENT_DATE
       ORDER BY created_at DESC LIMIT 1
    ) um ON true
    LEFT JOIN LATERAL (
      SELECT array_agg(split_part(entry, '|', 1) ORDER BY ord) AS cleaned
        FROM unnest(coalesce(p.photos, '{}'::text[])) WITH ORDINALITY AS u(entry, ord)
    ) ph ON true
   WHERE p.user_id = p_user_id;
$$;

DROP VIEW IF EXISTS public.public_profiles;

CREATE VIEW public.public_profiles AS
SELECT
  p.user_id,
  p.name,
  coalesce(p.gender, 'unknown') AS gender,
  coalesce(p.bio, '') AS bio,
  coalesce(p.interests, '[]'::jsonb) AS interests,
  coalesce(p.personality_type, 'INTJ') AS personality_type,
  -- Das wirksame Alter (Migration 155/156), nicht das deklarierte.
  public.profile_effective_age(p.birth_date, p.verified_age) AS age,
  coalesce(p.created_at, now()) AS created_at,
  coalesce(p.updated_at, now()) AS updated_at,
  um.mood,
  -- PUNKT 6 (Migration 230): die Vorstellung nur, wenn der
  -- Schalter an ist - der Eigentuemer sieht seine eigene immer.
  CASE WHEN p.show_intro OR p.user_id = auth.uid()
       THEN coalesce(p.intro_text, '') ELSE '' END AS intro_text,
  CASE WHEN p.show_intro OR p.user_id = auth.uid()
       THEN p.intro_audio_path ELSE NULL END AS intro_audio_path,
  -- Die Gewohnheiten: nur wenn der Nutzer sie freigibt.
  CASE WHEN p.show_habits_smoking THEN p.smoking ELSE NULL END AS smoking,
  CASE WHEN p.show_habits_alcohol THEN p.alcohol ELSE NULL END AS alcohol,
  CASE WHEN p.show_habits_drugs THEN p.drugs ELSE NULL END AS drugs,
  -- Die Musik: nur wenn der Nutzer sie freigibt.
  CASE WHEN p.show_music_liked
       THEN coalesce(p.music_liked, '{}'::text[]) ELSE '{}'::text[] END AS music_liked,
  CASE WHEN p.show_music_disliked
       THEN coalesce(p.music_disliked, '{}'::text[]) ELSE '{}'::text[] END AS music_disliked,
  p.paused,
  coalesce(ph.cleaned, '{}'::text[]) AS photos,
  CASE WHEN p.show_favorite_song
       THEN coalesce(p.favorite_song, '') ELSE '' END AS favorite_song,
  coalesce(p.birthday_style, 'classic') AS birthday_style,
  -- Nur bei eigener Beziehung UND in der Zeitzone des Betrachtenden.
  coalesce(
    public.profile_has_relationship(auth.uid(), p.user_id)
    AND p.birth_date IS NOT NULL
    AND date_part('month', p.birth_date) = date_part('month',
          (now() AT TIME ZONE coalesce((
            SELECT v.timezone FROM public.profiles v
             WHERE v.user_id = auth.uid()
               AND v.timezone IN (SELECT name FROM pg_timezone_names)
          ), 'UTC'))::date)
    AND date_part('day', p.birth_date) = date_part('day',
          (now() AT TIME ZONE coalesce((
            SELECT v.timezone FROM public.profiles v
             WHERE v.user_id = auth.uid()
               AND v.timezone IN (SELECT name FROM pg_timezone_names)
          ), 'UTC'))::date),
    false
  ) AS birthday_today,
  CASE WHEN p.show_favorite_band
       THEN coalesce(p.favorite_band, '') ELSE '' END AS favorite_band,
  -- Verifikationsstatus (Migration 144) - in 219 verloren gegangen.
  coalesce(p.is_verified, false) AS is_verified,
  CASE
    WHEN coalesce(p.is_verified, false) THEN 'verified'
    WHEN p.verification_status IN ('pending', 'pending_minor') THEN 'under_review'
    ELSE 'unverified'
  END AS verification_state
FROM public.profiles p
LEFT JOIN LATERAL (
  SELECT mood FROM public.user_mood
   WHERE user_id = p.user_id AND mood_date = current_date
   ORDER BY created_at DESC LIMIT 1
) um ON true
LEFT JOIN LATERAL (
  SELECT array_agg(split_part(entry, '|', 1) ORDER BY ord) AS cleaned
    FROM unnest(coalesce(p.photos, '{}'::text[])) WITH ORDINALITY AS u(entry, ord)
) ph ON true
WHERE public.profile_discovery_visible_full(auth.uid(), p.user_id);

REVOKE ALL ON public.public_profiles FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_match_partner_profile(p_match_id bigint)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_partner uuid;
  v_level int := 0;
BEGIN
  SELECT case when m.user_one_id = auth.uid() then m.user_two_id else m.user_one_id end
    INTO v_partner
    FROM public.matches m
   WHERE m.id = p_match_id
     AND (m.user_one_id = auth.uid() OR m.user_two_id = auth.uid());

  IF v_partner IS NULL THEN
    RAISE EXCEPTION 'Kein Match oder keine Teilnahme';
  END IF;

  SELECT s.unlock_level INTO v_level
    FROM public.match_quiz_state s
   WHERE s.match_id = p_match_id;

  IF v_level IS NULL THEN
    v_level := 0;
  END IF;

  IF v_level >= 2 THEN
    -- Whitelist (049) minus birth_date/is_location_suspicious (M-3):
    -- Das exakte Geburtsdatum bleibt beim Besitzer, der Partner erhaelt
    -- nur das Alter in Jahren. is_location_suspicious ist ein interner
    -- Anti-Fraud-Indikator.
    --
    -- v0.9.3: 'city' entfernt (Spalte existiert nicht mehr). Das
    -- Bundesland stand bereits eine Zeile darunter.
    --
    -- v0.10.0 (Migration 144/145): 'verification_state' ergaenzt. Die
    -- Unterscheidung "nicht verifiziert" vs. "wird geprueft" wird auch
    -- am Match-Partner angezeigt - vorher war der Status dort
    -- unsichtbar.
    RETURN jsonb_build_object(
      'unlockLevel', v_level,
      'unlocked', true,
      'profile', jsonb_build_object(
        'user_id',               p.user_id,
        'name',                  p.name,
        'bio',                   p.bio,
        'interests',             p.interests,
        'state',                 p.state,
        'country',               p.country,
        'gender',                p.gender,
        'age',                   public.profile_age(p.birth_date),
        'personality_type',      p.personality_type,
        -- PUNKT 6 (Migration 230): Partner ist auch 'andere'.
        'intro_text', CASE WHEN p.show_intro
                           THEN p.intro_text ELSE '' END,
        'intro_audio_path', CASE WHEN p.show_intro
                                 THEN p.intro_audio_path ELSE NULL END,
        'is_verified',           coalesce(p.is_verified, false),
        'verification_state',    CASE
          WHEN coalesce(p.is_verified, false) THEN 'verified'
          WHEN p.verification_status IN ('pending', 'pending_minor') THEN 'under_review'
          ELSE 'unverified'
        END
      )
    )
    FROM public.profiles p
   WHERE p.user_id = v_partner;
  END IF;

  -- Gesperrt: die ganze oeffentliche View. Nach 138 ohne Koordinaten.
  RETURN jsonb_build_object(
    'unlockLevel', v_level,
    'unlocked', false,
    'profile', row_to_json(p.*)
  )
  FROM public.public_profiles p
  WHERE p.user_id = v_partner;
END;
$$;

CREATE OR REPLACE FUNCTION public.start_quiz_attempt(p_match_id bigint)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_state_row public.match_quiz_state;
  v_cooldown int;
  v_question public.quiz_questions;
  v_answered int;
  v_next_attempt_at timestamptz;
  v_options jsonb;
  v_dummy int;
  v_partner uuid;
  v_name text;
  v_age int;
  v_interests_json jsonb;
  v_interests text[];
  v_attempt_count int;
  v_intro text;
  v_bio text;
  -- v0.9.3: Bundesland statt Ortsangabe
  v_bundesland text;
  v_intro_full text;
begin
  if not exists (
    select 1 from public.matches m
     where m.id = p_match_id
       and (m.user_one_id = v_user or m.user_two_id = v_user)
  ) then
    raise exception 'Kein Match oder keine Teilnahme';
  end if;

  -- AUDIT 2026-09-26: Das Quiz-Limit stand ausserhalb dieser Funktion in
  -- einem DO-Block und lief damit nur EINMAL bei der Migration (auth.uid()
  -- ist dort NULL) - es wurde nie gedrosselt. 120/h ist 10x ueber dem
  -- legitimen Maximum (Cooldown 300s => 12 Versuche/h) und begrenzt
  -- gleichzeitig das Umgehen des Cooldowns durch Pollen.
  if not public.consume_rate_limit('quiz_attempts:' || v_user::text, 120, 3600) then
    raise exception 'rate_limited';
  end if;

  select * into v_state_row
    from public.match_quiz_state s
   where s.match_id = p_match_id;

  if v_state_row is null then
    insert into public.match_quiz_state (match_id)
    values (p_match_id)
    returning * into v_state_row;
  end if;

  if v_state_row.passed_at is not null then
    raise exception 'Quiz bereits bestanden';
  end if;

  -- AUDIT 2026-09-26: Die Bedingung war `... and v_state.failed_attempts > 0`.
  -- RICHTIGE Antworten inkrementieren `failed_attempts` NICHT, also griff nach
  -- einem Treffer ueberhaupt kein Cooldown - und genau darum liess sich in
  -- einer Schleife immer eine neue Frage ziehen, bis die vom Partner
  -- beantwortete Frage kam (Bestehensbedingung ist "Partner hat IRGENDEINE
  -- Frage richtig", 060:404-410). `last_attempt_at` wird jetzt von einem
  -- AFTER-INSERT-Trigger auf JEDEN Versuch gesetzt, deshalb genuegt hier die
  -- reine Zeitpruefung.
  if v_state_row.last_attempt_at is not null then
    v_cooldown := coalesce(
      (select value::int from public.app_config where key = 'quiz_cooldown_seconds'),
      300
    );
    v_next_attempt_at := v_state_row.last_attempt_at + make_interval(secs => v_cooldown);
    if now() < v_next_attempt_at then
      return jsonb_build_object(
        'error', 'cooldown',
        'nextAttemptAt', v_next_attempt_at,
        'cooldownRemainingSeconds',
          greatest(0, ceil(extract(epoch from (v_next_attempt_at - now()))))
      );
    end if;
  end if;

  if v_state_row.current_question_id is not null then
    select count(*) into v_answered
      from public.match_quiz_attempts a
     where a.match_id = p_match_id
       and a.question_id = v_state_row.current_question_id;

    if v_answered < 2 then
      select * into v_question
        from public.quiz_questions q
       where q.id = v_state_row.current_question_id;

      select shuffled_options, shuffled_correct_index
        into v_options, v_dummy
        from public.quiz_shuffle_for_match(
               p_match_id, v_question.options, v_question.correct_index);

      return jsonb_build_object(
        'questionId', v_question.id,
        'prompt', v_question.prompt,
        'options', v_options,
        'roundInProgress', true
      );
    end if;
  end if;

  select case when m.user_one_id = v_user then m.user_two_id else m.user_one_id end
    into v_partner
    from public.matches m
   where m.id = p_match_id;

  select p.name,
         date_part('year', age(p.birth_date))::int,
         coalesce(p.interests, '[]'::jsonb),
         -- PUNKT 6 (Migration 230): ohne Freigabe wird die
         -- Vorstellung nicht zum Quiz-Zug herangezogen (leer =
         -- Intro-Fragen entfallen, Bio faengt auf).
         case when p.show_intro then coalesce(p.intro_text, '')
              else '' end,
         coalesce(p.bio, ''),
         nullif(trim(coalesce(p.state, '')), '')
    into v_name, v_age, v_interests_json, v_intro, v_bio, v_bundesland
    from public.profiles p
   where p.user_id = v_partner;

  select array_agg(x ORDER BY x) into v_interests
    from (select jsonb_array_elements_text(v_interests_json) as x) s;

  select count(*) into v_attempt_count
    from public.match_quiz_attempts a
   where a.match_id = p_match_id;

  -- 089: Intro + Bio kombinieren (Bio fuellt kurze/fehlende Intros auf).
  v_intro_full := trim(coalesce(v_intro, '') || ' ' || coalesce(v_bio, ''));

  v_question := public.quiz_pick_personalized(
    p_match_id, v_partner, v_name, v_age, v_interests, v_attempt_count, v_intro_full
  );

  -- 089 Variante 3 - jetzt ueber das Bundesland statt die Stadt.
  IF v_question IS NULL
     AND v_bundesland IS NOT NULL AND v_bundesland <> ''
     AND v_name IS NOT NULL AND v_name <> '' THEN
    DECLARE
      v_state_prompt text := 'Aus welchem Bundesland kommt ' || v_name || '?';
      -- Alle 16, damit auch kleine Bundeslaender als Distraktor auftreten
      -- koennen - mit 10 Staedten bevorzugte die grossen Laender.
      v_pool text[] := ARRAY['Schleswig-Holstein','Hamburg','Niedersachsen',
                             'Bremen','Nordrhein-Westfalen','Hessen','Rheinland-Pfalz',
                             'Baden-Wuerttemberg','Bayern','Sachsen','Sachsen-Anhalt',
                             'Thueringen','Brandenburg','Mecklenburg-Vorpommern',
                             'Berlin','Saarland'];
      v_picked text[];
    BEGIN
      SELECT coalesce(array_agg(x ORDER BY hashtext(x || ':' || v_partner::text)), ARRAY[]::text[])
        INTO v_picked
        FROM unnest(v_pool) AS x
       WHERE x <> v_bundesland
       LIMIT 3;
      IF array_length(v_picked, 1) = 3 THEN
        SELECT * INTO v_question
          FROM public.quiz_questions q
         WHERE q.owner_user_id = v_partner
           AND lower(q.prompt) = lower(v_state_prompt)
         LIMIT 1;
        IF v_question IS NULL THEN
          INSERT INTO public.quiz_questions (prompt, options, correct_index, owner_user_id)
          VALUES (v_state_prompt, to_jsonb(ARRAY[v_bundesland] || v_picked), 0, v_partner)
          ON CONFLICT DO NOTHING;
          SELECT * INTO v_question
            FROM public.quiz_questions q
           WHERE q.owner_user_id = v_partner
             AND lower(q.prompt) = lower(v_state_prompt)
           LIMIT 1;
        END IF;
        IF v_question IS NOT NULL AND EXISTS (
          SELECT 1 FROM public.match_quiz_attempts a
           WHERE a.match_id = p_match_id AND a.question_id = v_question.id
        ) THEN
          v_question := NULL;
        ELSIF v_question IS NOT NULL AND (v_question.options ->> 0) <> v_bundesland THEN
          -- Bundesland geaendert -> veraltete Frage nicht wiederverwenden.
          v_question := NULL;
        END IF;
      END IF;
    EXCEPTION WHEN OTHERS THEN
      v_question := NULL;
    END;
  END IF;

  -- Fallback: NUR nicht-deprecated generische Fragen (kein Trivia mehr,
  -- keine fremden personalisierten). Ist der Pool leer, gibt es eine klare
  -- Exception statt einer Smoothie-Frage.
  if v_question is null then
    select q.* into v_question
      from public.quiz_questions q
     where q.owner_user_id IS NULL
       and (q.is_deprecated IS DISTINCT FROM true)
       and not exists (
           select 1 from public.match_quiz_attempts a
            where a.match_id = p_match_id
              and a.question_id = q.id
       )
     order by random()
     limit 1;
  end if;

  if v_question is null then
    raise exception 'Keine personalisierten Fragen mehr verfuegbar - bitte vervollstaendige dein Profil (Vorstellung, Interessen, Bundesland)';
  end if;

  update public.match_quiz_state
     set current_question_id = v_question.id,
         last_attempt_at = now()
   where match_id = p_match_id;

  select shuffled_options, shuffled_correct_index
    into v_options, v_dummy
    from public.quiz_shuffle_for_match(
           p_match_id, v_question.options, v_question.correct_index);

  return jsonb_build_object(
    'questionId', v_question.id,
    'prompt', v_question.prompt,
    'options', v_options,
    'roundInProgress', false
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- 3) Fail-Fast: jede Ausgabestelle muss maskieren
-- ---------------------------------------------------------------------------
-- Wie in Migration 222: eine spaetere Migration, die eine dieser
-- Stellen neu schreibt und das Intro vergisst, bricht hier ab, statt
-- die Verborgenheit still aufzuheben.
DO $$
DECLARE
  v_fehler text := '';
BEGIN
  IF pg_get_functiondef('public.profile_to_jsonb(uuid)'::regprocedure)
       NOT LIKE '%show_intro%' THEN
    v_fehler := v_fehler || ' profile_to_jsonb: die Intro-Maske fehlt.';
  END IF;
  IF pg_get_viewdef('public.public_profiles'::regclass)
       NOT LIKE '%show_intro%' THEN
    v_fehler := v_fehler || ' public_profiles: die Intro-Maske fehlt.';
  END IF;
  IF pg_get_functiondef('public.get_match_partner_profile(bigint)'::regprocedure)
       NOT LIKE '%show_intro%' THEN
    v_fehler := v_fehler || ' get_match_partner_profile: die Intro-Maske fehlt.';
  END IF;
  IF pg_get_functiondef('public.start_quiz_attempt(bigint)'::regprocedure)
       NOT LIKE '%show_intro%' THEN
    v_fehler := v_fehler || ' start_quiz_attempt: die Intro-Maske fehlt.';
  END IF;
  IF NOT EXISTS (
       SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'profiles'
          AND column_name = 'show_intro') THEN
    v_fehler := v_fehler || ' profiles.show_intro fehlt.';
  END IF;
  IF v_fehler <> '' THEN
    RAISE EXCEPTION 'Sicherheitscheck fehlgeschlagen:%', v_fehler;
  END IF;
END;
$$;

COMMIT;
