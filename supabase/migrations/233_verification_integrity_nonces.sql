-- =============================================================================
-- 233_verification_integrity_nonces.sql
-- =============================================================================
-- SECURITY-AUDIT 08.12.2026 (H-4): Die Play-Integrity-Nonce war nicht an
-- den Nutzer gebunden.
--
-- VERIFIZIERTER ZUSTAND VORHER (verify-account/index.ts:280, 518-530):
--   req.nonce wurde gegen genau den Wert geprueft, den der Client IM
--   SELBEN Request mitgeschickt hat (body.integrityNonce). Die Nonce war
--   weder serverseitig ausgegeben, noch an user.id gebunden, noch
--   einmalig verbraucht - es gab nur einen 10-Minuten-Frische-Check.
--
-- DIE WIRKUNG: "Verifizierung als Dienstleistung". Ein einziges echtes
-- Play-Gerat erzeugt ein PLAY_RECOGNIZED-Verdict; Token + Nonce wurden
-- innerhalb von 10 Minuten fuer BELIEBIG VIELE Konten weitergereicht.
-- Jedes erhielt is_verified: true, weil die anderen Auto-Kriterien
-- (estimatedAge, faceCount, liveness) Client-Werte sind. Fuer eine
-- Dating-App mit Jugendschutz heisst das: das Verifizierungs-Badge war
-- kauflich.
--
-- LOESUNG: Die Noncen kommen ab jetzt vom Server (verify-account,
-- action "integrity_nonce"). Hier liegen nur die SHA-256-Hashes, jede
-- Nonce haengt an genau EINEM Nutzer und wird beim Verbrauch geloescht
-- (One-Shot). Die Tabelle ist fail-closed: keine Policies, keine
-- Client-Rechte - nur service_role (die Edge Function) sieht sie.
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.verification_integrity_nonces (
  nonce_hash text PRIMARY KEY,
  user_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL
);

COMMENT ON TABLE public.verification_integrity_nonces IS
  'Serverseitige Play-Integrity-Noncen (Audit H-4, 08.12.2026). Nur als '
  'SHA-256-Hash, an eine Nutzer-ID gebunden, einmalig und mit Ablauf. '
  'Zugriff ausschliesslich service_role (verify-account).';
COMMENT ON COLUMN public.verification_integrity_nonces.nonce_hash IS
  'SHA-256 der Nonce (hex). Die Nonce selbst liegt nie in der Datenbank.';
COMMENT ON COLUMN public.verification_integrity_nonces.expires_at IS
  'Fuenf Minuten nach Ausgabe. Danach unbrauchbar - der Verbrauch '
  'prueft das beim Loeschen mit.';

ALTER TABLE public.verification_integrity_nonces
  ENABLE ROW LEVEL SECURITY;

-- Fail-closed: KEINE Policies, KEINE Client-Rechte.
REVOKE ALL ON TABLE public.verification_integrity_nonces
  FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.verification_integrity_nonces TO service_role;

-- -----------------------------------------------------------------------------
-- BEWEIS (Fail-Fast)
-- -----------------------------------------------------------------------------
DO $check$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_tables
     WHERE schemaname = 'public'
       AND tablename = 'verification_integrity_nonces'
  ) THEN
    RAISE EXCEPTION 'Sicherheitscheck fehlgeschlagen: Tabelle verification_integrity_nonces fehlt.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public'
       AND tablename = 'verification_integrity_nonces'
  ) THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: verification_integrity_nonces hat Policies - die Tabelle muss fail-closed bleiben.';
  END IF;
  IF has_table_privilege('authenticated',
       'public.verification_integrity_nonces', 'SELECT')
     OR has_table_privilege('anon',
       'public.verification_integrity_nonces', 'SELECT') THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: Client-Rollen duerfen verification_integrity_nonces lesen.';
  END IF;
  IF NOT has_table_privilege('service_role',
       'public.verification_integrity_nonces', 'SELECT') THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: service_role darf verification_integrity_nonces nicht lesen.';
  END IF;
END$check$;
