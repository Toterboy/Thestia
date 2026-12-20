import { createClient } from "https://esm.sh/@supabase/supabase-js@2.120.1";
import { schrittNachweis } from "../_shared/auth_step_up.ts";

// Supabase Edge Function: verify-account
//
// Vier Aktionen (body.action):
//   "integrity_nonce"  – Fordert eine serverseitige Play-Integrity-Nonce
//               an (SECURITY-AUDIT 08.12.2026, H-4). Die Nonce wird hier
//               erzeugt, an die Nutzer-ID gebunden und einmalig
//               verbraucht – ohne sie gibt es keine automatische
//               Freigabe. Vorher wählte der Client die Nonce selbst und
//               konnte ein Verdict beliebig oft wiederverwenden.
//   "submit"  – Eingeloggter Nutzer reicht sein Verifizierungs-Video ein.
//               Das Video wurde VORHER direkt in den privaten Bucket
//               `verification-videos/<userId>/video.mp4.enc` hochgeladen -
//               seit v0.10.0 verschluesselt (AES-256-GCM, Schluessel in
//               `verification_video_keys`), NICHT im Klartext.
//               (Storage-Policy erlaubt nur den eigenen Ordner). Hier
//               wird nur der Pfad + Status 'pending' vermerkt. Optional
//               kann die lokale KI-Schätzung mitgegeben werden
//               (estimatedAge, faceCount) – sie landet ausschließlich als
//               Orientierung für die manuelle Prüfung in
//               `verification_estimated_age`.
//   "auto"    – KI-Triage unauffällig (Abweichung <= 2 Jahre, genau
//               1 Gesicht, Liveness ok): Das Video BLEIBT für Stichproben
//               erhalten, der Nutzer erhält sofort das Badge (Status
//               'auto'). Die Regel wird serverseitig nachgeprüft.
//               EHRlichkeitshinweis: Die lokale Prüfung ist ein Filter,
//               kein Beweis – modifizierte Clients könnten lügen. Deshalb
//               bleiben Video + Stichproben + manuelle Queue bestehen.
//   "review"  – Nur ADMIN-Nutzer (profiles.is_admin, serverseitig
//               gepflegt) setzen isVerified des Ziel-Nutzers und den
//               Verifizierungsstatus (approved/rejected). Bei Ablehnung
//               wird der Video-Pfad entfernt; das Objekt im Bucket
//               loescht die Funktion gleich mit.
//
// SICHERHEIT (Audit K2): isVerified kann NIEMALS vom Client frei gesetzt
// werden - review erfordert serverseitige Admin-Pruefung, auto die
// serverseitig nachgeprüfte 2-Jahre-Regel.

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
// API-Keys: sb_-Keys (secret_jwt_template -> service_role). Nach
// Migration 122 (SELECT-Grants) live verifiziert (GoTrue listUsers OK +
// PostgREST-DELETE 204). Legacy-JWTs sind entfernt. Reihenfolge:
// SUPABASE_SECRET_KEY ('default') zuerst, Reserve SUPABASE_SECRET_KEYS.
// Ab diesem Alter wird IMMER von Hand geprueft, nie automatisch
// freigegeben. 21 (nicht 18): zwischen 18 und 21 sind die meisten
// Nutzer volljuehrig, aber es gibt genug 18- bis 21-Jaehrige, bei
// denen ein Altersfehler das Schlimmste bedeutet. "ab 22" entspricht
// der Grenze, ab der ein videoverifiziertes Alter fuer eine
// Dating-App als belastbar gilt.
const MINOR_REVIEW_AGE = 21;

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

const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// DB-basiertes Rate-Limit pro Nutzer (Muster wie notify-user): Einreichungen
// sind selten - 10/h reichen dicke und stoppen Submit-Spam. Fail-open bei
// RPC-Fehlern (kein Lock-out durch Infra-Probleme), fail-closed bei
// erreichtem Limit.
async function isRateLimited(userId: string): Promise<boolean> {
  try {
    const { data, error } = await supabaseAdmin.rpc("consume_rate_limit", {
      p_key: `verify-account:${userId}`,
      p_max_hits: 10,
      p_window_seconds: 3600,
    });
    if (error) {
      // SECURITY (2026-09-26): fail-CLOSED. Vorher stand hier `return false`
      // (= "nicht begrenzt"): ein gestoerter/fehlgeschlagener RPC-Aufruf
      // hob das Limit komplett auf. verify-account ist der EINZIGE Weg zu
      // `is_verified: true` - ein Ausfall der Rate-Limit-RPC waere damit ein
      // unbegrenzter Badge-Spam-Vektor. Muster wie notify-user:142-147.
      console.error("consume_rate_limit error (fail-closed):", error);
      return true;
    }
    return data !== true;
  } catch (e) {
    console.error("consume_rate_limit exception (fail-closed):", e);
    return true;
  }
}

