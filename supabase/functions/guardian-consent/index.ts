// Supabase Edge Function: /guardian-consent
//
// Eltern-Erlaubnis fuer 16- und 17-Jaehrige (v0.10.0, Migration 165).
//
// ZWEI WEGE, DIE FUNKTION AUFGERUFEN WIRD:
//
// 1) INTERN aus der Datenbank (pg_cron / Trigger / RPC):
//    Der Header "x-thestia-internal" mit THESTIA_INTERNAL_SECRET.
//    Aktionen: send_consent_mail, send_confirmed_notice.
//    -> Die Datenbank uebergibt hier den Klartext-Token. Der Server
//       speichert nur den Hash; der Klartext existiert nur in dieser
//       Mail und im Speicher fuer den Versand.
//
// 2) OEFFENTLICH aus dem Eltern-Portal (passkey-assets/eltern.html):
//    Kein JWT - der Token in der URL IST die Berechtigung. Er ist
//    32 Byte Zufall, wird nur als SHA-256-Hash gespeichert und ist nach
//    24 Stunden gueltig.
//    Aktionen: confirm, settings, revoke.
//
// verify_jwt = false (supabase/config.toml) - beide Wege pruefen ihre
// Berechtigung selbst: intern ueber das Secret, oeffentlich ueber den
// Token (Rate-Limit pro IP dazu).

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.44.0";

const BREVO_API_KEY = Deno.env.get("BREVO_API_KEY") ?? "";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const INTERNAL_SECRET = Deno.env.get("THESTIA_INTERNAL_SECRET") ?? "";

// Das Eltern-Portal. Dort kann der Elternteil bestaetigen, einstellen
// und widerrufen.
// Der persoenliche Bereich des Elternteils. Die oeffentliche Seite
// fuer Eltern und Jugendliche liegt daneben unter /eltern.
const PORTAL_URL = "https://auth.thestia.de/eltern/einstellungen";

// Absender. Eine Elternmail kommt vom Support-Postfach, nicht vom
// Kinderschutz-Postfach: der Kinderschutz-Eingang ist fuer Meldungen
// ueber Kindesmissbrauch da, nicht fuer die Elternkorrespondenz.
const SENDER_EMAIL = "support@thestia.de";
const SENDER_NAME = "Thestia";

function _pickApiKey(autoDict: string, custom: string): string {
  const single = Deno.env.get(custom) ?? "";
  if (single.length > 0) return single;
  try {
    const dict = JSON.parse(Deno.env.get(autoDict) ?? "{}") as Record<
      string,
      unknown
    >;
    const named = dict["default"];
    if (typeof named === "string" && named.length > 0) return named;
  } catch (_) {}
  return "";
}

const SUPABASE_SERVICE_ROLE_KEY = _pickApiKey(
  "SUPABASE_SECRET_KEYS",
  "SUPABASE_SECRET_KEY",
);

const supabaseAdmin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
  auth: { autoRefreshToken: false, persistSession: false },
});

// ---------------------------------------------------------------------------
// Hilfsfunktionen
// ---------------------------------------------------------------------------

// OWASP-Check (16.12.2026): CORS war "*" - jede Webseite durfte
// aufrufen. Die Antworten selbst bleiben CORS-frei: die Kopfzeilen
// haengt corsAntwort() passend zur ANFRAGE an (Origin-Spiegelung).
function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

// Die Hosts des Eltern-Portals. Mit Access-Control-Allow-Credentials
// darf es KEIN "*" sein - die Origin wird deshalb gespiegelt.
const ERLAUBTE_URSPRUENGE = new Set([
  "https://thestia.de",
  "https://www.thestia.de",
  "https://auth.thestia.de",
]);

function istErlaubterUrsprung(origin: string): boolean {
  return origin !== "" && ERLAUBTE_URSPRUENGE.has(origin);
}

