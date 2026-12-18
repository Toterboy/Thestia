-- Raeumt die Testdaten des Live-Nachweises weg.
--
-- WOFUER: Der Live-Nachweis (test/live_message_flow_test.dart) legt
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

BEGIN;

-- Die beidseitigen Likes der Testkonten.
DELETE FROM public.likes
 WHERE (user_id = :'konto_a'
        AND liked_user_id = :'konto_b')
    OR (user_id = :'konto_b'
        AND liked_user_id = :'konto_a');

-- Der daraus entstandene Match.
DELETE FROM public.matches
 WHERE ((user_one_id = :'konto_a'
        AND user_two_id = :'konto_b')
     OR (user_one_id = :'konto_b'
         AND user_two_id = :'konto_a'))
   AND created_at > now() - interval '2 hours';

-- Und was vom Relay noch liegen blieb.
DELETE FROM public.direct_message_relay
 WHERE (sender_id = :'konto_a'
        AND receiver_id = :'konto_b')
    OR (sender_id = :'konto_b'
        AND receiver_id = :'konto_a');

-- Die Kontrolle: es darf nichts mehr da sein.
DO $$
DECLARE
  v_rest int;
BEGIN
  SELECT (SELECT count(*) FROM public.likes
           WHERE (user_id = :'konto_a'
                  AND liked_user_id = :'konto_b')
              OR (user_id = :'konto_b'
                  AND liked_user_id = :'konto_a'))
       + (SELECT count(*) FROM public.matches
           WHERE ((user_one_id = :'konto_a'
                   AND user_two_id = :'konto_b')
               OR (user_one_id = :'konto_b'
                   AND user_two_id = :'konto_a'))
             AND created_at > now() - interval '2 hours')
       + (SELECT count(*) FROM public.direct_message_relay
           WHERE (sender_id = :'konto_a'
                  AND receiver_id = :'konto_b')
              OR (sender_id = :'konto_b'
                  AND receiver_id = :'konto_a'))
    INTO v_rest;

  IF v_rest > 0 THEN
    RAISE EXCEPTION 'Kontrolle fehlgeschlagen: % Testzeile(n) sind noch da', v_rest;
  END IF;
END;
$$;

COMMIT;
