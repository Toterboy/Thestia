// Edge Function: notify-moderation
//
// Betreiber-Mail bei jeder Nutzer-Meldung (user_reports).
//
// BEFUND (Security-Audit Teil 4, H6): user_reports (Harassment,
// wrongAge, fakeProfile, childSafety) erzeugten KEINERLEI
// Benachrichtigung - kein Trigger, kein Push, keine Mail. Die Zusage
// "gesondert und vorrangig bearbeitet" hing allein davon ab, dass
// jemand den Admin-Screen öffnet. Ein Kinderschutz-Fall am Sonntagabend
// blieb unsichtbar.
//
// Ablauf:
//  1. DB-Trigger notify_user_report_trigger (Migration 246) ruft diese
//     Function bei jedem INSERT auf user_reports auf.
//  2. Die Function sendet eine Mail an die Moderations-Adresse (Brevo).
//     Kinderschutz-Typen (childSafety, wrongAge) stehen VORRANGIG im
//     Betreff - genau wie auf kinderschutz.html zugesagt.
//
// Secrets: THESTIA_INTERNAL_SECRET (muss zum Vault-Secret
// 'thestia_internal_secret' passen), BREVO_API_KEY (Pflicht),
// MODERATION_EMAIL (Default s.u.).

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.44.0";

const MODERATION_EMAIL = Deno.env.get("MODERATION_EMAIL") ?? "moderation@thestia.de";
const BREVO_API_KEY = Deno.env.get("BREVO_API_KEY") ?? "";
const THESTIA_INTERNAL_SECRET = Deno.env.get("THESTIA_INTERNAL_SECRET") ?? "";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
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

const SUPABASE_SERVICE_ROLE_KEY = _pickApiKey("SUPABASE_SECRET_KEYS", "SUPABASE_SECRET_KEY");

const supabaseAdmin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
  auth: { autoRefreshToken: false, persistSession: false },
});

// Die sieben zulässigen Melde-Typen (report_models.dart / Migration 156).
const ERLAUBTE_TYPEN = new Set([
  "harassment",
  "fakeProfile",
  "wrongAge",
  "childSafety",
  "spam",
  "inappropriateContent",
  "other",
]);

// Vorrangig zu bearbeiten: die auf kinderschutz.html zugesagten Typen.
const VORRANG = new Set(["childSafety", "wrongAge"]);

