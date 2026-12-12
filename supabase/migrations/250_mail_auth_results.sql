-- =============================================================================
-- 250: DKIM/SPF-Ergebnis im Admin-Postfach (Security-Audit Teil 4: L-13)
-- =============================================================================
-- BEFUND (12.12.2026):
--
--   [LOW] L-13: Der Cloudflare-Mail-Worker leitete From/Subject roh an
--     mail-ingest weiter, ohne die Auth-Ergebnisse (DKIM/SPF/DMARC).
--     Ein gefälschter Absendername erschien damit unmarkiert im
--     Admin-Postfach - Sozial-Engineering gegen die Sichtung.
--
-- ÄNDERUNG: mail_messages.auth_results nimmt den Authentication-
--   Results-Kopf auf (gekuerzt). Der Worker liefert ihn mit, die
--   Admin-Oberfläche markiert nicht verifizierte Absender.
-- =============================================================================

BEGIN;

ALTER TABLE public.mail_messages
  ADD COLUMN IF NOT EXISTS auth_results text;

COMMENT ON COLUMN public.mail_messages.auth_results IS
  'Authentication-Results-Kopf (DKIM/SPF/DMARC) laut Mail-Transport '
  '(Audit 4, L-13). Ohne passende Ergebnisse ist der Absendername '
  'faelschbar - die Anzeige muss das markieren.';

COMMIT;
