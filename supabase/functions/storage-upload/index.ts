// storage-upload: validiert und legt Rohtdateien ab.
//
// WARUM (Security-Audit Teil 3, M-14): Der Bucket vergleicht nur den
// VOM CLIENT DEKLARIERTEN MIME-Type - ein gepatchter Client konnte
// beliebige Bytes als "image/jpeg" oder "audio/mp4" ablegen. Rohtext-
// Uploads sind die einzigen Pfade, bei denen der Server die Wahrheit
// pruefen kann (Avatar/Fotos sind verschluesselte Blobs ohne
// Typbehauptung) - sie laufen ab jetzt alle hier durch:
//
//   * <uid>/appeals/<millis>.jpg  (Einspruchs-Bild)
//   * <uid>/intro.m4a             (Vorstellungs-Audio)
//
// Die Migration 244 sperrt diese Pfade fuer direkte Client-Uploads -
// wer sie befuellen will, muss also durch diese Funktion (die
// Magic Bytes prueft, den Typ aus den BYTES ableitet und das
// Rate-Limit zieht).
import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.44.0";
import { decodeBase64, erkennBildtyp } from "../_shared/image_guard.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_ROLE_KEY =
  Deno.env.get("SUPABASE_SECRET_KEYS") ?? Deno.env.get("SUPABASE_SECRET_KEY") ?? "";

// Nur diese beiden Pfade sind Rohtext-Uploads (siehe Kopfkommentar).
const PFAD = /^[0-9a-f-]{36}\/(appeals\/[0-9]+\.jpg|intro\.m4a)$/;

const MAX_BYTES = 5 * 1024 * 1024; // Bucket-Limit (Migration 003)
const MAX_OBJEKTE_PRO_ORDNER = 20; // Quota wie in der Storage-Policy (241)

// OWASP-Check (16.12.2026): CORS war "*" - die Antworten bleiben
// CORS-frei, die Kopfzeilen haengt corsAntwort() passend zur Anfrage
// an (Origin-Spiegelung aus der eigenen Host-Liste). Ohne Origin
// (native App) gibt es nichts zu erlauben - die App liest CORS-Header
// ohnehin nicht.
function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

const ERLAUBTE_URSPRUENGE = new Set([
  "https://thestia.de",
  "https://www.thestia.de",
  "https://auth.thestia.de",
]);

async function corsAntwort(
  req: Request,
  antwort: Promise<Response>,
): Promise<Response> {
  const origin = req.headers.get("origin") ?? "";
  const basis = await antwort;
  const kopf = new Headers(basis.headers);
  if (ERLAUBTE_URSPRUENGE.has(origin)) {
    kopf.set("Access-Control-Allow-Origin", origin);
    kopf.set("Access-Control-Allow-Credentials", "true");
    kopf.set("Vary", "Origin");
    kopf.set("Access-Control-Allow-Headers", "content-type, authorization");
    kopf.set("Access-Control-Allow-Methods", "POST, OPTIONS");
  } else {
    kopf.delete("Access-Control-Allow-Origin");
    kopf.delete("Access-Control-Allow-Credentials");
  }
  return new Response(basis.body, { status: basis.status, headers: kopf });
}

/** Prueft die MP4-Magic Bytes ('ftyp' nach der Box-Laenge). */
function istMp4(bytes: Uint8Array): boolean {
  if (bytes.length < 12) return false;
  const box = String.fromCharCode(bytes[4], bytes[5], bytes[6], bytes[7]);
  return box === "ftyp" || box === "moov";
}

async function bearbeite(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") {
    // Die CORS-Kopfzeilen haengt corsAntwort() an.
    return new Response(null, { status: 204 });
  }
  if (req.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }

  // 1) Identitaet: nur angemeldete Nutzer, und der Pfad muss in den
  //    EIGENEN Ordner.
  const authHeader = req.headers.get("Authorization") ?? "";
  const token = authHeader.replace(/^Bearer\s+/i, "");
  if (!token) return json({ error: "Unauthorized" }, 401);

  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data: authData, error: authError } = await admin.auth.getUser(token);
  if (authError || !authData?.user) return json({ error: "Invalid token" }, 401);
  const uid = authData.user.id;

  let body: { path?: unknown; data?: unknown; upsert?: unknown };
  try {
    body = await req.json();
  } catch {
    return json({ error: "Ungueltiger Body" }, 400);
  }
  const pfad = typeof body.path === "string" ? body.path : "";

  // 2) Pfad-Regel: eigener Ordner, genau die beiden Rohtext-Pfade.
  if (!PFAD.test(pfad) || !pfad.startsWith(`${uid}/`)) {
    return json({ error: "Pfad nicht erlaubt" }, 400);
  }

  // 3) Rate-Limit (fail-closed wie ueberall sonst).
  const { data: darf, error: limitErr } = await admin.rpc(
    "consume_rate_limit",
    { p_key: `storage-upload:${uid}`, p_max_hits: 30, p_window_seconds: 3600 },
  );
  if (limitErr || darf !== true) {
    return json({ error: "Rate limit" }, 429);
  }

  // 4) Groesse VOR dem Decode (die Laenge der Base64-Zeichenkette
  //    begrenzt die Bytes auf ~3/4 - grosszuegig angesetzt).
  const b64 = typeof body.data === "string" ? body.data : "";
  if (b64.length === 0 || b64.length > Math.ceil(MAX_BYTES / 3) * 4) {
    return json({ error: "Datei zu gross oder leer" }, 413);
  }
  const bytes = decodeBase64(b64);
  if (!bytes || bytes.length === 0 || bytes.length > MAX_BYTES) {
    return json({ error: "Datei unlesbar oder zu gross" }, 413);
  }

  // 5) MAGIC BYTES: der Typ kommt aus den Bytes, nicht aus der Behauptung.
  const bildtyp = erkennBildtyp(bytes);
  let contentType: string | null = bildtyp;
  if (pfad.endsWith("intro.m4a")) {
    contentType = istMp4(bytes) ? "audio/mp4" : null;
  }
  if (!contentType) {
    return json({ error: "Inhalt entspricht nicht dem Dateityp" }, 415);
  }

  // 6) Quota (wie die Storage-Policy der direkten Pfade).
  const { data: vorhanden } = await admin.storage
    .from("avatars")
    .list(pfad.split("/")[0], { limit: MAX_OBJEKTE_PRO_ORDNER + 1 });
  if ((vorhanden?.length ?? 0) > MAX_OBJEKTE_PRO_ORDNER) {
    return json({ error: "Speicherlimit erreicht" }, 413);
  }

  // 7) Ablegen - mit dem erkannten Typ.
  const { error: uploadError } = await admin.storage
    .from("avatars")
    .uploadBinary(pfad, bytes, {
      contentType,
      upsert: body.upsert !== false,
    });
  if (uploadError) {
    console.error("storage-upload fehlgeschlagen:", uploadError);
    return json({ error: "Upload fehlgeschlagen" }, 500);
  }

  return json({ path: pfad, contentType });
}

serve((req) => corsAntwort(req, bearbeite(req)));
