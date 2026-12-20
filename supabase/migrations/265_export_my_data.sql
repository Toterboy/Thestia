-- =============================================================================
-- 265_export_my_data.sql
-- =============================================================================
-- BEFUND (Sicherheits-Review 20.12.2026, F9, Teil 1 - SERVER-WEG):
--
--   Es gibt keinen Weg, auf dem ein Nutzer ALLE eigenen Daten als Stueck
--   bekommt (Art. 15 Auskunft, Art. 20 Datenuebertragbarkeit). Die App
--   zeigt Ausschnitte (Funken, Einstellungen), aber keinen vollstaen-
--   digen, maschinenlesbaren Satz. Fuer Auskunftsersuchen bleibt damit
--   nur Handarbeit in der Datenbank - und jedes Mal die Gefahr, dabei
--   Daten Dritter mitzugeben.
--
-- WAS DIESE MIGRATION MACHT (Teil 1 von 2):
--
--   Die SECURITY DEFINER-RPC export_my_data() liefert JEDE eigene Zeile
--   der nutzerbezogenen Tabellen als ein JSON-Objekt (Schluessel =
--   Tabellenname). Die UI-Anbindung (Teil 2) kommt aus einem anderen
--   Arbeitsgang - hier steht der Server-Weg und seine Grenzen.
--
-- DIE REGELN:
--
--   * NUR EIGENE DATEN. Jeder Block filtert auf die Kontokennung des
--     Aufrufers (auth.uid()). Es gibt KEINE Admin-Ausnahme: ein Admin
--     exportiert ausschliesslich sein eigenes Konto
--     (is_current_user_admin kommt in dieser Funktion nicht vor - der
--     Selbsttest bricht ab, wenn das doch auftaucht).
--   * REPORT-SPALTEN BLEIBEN DRAUSSEN. Wo eine eigene Zeile die
--     Identitaet eines Meldenden oder eines Admins traegt (Migration
--     069/246/255), wird genau diese Spalte entfernt: der Gemeldete
--     darf den Meldenden nicht kennenlernen - auch nicht ueber den
--     Auskunftsweg. Das ist dokumentiert und im Zweifel ueber den
--     Kontaktweg nachweisbar (Identitaet bestaetigt, dann legt der
--     Betreiber vor).
--   * GEHEIMNISSE BLEIBEN DRAUSSEN: Token-Hash und PIN-Hash der
--     Elternfreigabe sind keine Daten des Nutzers, sondern die
--     Berechtigungsmittel der Eltern.
--   * BREMSE: 5 Exporte pro Stunde und Konto (consume_rate_limit).
--   * service_role intern: die Funktion ist SECURITY DEFINER (liest
--     wie die Datenbank selbst). Ueber service_role kann ein
--     Server-Prozess mit p_user gezielt das Konto eines Nutzers
--     exportieren - der Parameter ist fuer Clients gesperrt.
--
-- NICHT ENTHALTEN (bewusst, jeweils ohne Personenbezug oder ohne
-- eigene Zeile): app_config, quiz_questions, match_questions,
-- transit_tag_catalog (Katalogdaten), internal_secrets (Schluessel-
-- material des Servers), security_events/rate_limit_hits (Betriebs-
-- daten ohne Personenbezug nach der Kuerzung in 261), deleted_users
-- (nur der gesalzene Hash - ohne den Salt nicht einmal zuordenbar),
-- mail_messages (Posteingang des Betreibers), dating_hour_event
-- (Veranstaltungsdaten ohne Eigentuemer).
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.export_my_data(
  p_user uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_me    uuid;
  v_rolle text;
  v_erg   jsonb := '{}'::jsonb;
  v_teil  jsonb;
BEGIN
  v_me := auth.uid();

  -- Der Parameter p_user ist NUR fuer service_role: ein Client darf
  -- nicht das Konto eines anderen exportieren. Wer ohne JWT aufgerufen
  -- wird, bekommt ohne p_user gar nichts (fail-closed).
  IF v_me IS NULL THEN
    v_rolle := coalesce(
      nullif(current_setting('request.jwt.claim.role', true), ''), '');
    IF p_user IS NOT NULL AND v_rolle = 'service_role' THEN
      v_me := p_user;
    ELSE
      RAISE EXCEPTION 'not_authenticated';
    END IF;
  ELSIF p_user IS NOT NULL AND p_user <> v_me THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;

  IF v_me IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;

  -- Bremse gegen das Aussaugen per Skript.
  IF NOT public.consume_rate_limit(
       'export_my_data:' || v_me::text, 5, 3600) THEN
    RAISE EXCEPTION 'rate_limited';
  END IF;

  -- ------------------------------------------------------------------
  -- Konto und Profil
  -- ------------------------------------------------------------------

  -- Tabelle: profiles (das eigene Profil, vollstaendig)
  SELECT coalesce(jsonb_agg(to_jsonb(p)), '[]'::jsonb) INTO v_teil
    FROM public.profiles p
   WHERE p.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('profiles', v_teil);

  -- Tabelle: profile_locations (die eigenen Koordinaten)
  SELECT coalesce(jsonb_agg(to_jsonb(l)), '[]'::jsonb) INTO v_teil
    FROM public.profile_locations l
   WHERE l.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('profile_locations', v_teil);

  -- Tabelle: auth_devices (eigene Geraete)
  SELECT coalesce(jsonb_agg(to_jsonb(d)), '[]'::jsonb) INTO v_teil
    FROM public.auth_devices d
   WHERE d.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('auth_devices', v_teil);

  -- Tabelle: fcm_tokens (eigene Push-Token)
  SELECT coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) INTO v_teil
    FROM public.fcm_tokens t
   WHERE t.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('fcm_tokens', v_teil);

  -- Tabelle: prekeys (eigene Schluesselveroeffentlichungen)
  SELECT coalesce(jsonb_agg(to_jsonb(k)), '[]'::jsonb) INTO v_teil
    FROM public.prekeys k
   WHERE k.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('prekeys', v_teil);

  -- Tabelle: qr_share_codes (der eigene Kurzcode)
  SELECT coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) INTO v_teil
    FROM public.qr_share_codes q
   WHERE q.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('qr_share_codes', v_teil);

  -- Tabelle: user_mood (eigene Stimmung)
  SELECT coalesce(jsonb_agg(to_jsonb(m)), '[]'::jsonb) INTO v_teil
    FROM public.user_mood m
   WHERE m.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('user_mood', v_teil);

  -- ------------------------------------------------------------------
  -- Vermittlung: Likes, Funken, Listen
  -- ------------------------------------------------------------------

  -- Tabelle: likes (gesetzte und erhaltene Likes)
  SELECT coalesce(jsonb_agg(to_jsonb(l)), '[]'::jsonb) INTO v_teil
    FROM public.likes l
   WHERE l.user_id = v_me OR l.liked_user_id = v_me;
  v_erg := v_erg || jsonb_build_object('likes', v_teil);

  -- Tabelle: matches (eigene Funken, beide Seiten)
  SELECT coalesce(jsonb_agg(to_jsonb(m)), '[]'::jsonb) INTO v_teil
    FROM public.matches m
   WHERE m.user_one_id = v_me OR m.user_two_id = v_me;
  v_erg := v_erg || jsonb_build_object('matches', v_teil);

  -- Tabelle: match_bucket_list (eigene Eintraege der Erinnerungsliste)
  SELECT coalesce(jsonb_agg(to_jsonb(b)), '[]'::jsonb) INTO v_teil
    FROM public.match_bucket_list b
   WHERE b.created_by = v_me OR b.done_by = v_me;
  v_erg := v_erg || jsonb_build_object('match_bucket_list', v_teil);

  -- Tabelle: match_question_response (eigene Quiz-Antworten)
  SELECT coalesce(jsonb_agg(to_jsonb(r)), '[]'::jsonb) INTO v_teil
    FROM public.match_question_response r
   WHERE r.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('match_question_response', v_teil);

  -- Tabelle: match_quiz_attempts (eigene Quiz-Versuche)
  SELECT coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) INTO v_teil
    FROM public.match_quiz_attempts a
   WHERE a.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('match_quiz_attempts', v_teil);

  -- Tabelle: match_quiz_state (Quiz-Stand der eigenen Funken)
  SELECT coalesce(jsonb_agg(to_jsonb(s)), '[]'::jsonb) INTO v_teil
    FROM public.match_quiz_state s
   WHERE s.match_id IN (
     SELECT m.id FROM public.matches m
      WHERE m.user_one_id = v_me OR m.user_two_id = v_me);
  v_erg := v_erg || jsonb_build_object('match_quiz_state', v_teil);

  -- Tabelle: match_message_events (Ereignisse der eigenen Nachrichten)
  SELECT coalesce(jsonb_agg(to_jsonb(e)), '[]'::jsonb) INTO v_teil
    FROM public.match_message_events e
   WHERE e.sender = v_me;
  v_erg := v_erg || jsonb_build_object('match_message_events', v_teil);

  -- Tabelle: meet_intents (Treffe-Wuensche der eigenen Funken)
  SELECT coalesce(jsonb_agg(to_jsonb(i)), '[]'::jsonb) INTO v_teil
    FROM public.meet_intents i
   WHERE i.match_id IN (
     SELECT m.id FROM public.matches m
      WHERE m.user_one_id = v_me OR m.user_two_id = v_me);
  v_erg := v_erg || jsonb_build_object('meet_intents', v_teil);

  -- Tabelle: sync_dates (eigene Terminvorschlaege)
  SELECT coalesce(jsonb_agg(to_jsonb(s)), '[]'::jsonb) INTO v_teil
    FROM public.sync_dates s
   WHERE s.proposed_by = v_me OR s.accepted_by = v_me;
  v_erg := v_erg || jsonb_build_object('sync_dates', v_teil);

  -- Tabelle: blocked_users (eigene Sperren, beide Richtungen)
  SELECT coalesce(jsonb_agg(to_jsonb(b)), '[]'::jsonb) INTO v_teil
    FROM public.blocked_users b
   WHERE b.blocker = v_me OR b.blocked = v_me;
  v_erg := v_erg || jsonb_build_object('blocked_users', v_teil);

  -- ------------------------------------------------------------------
  -- Nachrichten (Chiffrat der eigenen Wege)
  -- ------------------------------------------------------------------

  -- Tabelle: direct_message_relay (eigene Chiffrate, beide Richtungen)
  SELECT coalesce(jsonb_agg(to_jsonb(r)), '[]'::jsonb) INTO v_teil
    FROM public.direct_message_relay r
   WHERE r.sender_id = v_me OR r.receiver_id = v_me;
  v_erg := v_erg || jsonb_build_object('direct_message_relay', v_teil);

  -- Tabelle: chat_image_hashes (Bild-Nachweise der eigenen Chats)
  SELECT coalesce(jsonb_agg(to_jsonb(h)), '[]'::jsonb) INTO v_teil
    FROM public.chat_image_hashes h
   WHERE h.sender_id = v_me OR h.receiver_id = v_me;
  v_erg := v_erg || jsonb_build_object('chat_image_hashes', v_teil);

  -- ------------------------------------------------------------------
  -- Moderation und Meldungen (MIT Report-Schutz)
  -- ------------------------------------------------------------------

  -- Tabelle: photo_moderation (die eigenen Bilder) - OHNE die
  -- Report-Spalten: wer gemeldet hat, geht den Gemeldeten nichts an
  -- (Migration 069/246/255).
  SELECT coalesce(
           jsonb_agg(
             to_jsonb(pm)
             - 'reporter_id' - 'report_reason' - 'report_details'
             - 'reported_image_path' - 'reviewed_by'),
           '[]'::jsonb) INTO v_teil
    FROM public.photo_moderation pm
   WHERE pm.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('photo_moderation', v_teil);

  -- Tabelle: user_reports_als_meldender (die eigenen Meldungen, voll)
  SELECT coalesce(jsonb_agg(to_jsonb(r)), '[]'::jsonb) INTO v_teil
    FROM public.user_reports r
   WHERE r.reporter_id = v_me::text;
  v_erg := v_erg || jsonb_build_object('user_reports_als_meldender', v_teil);

  -- Tabelle: user_reports_als_gemeldeter (Meldungen ueber einen selbst)
  -- - OHNE Meldenden und OHNE den Freitext der Meldung: beides kann den
  --   Meldenden erkennbar machen (Schutz der Meldenden, Migration 069).
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object(
               'id', r.id,
               'report_type', r.report_type,
               'status', r.status,
               'created_at', r.created_at,
               'rolle', 'gemeldet')),
           '[]'::jsonb) INTO v_teil
    FROM public.user_reports r
   WHERE r.reported_user_id = v_me;
  v_erg := v_erg || jsonb_build_object('user_reports_als_gemeldeter', v_teil);

  -- Tabelle: bug_reports (eigene Fehlerberichte)
  SELECT coalesce(jsonb_agg(to_jsonb(b)), '[]'::jsonb) INTO v_teil
    FROM public.bug_reports b
   WHERE b.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('bug_reports', v_teil);

  -- Tabelle: profile_photo_appeals (eigene Einsprueche) - OHNE
  -- decided_by (Admin-Handeln, kein Datum des Nutzers).
  SELECT coalesce(
           jsonb_agg(to_jsonb(a) - 'decided_by'),
           '[]'::jsonb) INTO v_teil
    FROM public.profile_photo_appeals a
   WHERE a.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('profile_photo_appeals', v_teil);

  -- Tabelle: profile_photo_hashes (eigene Bild-Hashes)
  SELECT coalesce(jsonb_agg(to_jsonb(h)), '[]'::jsonb) INTO v_teil
    FROM public.profile_photo_hashes h
   WHERE h.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('profile_photo_hashes', v_teil);

  -- Tabelle: profile_photo_reuse (Wiederverwendungen mit eigener Beteiligung)
  SELECT coalesce(jsonb_agg(to_jsonb(w)), '[]'::jsonb) INTO v_teil
    FROM public.profile_photo_reuse w
   WHERE w.first_user = v_me OR w.second_user = v_me;
  v_erg := v_erg || jsonb_build_object('profile_photo_reuse', v_teil);

  -- Tabelle: banned_emails (die eigene Sperrung) - OHNE banned_by.
  SELECT coalesce(
           jsonb_agg(to_jsonb(e) - 'banned_by'),
           '[]'::jsonb) INTO v_teil
    FROM public.banned_emails e
   WHERE e.email = (
     SELECT p.email FROM public.profiles p WHERE p.user_id = v_me);
  v_erg := v_erg || jsonb_build_object('banned_emails', v_teil);

  -- ------------------------------------------------------------------
  -- Dating Hour und Zufallschat
  -- ------------------------------------------------------------------

  -- Tabelle: dating_hour_participant (eigene Teilnahmen)
  SELECT coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) INTO v_teil
    FROM public.dating_hour_participant t
   WHERE t.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('dating_hour_participant', v_teil);

  -- Tabelle: dating_hour_last_prefs (eigene Einstellungen)
  SELECT coalesce(jsonb_agg(to_jsonb(p)), '[]'::jsonb) INTO v_teil
    FROM public.dating_hour_last_prefs p
   WHERE p.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('dating_hour_last_prefs', v_teil);

  -- Tabelle: dating_hour_session (eigene Sessions, beide Plaetze)
  SELECT coalesce(jsonb_agg(to_jsonb(s)), '[]'::jsonb) INTO v_teil
    FROM public.dating_hour_session s
   WHERE s.user_a = v_me OR s.user_b = v_me;
  v_erg := v_erg || jsonb_build_object('dating_hour_session', v_teil);

  -- Tabelle: random_chat_sessions (eigene Zufallschats, beide Plaetze)
  SELECT coalesce(jsonb_agg(to_jsonb(s)), '[]'::jsonb) INTO v_teil
    FROM public.random_chat_sessions s
   WHERE s.user_a = v_me OR s.user_b = v_me;
  v_erg := v_erg || jsonb_build_object('random_chat_sessions', v_teil);

  -- ------------------------------------------------------------------
  -- Transit
  -- ------------------------------------------------------------------

  -- Tabelle: transit_signals (eigene BLE-Signale)
  SELECT coalesce(jsonb_agg(to_jsonb(s)), '[]'::jsonb) INTO v_teil
    FROM public.transit_signals s
   WHERE s.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('transit_signals', v_teil);

  -- Tabelle: transit_presence (eigene Praesenz)
  SELECT coalesce(jsonb_agg(to_jsonb(p)), '[]'::jsonb) INTO v_teil
    FROM public.transit_presence p
   WHERE p.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('transit_presence', v_teil);

  -- Tabelle: transit_soft_pings (eigene Pings, beide Richtungen)
  SELECT coalesce(jsonb_agg(to_jsonb(p)), '[]'::jsonb) INTO v_teil
    FROM public.transit_soft_pings p
   WHERE p.sender = v_me OR p.recipient = v_me;
  v_erg := v_erg || jsonb_build_object('transit_soft_pings', v_teil);

  -- ------------------------------------------------------------------
  -- Elternaufsicht
  -- ------------------------------------------------------------------

  -- Tabelle: guardian_consents (die eigene Freigabe) - OHNE token_hash
  -- und pin_hash: das sind die Berechtigungsmittel der Eltern.
  SELECT coalesce(
           jsonb_agg(to_jsonb(g) - 'token_hash' - 'pin_hash'),
           '[]'::jsonb) INTO v_teil
    FROM public.guardian_consents g
   WHERE g.child_user_id = v_me;
  v_erg := v_erg || jsonb_build_object('guardian_consents', v_teil);

  -- Tabelle: guardian_consent_audit (Ereignisse der eigenen Freigabe)
  SELECT coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) INTO v_teil
    FROM public.guardian_consent_audit a
   WHERE a.child_user_id = v_me;
  v_erg := v_erg || jsonb_build_object('guardian_consent_audit', v_teil);

  -- Tabelle: guardian_notification_events (Benachrichtigungen zur Freigabe)
  SELECT coalesce(jsonb_agg(to_jsonb(e)), '[]'::jsonb) INTO v_teil
    FROM public.guardian_notification_events e
   WHERE e.child_user_id = v_me;
  v_erg := v_erg || jsonb_build_object('guardian_notification_events', v_teil);

  -- ------------------------------------------------------------------
  -- Verifikation
  -- ------------------------------------------------------------------

  -- Tabelle: verification_video_keys (der eigene Schluessel)
  SELECT coalesce(jsonb_agg(to_jsonb(k)), '[]'::jsonb) INTO v_teil
    FROM public.verification_video_keys k
   WHERE k.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('verification_video_keys', v_teil);

  -- Tabelle: verification_integrity_nonces (eigene Noncen)
  SELECT coalesce(jsonb_agg(to_jsonb(n)), '[]'::jsonb) INTO v_teil
    FROM public.verification_integrity_nonces n
   WHERE n.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('verification_integrity_nonces', v_teil);

  -- Tabelle: verification_media_access_log (Zugriffe auf DAS EIGENE
  -- Video) - OHNE admin_id: das ist die Kennung eines Admins.
  SELECT coalesce(
           jsonb_agg(to_jsonb(z) - 'admin_id'),
           '[]'::jsonb) INTO v_teil
    FROM public.verification_media_access_log z
   WHERE z.target_id = v_me;
  v_erg := v_erg || jsonb_build_object('verification_media_access_log', v_teil);

  -- Tabelle: profiles_age_audit (Aenderungen des eigenen Alters) - OHNE
  -- changed_by (kann die Kennung eines Admins sein), changed_role bleibt.
  SELECT coalesce(
           jsonb_agg(to_jsonb(a) - 'changed_by'),
           '[]'::jsonb) INTO v_teil
    FROM public.profiles_age_audit a
   WHERE a.user_id = v_me;
  v_erg := v_erg || jsonb_build_object('profiles_age_audit', v_teil);

  -- ------------------------------------------------------------------
  -- Betriebszaehler mit eigenem Bezug
  -- ------------------------------------------------------------------

  -- Tabelle: rate_limit_hits (nur die Zaehler, deren Schluessel die
  -- eigene Kontokennung traegt - keine Muster-Suche ueber E-Mails).
  SELECT coalesce(jsonb_agg(to_jsonb(z)), '[]'::jsonb) INTO v_teil
    FROM public.rate_limit_hits z
   WHERE position(v_me::text in z.bucket_key) > 0;
  v_erg := v_erg || jsonb_build_object('rate_limit_hits', v_teil);

  -- Der Kopf des Exports: was, wann, von wem.
  v_erg := v_erg || jsonb_build_object(
    'meta',
    jsonb_build_object(
      'exportiert_am', now(),
      'kontokennung', v_me,
      'hinweis',
        'Auskunft nach Art. 15 und Datenuebertragbarkeit nach Art. 20 '
        || 'DSGVO. Report-Spalten (Meldende, Admin-Kennungen) und '
        || 'Berechtigungsmittel der Eltern sind entfernt.'
    ));

  RETURN v_erg;
