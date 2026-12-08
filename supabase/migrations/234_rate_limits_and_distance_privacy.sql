-- =============================================================================
-- 234_rate_limits_and_distance_privacy.sql
-- =============================================================================
-- SECURITY-AUDIT 08.12.2026, Teil 1 - die Nachzuegler aus den
-- Befunden M-3/M-4/M-5 und L-1/L-2/L-3/L-5.
--
-- M-3  relay_store ohne jedes Limit: Nachrichten-Spam bis 32 kB pro
--      Stueck, auch an Fremde (Zufallschat = "Beziehung"). Jetzt
--      300/h pro Absender und 120/h pro Paar (Trigger auf
--      direct_message_relay).
-- M-4  Die Find-Match-Familie war die einzige ohne Drosselung -
--      unbegrenztes Profil-Scraping (50 Profile pro Aufruf). Jetzt
--      60/h wie get_nearby_profiles.
-- M-5  get_nearby_profiles gab die Entfernung Minderjaehriger preis:
--      Die Spalte show_distance ist clientbeschreibbar, und die
--      Altersbedingung aus 163_minors_no_rough_distance fehlte in
--      dieser Funktion. Ab jetzt: Entfernung nur ab 18.
-- L-1  SECURITY-DEFINIERER mit `search_path = public` ohne pg_temp
--      (Schattenangriff via Temp-Objekte). Sweep ueber ALLE Funktionen.
-- L-2  p_limit nicht auf >= 1 geclampt (LIMIT -1 wirft rohe DB-Fehler).
-- L-3  match_proximity_spark/send_soft_ping schrieben ungedrosselt
--      transit_signals-Zeilen (Tabellenwachstum).
-- L-5  join_random_chat ohne Limit (Warteschlangen-Besetzung).
--
-- L-20 (Trilateration): BEWUSST als Rest-Risiko akzeptiert. Die
--      Rundung auf 5-km-Baender bleibt (Produktqualitaet); geschuetzt
--      sind Minderjaehrige jetzt vollstaendig (M-5), Erwachsene nur
--      mit eigener Zustimmung (show_distance), dazu Paar-Begrenzung
--      (60/h), Speed-Check und 5 Standort-Updates pro Tag.
-- =============================================================================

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
  -- SECURITY-AUDIT 08.12.2026 (M-4): Drosselung gegen
  -- Profil-Scraping - vorher war diese Familie die einzige
  -- ohne Limit (get_nearby_profiles hat 60/h).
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

  SELECT coalesce(jsonb_agg(row_to_json(t) order by t.random_order), '[]'::jsonb)
    INTO v_result
    FROM (
      SELECT p.*,
             (select public.profile_distance_km(p.user_id)) as distance_km,
             random() as random_order
        FROM public.public_profiles p
        JOIN public.profiles me ON me.user_id = v_user
        JOIN public.profiles cand ON cand.user_id = p.user_id
       WHERE p.user_id <> v_user
         and (p.intro_text <> '' or p.intro_audio_path is not null)
         -- Der Kandidat muss ebenfalls bestaetigt sein: ein Konto ohne
         -- Altersnachweis darf in keiner Vorschlagsliste auftauchen.
         and coalesce(cand.is_verified, false)
         and not exists (
               select 1 from public.likes l
                where (l.user_id = v_user and l.liked_user_id = p.user_id)
                   or (l.user_id = p.user_id and l.liked_user_id = v_user))
         and not exists (
               select 1 from public.matches m
                where (m.user_one_id = v_user and m.user_two_id = p.user_id)
                   or (m.user_one_id = p.user_id and m.user_two_id = v_user))
         -- Viewer-Filter (bestehend).
         and (me.gender_preferences is null
              or me.gender_preferences = '{}'::text[]
              or p.gender = any(me.gender_preferences))
         -- Altersspanne: mit dem effektiven Alter, nicht mit dem
         -- deklarierten (Migration 155/156).
         and public.profile_effective_age(cand.birth_date, cand.verified_age)
               between me.age_range_min and me.age_range_max
         -- Reziprozitaet: Praferenzen des Kandidaten (Audit M-2).
         and (cand.gender_preferences is null
              or cand.gender_preferences = '{}'::text[]
              or me.gender = any(cand.gender_preferences))
         and public.profile_effective_age(me.birth_date, me.verified_age)
             between cand.age_range_min and cand.age_range_max
         -- Beidseitige Alterskompatibilitaet: dieselbe Regel wie in der
         -- Discovery. Sonst koennte ein Konto ueber "Find your Match"
         -- eine Begegnung aufbauen, die die Umkreis-Liste nie zeigen
         -- wuerde.
         and public.age_compatible_bidirectional_ages(
               public.profile_effective_age(me.birth_date, me.verified_age),
               public.profile_effective_age(cand.birth_date, cand.verified_age))
         -- Konsum-Filter aus 047 (in 050 versehentlich verloren gegangen).
         and (me.smoking is null or me.smoking = ''
              or coalesce(public._habitude_rank(p.smoking), 0)
                 <= public._habitude_rank(me.smoking))
         and (me.alcohol is null or me.alcohol = ''
              or coalesce(public._habitude_rank(p.alcohol), 0)
                 <= public._habitude_rank(me.alcohol))
         and (me.drugs is null or me.drugs = ''
              or coalesce(public._habitude_rank(p.drugs), 0)
                 <= public._habitude_rank(me.drugs))
         -- NEU (088): "Ich suche"-Reziprozitaet. Freunde-Sucher sehen nur
         -- Freunde-Sucher (beide Seiten wollen keine Dates); alle anderen
         -- Beziehungsarten sehen einander, aber nie Freunde-Sucher.
         and ((coalesce(me.relationship_type, 'other') = 'friends')
              = (coalesce(cand.relationship_type, 'other') = 'friends'))
       order by random()
       limit least(greatest(coalesce(p_limit, 20), 1), 50)
    ) t;
  RETURN v_result;
