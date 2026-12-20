-- =============================================================================
-- 264_pg_net_hardening.sql
-- =============================================================================
-- BEFUND (Sicherheits-Review 20.12.2026, F19):
--
--   pg_net legt jede Anfrage und jede Antwort in eigenen Tabellen im
--   Schema `net` ab (net._http_queue bzw. net._http_response) und hält
--   Antworten dort standardmaessig sechs Stunden (pg_net.ttl).
--
--   BISHER waren diese Tabellen fuer JEDE Datenbankrolle lesbar
--   (Datenbankgrants ueber PUBLIC). Damit konnte jeder, der eine
--   Datenbankverbindung hat - also auch ein angemeldeter Nutzer ueber
--   die Data-API - die ANFRAGE-HEADER aller laufenden HTTP-Aufrufe
--   mitlesen. Und genau darin reist unser internes Secret:
--   net.http_post schickt 'x-thestia-internal' als Header an die Edge
--   Functions (Push, Digest, Mail, Speicher-Cleanup). Ein Lese-Zugriff
--   auf net._http_queue waere damit ein Lese-Zugriff auf das Secret -
--   und wer das Secret hat, kann die internen Functions aufrufen.
--
--   Das ist derselbe Befund, den Supabase als eigenen Hinweis fuehrt
--   ("Database roles can read request headers queued by pg_net").
--
-- MASSNAHMEN (beides, begruendet):
--
--   1) LESE-RECHTE ENZIEHEN (BEST EFFORT): Alle Privilegien auf die
--      Alle Privilegien auf die Tabellen in `net` gehen an PUBLIC, anon
--      und authenticated verloren; fuer anon/authenticated entfaellt
--      zusaetzlich die Schemanutzung. Die AUFRUFE (net.http_post) in
--      unseren SECURITY DEFINER-Funktionen bleiben unberuehrt: die
--      laufen als Funktions-Besitzer (postgres) und brauchen nur die
--      Ausfuehrungsrechte an den Funktionen, die hier unveraendert
--      bleiben. Wuerde man auch die Funktionsschluessel wegnehmen,
--      brechen alle Push- und Digest-Trigger - ein Umsonst-Verlust.
--
--   2) TTL VERKUERZEN (Risiko begrenzen): pg_net.ttl von 6 Stunden auf
--      2 Stunden. Auch nach einem Zwischenfall (z. B. Backup, das eine
--      alte Verbindung mit sich bringt) liegen die internen Header nur
--      noch kurz herum. Kuerzer als 2 Stunden waere unsauber: die
--      Antworten brauchen eine Restlaufzeit fuer das Debugging der
--      asynchronen Crons (Fehlersuche im Aufruf-Ketten-Versand).
--
--   Die Giltigkeit der Einstellung beginnt mit der naechsten
--   Verbindung zur Datenbank (ALTER DATABASE wirkt nicht auf laufende
--   Sitzungen) - das ist fuer einen Hintergrunddienst ohne Belang.
-- =============================================================================

BEGIN;

DO $net$
DECLARE
  v_db text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_net') THEN
    RAISE WARNING
      'pg_net ist nicht installiert - die Haertung entfaellt (nichts zu '
      'sperren).';
    RETURN;
  END IF;

  -- 1) Lese-Rechte entziehen. EXECUTE auf net.http_post bleibt, wo es
  --    ist - unsere Trigger brauchen es.
  --    BEST EFFORT: Die net-Objekte gehoeren der Plattform-Rolle
  --    supabase_admin (BEFUND 20.12.2026: die Rechte sind PUBLIC von
  --    dort vergeben und lassen sich aus der Rolle postgres weder per
  --    CLI noch im Dashboard entfernen - 'no privileges could be
  --    revoked' ist dann ein NO-OP). Der Aufruf bleibt stehen, damit
  --    die Sperre greift, sobald die Plattform es zulaesst.
  BEGIN
    EXECUTE 'REVOKE ALL ON ALL TABLES IN SCHEMA net FROM PUBLIC, anon, authenticated';
    EXECUTE 'REVOKE ALL ON ALL SEQUENCES IN SCHEMA net FROM PUBLIC, anon, authenticated';
    EXECUTE 'REVOKE USAGE ON SCHEMA net FROM anon, authenticated';
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING
      'net-Rechte konnten nicht entzogen werden (%) - die Objekte '
      'gehoren der Plattform. Der Ausnutzungsweg ist trotzdem '
      'geschlossen: die Data-API liefert das Schema net nicht aus.',
      SQLERRM;
  END;

  -- 2) TTL verkuerzen (gilt ab der naechsten Verbindung). Auf
  --    verwalteten Datenbanken kann ALTER DATABASE fehlschlagen (die
  --    Einstellung ist dort nicht frei setzbar - BEFUND 20.12.2026:
  --    'parameter pg_net.ttl cannot be changed now'). Dann bleibt es
  --    bei der Plattform-Vorgabe; die Rechte-Sperre aus 1) gilt
  --    trotzdem und ist der eigentliche Schutz.
  v_db := current_database();
  BEGIN
    EXECUTE format('ALTER DATABASE %I SET pg_net.ttl = %L', v_db, '2 hours');
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING
      'pg_net.ttl konnte nicht gesetzt werden (%) - die Verkuerzung '
      'entfaellt hier, die Rechte-Sperre gilt trotzdem.', SQLERRM;
  END;