END;
$$;

COMMENT ON FUNCTION public.export_my_data(uuid) IS
  'Auskunft/Export: alle EIGENEN Zeilen der nutzerbezogenen Tabellen '
  'als JSON (Art. 15/20 DSGVO, Migration 265, BEFUND 20.12.2026 F9). '
  'Nur auth.uid() - keine Admin-Ausnahme. Report-Spalten, Admin-'
  'Kennungen und Eltern-PIN/-Token sind entfernt. p_user ist nur fuer '
  'service_role.';

REVOKE ALL ON FUNCTION public.export_my_data(uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.export_my_data(uuid)
  TO authenticated, service_role;

-- =============================================================================
-- Selbsttest (fail-fast)
-- =============================================================================
DO $check$
DECLARE
  v_quelle text;
  v_bloecke integer;
  v_ohne_filter integer;
BEGIN
  SELECT prosrc INTO v_quelle
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public'
     AND p.proname = 'export_my_data';

  IF v_quelle IS NULL THEN
    RAISE EXCEPTION 'Sicherheitscheck fehlgeschlagen: export_my_data fehlt.';
  END IF;

  -- Keine Admin-Ausnahme: ein Admin exportiert nur sein eigenes Konto.
  IF v_quelle ILIKE '%is_current_user_admin%'
     OR v_quelle ILIKE '%is_admin%' THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: export_my_data kennt eine '
      'Admin-Ausnahme - der Export darf NUR auth.uid() sehen.';
  END IF;

  -- Jeder Tabellen-Block muss auf die eigene Kontokennung filtern.
  -- (Das erste Stueck vor dem Tabellen-Marker ist der Funktionskopf.)
  SELECT count(*) INTO v_bloecke
    FROM unnest(string_to_array(v_quelle, '-- Tabelle:'))
         WITH ORDINALITY AS t(b, n)
   WHERE t.n > 1;
  SELECT count(*) INTO v_ohne_filter
    FROM unnest(string_to_array(v_quelle, '-- Tabelle:'))
         WITH ORDINALITY AS t(b, n)
   WHERE t.n > 1
     AND (t.b NOT LIKE '%v_me%' OR t.b NOT LIKE '%WHERE%');
  IF v_bloecke < 30 THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: nur % Tabellen im Export - die '
      'Auskunft waere unvollstaendig.', v_bloecke;
  END IF;
  IF v_ohne_filter > 0 THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: % Export-Block/Bloecke ohne '
      'Filter auf die eigene Kontokennung - fremde Daten wuerden '
      'mitgeliefert.', v_ohne_filter;
  END IF;

  IF has_function_privilege('anon', 'public.export_my_data(uuid)', 'EXECUTE')
     OR has_function_privilege(
       'authenticated', 'public.export_my_data(uuid)', 'EXECUTE') = false THEN
    RAISE EXCEPTION
      'Sicherheitscheck fehlgeschlagen: export_my_data hat die falschen '
      'Rollen - lesbar fuer authentifizierte, nie fuer anon.';
  END IF;

  RAISE NOTICE
    'Datenexport: % Tabellen, nur eigene Zeilen, keine Admin-Ausnahme '
    '(Selbsttest 265 ok)', v_bloecke;
END;
$check$;

COMMIT;