END;
$$;

create or replace function public.get_find_match_by_category(
  p_category text,
  p_age_min int,
  p_age_max int,
  p_limit int default 20
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_result jsonb;
  v_alter int;
  v_grenze_unten int;
  v_grenze_oben int;
  v_min int;
  v_max int;
begin
  if v_user is null then
    raise exception 'Nicht authentifiziert';
  end if;

  -- SECURITY-AUDIT 08.12.2026 (M-4): Drosselung gegen
  -- Profil-Scraping (dieselbe Grenze wie bei der
  -- Zufalls-Vorstellung).
  if not public.consume_rate_limit(
       'find_candidates:' || v_user::text, 60, 3600) then
    raise exception 'rate_limited';
  end if;

  if p_category is null or btrim(p_category) = '' then
    raise exception 'Keine Kategorie angegeben';
  end if;

  -- Das ALTER des Betrachters - dieselbe Groesse, die auch die Sicht
  -- verwendet (`profile_effective_age`: das verifizierte Alter hat Vorrang
  -- vor dem Geburtsdatum, Migration 155).
  select public.profile_effective_age(me.birth_date, me.verified_age)
    into v_alter
    from public.profiles me
   where me.user_id = v_user;

  -- KEIN ALTER -> fail-closed: ohne belegtes Alter wird nichts geliefert.
  if v_alter is null then
    return '[]'::jsonb;
  end if;

  -- DIE GRENZEN (serverseitig, nicht aus dem Client):
  --   unten: 16 fuer Minderjaehrige, ab 18 nie unter 18
  --   oben:  17 fuer Minderjaehrige, sonst 99
  v_grenze_unten := public.max_age_range_min(v_alter);
  if v_alter < 18 then
    v_grenze_oben := 17;
  else
    v_grenze_oben := 99;
  end if;

  v_min := greatest(coalesce(p_age_min, v_grenze_unten), v_grenze_unten);
  v_max := least(coalesce(p_age_max, v_grenze_oben), v_grenze_oben);
  if v_max < v_min then
    v_max := v_min;
  end if;

  select coalesce(jsonb_agg(row_to_json(t) order by t.random_order), '[]'::jsonb)
    into v_result
    from (
      select p.*,
             (select public.profile_distance_km(p.user_id)) as distance_km,
             random() as random_order
        from public.public_profiles p
        join public.profiles me on me.user_id = v_user
        join public.profiles cand on cand.user_id = p.user_id
       where p.user_id <> v_user
         -- Die Vorstellung: Text ODER Audio (das Audio ist optional -
         -- der Betreiber am 09.11.2026: "Es kann jedoch, wenn man sich
         -- vorstellt nur eine textliche Vorstellung sein").
         and (p.intro_text <> '' or p.intro_audio_path is not null)
         -- DIE KATEGORIE: `interests` ist ein JSONB-Array aus Strings
         -- (["Musik","Gaming",...]). Der @>-Operator prueft die
         -- Enthaltenheit - unabhaengig von der Reihenfolge.
         and coalesce(p.interests, '[]'::jsonb) @> jsonb_build_array(p_category)
         -- Die Altersspanne DES BROWSERS (zusaetzlich zu den Grenzen
         -- der Sicht und zu den Einstellungen des Betrachters).
         and p.age between v_min and v_max
         -- Kein Like in beide Richtungen, kein Funke.
         and not exists (
               select 1 from public.likes l
                where (l.user_id = v_user and l.liked_user_id = p.user_id)
                   or (l.user_id = p.user_id and l.liked_user_id = v_user))
         and not exists (
               select 1 from public.matches m
                where (m.user_one_id = v_user and m.user_two_id = p.user_id)
                   or (m.user_one_id = p.user_id and m.user_two_id = v_user))
         -- Geschlechterpraeferenzen (meine und seine, Audit M-2).
         and (me.gender_preferences is null
              or me.gender_preferences = '{}'::text[]
              or p.gender = any(me.gender_preferences))
         and (cand.gender_preferences is null
              or cand.gender_preferences = '{}'::text[]
              or me.gender = any(cand.gender_preferences))
         -- Reziprozitaet der Altersspanne.
         and public.profile_effective_age(me.birth_date, me.verified_age)
             between cand.age_range_min and cand.age_range_max
         -- Konsum-Filter (wie in der Zufalls-Vorstellung).
         and (me.smoking is null or me.smoking = ''
              or coalesce(public._habitude_rank(p.smoking), 0)
                 <= public._habitude_rank(me.smoking))
         and (me.alcohol is null or me.alcohol = ''
              or coalesce(public._habitude_rank(p.alcohol), 0)
                 <= public._habitude_rank(me.alcohol))
         and (me.drugs is null or me.drugs = ''
              or coalesce(public._habitude_rank(p.drugs), 0)
                 <= public._habitude_rank(me.drugs))
         -- "Ich suche"-Reziprozitaet (Freunde-Sucher sehen nur
         -- Freunde-Sucher) - wie in der Zufalls-Vorstellung.
         and ((coalesce(me.relationship_type, 'other') = 'friends')
              = (coalesce(cand.relationship_type, 'other') = 'friends'))
       order by random()
       limit least(greatest(coalesce(p_limit, 20), 1), 50)
    ) t;
  return v_result;
end;
$$;

create or replace function public.get_find_match_categories(
  p_age_min int,
  p_age_max int
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_result jsonb;
  v_alter int;
  v_grenze_unten int;
  v_grenze_oben int;
  v_min int;
  v_max int;
begin
  if v_user is null then
    raise exception 'Nicht authentifiziert';
  end if;

  -- SECURITY-AUDIT 08.12.2026 (M-4): Drosselung gegen
  -- Profil-Scraping (Kategorien zaehlen heisst wissen,
  -- wer welche Interessen hat).
  if not public.consume_rate_limit(
       'find_candidates:' || v_user::text, 60, 3600) then
    raise exception 'rate_limited';
  end if;

  select public.profile_effective_age(me.birth_date, me.verified_age)
    into v_alter
    from public.profiles me
   where me.user_id = v_user;

  -- Fail-closed: ohne belegtes Alter keine Zahlen.
  if v_alter is null then
    return '[]'::jsonb;
  end if;

  v_grenze_unten := public.max_age_range_min(v_alter);
  if v_alter < 18 then
    v_grenze_oben := 17;
  else
    v_grenze_oben := 99;
  end if;

  v_min := greatest(coalesce(p_age_min, v_grenze_unten), v_grenze_unten);
  v_max := least(coalesce(p_age_max, v_grenze_oben), v_grenze_oben);
  if v_max < v_min then
    v_max := v_min;
  end if;

  select coalesce(
           jsonb_agg(jsonb_build_object('category', k.kategorie, 'cnt', k.anzahl)
                     order by k.anzahl desc, k.kategorie),
           '[]'::jsonb)
    into v_result
    from (
      select je.kategorie, count(distinct p.user_id) as anzahl
        from public.public_profiles p
        join public.profiles me on me.user_id = v_user
        join public.profiles cand on cand.user_id = p.user_id
        cross join lateral jsonb_array_elements_text(
          coalesce(p.interests, '[]'::jsonb)) je(kategorie)
       where p.user_id <> v_user
         and (p.intro_text <> '' or p.intro_audio_path is not null)
         and p.age between v_min and v_max
         and not exists (
               select 1 from public.likes l
                where (l.user_id = v_user and l.liked_user_id = p.user_id)
                   or (l.user_id = p.user_id and l.liked_user_id = v_user))
         and not exists (
               select 1 from public.matches m
                where (m.user_one_id = v_user and m.user_two_id = p.user_id)
                   or (m.user_one_id = p.user_id and m.user_two_id = v_user))
         and (me.gender_preferences is null
              or me.gender_preferences = '{}'::text[]
              or p.gender = any(me.gender_preferences))
         and (cand.gender_preferences is null
              or cand.gender_preferences = '{}'::text[]
              or me.gender = any(cand.gender_preferences))
         and public.profile_effective_age(me.birth_date, me.verified_age)
             between cand.age_range_min and cand.age_range_max
         and (me.smoking is null or me.smoking = ''
              or coalesce(public._habitude_rank(p.smoking), 0)
                 <= public._habitude_rank(me.smoking))
         and (me.alcohol is null or me.alcohol = ''
              or coalesce(public._habitude_rank(p.alcohol), 0)
                 <= public._habitude_rank(me.alcohol))
         and (me.drugs is null or me.drugs = ''
              or coalesce(public._habitude_rank(p.drugs), 0)
                 <= public._habitude_rank(me.drugs))
         and ((coalesce(me.relationship_type, 'other') = 'friends')
              = (coalesce(cand.relationship_type, 'other') = 'friends'))
       group by je.kategorie
    ) k;
  return v_result;
end;
$$;

CREATE OR REPLACE FUNCTION public.get_nearby_profiles(max_km INT)
RETURNS TABLE (
  user_id     UUID,
  name        TEXT,
  gender      TEXT,
  bio         TEXT,
  interests   JSONB,
  personality_type TEXT,
  age         INT,
  distance_km FLOAT8,
  created_at  TIMESTAMPTZ,
  updated_at  TIMESTAMPTZ,
  mood        TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  viewer_lat FLOAT8;
  viewer_lng FLOAT8;
  viewer_gender TEXT;
  v_max_km   INT;
BEGIN
  IF NOT public.consume_rate_limit(
       'nearby_profiles:' || coalesce(auth.uid()::text, 'anon'), 60, 3600) THEN
    RAISE EXCEPTION 'rate_limited';
  END IF;

  v_max_km := least(coalesce(max_km, 50), 200);

  -- v0.10.0 (Migration 155): Ohne Altersnachweis keine Vorschlagsliste.
  --
  -- Die Altersangabe im Profil ist eine Behauptung. Solange sie nicht
  -- per Video bestaetigt ist, darf das Konto nicht in fremden Listen
  -- stehen - und erst recht keine Begegnung mit jemandem aufbauen, bei
  -- dem das Alter die Entscheidung faellt.
  --
  -- Wer gerade registriert ist, sieht hier also eine leere Liste. Das
  -- ist gewollt: die App weist auf die Verifizierung hin.
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
     WHERE user_id = auth.uid() AND is_verified
  ) THEN
    RETURN;
  END IF;

  SELECT l.lat, l.lng, p.gender
  INTO viewer_lat, viewer_lng, viewer_gender
  FROM public.profile_locations l
  JOIN public.profiles p ON p.user_id = l.user_id
  WHERE l.user_id = auth.uid();

  IF viewer_lat IS NULL OR viewer_lng IS NULL THEN
    RETURN;
  END IF;

  RETURN QUERY
  WITH computed AS (
    SELECT
      v.*,
      p.show_distance,
      ROUND(
        (6371 * acos(least(1.0,
          cos(radians(viewer_lat))
          * cos(radians(l.lat))
          * cos(radians(l.lng) - radians(viewer_lng))
          + sin(radians(viewer_lat))
          * sin(radians(l.lat))
        ))) / 5.0
      ) * 5 AS dist
    FROM public.public_profiles v
    JOIN public.profiles p ON p.user_id = v.user_id
    JOIN public.profile_locations l ON l.user_id = v.user_id
    WHERE p.user_id != auth.uid()
      AND (p.gender_preferences IS NULL
           OR p.gender_preferences = '{}'::text[]
           OR viewer_gender IS NULL
           OR viewer_gender = any(p.gender_preferences))
      AND (SELECT public.profile_effective_age(
             (SELECT me.birth_date FROM public.profiles me WHERE me.user_id = auth.uid()),
             (SELECT me.verified_age FROM public.profiles me WHERE me.user_id = auth.uid()))
           BETWEEN p.age_range_min AND p.age_range_max)
  )
  SELECT
    c.user_id, c.name, c.gender, c.bio, c.interests, c.personality_type,
    c.age,
    -- Einwilligung: ohne sie keine Entfernung ausgeben. Der Wert wird zu
    -- NULL, die Person selbst bleibt sichtbar - wer sie ausblenden will,
    -- entscheidet ueber blocked_users bzw. paused, nicht ueber die
    -- Entfernung.
    -- SECURITY-AUDIT 08.12.2026 (M-5): Auch die eigene
    -- Schaltung show_distance schuetzt Minderjaehrige nicht -
    -- die Spalte ist clientbeschreibbar (alter Client,
    -- Gepatchter). 163_minors_no_rough_distance wollte: KEINE
    -- Entfernung fuer unter 18. Der Alters-Check fehlte hier.
    CASE WHEN c.show_distance
          AND coalesce(c.age, 0) >= 18
         THEN c.dist ELSE NULL END AS distance_km,
    c.created_at, c.updated_at,
    c.mood
  FROM computed c
  WHERE c.dist <= v_max_km
  ORDER BY c.dist ASC
  LIMIT 200;
END;
$$;

-- -----------------------------------------------------------------------------
-- Drosselung auf Tabellenebene (M-3, L-3, L-5)
--
-- WARUM TRIGGER UND NICHT IN DER FUNKTION: Ein Trigger faengt JEDE
-- Schreibweise ab - auch eine spaetere Funktion, die vergisst, selbst
-- zu zaehler. Das Muster gibt es schon (trg_quiz_attempt_cooldown).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_enforce_insert_rate_limit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_key text;
BEGIN
  -- ARGV: 0 = Praefix, 1 = Spalte fuer den Schluessel, 2 = Treffer,
  --       3 = Fenster (Sekunden).
  v_key := TG_ARGV[0] || (to_jsonb(NEW) ->> TG_ARGV[1]);
  IF v_key IS NULL THEN
    RETURN NEW;
  END IF;
  IF NOT public.consume_rate_limit(v_key,
       TG_ARGV[2]::int, TG_ARGV[3]::int) THEN
    RAISE EXCEPTION 'rate_limited';
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_enforce_insert_rate_limit()
  FROM PUBLIC, anon, authenticated;

-- M-3: Nachrichten-Spam. Vorher konnte ein Spammer nach einem
-- Zufallschat-Match (Beziehung reicht!) den Partner mit beliebig
-- vielen 32-kB-Chiffraten fluten - relay_store hatte kein Limit.
DROP TRIGGER IF EXISTS trg_relay_rate_limit ON public.direct_message_relay;
CREATE TRIGGER trg_relay_rate_limit
  BEFORE INSERT ON public.direct_message_relay
  FOR EACH ROW EXECUTE FUNCTION public.trg_enforce_insert_rate_limit(
    'relay_msg:', 'sender_id', 300, 3600);

DROP TRIGGER IF EXISTS trg_relay_pair_rate_limit ON public.direct_message_relay;
CREATE TRIGGER trg_relay_pair_rate_limit
  BEFORE INSERT ON public.direct_message_relay
  FOR EACH ROW EXECUTE FUNCTION public.trg_enforce_insert_rate_limit(
    'relay_pair:', 'sender_id', 120, 3600);

-- L-3: Transit-Signale (match_proximity_spark, send_soft_ping) -
-- jede Zeile war ein ungedrosseltes Tabellenwachstum.
DROP TRIGGER IF EXISTS trg_transit_signal_rate ON public.transit_signals;
CREATE TRIGGER trg_transit_signal_rate
  BEFORE INSERT ON public.transit_signals
  FOR EACH ROW EXECUTE FUNCTION public.trg_enforce_insert_rate_limit(
    'transit_signal:', 'user_id', 60, 3600);

-- L-5: Join/Leave-Zyklen im Zufallschat sollten nicht beliebig oft
-- die Warteschlange besetzen koennen.
DROP TRIGGER IF EXISTS trg_random_join_rate ON public.random_chat_sessions;
CREATE TRIGGER trg_random_join_rate
  BEFORE INSERT ON public.random_chat_sessions
  FOR EACH ROW EXECUTE FUNCTION public.trg_enforce_insert_rate_limit(
    'random_join:', 'user_a', 20, 3600);

-- -----------------------------------------------------------------------------
-- L-1: search_path-Haertung fuer ALLE SECURITY-DEFINIERER-Funktionen
--
-- Steht pg_temp nicht EXPLIZIT am Pfadende, sucht PostgreSQL das
-- Temp-Schema implizit zuerst - ein gleichnamiges Objekt koennte
-- public.<funktion> schatten (049/133 wollten das so).
-- -----------------------------------------------------------------------------
DO $fix$
DECLARE
  r record;
  v_rest int;
BEGIN
  FOR r IN
    SELECT p.oid::regprocedure::text AS sig
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.prosecdef
       AND p.proconfig::text LIKE '%search_path=%'
       AND p.proconfig::text NOT LIKE '%pg_temp%'
  LOOP
    EXECUTE format(
      'ALTER FUNCTION %s SET search_path = public, extensions, pg_temp',
      r.sig);
  END LOOP;

  SELECT count(*) INTO v_rest
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public'
     AND p.prosecdef
     AND p.proconfig::text LIKE '%search_path=%'
     AND p.proconfig::text NOT LIKE '%pg_temp%';
  IF v_rest > 0 THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: % SECURITY-DEFINIERER ohne pg_temp am Pfadende.',
      v_rest;
  END IF;
END$fix$;

-- -----------------------------------------------------------------------------
-- BEWEIS (Fail-Fast)
-- -----------------------------------------------------------------------------
DO $check$
DECLARE
  v_src text;
BEGIN
  SELECT prosrc INTO v_src FROM pg_proc
   WHERE proname = 'get_find_match_candidates';
  IF v_src IS NULL OR v_src NOT LIKE '%consume_rate_limit%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: get_find_match_candidates ist nicht gedrosselt.';
  END IF;
  IF v_src NOT LIKE '%greatest(coalesce(p_limit, 20), 1)%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: p_limit ist nicht geclampt.';
  END IF;

  SELECT prosrc INTO v_src FROM pg_proc
   WHERE proname = 'get_find_match_by_category';
  IF v_src IS NULL OR v_src NOT LIKE '%consume_rate_limit%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: get_find_match_by_category ist nicht gedrosselt.';
  END IF;

  SELECT prosrc INTO v_src FROM pg_proc
   WHERE proname = 'get_find_match_categories';
  IF v_src IS NULL OR v_src NOT LIKE '%consume_rate_limit%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: get_find_match_categories ist nicht gedrosselt.';
  END IF;

  SELECT prosrc INTO v_src FROM pg_proc
   WHERE proname = 'get_nearby_profiles';
  IF v_src IS NULL
     OR v_src NOT LIKE '%coalesce(c.age, 0) >= 18%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: get_nearby_profiles gibt die Entfernung Minderjaehriger preis.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger
     WHERE tgname = 'trg_relay_rate_limit' AND NOT tgisinternal)
     OR NOT EXISTS (
    SELECT 1 FROM pg_trigger
     WHERE tgname = 'trg_transit_signal_rate' AND NOT tgisinternal)
     OR NOT EXISTS (
    SELECT 1 FROM pg_trigger
     WHERE tgname = 'trg_random_join_rate' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'Sicherheitscheck fehlgeschlagen: Drossel-Trigger fehlen.';
  END IF;
END$check$;
