// Supabase Edge Function: /security-digest
//
// DAS SECURITY-ALERTING (Nutzerwunsch 18.12.2026, OWASP A09):
// Die Security-Events (Migration 254) sammeln sich in der Tabelle
// `security_events` - bisher ohne jede Wirkung, denn niemand sah sie
// an. Diese Funktion fasst die Ereignisse seit dem letzten Lauf
// zusammen und schickt sie als Mail an den Betreiber. Erst DADURCH
// wird aus dem Protokoll ein Alarm: häufen sich Fehlversuche, fällt
// es am nächsten Morgen auf, statt Wochen später.
//
// AUFRUF: nur aus der Datenbank (pg_cron -> run_security_digest ->
// net.http_post) mit dem internen Secret. verify_jwt = false in
// supabase/config.toml, die eigene Prüfung passiert hier (wie bei
// guardian-digest).
//
// NUR WENN ETWAS WAR: Gibt es keine Ereignisse, geht KEINE Mail raus -
// eine leere Meldung jeden Morgen wäre nur Lärm, und Lärm wird
// irgendwann ignoriert. Der Betreff nennt die Anzahl, damit auch ein
// Blick auf den Posteingang genügt.
//
// PII IN DER MAIL - UND WAS NICHT REINKOMMT:
//
//   Enthalten: die Art der Ereignisse, ihre Anzahl, die Ereignistexte
//   und die Zeitpunkte. Die IP-Adressen werden NUR GEKÜRZT gezeigt
//   (die ersten beiden Gruppen, der Rest ist "*") - als Fingerabdruck
//   für den Betreiber ausreicht, ohne eine Adresse zu protokollieren.
//
//   NICHT enthalten: Namen, E-Mail-Adressen, Nutzer-IDs oder Inhalte.
//   security_events selbst sind bewusst personenfrei (Migration 254) -
//   das bleibt in der Mail so.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.120.1";

const BREVO_API_KEY = Deno.env.get("BREVO_API_KEY") ?? "";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const INTERNAL_SECRET = Deno.env.get("THESTIA_INTERNAL_SECRET") ?? "";
const SENDER_EMAIL = "support@thestia.de";
const SENDER_NAME = "Thestia";
// An diese Adresse geht das Alerting. Das Support-Postfach liest der
// Betreiber selbst - wie auch die Pin-Rotation ihre Mails dorthin
// schickt (tool/release/pin_rotation_lauf.py). Das Moderations-Postfach
// ist für Meldungen über Inhalte zuständig, nicht für Betriebsalarme.
const BETREIBER_EMAIL = "support@thestia.de";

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

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

