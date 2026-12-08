-- =============================================================================
-- 231_service_only_rate_limit_and_ban_oracle.sql
-- =============================================================================
-- SECURITY-AUDIT 08.12.2026, Teil 1 (Backend / Authorisierung).
--
-- BEFUND H-2 (verifiziert): `consume_rate_limit` war für die Rolle
-- "authenticated" ausführbar - ein Cross-User-DoS-Werkzeug.
--
-- Der Weg dahin:
--   * 042_security_followup.sql:71-75 entzieht die Funktion bewusst
--     ALLEN Client-Rollen. Nur Edge Functions (service_role) dürfen
--     Zähler füllen.
--   * 123_revoke_public_execute.sql führt sie in der Allowlist
--     (Zeile 82) und vergibt EXECUTE zusätzlich an "authenticated"
--     (Zeile 92-93).
--   * Kein späterer Sweep (147/156/192/199) hat das zurückgenommen.
--
-- DIE WIRKUNG: Die Bucket-Keys sind vorhersagbar und enthalten fremde
-- User-IDs (z. B. 'likes_hourly:<uuid>', 'admin-review:<uuid>',
-- 'nearby_profiles:<uuid>'). Die getroffenen Zähler zählen unabhaengig
-- vom mitgelieferten p_max_hits - ein beliebiger Angemeldeter kann also
-- fremde Buckets gezielt füllen und damit beim Opfer das Liken, die
-- Discovery, die Entfernungsanzeige und (für Admins) die
-- Verifikations-Moderation (60/h) abschalten.
--
-- BEFUND M-1 (verifiziert): Derselbe Allowlist-Sweep hat auch
-- `is_email_banned` wieder freigegeben - 045_ban_emails.sql:53-54
-- hatte es ausdrücklich service_role-only gestellt. Damit kann jeder
-- Angemeldete die Ban-Listen-Abfrage unbegrenzt fahren und erfährt,
-- wer aus der App gesperrt wurde (Personen-Orakel). Genau das wollte
-- 127_remaining_db_hardening.sql mit `check_email_ban_status` (30/h,
-- auf das reine Flag reduziert) verhindern.
--
-- LÖSUNG: Beide Funktionen zurück auf service_role-only. Der
-- Fail-Fast-Beweis unten bricht die Migration ab, wenn die Rollen
-- nicht so stehen - und tool/checks/check_function_grants.py (neue
-- Liste AUTH_VERBOTEN) meldet jede zukünftige Rückkehr in die
-- Allowlist, bevor sie live geht.
-- =============================================================================

REVOKE EXECUTE ON FUNCTION public.consume_rate_limit(text, integer, integer)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.consume_rate_limit(text, integer, integer)
  TO service_role;

REVOKE EXECUTE ON FUNCTION public.is_email_banned(text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.is_email_banned(text)
  TO service_role;

-- -----------------------------------------------------------------------------
-- BEWEIS (Fail-Fast)
-- -----------------------------------------------------------------------------
DO $check$
BEGIN
  IF has_function_privilege(
       'authenticated', 'public.consume_rate_limit(text, integer, integer)',
       'EXECUTE') THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: consume_rate_limit ist wieder fuer authenticated ausfuehrbar.';
  END IF;
  IF has_function_privilege(
       'anon', 'public.consume_rate_limit(text, integer, integer)',
       'EXECUTE') THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: consume_rate_limit ist fuer anon ausfuehrbar.';
  END IF;
  IF NOT has_function_privilege(
       'service_role', 'public.consume_rate_limit(text, integer, integer)',
       'EXECUTE') THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: service_role darf consume_rate_limit nicht ausfuehren.';
  END IF;
  IF has_function_privilege(
       'authenticated', 'public.is_email_banned(text)', 'EXECUTE') THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: is_email_banned ist wieder fuer authenticated ausfuehrbar.';
  END IF;
  IF NOT has_function_privilege(
       'service_role', 'public.is_email_banned(text)', 'EXECUTE') THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: service_role darf is_email_banned nicht ausfuehren.';
  END IF;
END$check$;

COMMENT ON FUNCTION public.consume_rate_limit(text, integer, integer) IS
  'Drossel-Zaehler. NUR service_role (Edge Functions + interne Aufrufe '
  '(SECURITY DEFINER)). Der Audit-Befund H-2 (08.12.2026): authenticated '
  'konnte fremde Buckets fuellen (123-Allowlist).';
COMMENT ON FUNCTION public.is_email_banned(text) IS
  'Ban-Listen-Abfrage. NUR service_role (handle_new_user-Trigger). Der '
  'Audit-Befund M-1 (08.12.2026): authenticated konnte die Liste '
  'abfragen (123-Allowlist). Fuer die App gibt es check_email_ban_status.';
