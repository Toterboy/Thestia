-- =============================================================================
-- 245: Standort-Triangulation schließen (Security-Audit Teil 4, C1/H9/M1/M2/L2)
-- =============================================================================
-- BEFUNDE (12.12.2026):
--
--   [CRITICAL] C1: Der Schreib-Schutz für profile_locations ist weg.
--     059 begrenzte Standort-Updates auf 5/Tag und prüfte 300 km/h
--     (Unmöglich-Schnell-Check). 138 hat den Guard (guard_profile_
--     location_update) ersatzlos gestrichen - 137s Ersatz (Raster-Snap)
--     enthält weder Rate-Limit noch Geschwindigkeitsprüfung. Die
--     verbleibende Sperre sitzt nur auf dem Lese-Pfad (dist_pair 60/h)
--     und auf der Edge Function (180, process-location-check). Ein
--     Client schreibt seine Position direkt via PostgREST - beliebig oft.
--     Aus 5-10 Distanzmessungen von weiträumigen Rasterpunkten ist die
--     Rasterzelle des Ziels eindeutig berechenbar (Trilateration).
--     Der Kommentar in 234:25-29, der das Restrisiko bewusst akzeptiert
--     ("5 Standort-Updates pro Tag"), berief sich auf diesen nicht mehr
--     existierenden Schutz.
--
--   [HIGH] H9: Der Server gibt 5-km-Rohwerte heraus. 144 hatte
--     profile_distance_km auf distance_bucket_km() (10-km-Stufen)
--     umgestellt; 163 hat die Funktion neu geschrieben und dabei wieder
--     round(dist/5)*5 eingeführt. Die Datenschutzerklärung verspricht
--     10-km-Stufen ("nie einen Wert in Kilometern") - die Gröbung lag
--     bisher nur im Client (lib/utils/location/distance_bucket.dart).
--
--   [MEDIUM] M1: get_nearby_profiles sortiert nach wahrer Distanz
--     (Reihenfolge = Distanz-Orakel) und filtert über max_distance_km in
--     1-km-Schritten (binäres Distanz-Orakel) - auch für Personen, die
--     show_distance nicht gesetzt haben.
--
--   [MEDIUM] M2: 60 Distanz-Abfragen je Paar und Stunde sind für eine
--     Triangulation viel zu großzügig.
--
--   [LOW] L2: profiles.location_checked_at (letzter Standort-Check)
--     wird vom 30-Tage-Purge nicht mitgelöscht.
--
-- ÄNDERUNGEN:
--   1) guard_profile_location_snap bekommt für Client-Rollen (JWT)
--      wieder das Rate-Limit 5/Tag (Schlüssel loc_update:) und den
--      300-km/h-Plausibilitätscheck gegen den gespeicherten Vorgänger-
--      standort. service_role bleibt frei - der Edge-Function-Pfad
--      (180) hat seinen eigenen atomaren Speed-Check.
--   2) profile_distance_km gibt nur noch 10-km-Stufen aus
--      (distance_bucket_km) und drosselt auf 10 Abfragen je Paar/Stunde.
--   3) get_nearby_profiles: Radius auf grobe Stufen quantisiert,
--      Ausgabe gebuckelt, Reihenfolge nicht mehr nach wahrer Distanz.
--   4) Der Purge-Job löscht zusätzlich location_checked_at.
-- =============================================================================

BEGIN;

-- =============================================================================
-- 1) Schreib-Guard: Rate-Limit + Plausibilitätscheck wiederhergestellt
-- =============================================================================
CREATE OR REPLACE FUNCTION public.guard_profile_location_snap()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_lat double precision;
  v_lng double precision;
  v_role text;
  v_elapsed interval;
  v_km double precision;