function escapeHtml(s: string): string {
  return s
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

// PII-REGEL (18.12.2026): Die IP geht nur gekürzt in die Mail.
// IPv4: die ersten beiden Gruppen bleiben, der Rest wird "*".
// Alles andere (IPv6, "unknown"): nur ein Anfangsstück, nie die ganze
// Adresse. Eine volle IP in einer Mail ist ein Personenbezug - und eine
// Mail liegt länger als das Protokoll.
function ipGekuerzt(ip: string): string {
  if (!ip) return "–";
  const teile = ip.split(".");
  if (teile.length === 4) return `${teile[0]}.${teile[1]}.*.*`;
  return `${ip.slice(0, 9)}…`;
}

interface SecurityEvent {
  kind: string;
  detail: string;
  ip: string | null;
  created_at: string;
}

// Die letzten Einträge, die die Mail im Detail zeigt. Die Übersicht
// zählt ALLE Ereignisse des Zeitraums - die Detailliste ist nur die
// Einsicht für den Betreiber.
const MAX_EINTRAEGE = 20;
// Die Obergrenze der gelesenen Zeilen: mehr als das sind keine
// "Ereignisse" mehr, sondern ein Angriff in Sicht - und die Summe
// steht trotzdem in der Mail.
const MAX_ZEILEN = 500;

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const header = req.headers.get("x-thestia-internal") ?? "";
  if (
    INTERNAL_SECRET === "" || header === "" ||
    !timingSafeEqual(header, INTERNAL_SECRET)
  ) {
    return json({ error: "Unauthorized" }, 401);
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch (_) {
    return json({ error: "Invalid JSON" }, 400);
  }

  // Der Zeitraum: standardmäßig die letzten 24 Stunden (einen
  // Tageslauf). Der Cron kann einen anderen Wert mitgeben - begrenzt
  // auf eine Woche, damit kein "seit Anbeginn" abgefragt wird.
  const roh = Number(body.windowHours ?? 24);
  const windowHours = Number.isFinite(roh) ? Math.min(Math.max(roh, 1), 168) : 24;
  const seit = new Date(Date.now() - windowHours * 3600_000).toISOString();

  const { data: rohEreignisse, error } = await supabaseAdmin
    .from("security_events")
    .select("kind, detail, ip, created_at")
    .gte("created_at", seit)
    .order("created_at", { ascending: false })
    .limit(MAX_ZEILEN);
  if (error) {
    console.error("security-digest: security_events lesen:", error);
    return json({ ok: false }, 502);
  }

  const alle: SecurityEvent[] = rohEreignisse ?? [];
  if (alle.length === 0) {
    // Nichts zu melden. Ohne Ereignisse schweigt der Digest - das ist
    // die gute Nachricht und braucht keine Mail.
    return json({ ok: true, skipped: true });
  }

  // Die Übersicht: wie oft welche Art. Sortiert nach Häufigkeit, damit
  // der häufigste Anlass zuerst ins Auge fällt.
  const nachArt = new Map<string, number>();
  for (const e of alle) {
    nachArt.set(e.kind, (nachArt.get(e.kind) ?? 0) + 1);
  }
  const uebersicht = [...nachArt.entries()].sort((a, b) => b[1] - a[1]);

  const gesamt = alle.length;
  const anzahl = gesamt === 1 ? "ein Ereignis" : `${gesamt} Ereignisse`;
  const zeitraum = windowHours === 24
    ? "24 Stunden"
    : `${windowHours} Stunden`;

  const artZeilen = uebersicht.map(([art, n]) =>
    `<tr>
  <td style="padding:6px 10px;color:#2d2d2d;font-size:14px">${
      escapeHtml(art)
    }</td>
  <td style="padding:6px 10px;color:#2d2d2d;font-size:14px;text-align:right">${n}</td>
</tr>`
  ).join("\n");

  const detailZeilen = alle.slice(0, MAX_EINTRAEGE).map((e) =>
    `<tr>
  <td style="padding:6px 10px;color:#55555f;font-size:12px;white-space:nowrap">${
      escapeHtml(e.created_at.replace("T", " ").slice(0, 16))
    } UTC</td>
  <td style="padding:6px 10px;color:#2d2d2d;font-size:12px">${
      escapeHtml(e.kind)
    }</td>
  <td style="padding:6px 10px;color:#55555f;font-size:12px">${
      escapeHtml((e.detail ?? "").slice(0, 120))
    }</td>
  <td style="padding:6px 10px;color:#8b8b96;font-size:12px">${
      escapeHtml(ipGekuerzt(e.ip ?? ""))
    }</td>
</tr>`
  ).join("\n");

  const html = `<!DOCTYPE html>
<html lang="de">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Thestia - Security-Digest</title>
</head>
<body style="margin:0;padding:0;background:#f4f0f7;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f4f0f7;padding:24px 12px">
<tr><td align="center">
<table role="presentation" width="600" cellpadding="0" cellspacing="0" style="max-width:600px;width:100%;background:#ffffff;border-radius:16px;overflow:hidden">
<tr><td style="background:#5b3fa8;padding:28px 30px">
  <h1 style="margin:0;color:#ffffff;font-size:22px;font-weight:700">Security-Digest</h1>
</td></tr>
<tr><td style="padding:30px;color:#2d2d2d;font-size:15px;line-height:1.65">
<p>In den letzten ${escapeHtml(zeitraum)} sind <strong>${escapeHtml(anzahl)}</strong> aufgelaufen.</p>

<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f7f5fa;border-radius:10px;margin:22px 0">
<tr><td style="padding:14px 16px">
  <p style="margin:0 0 8px 0;color:#55555f;font-size:13px;font-weight:700">Nach Art</p>
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0">
  ${artZeilen}
  </table>
</td></tr>
</table>

<p style="margin:0 0 8px 0;color:#55555f;font-size:13px;font-weight:700">Die letzten Einträge</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f7f5fa;border-radius:10px">
<tr>
  <th style="padding:6px 10px;color:#8b8b96;font-size:11px;text-align:left">Zeit</th>
  <th style="padding:6px 10px;color:#8b8b96;font-size:11px;text-align:left">Art</th>
  <th style="padding:6px 10px;color:#8b8b96;font-size:11px;text-align:left">Eintrag</th>
  <th style="padding:6px 10px;color:#8b8b96;font-size:11px;text-align:left">IP</th>
</tr>
${detailZeilen}
</table>

<div style="background:#f7f5fa;border-radius:10px;padding:14px 16px;margin:22px 0">
  <p style="margin:0;color:#55555f;font-size:14px;line-height:1.6">
  Die IP-Adressen erscheinen bewusst nur gekürzt. Solche Meldungen sind
  ein Hinweis für den Betrieb - kein Grund, Personen zu protokollieren.
  </p>
</div>
</td></tr>
<tr><td style="background:#f7f5fa;padding:20px 30px">
  <p style="margin:0;color:#8b8b96;font-size:12px;line-height:1.6">
    Thestia &middot; Thoralf Illg &middot; Datenschutz: <a href="https://thestia.de/datenschutz" style="color:#5b3fa8">thestia.de/datenschutz</a>
  </p>
</td></tr>
</table>
</td></tr>
</table>
</body>
</html>`;

  if (BREVO_API_KEY === "") {
    console.error("security-digest: BREVO_API_KEY fehlt - kein Versand.");
    return json({ ok: false, error: "missing_key" }, 500);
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
      to: [{ email: BETREIBER_EMAIL }],
      subject: gesamt === 1
        ? `Thestia Security-Digest: 1 Ereignis (${zeitraum})`
        : `Thestia Security-Digest: ${gesamt} Ereignisse (${zeitraum})`,
      htmlContent: html,
    }),
  });

  if (!resp.ok) {
    console.error(
      "security-digest: Brevo-Fehler",
      resp.status,
      await resp.text(),
    );
    return json({ ok: false }, 502);
  }

  return json({ ok: true, count: gesamt });
});