/** Haengt CORS passend zur Anfrage an (nie ein Stern, mit Credentials). */
async function corsAntwort(
  req: Request,
  antwort: Promise<Response>,
): Promise<Response> {
  const origin = req.headers.get("origin") ?? "";
  const basis = await antwort;
  const kopf = new Headers(basis.headers);
  if (istErlaubterUrsprung(origin)) {
    kopf.set("Access-Control-Allow-Origin", origin);
    kopf.set("Access-Control-Allow-Credentials", "true");
    kopf.set("Vary", "Origin");
    kopf.set(
      "Access-Control-Allow-Headers",
      "content-type, x-thestia-internal",
    );
    kopf.set("Access-Control-Allow-Methods", "POST, OPTIONS");
  } else {
    kopf.delete("Access-Control-Allow-Origin");
    kopf.delete("Access-Control-Allow-Credentials");
  }
  return new Response(basis.body, { status: basis.status, headers: kopf });
}

// OWASP-Check (16.12.2026): Das Session-Cookie des Eltern-Portals.
// Der Token aus der Mail wird EINMAL gegen dieses Cookie getauscht
// (action "exchange") - danach steht er nicht mehr in der URL und in
// keinem Link. HttpOnly (kein JS-Zugriff), Secure, SameSite=None (die
// Portalseite ruft eine ANDERE Domain auf - ohne None schickt der
// Browser das Cookie nicht mit; geschuetzt ist es durch die
// Praeflight-Pflicht von application/json und die Origin-Pruefung).
const SESSION_COOKIE = "thestia_guardian_session";
const SESSION_DAUER_S = 86400;

function cookieWert(token: string): string {
  return `v1.${
    btoa(token).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "")
  }`;
}

function cookieKopf(token: string): string {
  return `${SESSION_COOKIE}=${cookieWert(token)}; HttpOnly; Secure; ` +
    `SameSite=None; Path=/; Max-Age=${SESSION_DAUER_S}`;
}

function tokenAusCookie(req: Request): string {
  const roh = req.headers.get("cookie") ?? "";
  for (const teil of roh.split(";")) {
    const stuecke = teil.trim().split("=");
    if (stuecke[0] !== SESSION_COOKIE) continue;
    let wert = stuecke.slice(1).join("=").replace(/-/g, "+").replace(/_/g, "/");
    wert += "=".repeat((4 - (wert.length % 4)) % 4);
    try {
      return atob(wert);
    } catch (_) {
      return "";
    }
  }
  return "";
}

/** Zeitvergleicher Vergleich (nicht zeitkonstant genug fuer Passwoerter,
 *  aber besser als ein einfacher Vergleich fuer ein Secret). */
function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

// OWASP-Check (16.12.2026, A09): Security-Ereignisse werden
// PERSISTENT protokolliert (Migration 254), nicht nur in den
// Plattform-Logs. Feuer-und-vergiss: ein Protokolleintrag darf nie
// einen Hauptweg aufhalten oder abbrechen.
function merkeSecurityEvent(kind: string, detail: string, ip: string): void {
  supabaseAdmin.rpc("log_security_event", {
    p_kind: kind,
    p_detail: detail,
    p_ip: ip,
  }).then(() => {}).catch((e) =>
    console.error("guardian-consent: log_security_event:", e)
  );
}

function isInternal(req: Request): boolean {
  const header = req.headers.get("x-thestia-internal") ?? "";
  if (INTERNAL_SECRET === "" || header === "") return false;
  return timingSafeEqual(header, INTERNAL_SECRET);
}

/** HTML-Escaping. Der Betreff und die Inhalte enthalten Angaben aus der
 *  Datenbank (Name des Kindes) - die duerfen nicht als HTML interpretiert
 *  werden. */