function escapeHtml(s: string): string {
  return s
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

// Persistentes Rate-Limit (fail-closed): auch direkt eingefügte
// user_reports-Zeilen dürfen nicht als Mail-Sturm enden. Im normalen
// Weg (submit_report: 5/h + 24h-Dedup) greift das nie.
async function isPersistentRateLimited(reporterId: string): Promise<boolean> {
  try {
    const { data, error } = await supabaseAdmin.rpc("consume_rate_limit", {
      p_key: `notify_moderation:${reporterId}`,
      p_max_hits: 20,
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

serve(async (req) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405,
      headers: { "Content-Type": "application/json" },
    });
  }

  // Nur der DB-Trigger ruft auf - geprüft gegen das interne Secret.
  const internal = req.headers.get("x-thestia-internal") ?? "";
  if (
    THESTIA_INTERNAL_SECRET.length === 0 ||
    !timingSafeEqual(internal, THESTIA_INTERNAL_SECRET)
  ) {
    return new Response(JSON.stringify({ error: "unauthorized" }), {
      status: 401,
      headers: { "Content-Type": "application/json" },
    });
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch (_) {
    return new Response(JSON.stringify({ error: "invalid json" }), {
      status: 400,
      headers: { "Content-Type": "application/json" },
    });
  }

  const reportType = String(body.report_type ?? "other");
  const reportId = String(body.report_id ?? "");
  const reportedUserId = String(body.reported_user_id ?? "unbekannt");
  const reporterId = String(body.reporter_id ?? "unbekannt");
  const description = String(body.description ?? "").slice(0, 2000);
  const createdAt = String(body.created_at ?? new Date().toISOString());

  if (await isPersistentRateLimited(reporterId)) {
    return new Response(JSON.stringify({ ok: false, reason: "rate_limited" }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  }

  const typ = ERLAUBTE_TYPEN.has(reportType) ? reportType : "other";
  const vorrang = VORRANG.has(typ);
  const jetzt = new Date().toISOString();
  const betreff = vorrang
    ? `KINDERSCHUTZ - Meldung (${typ}) - bitte vorrangig bearbeiten - ${jetzt.slice(0, 10)}`
    : `Nutzer-Meldung (${typ}) - ${jetzt.slice(0, 10)}`;

  const htmlContent = `<!DOCTYPE html>
<html lang="de"><head><meta charset="UTF-8"></head>
<body style="margin:0;padding:0;background:#f4f4f8;font-family:'Helvetica Neue',Arial,sans-serif">
<table width="100%" cellpadding="0" cellspacing="0" style="padding:40px 0"><tr><td align="center">
<table width="480" cellpadding="0" cellspacing="0" style="max-width:480px;background:#fff8f5;border-radius:16px;overflow:hidden;box-shadow:0 2px 16px rgba(0,0,0,0.06)">
  <tr><td style="background:linear-gradient(135deg,#ff8fab 0%,#ff6b9d 100%);padding:28px 30px;text-align:center">
    <h1 style="color:#fff;font-size:24px;margin:0;font-weight:600">Nutzer-Meldung${vorrang ? " (vorrangig)" : ""}</h1>
  </td></tr>
  <tr><td style="padding:30px;text-align:left">
    <p style="color:#666;font-size:14px;margin:0 0 12px"><strong>Eingegangen:</strong> ${escapeHtml(createdAt)}</p>
    <p style="color:#666;font-size:14px;margin:0 0 12px"><strong>Typ:</strong> ${escapeHtml(typ)}</p>
    <p style="color:#666;font-size:14px;margin:0 0 12px"><strong>Gemeldeter Nutzer:</strong> ${escapeHtml(reportedUserId)}</p>
    <p style="color:#666;font-size:14px;margin:0 0 12px"><strong>Meldung:</strong> ${escapeHtml(reportId)}</p>
    <div style="background:#fff;border:1px solid #f0d0d8;border-radius:8px;padding:14px;margin:0 0 16px">
      <p style="color:#999;font-size:12px;margin:0 0 4px">Beschreibung des Meldenden</p>
      <p style="color:#2d2d2d;font-size:14px;margin:0">${escapeHtml(description) || "<em>(keine)</em>"}</p>
    </div>
    ${vorrang ? "<p style='color:#c0392b'><strong>Vorrang:</strong> Dieser Typ ist auf kinderschutz.html als vorrangig zugesagt - bitte zuerst bearbeiten.</p>" : ""}
    <p style="color:#999;font-size:13px;margin:16px 0 0">Details und Nachrichtenbelege stehen im Admin-Screen (Meldungen). Reporter-ID (gehasht): ${escapeHtml(reporterId)}</p>
  </td></tr>
  <tr><td style="background:#fdf0ee;padding:18px 30px;text-align:center">
    <p style="color:#b0b0b0;font-size:12px;margin:0">Thestia &middot; Automatische Meldungs-Benachrichtigung</p>
  </td></tr>
</table>
</td></tr></table></body></html>`;

  if (!BREVO_API_KEY) {
    console.error("BREVO_API_KEY fehlt - Meldung kann nicht benachrichtigt werden.");
    return new Response(JSON.stringify({ ok: false, reason: "not_configured" }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  }

  const brevoResp = await fetch("https://api.brevo.com/v3/smtp/email", {
    method: "POST",
    headers: {
      accept: "application/json",
      "api-key": BREVO_API_KEY,
      "content-type": "application/json",
    },
    body: JSON.stringify({
      sender: { email: "moderation@thestia.de", name: "Thestia Moderation" },
      to: [{ email: MODERATION_EMAIL, name: "Thestia Moderation" }],
      subject: betreff,
      htmlContent,
    }),
  });
  if (!brevoResp.ok) {
    console.error("Brevo error:", brevoResp.status, await brevoResp.text());
    return new Response(JSON.stringify({ ok: false, reason: "mail_error" }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  }

  return new Response(JSON.stringify({ ok: true }), {
    status: 200,
    headers: { "Content-Type": "application/json" },
  });
});
