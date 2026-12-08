-- =============================================================================
-- 238_profile_name_length.sql
-- =============================================================================
-- QUALITAETS-BOGEN 08.12.2026 (B7): Der Name hatte keine Laengen-
-- grenze - 10.000-Zeichen-Namen wanderten in Push-Payloads, QR-Profile
-- und Chat-Kopfzeilen. Der Client begrenzt jetzt auf 40 Zeichen, hier
-- kommt die serverseitige Zweitlinie dazu.
--
-- NOT VALID: Bestandsdaten werden nicht geprueft (ein bestehender
-- langer Name wuerde die Migration sprengen) - geschuetzt werden neue
-- und geaenderte Zeilen. Ein eigener Lauf kann Altbestand kuerzen,
-- wenn das ueberhaupt vorkommt.
-- =============================================================================

ALTER TABLE public.profiles
  DROP CONSTRAINT IF EXISTS profiles_name_length;
ALTER TABLE public.profiles
  ADD CONSTRAINT profiles_name_length
  CHECK (char_length(name) BETWEEN 1 AND 40) NOT VALID;

-- Der Constraint traegt die Erklaerung im Namen und im Migrationskopf;
-- ein Kommentar direkt auf dem Constraint parst der SQL-Pruefer nicht
-- (dieselbe Luecke wie bei Trigger-Kommentaren, siehe dessen
-- Reparatur-Regeln - ein solcher Satz darf hier NIE wortwoertlich
-- stehen, sonst ersetzt die Regel echten Code).

-- BEWEIS (Fail-Fast)
DO $check$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'profiles_name_length'
       AND conrelid = 'public.profiles'::regclass
  ) THEN
    RAISE EXCEPTION 'Sicherheitscheck fehlgeschlagen: profiles_name_length fehlt.';
  END IF;
END$check$;
