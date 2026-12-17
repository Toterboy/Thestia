-- 257: Dienst-Rechte fuer app_config (Pin-Rotation)
--
-- BEFUND (18.12.2026): Der Pin-Rotations-Lauf (GitHub Actions) liest
-- und schreibt die app_config-Tabelle ueber die REST-API mit dem
-- Service-Schluessel (sb_secret_). Das schlug mit HTTP 403 fehl -
-- "erkannt, aber keine Rechte". Die Tabelle liegt seit 034 vor und
-- ihre Rechte kamen aus den Default-Privileges der damaligen Rolle;
-- ausdruecklich gesetzt wurde fuer service_role nie etwas (die
-- bisherigen Updates liefen bewusst per SQL im Dashboard - der
-- PostgREST-Weg wurde nie gebraucht und nie geprueft).
--
-- Jetzt ausdruecklich, mit Gegenprobe wie in 147 (ohne Grant kommt
-- bei korrekter Policy ein 42501 - das soll hier sofort auffallen).

BEGIN;

GRANT SELECT, INSERT, UPDATE ON public.app_config TO service_role;

DO $check$
BEGIN
  IF NOT has_table_privilege('service_role', 'public.app_config'::regclass, 'SELECT')
     OR NOT has_table_privilege('service_role', 'public.app_config'::regclass, 'INSERT')
     OR NOT has_table_privilege('service_role', 'public.app_config'::regclass, 'UPDATE') THEN
    RAISE EXCEPTION 'Grants fuer app_config fehlen - die Pin-Rotation kann die '
      'Tabelle dann nicht lesen/schreiben.';
  END IF;
END;
$check$;

COMMIT;