function escapeHtml(s: string): string {
  return s
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

// In-Memory Rate-Limit fuer die oeffentlichen Portal-Aktionen.
// Der Token ist nicht erratbar, aber ein Rate-Limit kostet nichts und
// haelt einen Angreifer davon ab, die Endpunkte zu ueberfluten.
const rateMap = new Map<string, number[]>();
const RATE_LIMIT = 30;
const RATE_WINDOW_MS = 60 * 60 * 1000;

function isMemoryRateLimited(ip: string): boolean {
  const now = Date.now();
  const timestamps =
    rateMap.get(ip)?.filter((t) => now - t < RATE_WINDOW_MS) ?? [];
  timestamps.push(now);
  rateMap.set(ip, timestamps);
  return timestamps.length > RATE_LIMIT;
}

// AUDIT 4 (L-8): Das In-Memory-Limit ist bei jedem Cold Start wieder
// bei null - jeder andere Funktionsteil im Projekt nutzt die persistente
// RPC consume_rate_limit. Zweite, persistente Wand (fail-closed):
// doppelte Grenze, damit im Normalfall die In-Memory-Wall zuerst greift.
async function isPersistentRateLimited(ip: string): Promise<boolean> {
  try {
    const { data, error } = await supabaseAdmin.rpc("consume_rate_limit", {
      p_key: `guardian_portal:${ip}`,
      p_max_hits: 60,
      p_window_seconds: 3600,
    });
    if (error) {
      console.error("consume_rate_limit error (fail-closed):", error);
      return true;
    }
    return data !== true;
  } catch (e) {
    console.error("consume_rate_limit exception (fail-closed):", e);
    return true;
  }
}

// AUDIT 4 (L-7): Der Name des Jugendlichen ist eine Kind-Angabe und
// geht in den E-Mail-BETREFF. Zeilenumbrueche/Steuerzeichen raus,
// Laenge begrenzt - ein Betreff darf keine Mail-Header formen und
// keinen beliebigen Text tragen.
function sanitizeSubjectName(name: string): string {
  return name
    .replace(/[\r\n\t]+/g, " ")
    .replace(/[^\p{L}\p{N} .'\-]/gu, "")
    .trim()
    .slice(0, 40) || "Dein Kind";
}

function clientIp(req: Request): string {
  // BEFUND 04.11.2026: Der Header "x-client-ip" stand an erster
  // Stelle. Den setzt die Plattform NICHT - er ist eine
  // Vercel/Netlify-Konvention und kommt unveraendert vom Client. Mit
  // "x-client-ip: 1.2.3.4" pro Anfrage war das IP-Limit zu umgehen.
  //
  // cf-connecting-ip setzt Cloudflare bei JEDER Anfrage neu - den
  // kann der Client nicht mitbringen.
  const cf = req.headers.get("cf-connecting-ip");
  if (cf) return cf.trim().slice(0, 64);

  // x-forwarded-for: Cloudflare HAENGT die echte IP an. Der letzte
  // Eintrag ist damit der verlaessliche, der erste der vom Client
  // frei waehlbare. Es wird der letzte genommen.
  const forwarded = req.headers.get("x-forwarded-for");
  if (forwarded) {
    const teile = forwarded.split(",").map((t) => t.trim()).filter(Boolean);
    const letzter = teile[teile.length - 1];
    if (letzter) return letzter.slice(0, 64);
  }

  // Kein verlaesslicher Wert vorhanden. "unknown" ist hier der
  // SICHERE Fall: Alle Anfragen ohne IP teilen sich dann eine Bremse,
  // statt dass jede ihre eigene bekommt.
  return "unknown";
}

// ---------------------------------------------------------------------------
// Mailversand (Brevo)
// ---------------------------------------------------------------------------

async function sendMail(
  to: string,
  subject: string,
  htmlContent: string,
): Promise<boolean> {
  if (BREVO_API_KEY === "") {
    console.error("guardian-consent: BREVO_API_KEY fehlt - kein Versand.");
    return false;
  }
  const resp = await fetch("https://api.brevo.com/v3/smtp/email", {
    method: "POST",
    headers: {
      accept: "application/json",
      "api-key": BREVO_API_KEY,
      "content-type": "application/json",
    },
    body: JSON.stringify({
      sender: { email: SENDER_EMAIL, name: SENDER_NAME },
      to: [{ email: to }],
      subject,
      htmlContent,
      textContent: htmlContent
        .replace(/<br\s*\/?>/gi, "\n")
        .replace(/<\/?p[^>]*>/gi, "\n")
        .replace(/<[^>]+>/g, " "),
    }),
  });
  if (!resp.ok) {
    console.error(
      "guardian-consent: Brevo-Fehler",
      resp.status,
      await resp.text(),
    );
    return false;
  }
  return true;
}

function shell(title: string, body: string): string {
  return `<!DOCTYPE html>
<html lang="de">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escapeHtml(title)}</title>
</head>
<body style="margin:0;padding:0;background:#f4f0f7;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f4f0f7;padding:24px 12px">
<tr><td align="center">
<table role="presentation" width="600" cellpadding="0" cellspacing="0" style="max-width:600px;width:100%;background:#ffffff;border-radius:16px;overflow:hidden">
<tr><td style="background:#5b3fa8;padding:28px 30px">
  <h1 style="margin:0;color:#ffffff;font-size:22px;font-weight:700">${escapeHtml(title)}</h1>
</td></tr>
<tr><td style="padding:30px;color:#2d2d2d;font-size:15px;line-height:1.65">
${body}
</td></tr>
<tr><td style="background:#f7f5fa;padding:20px 30px">
  <p style="margin:0;color:#8b8b96;font-size:12px;line-height:1.6">
    Thestia &middot; Thoralf Illg &middot; Datenschutz: <a href="https://thestia.de/datenschutz" style="color:#5b3fa8">thestia.de/datenschutz</a>
    &middot; Kinderschutz: <a href="https://auth.thestia.de/kinderschutz" style="color:#5b3fa8">auth.thestia.de/kinderschutz</a>
  </p>
</td></tr>
</table>
</td></tr>
</table>
</body>
</html>`;
}

// ---------------------------------------------------------------------------
// Aktion 1: Mail an den Elternteil (intern)
// ---------------------------------------------------------------------------

async function sendConsentMail(
  guardianEmail: string,
  token: string,
  childName: string,
): Promise<boolean> {
  const link = `${PORTAL_URL}?token=${encodeURIComponent(token)}`;
  const html = shell(
    "Dein Kind möchte Thestia nutzen",
    `<p>Hallo,</p>
<p><strong>${escapeHtml(childName)}</strong> möchte Thestia nutzen. Thestia ist eine
Dating-App. Für 16- und 17-Jährige verlangt die App die Zustimmung der
Sorgeberechtigten.</p>

<p>Mit einem Klick bestätigst du, dass du Sorgeberechtigte oder Sorgeberechtigter
von ${escapeHtml(childName)} bist und dass ${escapeHtml(childName)} die App nutzen darf:</p>

<p style="margin:26px 0">
  <a href="${escapeHtml(link)}" style="display:inline-block;background:#5b3fa8;color:#ffffff;text-decoration:none;padding:14px 26px;border-radius:30px;font-weight:600">Freigabe bestätigen</a>
</p>

<p>Nach der Bestätigung kannst du im selben Bereich einstellen, wie oft du
benachrichtigt werden möchtest, ob die Nutzungszeit begrenzt wird, und eine
vierstellige PIN festlegen, mit der diese Einstellungen geschützt sind.
Du kannst die Freigabe jederzeit widerrufen - mit einem Klick, ohne Rückfrage.</p>

<div style="background:#f7f5fa;border-radius:10px;padding:14px 16px;margin:22px 0">
  <p style="margin:0 0 6px;color:#5b3fa8;font-size:13px;font-weight:600">Was wir dir schicken</p>
  <p style="margin:0;color:#55555f;font-size:14px;line-height:1.6">
  Wenn zwischen ${escapeHtml(childName)} und einer anderen Person ein Funke entsteht,
  bekommst du eine Nachricht - in dem Rhythmus, den du selbst wählst
  (täglich, wöchentlich, monatlich oder gar nicht). Wir schicken dir <strong>keine
  Namen, keine Profile und keine Inhalte</strong> der Nachrichten. Es gibt nur den
  Hinweis, dass ein Funke entstanden ist.
  </p>
</div>

<p style="color:#8b8b96;font-size:13px">Dieser Link enthält einen Zugangsschlüssel.
Bitte leite diese E-Mail nicht weiter. Der Link ist 24 Stunden gültig.</p>`,
  );
  return await sendMail(
    guardianEmail,
    `${sanitizeSubjectName(childName)} möchte Thestia nutzen - bitte bestätigen`,
    html,
  );
}

// ---------------------------------------------------------------------------
// Aktion 2: Hinweis an den Jugendlichen (intern)
// ---------------------------------------------------------------------------

async function sendConfirmedNotice(
  childUserId: string,
  childName: string,
): Promise<boolean> {
  const { data, error } = await supabaseAdmin.auth.admin.getUserById(
    childUserId,
  );
  if (error || !data?.user?.email) {
    console.error("guardian-consent: Kind-Mail ohne Adresse:", error);
    return false;
  }
  const html = shell(
    "Dein Elternteil hat bestätigt",
    `<p>Hallo ${escapeHtml(childName)},</p>
<p>Dein Elternteil hat die Freigabe bestätigt. Du kannst Thestia jetzt
vollständig nutzen.</p>

<p>In den <strong>Einstellungen unter „Kinderschutz &amp; Elternzugriff"</strong>
siehst du den Stand jederzeit. Dort kannst du den Elternzugriff auch selbst
beenden - oder, wenn du 18 wirst, entscheiden, wie lange er noch bestehen soll.</p>`,
  );
  return await sendMail(
    data.user.email,
    "Deine Eltern haben bestätigt",
    html,
  );
}

// ---------------------------------------------------------------------------
// Hauptfunktion
// ---------------------------------------------------------------------------

async function bearbeite(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") {
    // Die CORS-Kopfzeilen haengt corsAntwort() an.
    return new Response(null, { status: 204 });
  }
  if (req.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch (_) {
    return json({ error: "Invalid JSON" }, 400);
  }

  const action = String(body.action ?? "");

  // ---------------------------------------------------------------------
  // Interner Weg (Datenbank -> Function)
  // ---------------------------------------------------------------------
  if (isInternal(req)) {
    if (action === "send_consent_mail") {
      const guardianEmail = String(body.guardianEmail ?? "");
      const token = String(body.token ?? "");
      const childUserId = String(body.childUserId ?? "");
      if (!guardianEmail || !token || !childUserId) {
        return json({ error: "Missing fields" }, 400);
      }
      const { data: profile } = await supabaseAdmin
        .from("profiles")
        .select("name")
        .eq("user_id", childUserId)
        .maybeSingle();
      const childName = String(profile?.name ?? "Dein Kind")
        .split(" ")[0]
        .slice(0, 40);
      const sent = await sendConsentMail(guardianEmail, token, childName);
      return json({ ok: sent });
    }
    if (action === "send_confirmed_notice") {
      const childUserId = String(body.childUserId ?? "");
      if (!childUserId) return json({ error: "Missing fields" }, 400);
      const { data: profile } = await supabaseAdmin
        .from("profiles")
        .select("name")
        .eq("user_id", childUserId)
        .maybeSingle();
      const childName = String(profile?.name ?? "Dein Kind")
        .split(" ")[0]
        .slice(0, 40);
      const sent = await sendConfirmedNotice(childUserId, childName);
      return json({ ok: sent });
    }
    return json({ error: "Unknown action" }, 400);
  }

  // ---------------------------------------------------------------------
  // Oeffentlicher Weg (Eltern-Portal)
  // ---------------------------------------------------------------------
  // CSRF-KANTE (OWASP-Check 16.12.2026): die Portalseite sendet
  // application/json (Praeflight-Pflicht!) und einen Origin auf einem
  // der eigenen Hosts. Formulare und no-cors-Anfragen scheitern hier -
  // genau das war der CSRF-Vektor des Token-in-URL-Befunds.
  const contentType = req.headers.get("content-type") ?? "";
  const origin = req.headers.get("origin") ?? "";
  if (!contentType.includes("application/json")) {
    merkeSecurityEvent(
      "guardian_csrf",
      `content-type abgelehnt: ${contentType.slice(0, 40)}`,
      clientIp(req),
    );
    return json({ error: "unsupported_media_type" }, 415);
  }
  if (origin !== "" && !istErlaubterUrsprung(origin)) {
    merkeSecurityEvent(
      "guardian_origin",
      `origin abgelehnt: ${origin.slice(0, 60)}`,
      clientIp(req),
    );
    return json({ error: "forbidden_origin" }, 403);
  }

  if (
    isMemoryRateLimited(clientIp(req)) ||
    await isPersistentRateLimited(clientIp(req))
  ) {
    return json({ error: "rate_limited" }, 429);
  }

  // OWASP-Check: der Token kommt aus dem Body (alte Mail-Links) ODER
  // aus dem Session-Cookie (nach dem einmaligen Tausch).
  const token = String(body.token ?? "") || tokenAusCookie(req);
  if (token.length < 16) {
    merkeSecurityEvent("guardian_token", "Token fehlt oder zu kurz", clientIp(req));
    return json({ error: "invalid_token" }, 400);
  }

  if (action === "exchange") {
    // EINMALIGER TAUSCH des Mail-Tokens gegen das Session-Cookie.
    // Die GUELTIGKEIT prueft weiter jede Aktion selbst (die RPCs
    // kennen nur gueltig/ungueltig) - ein Cookie mit ungueltem Token
    // oeffnet also nichts. Antwortet NIE mit dem Token.
    return new Response(JSON.stringify({ ok: true }), {
      status: 200,
      headers: {
        "Content-Type": "application/json",
        "Set-Cookie": cookieKopf(token),
      },
    });
  }

  if (action === "confirm") {
    const { data, error } = await supabaseAdmin.rpc(
      "confirm_guardian_consent",
      { p_token: token },
    );
    if (error) {
      console.error("guardian-consent: confirm:", error);
      return json({ error: "server_error" }, 500);
    }
    // Die RPC antwortet mit {ok, error}. Sie unterscheidet bewusst NICHT
    // zwischen "unbekannter Token" und "abgelaufen" - nach aussen sieht
    // beides gleich aus.
    const ok = (data as { ok?: boolean } | null)?.ok === true;
    return json({ ok });
  }

  if (action === "status") {
    // Der Stand der elterlichen Einstellungen. Enthaelt KEINE Daten des
    // Kindes - nur den Freigabestand (Migration 166).
    const { data, error } = await supabaseAdmin.rpc(
      "guardian_portal_status",
      { p_token: token },
    );
    if (error) {
      console.error("guardian-consent: status:", error);
      return json({ error: "server_error" }, 500);
    }
    return json(data ?? { ok: false });
  }

  if (action === "settings") {
    const { data, error } = await supabaseAdmin.rpc(
      "set_guardian_portal_settings",
      {
        p_token: token,
        p_notify_enabled: body.notifyEnabled === true,
        p_notify_frequency: String(body.notifyFrequency ?? "weekly"),
        p_usage_limit_enabled: body.usageLimitEnabled === true,
        p_usage_start_min: body.usageStartMin === undefined ||
            body.usageStartMin === null
          ? null
          : Number(body.usageStartMin),
        p_usage_end_min: body.usageEndMin === undefined ||
            body.usageEndMin === null
          ? null
          : Number(body.usageEndMin),
        p_pin: body.pin === undefined || body.pin === null
          ? null
          : String(body.pin),
      },
    );
    if (error) {
      console.error("guardian-consent: settings:", error);
      return json({ error: "server_error" }, 500);
    }
    return json(data ?? { ok: false });
  }

  if (action === "revoke") {
    const { data, error } = await supabaseAdmin.rpc(
      "revoke_guardian_consent_by_token",
      { p_token: token },
    );
    if (error) {
      console.error("guardian-consent: revoke:", error);
      return json({ error: "server_error" }, 500);
    }
    return json(data ?? { ok: false });
  }

  return json({ error: "Unknown action" }, 400);
}

serve((req) => corsAntwort(req, bearbeite(req)));
