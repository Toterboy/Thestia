-- =============================================================================
-- 253: profile_distance_km wieder VOLATILE (Audit 4, Nachtrag)
-- =============================================================================
-- BEFUND (12.12.2026, CI-Gate "STABLE-Funktionen schreiben nicht"):
--
--   Migration 245 baute profile_distance_km neu (10-km-Stufen) und
--   deklarierte es dabei wieder als STABLE - die Festlegung aus
--   Migration 221 (VOLATILE, weil consume_rate_limit in
--   public.rate_limit_hits schreibt) ging dabei verloren.
--
--   WARUM DAS KEINE KLEINIGKEIT IST: PostgREST führt STABLE-Aufrufe
--   in einer READ-ONLY-Transaktion aus - der Rate-Limit-Schreibversuch
--   bricht dann mit HTTP 405 ab ("cannot execute INSERT in a
--   read-only transaction"), still und mit einer Fehlermeldung, die
--   nichts über die Ursache sagt. Genau das hatte 221 schon einmal
--   repariert; der Neubau setzte den Fehler wieder auf.
--
-- ÄNDERUNG: ALTER FUNCTION ... VOLATILE (wie 221). Die Funktion
--   SCHREIBT (über consume_rate_limit) - VOLATILE ist die einzige
--   korrekte Deklaration.
-- =============================================================================

BEGIN;

ALTER FUNCTION public.profile_distance_km(uuid) VOLATILE;

COMMENT ON FUNCTION public.profile_distance_km(uuid) IS
  'Die Entfernung zwischen dem Aufrufer und p_other - ausschliesslich '
  'als 10-km-Stufe (distance_bucket_km, Audit 4 H9). Unter 5 km NULL, '
  'ab 100 km als 100 ("ueber 100"). Paar-Budget 10/h (Audit 4 M2). '
  'VOLATILE (253): consume_rate_limit schreibt - STABLE wuerde die '
  'PostgREST-Ausfuehrung in eine READ-ONLY-Transaktion legen (221).';

-- =============================================================================
-- Selbsttest (fail-fast)
-- =============================================================================
DO $$
DECLARE
  v_volatility text;
BEGIN
  SELECT p.provolatile INTO v_volatility
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'profile_distance_km';

  IF v_volatility IS NULL THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: profile_distance_km fehlt.';
  END IF;
  IF v_volatility <> 'v' THEN
    RAISE EXCEPTION 'Selbsttest fehlgeschlagen: profile_distance_km ist % (erwartet v/VOLATILE).', v_volatility;
  END IF;

  RAISE NOTICE 'Selbsttest 253 bestanden: profile_distance_km ist VOLATILE.';
END;
$$;

COMMIT;
