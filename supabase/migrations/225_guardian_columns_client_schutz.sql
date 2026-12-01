-- =============================================================================
-- 225_guardian_columns_client_schutz.sql
-- =============================================================================
-- Sicherheitspruefung vom 01.12.2026, Fund F2.
--
-- DER BEFUND: Die sechs Guardian-Spalten auf profiles waren clientseitig
-- beschreibbar:
--
--   supervised, consent_state, consent_parent_ref, consent_verified_at,
--   consent_revoked_at, guardian_transition_done
--
-- Die Update-Policy von profiles (Migration 001/054) erlaubt es
-- `authenticated`, jede Spalte der EIGENEN Zeile zu schreiben, und der
-- Schutz-Trigger (156) deckt nur is_verified, is_location_suspicious,
-- birth_date, verification_status, verification_estimated_age und
-- verified_age ab. Ein Minderjaehriger konnte also per Data API
-- `consent_state = 'granted'` oder `supervised = false` selbst setzen -
-- entgegen dem Kommentar in Migration 165 ("der Wert wird nur
-- serverseitig gesetzt"). Die massgebliche Freigabe in
-- `guardian_consents` blieb davon unberuehrt (echte Freigabe-Faelschung
-- war nicht moeglich), aber `get_my_guardian_status()` liest
-- `profiles.consent_state` und gibt es an die App zurueck - die App und
-- Admin-Ansichten wurden belogen.
--
-- WARUM KEIN TRIGGER (sondern Rechte): Diese Spalten werden von
-- nutzeraufrufbaren SECURITY DEFINER-RPCs geschrieben
-- (request_guardian_consent, set_guardian_access_policy,
-- mark_guardian_transition_done u. a.). Ein Trigger, der den
-- JWT-Role-Claim prueft, wuerde GENAU DIESE Schreibvorgaenge
-- abblocken: die Session traegt weiter das JWT des Nutzers, auch wenn
-- die Funktion als Eigentuemer laeuft. Die Rollen-RECHTE unterscheiden
-- dagegen exakt: ein direktes UPDATE von PostgREST laeuft als
-- `authenticated` und wird abgewiesen, waehrend SECURITY DEFINER-
-- Funktionen als Eigentuemer (postgres) und die Edge Functions als
-- `service_role` unbeschraenkt bleiben.
--
-- Umgekehrt ist das auch die ehrliche Grenze des alten Zustands: die
-- Zusage "nur serverseitig" war bisher nur ein Kommentar.
-- =============================================================================

-- 1) Die sechs Spalten duerfen von Clients nicht geschrieben werden.
REVOKE UPDATE (
  supervised, consent_state, consent_parent_ref,
  consent_verified_at, consent_revoked_at, guardian_transition_done
) ON public.profiles FROM authenticated, anon;

-- 2) Die serverseitigen Schreiber behalten ihr Recht - explizit, damit
--    die Grenze nicht von Default-Grants abhaengt.
GRANT UPDATE (
  supervised, consent_state, consent_parent_ref,
  consent_verified_at, consent_revoked_at, guardian_transition_done
) ON public.profiles TO service_role;

-- 3) BEWEIS (Fail-Fast): Ohne die Rechte-Grenze wuerde dieser Block
--    das Einspielen abbrechen. Er prueft beide Seiten der Grenze:
--    Clients duerfen NICHT, service_role MUSS.
DO $$
DECLARE
  v_spalte text;
BEGIN
  FOREACH v_spalte IN ARRAY ARRAY[
    'supervised', 'consent_state', 'consent_parent_ref',
    'consent_verified_at', 'consent_revoked_at', 'guardian_transition_done'
  ] LOOP
    IF has_column_privilege('authenticated', 'public.profiles', v_spalte, 'UPDATE') THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: profiles.% ist clientseitig '
        'beschreibbar - die elterliche Aufsicht wuerde belogen.',
        v_spalte;
    END IF;
    IF NOT has_column_privilege('service_role', 'public.profiles', v_spalte, 'UPDATE') THEN
      RAISE EXCEPTION
        'Sicherheitscheck fehlgeschlagen: service_role darf profiles.% '
        'nicht schreiben - die Freigabe-RPCs wuerden brechen.',
        v_spalte;
    END IF;
  END LOOP;
END;
$$;

-- 4) Die Dokumentation der Grenze an den Spalten.
COMMENT ON COLUMN public.profiles.consent_state IS
  'Stand der elterlichen Einwilligung: none | pending | granted | revoked '
  '(v0.10.0, Migration 165). SCHUTZ (Migration 225): nur serverseitig '
  'beschreibbar - Clients bekommen beim UPDATE auf diese Spalte eine '
  'Berechtigungsmeldung.';
COMMENT ON COLUMN public.profiles.supervised IS
  'Das Konto steht unter Aufsicht der Sorgeberechtigten (v0.10.0, '
  'Migration 165). SCHUTZ (Migration 225): nur serverseitig beschreibbar.';
COMMENT ON COLUMN public.profiles.consent_parent_ref IS
  'Verweis auf den Einwilligungsdatensatz in guardian_consents - KEIN '
  'Konto des Elternteils (v0.10.0, Migration 165). SCHUTZ (Migration 225): '
  'nur serverseitig beschreibbar.';
COMMENT ON COLUMN public.profiles.consent_verified_at IS
  'Zeitpunkt der bestaetigten elterlichen Einwilligung (v0.10.0, Migration '
  '165). SCHUTZ (Migration 225): nur serverseitig beschreibbar.';
COMMENT ON COLUMN public.profiles.consent_revoked_at IS
  'Zeitpunkt des Widerrufs der elterlichen Einwilligung (v0.10.0, Migration '
  '165). SCHUTZ (Migration 225): nur serverseitig beschreibbar.';
COMMENT ON COLUMN public.profiles.guardian_transition_done IS
  'Der Screen zum 18. Geburtstag wurde gesehen. Bis dahin bleibt der '
  'Elternzugriff bestehen; danach entscheidet der Jugendliche '
  '(v0.10.0, Migration 165). SCHUTZ (Migration 225): nur serverseitig '
  'beschreibbar.';