BEGIN
  -- Aus ungueltigen Werten darf keine Zeile entstehen. Ohne diese
  -- Pruefung wuerde snap_location_to_grid() auf NULL rechnen und die
  -- Zeile waere danach an den NOT NULL-Constraints gescheitert - mit
  -- einer Fehlermeldung, die nichts ueber die Ursache sagt.
  IF NEW.lat IS NULL OR NEW.lng IS NULL THEN
    RAISE EXCEPTION 'Standort ohne Koordinaten ist nicht erlaubt.'
      USING ERRCODE = '22004';
  END IF;

  IF NEW.lat < -90 OR NEW.lat > 90
     OR NEW.lng < -180 OR NEW.lng > 180 THEN
    RAISE EXCEPTION 'Koordinaten ausserhalb des gueltigen Bereichs: lat=%, lng=%',
      NEW.lat, NEW.lng USING ERRCODE = '22023';
  END IF;

  SELECT s.lat, s.lng INTO v_lat, v_lng
  FROM public.snap_location_to_grid(NEW.lat, NEW.lng) AS s;

  NEW.lat := v_lat;
  NEW.lng := v_lng;

  -- updated_at nicht nur per Default setzen: bei einem UPDATE soll man
  -- sehen, wann zuletzt gespeichert wurde, auch wenn der Client die
  -- Spalte nicht mitschickt.
  IF TG_OP = 'UPDATE' THEN
    NEW.updated_at := now();
  END IF;

  -- ---------------------------------------------------------------------
  -- TRIANGULATIONS-SCHUTZ (Audit 4, C1): wiederhergestellt aus 059.
  --
  -- Nur CLIENT-Rollen (JWT: authenticated/anon) werden gedrosselt und
  -- auf Plausibilitaet geprueft. service_role bleibt frei: der
  -- Edge-Function-Pfad (process-location-check, Migration 180) prueft
  -- die Geschwindigkeit atomar selbst und schreibt nur fuer den
  -- anfragenden Nutzer.
  --
  -- WARUM DER ROLLEN-CHECK: auth.role() liest die JWT-Rollen-Claim.
  -- Ohne sie wuerde das Limit auch den legitimen Check-in-Pfad der
  -- App treffen (der Edge Function-Pfad schreibt ueber service_role).
  -- ---------------------------------------------------------------------
  SELECT coalesce(
           nullif(current_setting('request.jwt.claim.role', true), ''),
           nullif(current_setting('request.jwt.claims', true) ->> 'role', ''),
           '')
    INTO v_role;
  IF v_role = 'authenticated' OR v_role = 'anon' THEN
    -- 5 Standort-Schreibvorgaenge pro Tag und Konto (wie 059).
    IF NOT public.consume_rate_limit(
         'loc_update:' || NEW.user_id::text, 5, 86400) THEN
      RAISE EXCEPTION 'location_rate_limited: Zu viele Standort-Aktualisierungen. Bitte spaeter erneut.'
        USING ERRCODE = 'check_violation';
    END IF;

    -- 300 km/h gegen den gespeicherten Vorgaengerstandort (wie 059).
    -- Beim INSERT ohne Vorgaengerzeile gibt es keine Basis - dann
    -- entfaellt die Pruefung (Erstplatzierung).
    IF TG_OP = 'UPDATE' AND OLD.lat IS NOT NULL AND OLD.lng IS NOT NULL THEN
      v_elapsed := now() - OLD.updated_at;
      IF v_elapsed > interval '0' THEN
        v_km := 6371.0 * acos(least(1.0,
          cos(radians(OLD.lat)) * cos(radians(NEW.lat))
          * cos(radians(NEW.lng) - radians(OLD.lng))
          + sin(radians(OLD.lat)) * sin(radians(NEW.lat))));
        IF v_km / (extract(epoch FROM v_elapsed) / 3600.0) > 300 THEN
          RAISE EXCEPTION 'location_implausible: Standortwechsel zu schnell (ueber 300 km/h) - verworfen.'
            USING ERRCODE = 'check_violation';
        END IF;
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_profile_location_snap
  ON public.profile_locations;

CREATE TRIGGER trg_profile_location_snap
  BEFORE INSERT OR UPDATE ON public.profile_locations
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_profile_location_snap();

COMMENT ON FUNCTION public.guard_profile_location_snap() IS
  '137: Setzt lat/lng auf das 5-km-Raster. 245: Client-Schreibzugriffe '
  'zusaetzlich auf 5/Tag limitiert (loc_update:) und gegen 300 km/h '
  'geprueft - der Triangulationsschutz aus 059, den 138 entfernt hatte. '
  'service_role bleibt frei (Edge-Function-Pfad hat eigenen Speed-Check).';

-- =============================================================================
-- 2) profile_distance_km: 10-km-Stufen + engeres Paar-Budget (H9/M2)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.profile_distance_km(p_other uuid)
RETURNS double precision
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path to 'public', 'pg_temp'
AS $function$
DECLARE
  v_distance float8;
  v_bucket_km int;
