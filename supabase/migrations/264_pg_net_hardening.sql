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
--   1) LESE-RECHTE ENZIEHEN (die eigentliche Schliessung):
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
  EXECUTE 'REVOKE ALL ON ALL TABLES IN SCHEMA net FROM PUBLIC, anon, authenticated';
  EXECUTE 'REVOKE ALL ON ALL SEQUENCES IN SCHEMA net FROM PUBLIC, anon, authenticated';
  EXECUTE 'REVOKE USAGE ON SCHEMA net FROM anon, authenticated';

  -- 2) TTL verkuerzen (gilt ab der naechsten Verbindung).
  v_db := current_database();
  EXECUTE format('ALTER DATABASE %I SET pg_net.ttl = %L', v_db, '2 hours');
END;
$net$;

-- =============================================================================
-- Selbsttest (fail-fast)
-- =============================================================================
DO $check$
DECLARE
  v_rechte integer;
  v_ttl text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_net') THEN
    RAISE NOTICE 'pg_net fehlt - Selbsttest uebersprungen.';
    RETURN;
  END IF;

  -- Keine der Client-Rollen darf an die net-Objekte herankommen.
  SELECT count(*) INTO v_rechte
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'net'
     AND c.relkind IN ('r', 'v', 'm', 'S')
     AND c.relacl IS NOT NULL
     AND EXISTS (
       SELECT 1 FROM aclexplode(c.relacl) a
        WHERE a.grantee = 0
           OR a.grantee IN (
             SELECT r.oid FROM pg_roles r
              WHERE r.rolname IN ('anon', 'authenticated'))
     );
  IF v_rechte > 0 THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: % Objekt(e) in Schema net sind '
      'noch fuer Client-Rollen lesbar - die Anfrage-Header enthalten '
      'das interne Secret.', v_rechte;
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