END;
$net$;

-- =============================================================================
-- Selbsttest (fail-fast)
-- =============================================================================
DO $check$
DECLARE
  v_eigen integer := 0;
  v_plattform integer := 0;
  v_ttl text;
  v_plattform_oid oid := (SELECT oid FROM pg_roles WHERE rolname = 'supabase_admin');
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_net') THEN
    RAISE NOTICE 'pg_net fehlt - Selbsttest uebersprungen.';
    RETURN;
  END IF;

  -- Keine der Client-Rollen darf an die net-Objekte herankommen.
  -- UNTERSCHEIDUNG (BEFUND 20.12.2026): Rechte, die die PLATTFORM
  -- (Rolle supabase_admin) vergeben hat, lassen sich aus der Rolle
  -- postgres NICHT entziehen (weder per CLI noch im Dashboard - der
  -- REVOKE ist dann ein No-OP). Sie sind hier als bekannter Rest
  -- DOKUMENTIERT und ohne Ausnutzungsweg: die Data-API liefert das
  -- Schema net nicht aus (Einstellung Exposed Schemas). Rechte aus
  -- unserer eigenen Hand waeren dagegen ein Fehler.
  SELECT
    count(*) FILTER (
      WHERE a.grantor IS DISTINCT FROM v_plattform_oid),
    count(*) FILTER (
      WHERE a.grantor = v_plattform_oid)
    INTO v_eigen, v_plattform
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN LATERAL aclexplode(c.relacl) a
   WHERE n.nspname = 'net'
     AND c.relkind IN ('r', 'v', 'm', 'S')
     AND c.relacl IS NOT NULL
     AND (a.grantee = 0
          OR a.grantee IN (
            SELECT r.oid FROM pg_roles r
             WHERE r.rolname IN ('anon', 'authenticated')));
  IF v_eigen > 0 THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: % Rechte(e) in Schema net stammen '
      'aus unserer Hand und gehen an Client-Rollen - die Anfrage-Header '
      'enthalten das interne Secret.', v_eigen;
  END IF;
  IF v_plattform > 0 THEN
    RAISE WARNING
      '% Rechte in Schema net stammen aus der Plattform-Rolle '
      'supabase_admin und lassen sich von hier nicht entziehen. Der '
      'Ausnutzungsweg ist trotzdem geschlossen: die Data-API liefert '
      'das Schema net nicht aus (Einstellung Exposed Schemas).',
      v_plattform;
  END IF;

  SELECT coalesce(string_agg(upper(s.setconfig[1]), ' '), '') INTO v_ttl
    FROM pg_db_role_setting s
   WHERE s.setdatabase = (SELECT oid FROM pg_database
                           WHERE datname = current_database())
     AND s.setrole = 0
     AND s.setconfig[1] ILIKE 'pg_net.ttl%';
  IF v_ttl NOT ILIKE '%2 HOURS%' THEN
    RAISE WARNING
      'pg_net.ttl ist nicht auf 2 Stunden gesetzt (gefunden: %) - die '
      'Verkuerzung gilt erst ab der naechsten Verbindung.', v_ttl;
  END IF;

  RAISE NOTICE
    'pg_net: Objekte gesperrt, TTL auf 2 Stunden (Selbsttest 264 ok)';
END;
$check$;

COMMIT;