// Angegebenes Alter aus dem Geburtsdatum (vollendete Jahre).
function statedAgeFromBirthDate(birthDate: string | null): number | null {
  if (!birthDate) return null;
  const born = new Date(birthDate);
  if (Number.isNaN(born.getTime())) return null;
  const now = new Date();
  let age = now.getUTCFullYear() - born.getUTCFullYear();
  const m = now.getUTCMonth() - born.getUTCMonth();
  if (m < 0 || (m === 0 && now.getUTCDate() < born.getUTCDate())) age--;
  return age;
}

async function isAdminUser(userId: string): Promise<boolean> {
  const { data: profile } = await supabaseAdmin
    .from("profiles")
    .select("is_admin")
    .eq("user_id", userId)
    .maybeSingle();
  return profile?.is_admin === true;
}

// ------------------------------------------------------------------
// Play Integrity (v0.9.0, Manipulationsschutz).
//
// Play-Builds schicken integrityToken + integrityNonce mit (action
// "auto"). Der Server prüft das Verdict bei Google: Nur
// PLAY_RECOGNIZED-Apps auf integeren Geräten (DEVICE oder STRONG)
// mit passendem Package + Nonce + frischem Zeitstempel bestehen.
// Alles andere (fehlgeschlagenes Verdict, abgelaufen, SA nicht
// konfiguriert) landet in der manuellen Prüfung (422) - fail-closed
// dorthin, nie harter Fehler. KEIN Token (F-Droid, iOS, alte Builds)
// = bisheriges Verhalten; die Stichprobe (Migration 120) bleibt Netz.
//
// Setup (Betreiber): Google-Cloud-Projekt mit der Play-App verknüpfen
// (Play Console -> App-Integrität), Service-Account + JSON-Key, als
// Function-Secret PLAY_INTEGRITY_SA_JSON hinterlegen. Siehe
// docs/PLAY_INTEGRITY.md.
// ------------------------------------------------------------------
const PLAY_PACKAGE_NAME = "com.thestia.app";
const PLAY_INTEGRITY_DECODE_URL =
  "https://playintegrity.googleapis.com/v1/" + PLAY_PACKAGE_NAME +
  ":decodeIntegrityToken";

let _playAuthCache: { token: string; expMs: number } | null = null;

