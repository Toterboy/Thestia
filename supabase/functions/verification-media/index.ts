import { createClient } from "https://esm.sh/@supabase/supabase-js@2.120.1";
import { schrittNachweis } from "../_shared/auth_step_up.ts";

// Supabase Edge Function: verification-media
//
// Liefert eine KURZLEBIGE signierte URL fuer das Verifizierungs-Video
// eines Nutzers - ausschliesslich fuer ADMIN-Pruefung (serverseitiger
// is_admin-Check). Der Bucket ist privat; ohne diese Funktion ist das
// Video fuer niemanden erreichbar (kein oeffentlicher Zugriff, keine
// Storage-Policy fuer Fremde).
//
// Der Nutzer selbst sieht sein eigenes Video nur im lokalen Review-Flow
// vor dem Upload; nach dem Einreichen benoetigt er die URL nicht mehr.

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

/** Base64-dekodiert; liefert null bei ungueltigem Input. */
function atobSafe(b64: string): Uint8Array | null {
  try {
    const raw = atob(b64);
    const out = new Uint8Array(raw.length);
    for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
    return out;
  } catch {
    return null;
  }
}

const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Prüft die MP4-Magic Bytes ('ftyp'/'moov' nach der Box-Länge). */
function istMp4(buf: ArrayBuffer): boolean {
  const bytes = new Uint8Array(buf);
  if (bytes.length < 12) return false;
  const box = String.fromCharCode(bytes[4], bytes[5], bytes[6], bytes[7]);
  return box === "ftyp" || box === "moov";
}

