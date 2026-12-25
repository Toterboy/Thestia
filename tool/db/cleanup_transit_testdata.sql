-- Raeumt die Testdaten des Live-Nachweises weg.
--
-- WOFUER: Der Live-Nachweis (test/chat/live_message_flow_test.dart) legt
-- ueber die echten RPCs echte Zeilen an: beidseitige Likes, einen Match
-- und eine Relay-Nachricht. Die Relay-Zeile raeumt der Test selbst ab
-- (relay_ack) - die Likes und der Match bleiben, weil die App keine
-- Funktion hat, sie zu loeschen.
--
-- Das Skript wird nach dem Testlauf aufgerufen. Die Konten-UUIDs sind
-- Betriebsgeheimnisse und stehen nicht im Repository (siehe
-- docs/betrieb/ADMIN-UUID.md, lokal) - sie werden als psql-Variablen
-- uebergeben, die Werte stehen in der .env (LIVE_KONTO_A/LIVE_KONTO_B):
--
--     psql "$SUPABASE_DB_URL" -v konto_a='<uuid-a>' -v konto_b='<uuid-b>' \
--       -f tool/db/cleanup_transit_testdata.sql
--
-- Ohne psql ersetzt tool/db/sql_mit_konten.py die Variablen selbst:
--
--     python tool/db/sql_mit_konten.py tool/db/cleanup_transit_testdata.sql
--
-- BEFUND (25.12.2026, "exit 3" im Schritt "Testdaten wegraeumen"):
-- psql ersetzt Variablen NICHT innerhalb eines $$-Blocks. Der alte
-- Kontroll-Block (DO $$ ... :'konto_a' ... $$) scheiterte deshalb unter
-- psql mit einem Syntaxfehler; ON_ERROR_STOP=1 machte daraus exit 3.
-- Weil der Fehler MITTEN in der Transaktion auftrat, rollte die ganze
-- Aufraum-Transaktion zurueck - es wurde nie etwas geloescht und die
-- Testdaten stapelten sich. Die Kontroll-Pruefung liest die Konten
-- deshalb jetzt ueber current_setting (die Werte werden VOR dem
-- $$-Block in die Sitzung gehoben) - so geht es ueber psql UND ueber
-- die Supabase-CLI.
--
-- OHNE ZEITFENSTER BEIM MATCH (25.12.2026): Das alte Fenster
-- ("nur die letzten 2 Stunden") liess aeltere Test-Matches fuer immer
-- liegen. Beide Konten sind Testpuppen - JEDES Match zwischen ihnen ist
-- Testdaten-Muell und darf weg.

BEGIN;

-- Die beidseitigen Likes der Testkonten.
DELETE FROM public.likes
 WHERE (user_id = :'konto_a'
        AND liked_user_id = :'konto_b')
    OR (user_id = :'konto_b'
        AND liked_user_id = :'konto_a');

-- Der Match zwischen den Testkonten.
DELETE FROM public.matches
 WHERE (user_one_id = :'konto_a'
        AND user_two_id = :'konto_b')
    OR (user_one_id = :'konto_b'
        AND user_two_id = :'konto_a');

-- Und was vom Relay noch liegen blieb.
DELETE FROM public.direct_message_relay
 WHERE (sender_id = :'konto_a'
        AND receiver_id = :'konto_b')
    OR (sender_id = :'konto_b'
        AND receiver_id = :'konto_a');

-- Die Konten-Werte in die Sitzung heben: psql ersetzt Variablen nicht
-- in einem $$-Block, current_setting liest sie dort aber zuverlaessig.
SELECT set_config('thestia.konto_a', :'konto_a', true),
       set_config('thestia.konto_b', :'konto_b', true);

-- Die Kontrolle: es darf nichts mehr da sein.
DO $$
DECLARE
  v_a uuid := current_setting('thestia.konto_a')::uuid;
  v_b uuid := current_setting('thestia.konto_b')::uuid;
  v_rest int;
BEGIN
  SELECT (SELECT count(*) FROM public.likes
           WHERE (user_id = v_a
                  AND liked_user_id = v_b)
              OR (user_id = v_b
                  AND liked_user_id = v_a))
       + (SELECT count(*) FROM public.matches
           WHERE (user_one_id = v_a
                  AND user_two_id = v_b)
              OR (user_one_id = v_b
                  AND user_two_id = v_a))
       + (SELECT count(*) FROM public.direct_message_relay
           WHERE (sender_id = v_a
                  AND receiver_id = v_b)
              OR (sender_id = v_b
                  AND receiver_id = v_a))
    INTO v_rest;

  IF v_rest > 0 THEN
    RAISE EXCEPTION 'Kontrolle fehlgeschlagen: % Testzeile(n) sind noch da', v_rest;
  END IF;
END;
$$;

COMMIT;