BEGIN
  IF auth.uid() IS NULL OR p_other IS NULL OR p_other = auth.uid() THEN
    RETURN NULL;
  END IF;

  -- Trilaterations-Schutz: wiederholte Abfragen gegen dasselbe Opfer.
  -- Audit 4 (M2): 60/h waren zu viel - fuer eine Triangulation genuegen
  -- 5-10 Messungen. Jetzt 10 je Paar und Stunde. FAIL-OPEN (109): kein
  -- Exception, nur NULL - der Rest der Seite funktioniert weiter.
  IF NOT public.consume_rate_limit(
       'dist_pair:' || auth.uid()::text || ':' || p_other::text, 10, 3600) THEN
    RETURN NULL;
  END IF;

  -- Einwilligung der ANDEREN Person. Ohne sie: keine Auskunft.
  --
  -- ZUSAETZLICH (v0.10.0, Migration 163): ein Minderjaehriger gibt
  -- auch dann keine Entfernung preis, wenn er die Einstellung
  -- gesetzt hat. Das Alter wird ueber profile_effective_age()
  -- bestimmt - das verifizierte, wenn es eins gibt, sonst das
  -- deklarierte (Migration 155).
  --
  -- FAIL-CLOSED: Das Alter wird HIER direkt aus birth_date und
  -- verified_age gebildet und nicht ueber public.profile_age()
  -- (das coalesct ein fehlendes Geburtsdatum auf den 01.01.2000 und
  -- damit auf 26 Jahre). Ein unbekanntes Alter gibt deshalb keine
  -- Entfernung preis.
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles o
     WHERE o.user_id = p_other
       AND o.show_distance
       AND coalesce(
             o.verified_age,
             CASE WHEN o.birth_date IS NOT NULL
                  THEN public.profile_age(o.birth_date) END
           ) >= 18
  ) THEN
    RETURN NULL;
  END IF;

  -- Rohe Distanz rechnen ...
  SELECT (6371 * acos(least(1.0,
             cos(radians(me.lat)) * cos(radians(o.lat))
             * cos(radians(o.lng) - radians(me.lng))
             + sin(radians(me.lat)) * sin(radians(o.lat))
           )))
    INTO v_distance
    FROM public.profile_locations me
    JOIN public.profile_locations o ON o.user_id = p_other
   WHERE me.user_id = auth.uid();

  -- ... und nur als 10-km-Stufe herausgeben (Audit 4, H9). Die Zusage
  -- der Datenschutzerklaerung ("nie ein Wert in Kilometern") gilt damit
  -- SERVERSEITIG - nicht nur im Client. Unter 5 km und ueber 100 km
  -- kommt distance_bucket_km ohne Zeile zurueck (NULL / "ueber 100").
  SELECT b.km INTO v_bucket_km
    FROM public.distance_bucket_km(v_distance) b;

  RETURN v_bucket_km::float8;
END;
$function$;

COMMENT ON FUNCTION public.profile_distance_km(uuid) IS
  'Die Entfernung zwischen dem Aufrufer und p_other - ausschliesslich '
  'als 10-km-Stufe (distance_bucket_km, Audit 4 H9). Unter 5 km NULL, '
  'ab 100 km als 100 ("ueber 100"). Paar-Budget 10/h (Audit 4 M2).';

