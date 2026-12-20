import { createClient } from "https://esm.sh/@supabase/supabase-js@2.120.1";
import { schrittNachweis } from "../_shared/auth_step_up.ts";

// Supabase Edge Function: admin-reported-image
//
// Liefert die Bildbytes eines gemeldeten Bildes aus dem PRIVATEN Bucket
// `reported-images` - ausschliesslich zur Sichtung durch den Betreiber
// (serverseitiger is_admin-Check). Der Bucket hat keine Policy fuer den
// Client; ohne diese Function kommt niemand an die Bytes.
//
// WARUM DIE FUNCTION (Nutzerwunsch 17.12.2026): Die NSFW-Pruefung
// gemeldeter Bilder erfolgt LOKAL auf dem Geraet des Admins
// (On-Device-Modell, ImageSafetyService) - dazu braucht der Admin-Screen
// das Bild selbst. Die KI-Pruefung laeuft dabei komplett auf dem
// Admin-Geraet: das Bild wird dafuer NIE an einen Dritten geschickt.
//
// AUFRUF: POST { "moderationId": 123 } - die Zeilen-ID der
// photo_moderation-Tabelle. Der Pfad wird SERVERSEITIG aus der Zeile
// gelesen (reported_image_path): der Client kann damit keine beliebigen
// Bucket-Dateien anfordern.
//
// ANTWORT: { "imageBase64": "...", "contentType": "image/png" }.

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
// API-Keys: sb_-Keys (secret_jwt_template -> service_role). Nach
// Migration 122 (SELECT-Grants) live verifiziert (GoTrue listUsers OK +
// PostgREST-DELETE 204). Legacy-JWTs sind entfernt. Reihenfolge:
// SUPABASE_SECRET_KEY ('default') zuerst, Reserve SUPABASE_SECRET_KEYS.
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

// Serverseitiger Admin-Check (fail-closed) - gleiches Muster wie
// verify-account (isAdminUser).
async function isAdminUser(userId: string): Promise<boolean> {
  const { data: profile } = await supabaseAdmin
    .from("profiles")
    .select("is_admin")
    .eq("user_id", userId)
    .maybeSingle();
  return profile?.is_admin === true;
}

// Der erlaubte Pfad: `<gemeldete-user-id>/<sha256-hex><endung>`. Alles
// andere (Versuche auf Ordnerwechsel, fremde Buckets, unbekannte
// Endungen) wird abgewiesen - die Pfade kommen zwar aus der eigenen DB,
// aber eine strikte Form ist die billigste Grenze.
const PFAD_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/[0-9a-f]{64}\.(jpg|png|webp)$/i;

// Kodiert Bytes zu Base64 - stueckweise, damit grosse Bilder den
// Argument-Stack nicht sprengen.
function bytesZuBase64(bytes: Uint8Array): string {
  let binary = "";
  const stueck = 0x8000;
  for (let i = 0; i < bytes.length; i += stueck) {
    binary += String.fromCharCode(...bytes.subarray(i, i + stueck));
  }
  return btoa(binary);
}

Deno.serve(async (req) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405, headers: { "Content-Type": "application/json" },
    });
  }

  try {
    const authHeader = req.headers.get("Authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "");
    if (!token) {
      return new Response(JSON.stringify({ error: "Unauthorized" }), {
        status: 401, headers: { "Content-Type": "application/json" },
      });
    }

    const { data: { user }, error: authError } = await supabaseAdmin.auth.getUser(token);
    if (authError || !user) {
      return new Response(JSON.stringify({ error: "Invalid token" }), {
        status: 401, headers: { "Content-Type": "application/json" },
      });
    }

    // Serverseitiger Admin-Check (fail-closed).
    if (!(await isAdminUser(user.id))) {
      return new Response(JSON.stringify({ error: "Forbidden" }), {
        status: 403, headers: { "Content-Type": "application/json" },
      });
    }

    // BEFUND 20.12.2026 (F11): Schritt-Nachweis wie in delete-account
    // (M-6/M-14) - ein gestohlener Admin-Token darf nicht den ganzen
    // Bucket der gemeldeten Bilder abrufen. Verlangt: AAL2 (bei
    // MFA-Konten) ODER eine frische Sitzung unter 10 Minuten.
    const abbruch = await schrittNachweis(supabaseAdmin, user.id, token);
    if (abbruch) return abbruch;

    // Rate-Limit wie bei den anderen Admin-Funktionen (admin-ban: 60/h,
    // verification-media: 30/h). Ein gekapertes Admin-Token darf den
    // Bucket nicht komplett absaugen. 60/h, weil jede Sichtung GENAU
    // EINE Anfrage braucht (Bild holen + lokale KI-Prüfung laufen auf
    // denselben Bytes).
    const { data: limitOk, error: limitError } = await supabaseAdmin.rpc(
      "consume_rate_limit",
      {
        p_key: `admin-reported-image:${user.id}`,
        p_max_hits: 60,
        p_window_seconds: 3600,
      },
    );
    if (limitError || limitOk !== true) {
      console.error("admin-reported-image: Rate-Limit (fail-closed):", limitError);
      return new Response(JSON.stringify({ error: "Too many requests" }), {
        status: 429, headers: { "Content-Type": "application/json" },
      });
    }

    const body = await req.json();
    const moderationId = Number(body.moderationId);
    if (!Number.isInteger(moderationId) || moderationId <= 0) {
      return new Response(JSON.stringify({ error: "moderationId (int) required" }), {
        status: 400, headers: { "Content-Type": "application/json" },
      });
    }

    // Der Pfad kommt aus der photo_moderation-Zeile - der Client gibt
    // nur die Zeilen-ID an und kann damit KEINE beliebigen
    // Bucket-Dateien abrufen.
    const { data: zeile, error: zeileError } = await supabaseAdmin
      .from("photo_moderation")
      .select("reported_image_path")
      .eq("id", moderationId)
      .maybeSingle();
    if (zeileError) {
      console.error("admin-reported-image: Zeile nicht lesbar:", zeileError);
    }
    const pfad = typeof zeile?.reported_image_path === "string"
      ? zeile.reported_image_path
      : "";
    if (!pfad || !PFAD_REGEX.test(pfad)) {
      // Generische Meldung - ob die Zeile ohne Bild existiert oder
      // nicht, geht den Client nichts an.
      return new Response(JSON.stringify({ error: "Bild nicht gefunden" }), {
        status: 404, headers: { "Content-Type": "application/json" },
      });
    }

    const { data: bilddaten, error: downloadError } = await supabaseAdmin.storage
      .from("reported-images")
      .download(pfad);
    if (downloadError || !bilddaten) {
      console.error("admin-reported-image: Download fehlgeschlagen:", downloadError);
      return new Response(JSON.stringify({ error: "Bild nicht gefunden" }), {
        status: 404, headers: { "Content-Type": "application/json" },
      });
    }

    const bytes = new Uint8Array(await bilddaten.arrayBuffer());
    // Inhalts-Typ aus der Endung - die Bytes selbst wurden beim Upload
    // an den Magic Bytes geprueft (report-image).
    const endung = pfad.slice(pfad.lastIndexOf(".") + 1).toLowerCase();
    const contentType = endung === "png"
      ? "image/png"
      : endung === "webp"
      ? "image/webp"
      : "image/jpeg";

    return new Response(
      JSON.stringify({
        imageBase64: bytesZuBase64(bytes),
        contentType,
      }),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  } catch (e) {
    console.error("Error:", e);
    return new Response(JSON.stringify({ error: "Internal error" }), {
      status: 500, headers: { "Content-Type": "application/json" },
    });
  }
});