function b64urlEncode(bytes: Uint8Array): string {
  let s = "";
  for (let i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function b64urlDecodeToBytes(s: string): Uint8Array {
  const norm = s.replace(/-/g, "+").replace(/_/g, "/");
  const bin = atob(norm);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

async function playIntegrityAccessToken(
  saJson: string,
): Promise<string | null> {
  const now = Date.now();
  if (_playAuthCache && _playAuthCache.expMs - 60000 > now) {
    return _playAuthCache.token;
  }
  let sa: { client_email?: string; private_key?: string };
  try {
    sa = JSON.parse(saJson);
  } catch {
    console.error("integrity: PLAY_INTEGRITY_SA_JSON ungueltig");
    return null;
  }
  if (!sa.client_email || !sa.private_key) {
    console.error("integrity: SA ohne client_email/private_key");
    return null;
  }
  const header = b64urlEncode(
    new TextEncoder().encode(JSON.stringify({
      alg: "RS256",
      typ: "JWT",
    })),
  );
  const claims = b64urlEncode(
    new TextEncoder().encode(JSON.stringify({
      iss: sa.client_email,
      scope: "https://www.googleapis.com/auth/playintegrity",
      aud: "https://oauth2.googleapis.com/token",
      iat: Math.floor(now / 1000),
      exp: Math.floor(now / 1000) + 3600,
    })),
  );
  const pem = sa.private_key
    .replace("-----BEGIN PRIVATE KEY-----", "")
    .replace("-----END PRIVATE KEY-----", "")
    .replace(/\s+/g, "");
  const key = await crypto.subtle.importKey(
    "pkcs8",
    b64urlDecodeToBytes(pem).buffer as ArrayBuffer,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(`${header}.${claims}`),
  );
  const assertion =
    `${header}.${claims}.${b64urlEncode(new Uint8Array(sig))}`;
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=" +
      encodeURIComponent(assertion),
  });
  if (!res.ok) {
    console.error("integrity: token exchange", res.status);
    return null;
  }
  const data = await res.json();
  if (typeof data.access_token !== "string") return null;
  _playAuthCache = { token: data.access_token, expMs: now + 3500 * 1000 };
  return data.access_token;
}

async function verifyPlayIntegrity(
  token: string,
  nonce: string,
): Promise<boolean> {
  try {
    const saJson = Deno.env.get("PLAY_INTEGRITY_SA_JSON") ?? "";
    if (!saJson) {
      // Betreiber-Setup fehlt: laut loggen, Auto ablehnen (manuelle
      // Queue greift). Kein stilles Fail-open.
      console.error(
        "integrity: PLAY_INTEGRITY_SA_JSON fehlt - Auto abgelehnt",
      );
      return false;
    }
    const access = await playIntegrityAccessToken(saJson);
    if (!access) return false;
    const res = await fetch(PLAY_INTEGRITY_DECODE_URL, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${access}`,
      },
      body: JSON.stringify({ integrityToken: token }),
    });
    if (!res.ok) {
      console.error("integrity: decode", res.status);
      return false;
    }
    const v = await res.json();
    const appVerdict = v?.appRecognitionVerdict?.appRecognitionVerdict;
    const deviceVerdicts: string[] =
      v?.deviceRecognitionVerdict?.deviceRecognitionVerdict ?? [];
    const req = v?.requestDetails ?? {};
    if (appVerdict !== "PLAY_RECOGNIZED") {
      console.error("integrity: app verdict", appVerdict);
      return false;
    }
    if (
      !deviceVerdicts.includes("MEETS_DEVICE_INTEGRITY") &&
      !deviceVerdicts.includes("MEETS_STRONG_INTEGRITY")
    ) {
      console.error("integrity: device verdict", deviceVerdicts);
      return false;
    }
    if (req.packageName !== PLAY_PACKAGE_NAME || req.nonce !== nonce) {
      console.error("integrity: package/nonce mismatch");
      return false;
    }
    const reqMs = Number(req.requestTimeMillis ?? 0);
    if (!Number.isFinite(reqMs) || Date.now() - reqMs > 10 * 60 * 1000) {
      console.error("integrity: stale token");
      return false;
    }
    return true;
  } catch (e) {
    console.error("integrity: exception", e);
    return false;
  }
}

// =============================================================================
// Serverseitige Play-Integrity-Noncen (SECURITY-AUDIT 08.12.2026, H-4)
// =============================================================================
// Der Fehler vorher: req.nonce wurde gegen den Wert geprueft, den der
// Client IM SELBEN Request mitgeschickt hat. Die Nonce war weder hier
// ausgegeben, noch an user.id gebunden, noch einmalig verbraucht.
//
// JETZT: action "integrity_nonce" gibt die Nonce aus (32 Zufalls-Bytes,
// base64url), gespeichert wird nur ihr SHA-256-Hash zusammen mit der
// Nutzer-ID und einem fuenf-Minuten-Ablauf. Beim Auto-Aufruf wird die
// Nonce per DELETE verbraucht - genau einmal, genau fuer ihren Besitzer.

async function sha256Hex(text: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(text),
  );
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function b64url(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/** Gibt eine Nonce aus: an den Nutzer gebunden, 5 Minuten gültig. */
async function issueIntegrityNonce(userId: string): Promise<string | null> {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  const nonce = b64url(bytes);
  const hash = await sha256Hex(nonce);
  const expires = new Date(Date.now() + 5 * 60 * 1000).toISOString();
  const { error } = await supabaseAdmin
    .from("verification_integrity_nonces")
    .insert({ nonce_hash: hash, user_id: userId, expires_at: expires });
  if (error) {
    console.error("integrity nonce: nicht speicherbar", error);
    return null;
  }
  // Abgelaufene Noncen mitlöschen (best effort, hält die Tabelle klein).
  await supabaseAdmin
    .from("verification_integrity_nonces")
    .delete()
    .lt("expires_at", new Date().toISOString());
  return nonce;
}

/**
 * Verbraucht die Nonce einmalig: true nur, wenn sie vom Server stammt,
 * zu DIESEM Nutzer gehört, unverbraucht und frisch ist.
 */
async function consumeIntegrityNonce(
  userId: string,
  nonce: string,
): Promise<boolean> {
  if (!nonce) return false;
  const hash = await sha256Hex(nonce);
  const { data, error } = await supabaseAdmin
    .from("verification_integrity_nonces")
    .delete()
    .eq("nonce_hash", hash)
    .eq("user_id", userId)
    .gt("expires_at", new Date().toISOString())
    .select("nonce_hash");
  if (error) {
    console.error("integrity nonce: Verbrauch fehlgeschlagen", error);
    return false;
  }
  return (data?.length ?? 0) === 1;
}

// Legt den Video-Schluessel ab - oder meldet, warum es nicht ging.
//
// v0.10.0, Security-Audit 31.10.2026: Der Chiffrat liegt im Bucket,
// der Schluessel hier (Tabelle verification_video_keys, auf die der
// Client bewusst KEINE Policy hat - er darf den Schluessel weder sehen
// noch selbst setzen).
//
// AUSGELAGERT, weil der Auto-Pfad denselben Schluessel braucht: Bis
// hierher wurde er nur im Submit-Zweig angenommen. Der Auto-Pfad
// hinterlaess aber genau so ein Video fuer die Stichprobe (das Video
// bleibt fuer Stichproben erhalten) - ohne Schluessel kann die
// Admin-Sichtung es nicht entschluesseln.
//
// Rueckgabe: null bei Erfolg, sonst Fehlertext plus HTTP-Status.
// (null statt eines leeren Objekts - so muss der Aufrufer den
// Erfolgsfall ausdruecklich pruefen und bekommt keine ungenutzten
// Felder.)
async function storeVideoKey(
  userId: string,
  body: Record<string, unknown>,
): Promise<{ error: string; status: number } | null> {
  const videoKey = typeof body.videoKey === "string" ? body.videoKey : "";
  const videoIv = typeof body.videoIv === "string" ? body.videoIv : "";
  if (!videoKey || !videoIv) {
    return { error: "Video-Schluessel fehlt", status: 400 };
  }
  // Format pruefen: Base64 mit 32 Byte Schluessel und 12 Byte IV.
  const keyBytes = atobSafe(videoKey);
  const ivBytes = atobSafe(videoIv);
  if (!keyBytes || keyBytes.length !== 32 || !ivBytes || ivBytes.length !== 12) {
    return { error: "Video-Schluessel ungueltig", status: 400 };
  }
  const { error: keyError } = await supabaseAdmin
    .from("verification_video_keys")
    .upsert({
      user_id: userId,
      key_b64: videoKey,
      iv_b64: videoIv,
    });
  if (keyError) {
    console.error("Video-Schluessel nicht speicherbar:", keyError);
    return { error: "Video-Schluessel nicht speicherbar", status: 500 };
  }
  return null;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405, headers: { "Content-Type": "application/json" },
    });
  }

  try {
    // Aufrufer aus JWT bestimmen - serverseitig verifiziert.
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

    const body = await req.json();
    const action = String(body.action ?? "review");

    // ------------------------------------------------------------------
    // Aktion: Play-Integrity-Nonce ausgeben (SECURITY-AUDIT 08.12.2026,
    // H-4). Die Nonce kommt vom Server, ist an die Nutzer-ID gebunden
    // und wird beim Auto-Aufruf einmalig verbraucht – ohne sie gibt es
    // keine automatische Freigabe (fail-closed in die manuelle
    // Prüfung).
    // ------------------------------------------------------------------
    if (action === "integrity_nonce") {
      const { data: allowed, error: limitError } = await supabaseAdmin.rpc(
        "consume_rate_limit",
        {
          p_key: `verify_nonce:${user.id}`,
          p_max_hits: 20,
          p_window_seconds: 3600,
        },
      );
      // Fail-closed wie der Rest der Funktion (Hintergrund dort:
      // verify-account ist der einzige Weg zum Badge).
      if (limitError || allowed !== true) {
        console.error(
          "integrity_nonce: Rate-Limit (fail-closed):",
          limitError,
        );
        return new Response(
          JSON.stringify({
            error: "Zu viele Versuche, bitte spaeter erneut.",
          }),
          { status: 429, headers: { "Content-Type": "application/json" } },
        );
      }
      const nonce = await issueIntegrityNonce(user.id);
      if (!nonce) {
        return new Response(
          JSON.stringify({ error: "Nonce nicht ausgebbar" }),
          { status: 500, headers: { "Content-Type": "application/json" } },
        );
      }
      return new Response(
        JSON.stringify({ nonce }),
        { status: 200, headers: { "Content-Type": "application/json" } },
      );
    }

    // ------------------------------------------------------------------
    // Aktion: Eigene Einreichung (kein Admin noetig).
    // ------------------------------------------------------------------
    if (action === "submit") {
      if (await isRateLimited(user.id)) {
        return new Response(
          JSON.stringify({ error: "Zu viele Versuche, bitte spaeter erneut." }),
          { status: 429, headers: { "Content-Type": "application/json" } },
        );
      }
      // Der Pfad kommt NICHT aus dem Body - er wird serverseitig aus dem
      // JWT-Subject gebaut. Manipulierte Pfade sind damit unmoeglich.
      // v0.10.0 (Migration 151): Das Video liegt verschluesselt.
      const videoPath = `${user.id}/video.mp4.enc`;

      // Existiert das hochgeladene Objekt wirklich?
      const { data: obj } = await supabaseAdmin.storage
        .from("verification-videos")
        .list(user.id, { limit: 10 });
      if (!obj || !obj.some((o) => o.name === "video.mp4.enc")) {
        return new Response(
          JSON.stringify({ error: "Video nicht gefunden (Upload fehlt)" }),
          { status: 400, headers: { "Content-Type": "application/json" } },
        );
      }

      // Schluessel des Videos entgegennehmen und ablegen
      // (v0.10.0, Migration 151).
      const keyResult = await storeVideoKey(user.id, body);
      if (keyResult) {
        return new Response(
          JSON.stringify({ error: keyResult.error }),
          {
            status: keyResult.status,
            headers: { "Content-Type": "application/json" },
          },
        );
      }

      // Optionale KI-Schaetzung (nur Orientierung fuer die manuelle
      // Pruefung, Plausibilitaets-Grenzen werden serverseitig geprueft).
      const rawEstimate = Number(body.estimatedAge);
      const rawFaces = Number(body.faceCount);
      const estimatedAge = Number.isFinite(rawEstimate)
        ? Math.round(rawEstimate)
        : null;
      const faceCount = Number.isFinite(rawFaces)
        ? Math.round(rawFaces)
        : null;
      const estimateOk = estimatedAge !== null && estimatedAge >= 5 &&
        estimatedAge <= 120 && faceCount !== null && faceCount >= 0 &&
        faceCount <= 10;

      // Minderjaehrigkeits-Vermerk (v0.10.0, Migration 144).
      //
      // Das Alter kommt aus dem GEBURSTTAG im Profil, nicht aus der
      // KI-Schaetzung - die ist ein Client-Wert und damit nicht
      // belastbar. Wer 21 oder juenger ist, wird von Hand geprueft und
      // nie automatisch freigegeben. Der Status wird schon bei der
      // Einreichung gesetzt, damit der Admin die Warteschlange sofort
      // sieht und nicht erst nach dem Triage-Versuch.
      const { data: ageProfile } = await supabaseAdmin
        .from("profiles")
        .select("birth_date")
        .eq("user_id", user.id)
        .maybeSingle();
      const statedAge = statedAgeFromBirthDate(
        (ageProfile as { birth_date?: string } | null)?.birth_date ?? null,
      );
      const isMinor = statedAge !== null && statedAge <= MINOR_REVIEW_AGE;

      const { error: updateError } = await supabaseAdmin
        .from("profiles")
        .update({
          verification_video_path: videoPath,
          verification_status: isMinor ? "pending_minor" : "pending",
          ...(estimateOk ? { verification_estimated_age: estimatedAge } : {}),
        })
        .eq("user_id", user.id);

      if (updateError) {
        console.error("Submit update error:", updateError);
        return new Response(JSON.stringify({ error: "Update failed" }), {
          status: 500, headers: { "Content-Type": "application/json" },
        });
      }
      return new Response(
        JSON.stringify({
          ok: true,
          status: isMinor ? "pending_minor" : "pending",
          minorReview: isMinor,
        }),
        { status: 200, headers: { "Content-Type": "application/json" } },
      );
    }

    // ------------------------------------------------------------------
    // Aktion: Auto (KI-Triage unauffaellig, 095).
    //
    // Voraussetzungen (alle serverseitig nachgeprueft):
    //   - Video-Objekt existiert (gegen leere Auto-Calls),
    //   - genau 1 Gesicht, Liveness ok (Client-Claim),
    //   - Abweichung |KI - angegebenes Alter| <= 2 Jahre,
    //   - Play Integrity (v0.9.0): das Google-Verdict MUSS bestehen.
    //     Ohne Token (F-Droid, iOS, alte Builds) gibt es KEINE
    //     automatische Freigabe mehr, sondern manuelle Pruefung
    //     (v0.10.0, Security-Audit: die KI-Angaben sind Client-Werte
    //     und damit nicht belastbar).
    //   - juengere Personen (bis 21) werden immer von Hand geprueft
    //     (Status 'pending_minor'), nie automatisch freigegeben.
    //   - aktueller Status 'none' oder 'rejected' (kein Ueberspringen
    //     einer laufenden manuellen Pruefung, kein Doppel-Badge).
    // Wirkung: Badge sofort (is_verified), Status 'auto', Video bleibt
    // fuer Stichproben erhalten.
    // ------------------------------------------------------------------
    if (action === "auto") {
      if (await isRateLimited(user.id)) {
        return new Response(
          JSON.stringify({ error: "Zu viele Versuche, bitte spaeter erneut." }),
          { status: 429, headers: { "Content-Type": "application/json" } },
        );
      }
      const estimatedAge = Math.round(Number(body.estimatedAge));
      const faceCount = Math.round(Number(body.faceCount));
      const livenessOk = body.liveness === true;

      if (
        !Number.isFinite(estimatedAge) || estimatedAge < 5 ||
        estimatedAge > 120 || !Number.isFinite(faceCount) ||
        !livenessOk
      ) {
        return new Response(
          JSON.stringify({ error: "Ungueltige KI-Angaben" }),
          { status: 400, headers: { "Content-Type": "application/json" } },
        );
      }
      // Play Integrity (v0.9.0, verschaerft in v0.10.0): Das Verdict
      // MUSS bestehen, sonst manuelle Pruefung (fail-closed dorthin).
      //
      // BISHER: ohne Token (F-Droid, iOS, alte Builds, Fehler) ging es
      // direkt zur Auto-Freigabe. Damit war das Alters-Badge faktisch
      // selbst ausgefuellt: estimatedAge und faceCount sind Client-Werte,
      // und ein modifizierter Client konnte beide passend senden. In
      // einer App mit Jugendschutz ist das die entscheidende Luecke.
      //
      // JETZT: ohne bestandenes Verdict gibt es keine automatische
      // Freigabe. Der Fall geht in die manuelle Pruefung. Das ist
      // strenger als vorher - Bewusst. F-Droid- und iOS-Nutzer koennen
      // weiterhin verifiziert werden, aber eben nur von Hand.
      const integrityToken = typeof body.integrityToken === "string"
        ? body.integrityToken
        : null;
      const integrityNonce = typeof body.integrityNonce === "string"
        ? body.integrityNonce
        : null;
      let integrityOk = false;
      if (integrityToken && integrityNonce) {
        // SECURITY-AUDIT 08.12.2026 (H-4): Die Nonce muss vom Server
        // stammen, zu DIESEM Nutzer gehören und unverbraucht sein.
        // Vorher genügte ein Paar aus Token + selbst ausgedachter Nonce
        // ("Verifizierung als Dienstleistung": ein echtes Gerät, viele
        // Konten, zehn Minuten Gültigkeit). Der Verbrauch ist ein
        // löschender DELETE – genau einmal, genau für ihren Besitzer.
        const nonceOk = await consumeIntegrityNonce(
          user.id,
          integrityNonce,
        );
        integrityOk = nonceOk && await verifyPlayIntegrity(
          integrityToken,
          integrityNonce,
        );
      }
      if (!integrityOk) {
        console.log(
          "Auto abgelehnt: kein bestandenes Play-Integrity-Verdict",
        );
        return new Response(
          JSON.stringify({
            error: "Manuelle Pruefung erforderlich",
            reason: integrityToken ? "integrity_failed" : "integrity_missing",
          }),
          { status: 422, headers: { "Content-Type": "application/json" } },
        );
      }
      // Server-seitige Abweichung (Fix: client-gelieferte `deviation` wird
      // IGNORIERT - modifizierte Clients konnten eine passende Abweichung
      // behaupten und das Badge erschleichen). Angegebenes Alter kommt aus
      // dem Profil-Geburtsdatum.
      const { data: ageProfile } = await supabaseAdmin
        .from("profiles")
        .select("birth_date")
        .eq("user_id", user.id)
        .maybeSingle();
      const statedAge = statedAgeFromBirthDate(
        (ageProfile as { birth_date?: string } | null)?.birth_date ?? null,
      );
      if (statedAge == null) {
        return new Response(
          JSON.stringify({ error: "Manuelle Pruefung erforderlich" }),
          { status: 422, headers: { "Content-Type": "application/json" } },
        );
      }
      // MINDERJAEHRIGKEITS-PRUEFUNG (v0.10.0, Security-Audit).
      //
      // Der submit-Pfad setzt den Status 'pending_minor'; der auto-Pfad
      // pruefte das Alter bis jetzt NICHT. Wer direkt action:"auto"
      // aufrief, bekam is_verified=true ohne jede Alterspruefung - die
      // Konstante MINOR_REVIEW_AGE war im Kommentar beschrieben, im
      // Code aber nur an einer Stelle verwendet.
      //
      // ZWEI Pruefungen, weil man sich als aelter ausgeben kann:
      //
      // 1) Das ANGEGEBENE Alter (aus dem Geburtsdatum) ist juenger als
      //    21 -> nie automatisch freigeben, immer von Hand pruefen.
      //
      // 2) Die KI-Schaetzung deutet auf juenger als 22 hin, obwohl
      //    das angegebene Alter erlaubt, dass es passt. Das ist genau
      //    die Konstellation eines Luegners: er gibt 30 an, sieht aber
      //    20 aus. In dem Fall ist die Abweichung zwar kleiner als zwei
      //    Jahre, die Sache selbst ist aber ein Fall fuer die Hand.
      const deklariertJuenger = statedAge !== null &&
        statedAge <= MINOR_REVIEW_AGE;
      const geschaetztJuenger = estimatedAge < MINOR_REVIEW_AGE + 1;

      if (deklariertJuenger || geschaetztJuenger) {
        await supabaseAdmin
          .from("profiles")
          .update({ verification_status: "pending_minor" })
          .eq("user_id", user.id);
        return new Response(
          JSON.stringify({
            error: "Manuelle Pruefung erforderlich",
            reason: deklariertJuenger ? "minor_declared" : "minor_estimated",
          }),
          { status: 422, headers: { "Content-Type": "application/json" } },
        );
      }

      if (faceCount !== 1 || Math.abs(estimatedAge - statedAge) > 2) {
        return new Response(
          JSON.stringify({ error: "Manuelle Pruefung erforderlich" }),
          { status: 422, headers: { "Content-Type": "application/json" } },
        );
      }

      const { data: obj } = await supabaseAdmin.storage
        .from("verification-videos")
        .list(user.id, { limit: 10 });
      // BUG (Security-Audit 22.10.2026): hier wurde auf 'video.mp4'
      // geprueft. Seit v0.10.0 (Migration 151) laedt der Client das Video
      // aber verschluesselt als 'video.mp4.enc' hoch - die automatische
      // Freigabe endete deshalb IMMER mit HTTP 400 "Video nicht gefunden".
      if (!obj || !obj.some((o) => o.name === "video.mp4.enc")) {
        return new Response(
          JSON.stringify({ error: "Video nicht gefunden (Upload fehlt)" }),
          { status: 400, headers: { "Content-Type": "application/json" } },
        );
      }

      // Schluessel ablegen (v0.10.0, Security-Audit 31.10.2026).
      //
      // Der Auto-Pfad laesst das Video fuer die Stichprobe liegen (das
      // Video bleibt fuer Stichproben erhalten). Ohne Schluessel kann
      // die Admin-Sichtung es nicht entschluesseln - die Stichprobe der
      // automatisch freigegebenen Faelle waere damit unmoeglich.
      //
      // Der Client schickt den Schluessel jetzt auch hier mit (vorher
      // nur beim Submit).
      const autoKeyResult = await storeVideoKey(user.id, body);
      if (autoKeyResult) {
        return new Response(
          JSON.stringify({ error: autoKeyResult.error }),
          {
            status: autoKeyResult.status,
            headers: { "Content-Type": "application/json" },
          },
        );
      }

      const { data: profile } = await supabaseAdmin
        .from("profiles")
        .select("verification_status, is_verified")
        .eq("user_id", user.id)
        .maybeSingle();
      const currentStatus = profile?.verification_status ?? "none";
      // 'rejected' blockiert die Auto-Freigabe ebenfalls.
      //
      // BUG (Security-Audit 2026-10-19): nach einer Admin-Ablehnung war
      // der Status 'rejected' und 'auto' liess sich trotzdem aufrufen -
      // das Badge war binnen Minuten wieder da. Eine Ablehnung muss
      // klebend sein: wer abgelehnt wurde, geht ueber die manuelle
      // Pruefung. Neu einreichen ist erlaubt (submit), das fuehrt aber
      // in 'pending'/'pending_minor', nicht in ein Badge.
      if (
        profile?.is_verified === true ||
        currentStatus === "pending" ||
        currentStatus === "pending_minor" ||
        currentStatus === "rejected"
      ) {
        return new Response(
          JSON.stringify({ error: "Keine Auto-Freigabe moeglich" }),
          { status: 409, headers: { "Content-Type": "application/json" } },
        );
      }

      // verified_age mitschreiben (v0.10.0, Migration 155).
      //
      // Das ist das Alter, das im Jugendschutz-Filter zaehlt. Ohne
      // dieses Feld wuerde weiterhin das DEKLARIERTE birth_date
      // entscheiden - und damit waere die Verifizierung fuer den
      // Jugendschutz irrelevant (Nutzer-Einwand vom 21.10.2026).
      //
      // KONSERVATIV (Security-Audit 22.10.2026): die KI-Schaetzung ist ein
      // CLIENT-Wert - sie wird im Browser ausgewertet und gemeldet. Sie
      // ist damit keine unabhaengige Messung, auch wenn der Code hier
      // das behauptet hat. Gesetzt wird deshalb das JUENGERE der beiden
      // Werte: estimatedAge und statedAge.
      //
      // Der Grund ist die Richtung des Risikos. Eine zu junge Angabe
      // schliesst Begegnungen aus, die erlaubt waeren - unangenehm, aber
      // nicht gefaehrlich. Eine zu alte Angabe dagegen wuerde eine
      // minderjaehrige Person als erwachsen behandeln und damit genau
      // den Schutzwall aushebeln, den diese Funktion aufbauen soll.
      // Der kleinere Wert kann nur zu streng sein, nie zu lax.
      const verifiedAge = Math.min(estimatedAge, statedAge);

      const { error: updateError } = await supabaseAdmin
        .from("profiles")
        .update({
          verification_video_path: `${user.id}/video.mp4.enc`,
          verification_estimated_age: estimatedAge,
          verification_status: "auto",
          is_verified: true,
          verified_age: verifiedAge,
          // Zeitpunkt der Freigabe (v0.10.0, Migration 171): Startpunkt
          // der 30-Tage-Frist fuer das Verifikations-Video. Vorher lief
          // die Frist ab dem Upload - ein Video, das 25 Tage auf die
          // Sichtung wartete, wurde am Tag der Freigabe geloescht.
          verification_approved_at: new Date().toISOString(),
        })
        .eq("user_id", user.id);

      if (updateError) {
        console.error("Auto update error:", updateError);
        return new Response(JSON.stringify({ error: "Update failed" }), {
          status: 500, headers: { "Content-Type": "application/json" },
        });
      }
      return new Response(JSON.stringify({ ok: true, status: "auto" }), {
        status: 200, headers: { "Content-Type": "application/json" },
      });
    }

    // ------------------------------------------------------------------
    // Aktion: Review (nur Admin).
    // ------------------------------------------------------------------
    if (!(await isAdminUser(user.id))) {
      return new Response(JSON.stringify({ error: "Forbidden" }), {
        status: 403, headers: { "Content-Type": "application/json" },
      });
    }

    // BEFUND 20.12.2026 (F11): Schritt-Nachweis wie in delete-account
    // (M-6/M-14). Der Review gibt Freigaben - ein gestohlener
    // Admin-Token genuegte dafuer bisher ohne jeden zweiten Beweis.
    // Verlangt: AAL2 (bei MFA-Konten) ODER eine frische Sitzung unter
    // 10 Minuten. Antworten: 403 mfa_required bzw. 401 reauth_required.
    const abbruch = await schrittNachweis(supabaseAdmin, user.id, token);
    if (abbruch) return abbruch;

    const targetUserId = String(body.targetUserId ?? "");
    const { isVerified } = body;

    if (!UUID_REGEX.test(targetUserId) || typeof isVerified !== "boolean") {
      return new Response(
        JSON.stringify({ error: "targetUserId (uuid) and isVerified (boolean) required" }),
        { status: 400, headers: { "Content-Type": "application/json" } },
      );
    }

    // Bei einer Freigabe das verifizierte Alter mitschreiben
    // (v0.10.0, Migration 155). Massgeblich ist die KI-Schaetzung,
    // wenn sie vorliegt - der Admin hat das Video gesehen, die
    // Schaetzung stuetzt sein Urteil. Ohne Schaetzung (etwa bei
    // manueller Freigabe eines alten Falls) bleibt es beim
    // deklarierten Alter.
    //
    // KONSERVATIV (Security-Audit 22.10.2026): die KI-Schaetzung stammt
    // vom Client und ist keine unabhaengige Messung. Gesetzt wird das
    // JUENGERE von Schaetzung und deklariertem Alter - so kann das
    // Ergebnis nie zu alt ausfallen. Ein zu junges Alter schliesst
    // Begegnungen aus, die erlaubt waeren; ein zu altes wuerde eine
    // minderjaehrige Person als erwachsen behandeln.
    let verifiedAge: number | null = null;
    if (isVerified) {
      const { data: alt } = await supabaseAdmin
        .from("profiles")
        .select("verification_estimated_age, birth_date")
        .eq("user_id", targetUserId)
        .maybeSingle();
      const est = (alt as { verification_estimated_age?: number } | null)
        ?.verification_estimated_age;
      const declared = statedAgeFromBirthDate(
        (alt as { birth_date?: string } | null)?.birth_date ?? null,
      );
      if (typeof est === "number" && est >= 16 && est <= 100) {
        const gerundet = Math.round(est);
        verifiedAge = declared != null ? Math.min(gerundet, declared) : gerundet;
      }
    }

    // -----------------------------------------------------------------
    // Das Review passiert jetzt in EINER Datenbanktransaktion.
    //
    // BEFUND (Security-Audit 04.11.2026): Der Review-Pfad war die
    // EINZIGE Aktion ohne Bremse. Die Pfade "submit" und "auto"
    // hatten ein Rate-Limit, dieser nicht - mit einem geleakten
    // Admin-Token konnte jemand massenhaft Freigaben erteilen oder
    // verweigern. Und es gab keinen Audit-Eintrag: wer wann wen
    // freigab, war nicht nachvollziehbar.
    //
    // public.admin_review_verification() (Migration 180) prueft selbst,
    // dass der Aufrufer Admin ist, begrenzt auf 60 Reviews pro Admin und
    // Stunde und schreibt den Audit-Eintrag in derselben Transaktion
    // wie die Aenderung. Ein Review ohne Spur ist damit nicht moeglich.
    // -----------------------------------------------------------------
    const { data: reviewData, error: reviewError } = await supabaseAdmin.rpc(
      "admin_review_verification",
      {
        p_admin_id: user.id,
        p_target_user_id: targetUserId,
        p_is_verified: isVerified,
        p_verified_age: verifiedAge,
      },
    );

    if (reviewError || !reviewData) {
      console.error("admin_review_verification fehlgeschlagen:", reviewError);
      return new Response(JSON.stringify({ error: "Review failed" }), {
        status: 500, headers: { "Content-Type": "application/json" },
      });
    }

    const review = reviewData as { ok?: boolean; error?: string };
    if (review.ok !== true) {
      // not_admin: die Datenbank hat den Admin bestaetigt - die
      // Edge Function war zu lax. rate_limited: 60 pro Stunde.
      const status = review.error === "not_admin"
        ? 403
        : review.error === "rate_limited"
          ? 429
          : 400;
      console.error("Review abgelehnt:", review.error);
      return new Response(
        JSON.stringify({ error: review.error ?? "review_rejected" }),
        { status, headers: { "Content-Type": "application/json" } },
      );
    }

    // Bei Ablehnung auch den Schluessel loeschen (v0.10.0, Migration
    // 151). Sonst bleibt der Schluessel liegen, obwohl das Video weg
    // ist - und der Schluessel waere die wertvollere Haelfte.
    if (!isVerified) {
      await supabaseAdmin
        .from("verification_video_keys")
        .delete()
        .eq("user_id", targetUserId);
    }

    // Bei Ablehnung das private Video endgueltig loeschen (DSGVO).
    //
    // BUG (Security-Audit 22.10.2026): hier wurde 'video.mp4' geloescht.
    // Seit Migration 151 liegt aber das Chiffrat 'video.mp4.enc' im
    // Bucket - es blieb zurueck, obwohl der Nutzer abgelehnt wurde.
    if (!isVerified) {
      await supabaseAdmin.storage
        .from("verification-videos")
        .remove([`${targetUserId}/video.mp4.enc`]);
    }

    return new Response(JSON.stringify({
      userId: targetUserId, isVerified, updated: true,
    }), { status: 200, headers: { "Content-Type": "application/json" } });
  } catch (e) {
    console.error("Error:", e);
    return new Response(JSON.stringify({ error: "Internal error" }), {
      status: 500, headers: { "Content-Type": "application/json" },
    });
  }
});
