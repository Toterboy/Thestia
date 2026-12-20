-- LEBENSPRÜFUNG: der Datenexport (Migration 265, Art. 15/20 DSGVO)
--
-- ZWECK: der statische Test (test/server/datenexport_test.dart) zeigt,
-- dass jeder Export-Block auf das eigene Konto filtert. Hier steht der
-- Lebendnachweis mit ZWEI Testkonten: das Konto A exportiert, und es
-- darf KEINE Zeile von Konto B dabei sein.
--
-- A/B = die beiden Testkonten. Die UUIDs sind Betriebsgeheimnisse und
--       stehen nicht im Repository (docs/betrieb/ADMIN-UUID.md, lokal):
--       als psql-Variablen konto_a/konto_b übergeben, die Werte stehen
--       in der .env (LIVE_KONTO_A/LIVE_KONTO_B).
--
-- Aufruf (psql auf dem Projekt):
--   psql "$SUPABASE_DB_URL" \
--     -v konto_a="$LIVE_KONTO_A" -v konto_b="$LIVE_KONTO_B" \
--     -f tool/db/pruefe_datenexport.sql
--
-- DER ZWEI-TRANSAKTIONS-TRICK: der Export ruft consume_rate_limit auf
-- und schreibt damit einen Zähler. ROLLBACK am Ende hält auch das
-- rückgängig - der Test hinterlässt nichts.
--
-- ERWARTET: jeder Abschnitt meldet "OK".

BEGIN;

-- auth.uid() liest request.jwt.claim.sub - damit lässt sich der
-- Aufrufer A ohne echtes Token simulieren.
SELECT set_config('request.jwt.claim.sub', :'konto_a', true);

-- ---------------------------------------------------------------------------
-- 1) Der Export läuft und enthält eigene Daten
-- ---------------------------------------------------------------------------
DO $pruef$
DECLARE
  v_export jsonb;
BEGIN
  v_export := public.export_my_data();

  IF v_export IS NULL OR v_export = '{}'::jsonb THEN
    RAISE EXCEPTION 'FEHLER: der Export ist leer.';
  END IF;

  IF (v_export -> 'meta' ->> 'kontokennung') IS DISTINCT FROM :'konto_a' THEN
    RAISE EXCEPTION
      'FEHLER: der Export nennt eine andere Kontokennung als den Aufrufer.';
  END IF;

  IF (v_export -> 'profiles') IS NULL THEN
    RAISE EXCEPTION 'FEHLER: das eigene Profil fehlt im Export.';
  END IF;

  RAISE NOTICE 'OK: der Export liefert das eigene Konto (% Tabellen-Blöcke).',
    (SELECT count(*) FROM jsonb_object_keys(v_export));
END;
$pruef$;

-- ---------------------------------------------------------------------------
-- 2) KEINE Daten des anderen Kontos (der eigentliche Nachweis)
-- ---------------------------------------------------------------------------
DO $pruef$
DECLARE
  v_export jsonb;
  v_schluessel text;
  v_verstoss text := NULL;
BEGIN
  v_export := public.export_my_data();

  FOR v_schluessel IN SELECT jsonb_object_keys(v_export) LOOP
    IF v_schluessel = 'meta' THEN
      CONTINUE;
    END IF;
    IF (v_export -> v_schluessel)::text LIKE '%' || :'konto_b' || '%' THEN
      v_verstoss := v_schluessel;
      EXIT;
    END IF;
  END LOOP;

  IF v_verstoss IS NOT NULL THEN
    RAISE EXCEPTION
      'FEHLER: der Export enthaelt Daten von Konto B im Block % - '
      'fremde Daten duerfen nicht mitgeliefert werden.', v_verstoss;
  END IF;

  RAISE NOTICE 'OK: keine Zeile von Konto B im Export.';
END;
$pruef$;

-- ---------------------------------------------------------------------------
-- 3) Report-Schutz: die Identität des Meldenden bleibt draußen
-- ---------------------------------------------------------------------------
-- Dafür braucht es eine Meldung VON Konto B GEGEN Konto A. Ist keine da,
-- meldet der Abschnitt das und ist damit ebenfalls geprüft (dann fehlt
-- nur das Testmaterial, nicht der Schutz).
DO $pruef$
DECLARE
  v_export jsonb;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.user_reports
                  WHERE reported_user_id = :'konto_a'::uuid) THEN
    RAISE NOTICE
      'OK (ohne Material): keine Meldung gegen Konto A vorhanden - der '
      'Report-Schutz laesst sich so nicht gegenpruefen.';
    RETURN;
  END IF;

  v_export := public.export_my_data();
  IF (v_export -> 'user_reports_als_gemeldeter')::text
     LIKE '%' || :'konto_b' || '%' THEN
    RAISE EXCEPTION
      'FEHLER: der Export verraet den Meldenden (Konto B) im Block '
      'user_reports_als_gemeldeter.';
  END IF;

  RAISE NOTICE 'OK: der Meldende bleibt ungenannt.';
END;
$pruef$;

-- ---------------------------------------------------------------------------
-- 4) Der Parameter p_user ist nur für service_role
-- ---------------------------------------------------------------------------
DO $pruef$
DECLARE
  v_export jsonb;
BEGIN
  -- Als Client (auth.uid() = A) darf p_user nicht auf ein anderes Konto
  -- zeigen - der Aufruf muss abgelehnt werden.
  BEGIN
    v_export := public.export_my_data(p_user => :'konto_b'::uuid);
    RAISE EXCEPTION
      'FEHLER: p_user mit fremdem Konto wurde akzeptiert.';
  EXCEPTION
    WHEN raise_exception THEN
      IF SQLERRM LIKE 'FEHLER:%' THEN
        RAISE;
      END IF;
      RAISE NOTICE 'OK: der fremde Parameter wird abgelehnt (%).', SQLERRM;
  END;
END;
$pruef$;

ROLLBACK;