// Kurze Lebensdauer: Der Admin schaut das Video unmittelbar an.
const URL_EXPIRES_IN = 600;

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
    const { data: profile } = await supabaseAdmin
      .from("profiles")
      .select("is_admin")
      .eq("user_id", user.id)
      .maybeSingle();
    if (!profile || profile.is_admin !== true) {
      return new Response(JSON.stringify({ error: "Forbidden" }), {
        status: 403, headers: { "Content-Type": "application/json" },
      });
    }

    // BEFUND 20.12.2026 (F11): Schritt-Nachweis wie in delete-account
    // (M-6/M-14). Die Klartextvorschau des Verifikationsvideos ist das
    // heikelste Gut im Bucket - ein gestohlener Admin-Token darf sie
    // nicht sehen. Verlangt: AAL2 (bei MFA-Konten) ODER eine frische
    // Sitzung unter 10 Minuten.
    const abbruch = await schrittNachweis(supabaseAdmin, user.id, token);
    if (abbruch) return abbruch;

    // SECURITY-AUDIT 08.12.2026 (L-11): Als einziger admin-naher Pfad
    // ohne Limit - ein gekapertes Admin-Token konnte den Bucket mit
    // Klartext-Vorschauen fluten. 30/h wie die Review-Wege.
    const { data: limitOk, error: limitError } = await supabaseAdmin.rpc(
      "consume_rate_limit",
      {
        p_key: `verification-media:${user.id}`,
        p_max_hits: 30,
        p_window_seconds: 3600,
      },
    );
    if (limitError || limitOk !== true) {
      console.error("verification-media: Rate-Limit (fail-closed):", limitError);
      return new Response(JSON.stringify({ error: "Too many requests" }), {
        status: 429, headers: { "Content-Type": "application/json" },
      });
    }

    const body = await req.json();
    const targetUserId = String(body.targetUserId ?? "");
    if (!UUID_REGEX.test(targetUserId)) {
      return new Response(JSON.stringify({ error: "targetUserId (uuid) required" }), {
        status: 400, headers: { "Content-Type": "application/json" },
      });
    }

    // v0.10.0 (Migration 151): Das Video liegt VERSCHLUESSELT im Bucket.
    //
    // Der Chiffrat wird hier entschluesselt und als Klartext-Vorschau
    // unter einem zweiten Pfad abgelegt. Der Admin bekommt eine
    // signierte URL DARAUF - so bleibt der Browser-Pfad unveraendert.
    //
    // Warum eine Vorschau und nicht direkt der Chiffrat: Der Browser
    // kann kein Chiffrat abspielen. Die Vorschau ist eine
    // Klartextdatei im SELBEN privaten Bucket, sie wird aber per Cron
    // (cleanup-verification-previews) nach kurzer Zeit wieder entfernt.
    // Der Dauerzustand im Bucket ist damit ausschliesslich Chiffrat.
    const { data: cipherFile, error: cipherError } = await supabaseAdmin.storage
      .from("verification-videos")
      .download(`${targetUserId}/video.mp4.enc`);

    if (cipherError || !cipherFile) {
      return new Response(JSON.stringify({ error: "Video nicht gefunden" }), {
        status: 404, headers: { "Content-Type": "application/json" },
      });
    }

    // Schluessel holen. Die Tabelle hat keine Policy fuer den Client -
    // nur service_role (also diese Function) kommt hierher.
    const { data: keyRow, error: keyError } = await supabaseAdmin
      .from("verification_video_keys")
      .select("key_b64, iv_b64")
      .eq("user_id", targetUserId)
      .maybeSingle();

    if (keyError || !keyRow) {
      return new Response(
        JSON.stringify({ error: "Video-Schluessel fehlt" }),
        { status: 404, headers: { "Content-Type": "application/json" } },
      );
    }

    // Das Zugriffsprotokoll (Audit 16.11.2026): Jede Entschluesselung
    // eines Ausweisdokuments wird festgehalten - vorher war NICHT
    // auffindbar, wer ein Dokument angesehen hat. Der Eintrag entsteht
    // VOR der Entschluesselung: auch ein Absturz dazwischen bleibt
    // sichtbar.
    //
    // Best-Effort: Wenn das Protokoll nicht schreibbar ist (z. B. weil
    // die Migration noch nicht angewandt wurde), blockiert das die
    // Sichtung NICHT - die Sichtung ist der Zweck. Der Fehler geht
    // ins Log.
    const { error: logError } = await supabaseAdmin
      .from("verification_media_access_log")
      .insert({
        admin_id: user.id,
        target_id: targetUserId,
        action: "decrypt",
      });
    if (logError) {
      console.error(
        "verification-media: Zugriff konnte nicht protokolliert werden:",
        logError,
      );
    }

    const keyBytes = atobSafe(keyRow.key_b64);
    const ivBytes = atobSafe(keyRow.iv_b64);
    if (!keyBytes || !ivBytes) {
      return new Response(
        JSON.stringify({ error: "Video-Schluessel ungueltig" }),
        { status: 500, headers: { "Content-Type": "application/json" } },
      );
    }

    // AES-256-GCM entschluesseln. Das Auth-Tag haengt am Ciphertext -
    // so liefert es der Dart-Client (pointycastle) und so erwartet es
    // WebCrypto hier. Bei Manipulation schlaegt decrypt fehl.
    let plain: ArrayBuffer;
    try {
      const cryptoKey = await crypto.subtle.importKey(
        "raw",
        keyBytes,
        { name: "AES-GCM" },
        false,
        ["decrypt"],
      );
      plain = await crypto.subtle.decrypt(
        { name: "AES-GCM", iv: ivBytes, tagLength: 128 },
        cryptoKey,
        await cipherFile.arrayBuffer(),
      );
    } catch (e) {
      console.error("Entschluesselung fehlgeschlagen:", e);
      return new Response(
        JSON.stringify({ error: "Video nicht lesbar" }),
        { status: 500, headers: { "Content-Type": "application/json" } },
      );
    }

    // Vorschau ablegen. Der Pfad endet auf .preview.mp4 und wird vom
    // Cron nach wenigen Minuten wieder geloescht.
    //
    // SECURITY-AUDIT 08.12.2026 (L-11): Die Vorschau ist ENTSCHLUESSELT
    // (das ist der Zweck - sie wird im Browser abgespielt). Faellt der
    // Cron aus, bliebe dauerhaft Klartext-Ausweisvideo liegen. Zweite
    // Ebene: ein Server-Timer, der die Datei zusaetzlich nach 10
    // Minuten entfernt (best effort - der Cron bleibt die Hauptwache).
    // BEFUND (Security-Audit Teil 3): Die entschlüsselte Vorschau wurde
    // ohne Inhaltsprüfung als video/mp4 abgelegt - ein gepatchter Client
    // kann jedes Nicht-Video verschlüsseln und einreichen. Jetzt werden
    // die MP4-Magic Bytes verlangt.
    if (!istMp4(plain)) {
      return new Response(
        JSON.stringify({ error: "Video nicht abspielbar" }),
        { status: 415, headers: { "Content-Type": "application/json" } },
      );
    }

    const previewPath = `${targetUserId}/preview.mp4`;
    const { error: uploadError } = await supabaseAdmin.storage
      .from("verification-videos")
      .upload(previewPath, new Uint8Array(plain), {
        contentType: "video/mp4",
        upsert: true,
      });
    if (uploadError) {
      console.error("Vorschau nicht ablegbar:", uploadError);
      return new Response(
        JSON.stringify({ error: "Video nicht abspielbar" }),
        { status: 500, headers: { "Content-Type": "application/json" } },
      );
    }
    setTimeout(() => {
      supabaseAdmin.storage
        .from("verification-videos")
        .remove([previewPath])
        .then(({ error: cleanupError }) => {
          if (cleanupError) {
            console.error("Vorschau-Timer: nicht loeschbar:", cleanupError);
          }
        });
    }, 10 * 60 * 1000);

    const { data: signed, error } = await supabaseAdmin.storage
      .from("verification-videos")
      .createSignedUrl(previewPath, URL_EXPIRES_IN);

    if (error || !signed) {
      return new Response(JSON.stringify({ error: "Video nicht gefunden" }), {
        status: 404, headers: { "Content-Type": "application/json" },
      });
    }

    return new Response(
      JSON.stringify({ url: signed.signedUrl, expiresIn: URL_EXPIRES_IN }),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  } catch (e) {
    console.error("Error:", e);
    return new Response(JSON.stringify({ error: "Internal error" }), {
      status: 500, headers: { "Content-Type": "application/json" },
    });
  }
});