-- =============================================================================
-- 3) get_nearby_profiles: kein Distanz-Orakel mehr (M1)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.get_nearby_profiles(max_km INT)
RETURNS TABLE(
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
  v_req_km   INT;
BEGIN
  IF NOT public.consume_rate_limit(
       'nearby_profiles:' || coalesce(auth.uid()::text, 'anon'), 60, 3600) THEN
    RAISE EXCEPTION 'rate_limited';
  END IF;

  -- Audit 4 (M1): Der Radius war in 1-km-Schritten waehlbar - die
  -- Listen-Mitgliedschaft war damit ein binaeres Distanz-Orakel mit
  -- 1-km-Aufloesung (binare Suche ueber max_km). Jetzt grobe Stufen:
  -- die Mitgliedschaft sagt hoechstens noch "innerhalb von 25/50/...".
  v_req_km := coalesce(max_km, 50);
  v_max_km := CASE
    WHEN v_req_km <= 10 THEN 10
    WHEN v_req_km <= 25 THEN 25
    WHEN v_req_km <= 50 THEN 50
    WHEN v_req_km <= 100 THEN 100
    ELSE 200
  END;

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
      (6371 * acos(least(1.0,
        cos(radians(viewer_lat))
        * cos(radians(l.lat))
        * cos(radians(l.lng) - radians(viewer_lng))
        + sin(radians(viewer_lat))
        * sin(radians(l.lat))
      ))) AS dist_raw,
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
    -- AUDIT 4 (H9): Ausgabe nur als 10-km-Stufe - der Rohteil bleibt
    -- in dist_raw fuer die Filterung, nie fuer die Ausgabe.
    CASE WHEN c.show_distance
          AND coalesce(c.age, 0) >= 18
         THEN (SELECT b.km FROM public.distance_bucket_km(c.dist_raw) b)
         ELSE NULL END AS distance_km,
    c.created_at, c.updated_at,
    c.mood
  FROM computed c
  WHERE c.dist <= v_max_km
  -- AUDIT 4 (M1): Die Reihenfolge war nach wahrer Distanz sortiert -
  -- schon die Position in der Liste verriet Abstandsverhaeltnisse,
  -- auch fuer Personen ohne show_distance. Jetzt: grobe Stufe, und
  -- innerhalb der Stufe eine tagesstabile Pseudo-Zufallsordnung.
  ORDER BY floor(c.dist / 10.0),
           md5(c.user_id::text || date_trunc('day', now())::text)
  LIMIT 200;
END;
$$;

COMMENT ON FUNCTION public.get_nearby_profiles(int) IS
  'Nah-Personenliste. Audit 4 (M1): Radius auf grobe Stufen quantisiert '
  '(10/25/50/100/200), Ausgabe nur als 10-km-Stufe (H9), Reihenfolge '
  'nicht mehr nach wahrer Distanz - die Liste darf kein Distanz-Orakel '
  'sein, auch nicht ueber die Sortierung.';

-- =============================================================================
-- 4) Purge-Job: auch location_checked_at mitnehmen (L2)
-- =============================================================================
DO $$
DECLARE
  v_jobid bigint;
  v_retention text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    RAISE NOTICE
      'pg_cron nicht verfuegbar - Standort-TTL muss manuell als Cron eingetragen werden.';
    RETURN;
  END IF;

  v_retention := COALESCE(
    (SELECT value FROM public.app_config WHERE key = 'location_retention_days'),
    '30');

  -- Alten Job abmelden, falls vorhanden (gleiches Muster wie 143).
  FOR v_jobid IN SELECT jobid FROM cron.job WHERE jobname = 'purge_stale_locations'
  LOOP
    PERFORM cron.unschedule(v_jobid);
  END LOOP;

  -- Einmalige Nachbereinigung: auch die verbliebenen Zeitstempel.
  UPDATE public.profiles
     SET location_checked_at = NULL
   WHERE location_checked_at IS NOT NULL
     AND location_checked_at < now() - (v_retention || ' days')::interval;

  -- Neuer Job: Standortzeilen UND der letzte Check-Zeitstempel
  -- verschwinden nach location_retention_days (Datenschutz-Zusage).
  PERFORM cron.schedule(
    'purge_stale_locations',
    '40 3 * * *',
    format(
      'DELETE FROM public.profile_locations WHERE updated_at < now() - interval ''%s days''; '
      'UPDATE public.profiles SET location_checked_at = NULL '
      'WHERE location_checked_at IS NOT NULL '
      'AND location_checked_at < now() - interval ''%s days''',
      v_retention,
      v_retention
    )
  );
END;
$$;

-- =============================================================================
-- Selbsttest: der Guard muss wieder drosseln und prüfen, die Ausgabe
-- muss gebuckelt sein. Fail-fast wie im Projekt ueblich.
-- =============================================================================
DO $$
DECLARE
  v_src text;
BEGIN
  SELECT prosrc INTO v_src
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'guard_profile_location_snap';
  IF v_src IS NULL THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: guard_profile_location_snap fehlt.';
  END IF;
  IF v_src NOT LIKE '%loc_update:%' THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: guard_profile_location_snap durosselt nicht (loc_update: fehlt).';
  END IF;
  IF v_src NOT LIKE '%location_implausible%' THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: kein Plausibilitaetscheck im Guard.';
  END IF;

  SELECT prosrc INTO v_src
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'profile_distance_km';
  IF v_src IS NULL THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: profile_distance_km fehlt.';
  END IF;
  IF v_src NOT LIKE '%distance_bucket_km(%' THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: profile_distance_km gibt Rohwerte aus.';
  END IF;
  IF v_src LIKE '%/ 5.0) * 5%' THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: profile_distance_km rundet wieder auf 5 km.';
  END IF;

  RAISE NOTICE 'Selbsttest 245 bestanden: Schreib-Guard durosselt, Ausgabe gebuckelt.';
END;
$$;

COMMIT;
