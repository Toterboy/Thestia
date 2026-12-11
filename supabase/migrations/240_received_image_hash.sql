-- =============================================================================
-- 240: Empfänger registriert den Bild-Hash mit (Security-Audit Teil 3, M-2)
-- =============================================================================
-- BEFUND: Bild-Meldungen (Edge Function report-image) verlangen den
-- Hash-Nachweis - ein Bild, das nicht in chat_image_hashes registriert
-- ist, kann nicht gemeldet werden. Registriert hat bisher NUR der
-- Sender (register_chat_image_hash). Ein gepatchter Client ließ die
-- Registrierung weg und machte sein missbräuchliches Bild damit
-- UNMELDEBAR - ausgerechnet für Missbrauchs- und Kinderschutz-Meldungen.
--
-- Jetzt registriert auch der EMPFÄNGER beim Eingang des Bildes. Die
-- Zeile hat dieselbe Richtung (sender_id = Absender des Bildes,
-- receiver_id = Empfänger) - beide Seiten tragen dasselbe Paar ein.
-- Der Hash allein ist es immer noch: kein Bild, keine Metadaten.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.register_received_chat_image_hash(
  p_sender_id uuid,
  p_photo_hash text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;
  IF p_sender_id = auth.uid() THEN
    RAISE EXCEPTION 'self_register';
  END IF;

  IF NOT public.consume_rate_limit(
    'imghash:' || auth.uid()::text, 50, 3600
  ) THEN
    RAISE EXCEPTION 'rate_limited';
  END IF;

  INSERT INTO public.chat_image_hashes (sender_id, receiver_id, photo_hash)
  VALUES (p_sender_id, auth.uid(), lower(trim(p_photo_hash)))
  ON CONFLICT (sender_id, receiver_id, photo_hash) DO NOTHING;
END;
$$;

REVOKE ALL ON FUNCTION public.register_received_chat_image_hash(uuid, text)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.register_received_chat_image_hash(uuid, text)
  TO authenticated;
