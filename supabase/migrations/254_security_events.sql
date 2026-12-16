-- Security-Events (OWASP-Check 16.12.2026, A09).
--
-- BEFUND: Fehlversuche und Verdachtsfaelle (ungueltige Tokens,
-- abgelehnte Urspruenge, gescheiterte Admin-Zugaenge) landeten bisher
-- nur in den Plattform-Logs - kurze Retention, kein Alerting, kein
-- Nachweis. Diese Tabelle haelt sie persistent.
--
-- ZUGRIFF: ausschliesslich service_role (die Edge Functions tragen
-- ein). Ohne GRANT kein Client-Zugriff, unabhaengig von RLS - das
-- Muster der Tabelle verification_video_keys (Migration 151).
--
-- PII: bewusst KEINE personenbezogenen Angaben - die IP ist auf
-- 64 Zeichen begrenzt, details sind Ereignistexte ohne Nutzerdaten.

create table if not exists security_events (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  kind text not null,
  detail text not null default '',
  ip text
);

comment on table security_events is
  'Security-Ereignisse (Fehlversuche, abgelehnte Anfragen). Nur service_role.';

-- RLS an, aber ohne Policies: selbst mit einem hypothetischen Grant
-- saehe kein Client etwas.
alter table security_events enable row level security;

revoke all on security_events from anon, authenticated;
revoke all on sequence security_events_id_seq from anon, authenticated;
grant all on security_events to service_role;
grant all on sequence security_events_id_seq to service_role;

-- Die Schreib-Schnittstelle: eine Funktion, damit auch Datenbank-
-- Trigger (ohne Service-Key) Ereignisse melden koennen.
create or replace function public.log_security_event(
  p_kind text,
  p_detail text default '',
  p_ip text default null
) returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into security_events (kind, detail, ip)
  values (
    left(coalesce(p_kind, 'unknown'), 64),
    left(coalesce(p_detail, ''), 300),
    nullif(left(coalesce(p_ip, ''), 64), '')
  );
exception when others then
  -- Ein Protokolleintrag darf nie einen Hauptweg abbrechen.
  null;
end;
$$;

comment on function public.log_security_event(text, text, text) is
  'Traegt ein Security-Event ein (fail-soft). Nur service_role.';

revoke all on function public.log_security_event(text, text, text)
  from public, anon, authenticated;
grant execute on function public.log_security_event(text, text, text)
  to service_role;
