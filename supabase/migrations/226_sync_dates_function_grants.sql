-- =============================================================================
-- 226_sync_dates_function_grants.sql
-- =============================================================================
-- Sicherheitspruefung vom 01.12.2026, Fund F5 (Server-Review).
--
-- DER BEFUND: Die beiden RPCs des Sync-Dates (Migration 223) sind ohne
-- REVOKE angelegt:
--
--   get_sync_date(bigint)
--   set_sync_date(bigint, text, timestamptz, boolean, boolean)
--
-- PostgreSQL vergibt EXECUTE standardmaessig an PUBLIC - das GRANT in
-- 223 nimmt das nicht weg, es addiert nur `authenticated`. Damit
-- koennen auch `anon` und `public` die Funktionen AUFRUFEN (nicht
-- sinnvoll benutzen: die Funktionen pruefen auth.uid() und die
-- Match-Zugehoerigkeit und werfen sonst). Das Werkzeug
-- tool/checks/check_function_grants.py meldet genau das - es war aber
-- bisher in KEINEM Gate verdrahtet und deshalb unsichtbar.
--
-- WARUM TROTZDEM BEHOBEN: Das Projekt hat die Regel "jede RPC sagt
-- selbst, wer sie aufrufen darf" (REVOKE ALL ... FROM PUBLIC, anon;
-- GRANT an die Rollen, die sie brauchen). Eine Funktion, die nur
-- zufaellig sicher ist, weil ihr Koerper prueft, ist eine zweite
-- Grenze zu wenig - wer den Koerper spaeter vereinfacht ("die Rollen
-- pruefen ja"), hat sofort ein Loch.
-- =============================================================================

REVOKE ALL ON FUNCTION public.get_sync_date(bigint) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_sync_date(bigint, text, timestamptz, boolean, boolean)
  FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.get_sync_date(bigint) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_sync_date(bigint, text, timestamptz, boolean, boolean)
  TO authenticated, service_role;
