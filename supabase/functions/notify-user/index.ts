// Supabase Edge Function: notify-user
//
// Sendet Push-Benachrichtigungen direkt über die FCM-API v1
// (Transport). Verarbeitung/Speicherung der Daten bleibt in der EU
// (Supabase eu-central-1). FCM dient nur als Zustell-Transport.
//
// Aufrufer:
//   1. DB-Trigger (likes/matches via pg_net) mit Header
//      "x-thestia-internal: <THESTIA_INTERNAL_SECRET>"
//   2. Authentifizierter Client (JWT) – z. B. beim Senden einer
//      Chat-Nachricht (NUR Metadaten, niemals Nachrichteninhalte – E2E).
//
// Die Einzel-Schalter (profiles.notify_matches/likes/messages/dating_hour
// + notifications_enabled) werden VOR dem Versand serverseitig geprüft.
//
// Voraussetzung: kostenloses Firebase-Konto
//   - google-services.json in android/app (Client)
//   - Service-Account-JSON als Secret FIREBASE_SERVICE_ACCOUNT_JSON
//     (Firebase Console -> Project Settings -> Service Accounts ->
//      Generate new private key)
//
// Secrets:
//   THESTIA_INTERNAL_SECRET          – muss zum Vault-Secret 'thestia_internal_secret'
//                                   passen (Migration 040). KEIN hartcodierter
//                                   Fallback: fehlt das Env, ist die Funktion
//                                   für interne Aufrufe geschlossen (fail-closed).
//   SUPABASE_SECRET_KEYS / SUPABASE_SECRET_KEY – automatisch injizierte
//                                   sb_-Keys (secret_jwt_template ->
//                                   service_role)
//   FIREBASE_SERVICE_ACCOUNT_JSON – Service-Account-Schlüssel (siehe oben)

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.120.1";

const THESTIA_INTERNAL_SECRET = Deno.env.get("THESTIA_INTERNAL_SECRET") ?? "";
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

const admin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
  auth: { autoRefreshToken: false, persistSession: false },
});

/** Constant-time-Vergleich (verhindert Timing-Leaks beim Secret-Check). */
function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

/**
 * M-11 (SSRF-Guard): Der UnifiedPush-Endpunkt ist client-kontrolliert.
 * Vor dem serverseitigen Fetch prüfen: https-only, keine Userinfo,
 * kein IP-Literal/localhost, aufgelöste IPs nicht in privaten/internen
 * Netzen. DNS-Fehler werden fail-closed behandelt.
 */
async function isSafeUpEndpoint(
  rawUrl: string,
): Promise<{ ok: boolean; reason?: string }> {
  let url: URL;
  try {
    url = new URL(rawUrl);
  } catch {
    return { ok: false, reason: "not_a_url" };
  }
  if (url.protocol !== "https:") return { ok: false, reason: "not_https" };
  if (url.username || url.password) return { ok: false, reason: "userinfo" };
  const host = url.hostname.toLowerCase().replace(/^\[|\]$/g, "");
  if (!host || host === "localhost" || host.endsWith(".localhost") ||
      host.endsWith(".local") || host.endsWith(".internal")) {
    return { ok: false, reason: "blocked_host" };
  }
  if (/^[0-9.]+$/.test(host)) {
    // IPv4-Literal
    if (isPrivateIPv4(host)) return { ok: false, reason: "private_ip" };
    return { ok: false, reason: "ip_literal_not_allowed" };
  }
  if (host.includes(":")) return { ok: false, reason: "ipv6_literal_not_allowed" };

  // DNS-Aufloesung gegen private Bereiche.
  //
  // BEFUND 04.11.2026: Der Fehlerpfad war fail-OPEN. Jeder Fehler -
  // auch "die Aufloesung schlug fehl" - wurde als "kann nicht pruefen"
  // gelesen und die Anfrage durchgelassen. Der Kommentar behauptete
  // das Gegenteil ("DNS-Fehler werden fail-closed behandelt").
  //
  // Jetzt werden die beiden Faelle getrennt:
  //
  //   * Die Laufzeit kann nicht aufloesen (Deno.resolveDns fehlt):
  //     Eine Grenze der Laufzeit, kein Angriff. Es bleibt bei der
  //     Host-Heuristik - sonst waere die Push-Zustellung kaputt.
  //   * Die Aufloesung schlug fehl (NXDOMAIN, DNS-Fehler): Der Host
  //     existiert nicht. fail-closed - ein Host, der nicht aufloest,
  //     kann auch nichts liefern.
  if (typeof Deno.resolveDns === "function") {
    // SECURITY-AUDIT 08.12.2026 (L-8): A UND AAAA pruefen. Vorher
    // wurde nur IPv4 aufgeloest - ein Hostname mit ausschliesslich
    // AAAA-Eintrag (z. B. ::1 oder fc00::/7) umging die Pruefung.
    // Fail-closed bleibt: loest KEIN Typ auf, ist der Host unbrauchbar.
    let aufgeloest = false;
    for (const typ of ["A", "AAAA"] as const) {
      let records: string[] | null = null;
      try {
        records = await Deno.resolveDns(host, typ);
      } catch {
        records = null;
      }
      if (records === null) continue;
      aufgeloest = true;
      for (const ip of records) {
        const privat = typ === "A" ? isPrivateIPv4(ip) : isPrivateIPv6(ip);
        if (privat) return { ok: false, reason: "resolves_private" };
      }
    }
    if (!aufgeloest) {
      return { ok: false, reason: "dns_resolution_failed" };
    }
  }
  return { ok: true };
}

function isPrivateIPv4(ip: string): boolean {
  const parts = ip.split(".").map((p) => parseInt(p, 10));
  if (parts.length !== 4 || parts.some((p) => Number.isNaN(p))) return true; // fail-closed
  const [a, b] = parts;
  if (a === 10 || a === 127 || a === 0) return true;
  if (a === 169 && b === 254) return true;         // link-local
  if (a === 172 && b >= 16 && b <= 31) return true;
  if (a === 192 && b === 168) return true;
  if (a === 100 && b >= 64 && b <= 127) return true; // CGNAT
  if (a >= 224) return true;                        // multicast/reserved
  return false;
}

// SECURITY-AUDIT 08.12.2026 (L-8): Gegenstueck zu isPrivateIPv4 fuer
// die AAAA-Aufloesung. Fail-closed im Zweifel.
function isPrivateIPv6(ip: string): boolean {
  const s = ip.toLowerCase().trim();
  if (s === "::1" || s === "::") return true;          // loopback/unspecified
  if (/^fe[89ab]/.test(s)) return true;                // link-local fe80::/10
  if (/^f[cd]/.test(s)) return true;                   // ULA fc00::/7
  if (s.startsWith("ff")) return true;                 // multicast
  // IPv4-kompatibel oder -gemappt (::ffff:127.0.0.1): dann die
  // IPv4-Regeln anwenden.
  const v4 = s.match(/(\d{1,3}(?:\.\d{1,3}){3})$/);
  if (v4) return isPrivateIPv4(v4[1]);
  return false;
}

/**
 * SHA-256-Kurzform einer Nutzer-ID für die Transport-Metadaten.
 *
 * AUDIT 4 (L-4/L-6): Die rohe Absender-UUID reiste bisher in jedem
 * FCM-Datenpaket an Google und im UnifiedPush-Transport an den (ggf.
 * öffentlichen) Ntfy-Betreiber - "wer schreibt mit wem" trotz E2E-
 * Chat sichtbar. Die App vergleicht nur, ob der Absender der OFFENE
 * Chat ist - dafür reicht eine Kurzform, die sie lokal nachrechnet.
 */
async function shortIdHash(id: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(id),
  );
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("")
    .slice(0, 32);
}

/**
 * DB-basiertes Rate-Limit pro Absender (Audit B4).
 * Nutzt die persistente RPC consume_rate_limit (Migration 042) –
 * überlebt Cold Starts und ist über alle Instanzen hinweg gültig.
 */
const RATE_LIMIT_MAX = 20;
const RATE_LIMIT_WINDOW_S = 60;

async function isRateLimited(callerId: string, targetId?: string): Promise<boolean> {
  try {
    const { data, error } = await admin.rpc("consume_rate_limit", {
      p_key: `notify-user:${callerId}`,
      p_max_hits: RATE_LIMIT_MAX,
      p_window_seconds: RATE_LIMIT_WINDOW_S,
    });
    if (error) {
      // Fail-closed: Wenn das Limit nicht geprüft werden kann, wird der
      // Versand blockiert (Push ist Best-Effort, kein kritischer Pfad).
      console.error("consume_rate_limit error:", error);
      return true;
    }
    if (data !== true) return true;
  } catch (e) {
    console.error("consume_rate_limit exception:", e);
    return true;
  }
  // SECURITY-AUDIT 08.12.2026 (L-6): Das Limit hing nur am AUFRUFER -
  // ein Angreifer konnte ein Ziel mit 20 Pushes pro Minute dauernd
  // vibrieren lassen. Jetzt zählt zusätzlich das Paar mit.
  if (targetId) {
    try {
      const { data, error } = await admin.rpc("consume_rate_limit", {
        p_key: `notify-pair:${callerId}:${targetId}`,
        p_max_hits: 10,
        p_window_seconds: 3600,
      });
      if (error) {
        console.error("consume_rate_limit error:", error);
        return true;
      }
      return data !== true;
    } catch (e) {
      console.error("consume_rate_limit exception:", e);
      return true;
    }
  }
  return false;
}

// OWASP-Check (18.12.2026, A09): Auch die Rate-Limit-Treffer werden
// persistent protokolliert (Migration 254) - vorher landeten sie nur in
// den Plattform-Logs. Feuer-und-vergiss: ein Protokolleintrag darf nie
// einen Hauptweg aufhalten oder abbrechen. Ohne IP (PII) - hier ist der
// Aufrufer ohnehin angemeldet oder intern.
function merkeSecurityEvent(kind: string, detail: string): void {
  Promise.resolve(admin.rpc("log_security_event", {
    p_kind: kind,
    p_detail: detail,
    p_ip: "",
  })).then(() => {}).catch((e: unknown) =>
    console.error("notify-user: log_security_event:", e)
  );
}

/**
 * Der Benachrichtigungs-Kanal pro kind (Android 8+).
 *
 * BEFUND (19.12.2026, NUTZERWUNSCH): "wenn man nicht in der App ist
 * aber man z. B. eine Nachricht bekommt, [soll man] diese
 * Benachrichtigung erhalten und sie nicht nur still [bekommen]".
 *
 * DER GRUND: die Nachrichten kamen bisher OHNE channel_id an - Android
 * legte sie dann in den FCM-Ersatzkanal "Misc"
 * (fcm_fallback_notification_channel, IMPORTANCE_DEFAULT): kein Popup,
 * und auf manchen Geräten stumm. Die App legt ihre Kanäle jetzt mit
 * Ton, Vibration und hoher Wichtigkeit an (Versionssuffix _v2, siehe
 * NotificationService in der App) - und dieser Kanal wird hier
 * mitgeschickt. Fällt ein Kanal aus (alte App-Version), nutzt FCM den
 * default_notification_channel_id aus dem Manifest der App.
 *
 * Die Namen müssen zu den Kanälen in der App passen
 * (lib/services/server/notification_service.dart).
 */
const channelByKind: Record<string, string> = {
  messages: "messages_v2",
  likes: "likes_v2",
  matches: "matches_v2",
  soft_ping: "matches_v2",
  dating_hour: "events_v2",
  verification: "verification_v2",
  photo_appeal: "verification_v2",
  photo_appeal_approved: "verification_v2",
  photo_appeal_rejected: "verification_v2",
};

/** Serverseitig generierte Texte pro kind (kein client-kontrollierter Text). */
const clientTextsByKind: Record<string, { title: string; body: string }> = {
  messages: { title: "Thestia", body: "Du hast eine neue Nachricht erhalten." },
  // v0.9.0-Feedback ("auf dem anderen Gerät passiert gar nichts"): Nach
  // einem QR-Scan/Like soll die gescannte Person einen Push erhalten.
  // Der Text ist serverseitig fix (kein Phishing), die E1-Beziehungs-
  // prüfung unten verlangt einen EIGENEN Like des Aufrufers an das Ziel.
  likes: { title: "Thestia", body: "Jemand hat deine Vorstellung entdeckt." },
};

/**
 * DIE ERLAUBNISLISTE DER INTERNEN TEXTE (Audit 16.11.2026).
 *
 * BEFUND: Nur der Client-Zweig benutzte feste Texte. Der interne Zweig
 * (DB-Trigger) durfte Titel und Text FREI wählen - eine Änderung an
 * einem Trigger (oder ein kompromittierter Trigger) wäre damit sofort
 * ein Push-Phishing-Kanal: beliebiger Text im App-Look auf dem Gerät
 * des Nutzers.
 *
 * JETZT: Auch der interne Zweig darf nur Texte senden, die hier
 * EXAKT stehen. Alles andere wird durch den neutralen Ersatztext
 * ersetzt. Die Liste entspricht den Texten der DB-Trigger
 * (Migrationen 029/040/079/083/113/146/200/218).
 */
const internalTextsByKind: Record<string, { title: string; body: string }> = {
  matches: {
    title: "Neuer Funke!",
    body: "Du hast einen neuen Funken - schau in deine Funken!",
  },
  likes: {
    title: "Thestia",
    body: "Jemand hat deine Vorstellung entdeckt.",
  },
  soft_ping: {
    title: "Transit Spark",
    body: "Jemand hat dir nach einer Begegnung gegrüßt. Schau in dein Radar.",
  },
  verification: {
    title: "Alles geprüft!",
    body: "Deine Altersprüfung wurde freigegeben - alle Modi sind jetzt offen.",
  },
  // Der Einspruch hat zwei Varianten (freigegeben / abgelehnt) - beide
  // stehen hier fest.
  photo_appeal_approved: {
    title: "Profilbild-Prüfung",
    body: "Dein Einspruch wurde geprüft: Das Bild ist freigegeben.",
  },
  photo_appeal_rejected: {
    title: "Profilbild-Prüfung",
    body: "Dein Einspruch wurde geprüft: Das Bild wurde abgelehnt.",
  },
};

/** Der neutrale Ersatztext fuer alles, was nicht auf der Liste steht. */
const internalFallbackText = {
  title: "Thestia",
  body: "Du hast eine neue Benachrichtigung.",
};

/**
 * Liefert den Text fuer einen internen Aufruf - oder den Ersatztext,
 * wenn der mitgeschickte Text nicht auf der Liste steht.
 *
 * @param kind     Der Aufruf-Art (matches, likes, soft_ping, ...)
 * @param title    Der mitgeschickte Titel (nur zur Pruefung)
 * @param body     Der mitgeschickte Text (nur zur Pruefung)
 */
function internalText(
  kind: string,
  title: unknown,
  body: unknown,
): { title: string; body: string } {
  const kandidaten = [internalTextsByKind[kind]];
  if (kind === "photo_appeal") {
    // Der Einspruch: der Text unterscheidet sich nach der Entscheidung.
    const text = String(body ?? "");
    if (text.includes("freigegeben")) {
      kandidaten.push(internalTextsByKind["photo_appeal_approved"]);
    } else if (text.includes("abgelehnt")) {
      kandidaten.push(internalTextsByKind["photo_appeal_rejected"]);
    }
  }
  for (const kandidat of kandidaten) {
    if (!kandidat) continue;
    if (String(title ?? "") === kandidat.title && String(body ?? "") === kandidat.body) {
      return kandidat;
    }
  }
  return internalFallbackText;
}

/**
 * Audit E1: Clients dürfen nur Nutzer benachrichtigen, mit denen eine
 * reale Beziehung besteht (Match zwischen beiden ODER eigener Like an
 * das Ziel ODER aktive Zufallschat-Session ODER offene Dating-Hour-
 * Session). Interne Trigger-Aufrufe sind davon ausgenommen.
 *
 * NUTZERWUNSCH "Ich muss im Chat sein, um Nachrichten zu erhalten":
 * Zufallschat-/Dating-Hour-Partner sind KEINE Matches - ohne diese
 * Erweiterung wurde ihr Nachrichten-Push mit no_relationship
 * abgelehnt, obwohl eine aktive Session existiert.
 */
async function hasRelationshipBetween(
  callerId: string,
  targetUserId: string,
): Promise<boolean> {
  try {
    const { data } = await admin
      .from("matches")
      .select("id")
      .or(
        `and(user_one_id.eq.${callerId},user_two_id.eq.${targetUserId}),` +
          `and(user_one_id.eq.${targetUserId},user_two_id.eq.${callerId})`,
      )
      .limit(1)
      .maybeSingle();
    if (data) return true;

    // Aktive Zufallschat-Session zwischen beiden (Paarung in BEIDEN
    // Richtungen möglich).
    const { data: randomSession } = await admin
      .from("random_chat_sessions")
      .select("id")
      .eq("status", "active")
      .or(
        `and(user_a.eq.${callerId},user_b.eq.${targetUserId}),` +
          `and(user_a.eq.${targetUserId},user_b.eq.${callerId})`,
      )
      .limit(1)
      .maybeSingle();
    if (randomSession) return true;

    // Offene Dating-Hour-Session zwischen beiden.
    const { data: dhSession } = await admin
      .from("dating_hour_session")
      .select("id")
      .is("ended_at", null)
      .or(
        `and(user_a.eq.${callerId},user_b.eq.${targetUserId}),` +
          `and(user_a.eq.${targetUserId},user_b.eq.${callerId})`,
      )
      .limit(1)
      .maybeSingle();
    if (dhSession) return true;

    // AUDIT 4 (M3): Ein eigener, unbeantworteter Like genügt NICHT mehr
    // als "Beziehung". Damit konnte ein Angreifer nach EINEM Like
    // "neue Nachricht"-Pushes an das Ziel schicken (10/h je Paar), ohne
    // dass je ein Chat existierte. Like-Benachrichtigungen sind
    // Server-Sache (DB-Trigger) und laufen über den internen Zweig.
    return false;
  } catch (e) {
    console.error("relationship check failed:", e);
    // Fail-closed: ohne Beziehungsnachweis wird nicht gepusht.
    return false;
  }
}

/** Erzeugt ein kurzlebiges FCM-Access-Token aus dem Service-Account (JWT-Flow). */
async function getFcmAccessToken(serviceAccountJson: string): Promise<string> {
  const sa = JSON.parse(serviceAccountJson);
  const now = Math.floor(Date.now() / 1000);

  // JWT-Header/Payload (RS256) für Google OAuth.
  const header = { alg: "RS256", typ: "JWT" };
  const claims = {
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: sa.token_uri ?? "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  };
  const b64 = (obj: unknown) =>
    btoa(JSON.stringify(obj)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  const unsigned = `${b64(header)}.${b64(claims)}`;

  // PKCS#8-PEM in CryptoKey umwandeln und signieren.
  const pem = sa.private_key as string;
  const pemBody = pem
    .replace(/-----BEGIN PRIVATE KEY-----/, "")
    .replace(/-----END PRIVATE KEY-----/, "")
    .replace(/\s+/g, "");
  const binary = atob(pemBody);
  const keyBytes = Uint8Array.from(binary, (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey(
    "pkcs8",
    keyBytes,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(unsigned),
  );
  const sigB64 = btoa(String.fromCharCode(...new Uint8Array(signature)))
    .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  const assertion = `${unsigned}.${sigB64}`;

  const tokenResp = await fetch(sa.token_uri ?? "https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  if (!tokenResp.ok) {
    throw new Error(`Google-OAuth fehlgeschlagen: ${tokenResp.status} ${await tokenResp.text()}`);
  }
  const tokenData = await tokenResp.json();
  return tokenData.access_token as string;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405, headers: { "Content-Type": "application/json" },
    });
  }

  // Auth: interner Trigger-Aufruf ODER authentifizierter Client (JWT).
  const internal = req.headers.get("x-thestia-internal") ?? "";
  const isInternal =
    THESTIA_INTERNAL_SECRET !== "" &&
    internal !== "" &&
    timingSafeEqual(internal, THESTIA_INTERNAL_SECRET);

  let callerId = "";
  if (!isInternal) {
    const authHeader = req.headers.get("Authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "");
    try {
      const { data } = await admin.auth.getUser(token);
      if (!data.user) {
        return new Response(JSON.stringify({ error: "Unauthorized" }), {
          status: 401, headers: { "Content-Type": "application/json" },
        });
      }
      callerId = data.user.id;
    } catch {
      return new Response(JSON.stringify({ error: "Unauthorized" }), {
        status: 401, headers: { "Content-Type": "application/json" },
      });
    }
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return new Response(JSON.stringify({ error: "Invalid JSON" }), {
      status: 400, headers: { "Content-Type": "application/json" },
    });
  }

  const targetUserId = String(body.target_user_id ?? "");
  const kind = String(body.kind ?? "");

  if (!targetUserId || !kind) {
    return new Response(JSON.stringify({ error: "Missing target_user_id or kind" }), {
      status: 400, headers: { "Content-Type": "application/json" },
    });
  }

  // Strikte UUID-Validierung (wie match-media): target_user_id fließt in
  // PostgREST-Filter (.or()-Interpolation) - ohne Prüfung wäre die
  // Beziehungsprüfung theoretisch umlenkbar.
  const UUID_REGEX =
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  if (!UUID_REGEX.test(targetUserId)) {
    return new Response(JSON.stringify({ error: "Invalid target_user_id" }), {
      status: 400, headers: { "Content-Type": "application/json" },
    });
  }

  // Nur internen Aufrufen (DB-Trigger) ist es erlaubt, Titel/Text frei zu
  // wählen. Clients bekommen feste, serverseitig generierte Texte - das
  // verhindert Push-Phishing mit beliebigem Inhalt im App-Look.
  // Rate-Limit gilt für BEIDE Zweige (interner Zweig mit globalem Bucket:
  // Secret-Leak darf nicht zu unbegrenztem Push führen).
  let title: string;
  let text: string;
  if (isInternal) {
    // AUDIT 4 (L-5): Auch der interne Zweig zählt das Paar mit - sonst
    // konnte ein Ziel mit dem vollen globalen Budget traktiert werden,
    // während legitime Pushes anderer Nutzer still wegbrechen.
    if (await isRateLimited("internal:global", targetUserId)) {
      merkeSecurityEvent(
        "rate_limit_notify",
        "Limit getroffen (interner Aufruf)",
      );
      return new Response(JSON.stringify({ ok: false, reason: "rate_limited" }), {
        status: 200, headers: { "Content-Type": "application/json" },
      });
    }
    title = String(body.title ?? "Thestia").slice(0, 100);
    text = String(body.body ?? "").slice(0, 200);
    // AUDIT (16.11.2026): Auch der interne Zweig darf NUR die
    // vordefinierten Texte senden. Alles andere (z. B. ein
    // veraenderter oder kompromittierter Trigger) wird auf den
    // neutralen Ersatztext zurueckgefallen - damit kann kein
    // Push-Phishing ueber die App laufen.
    const erlaubt = internalText(kind, title, text);
    title = erlaubt.title;
    text = erlaubt.body;
  } else {
    // BEFUND (08.11.2026, Betreiber): "Keine doppelten Benachrichtigungen
    // fuer das Selbe." Live gemessen (tool/measure_push_duplicates.sql):
    // der Like-Versand lief ZWEIMAL - einmal ueber den DB-Trigger
    // (notify_push_trigger) und einmal ueber einen Aufruf der App.
    //
    // Der Like-Versand ist jetzt ausschliesslich Sache des Servers: der
    // Trigger weiss, ob aus dem Like ein Funke wird, und schickt dann
    // nur EINE Meldung. Ein Client-Aufruf koennte das nicht wissen -
    // er wuerde immer die zweite Meldung erzeugen. Deshalb wird er
    // abgelehnt.
    if (kind === "likes") {
      return new Response(
        JSON.stringify({ ok: false, reason: "kind_server_only" }),
        { status: 400, headers: { "Content-Type": "application/json" } },
      );
    }
    const fixed = clientTextsByKind[kind];
    if (!fixed) {
      // Client darf nur die unterstützten kinds auslösen.
      return new Response(JSON.stringify({ error: "Invalid kind" }), {
        status: 400, headers: { "Content-Type": "application/json" },
      });
    }
    if (await isRateLimited(callerId, targetUserId)) {
      merkeSecurityEvent(
        "rate_limit_notify",
        "Limit getroffen (Client-Aufruf)",
      );
      return new Response(JSON.stringify({ ok: false, reason: "rate_limited" }), {
        status: 200, headers: { "Content-Type": "application/json" },
      });
    }
    // Audit E1: Push nur an Nutzer, mit denen der Aufrufer eine reale
    // Beziehung hat (Match oder eigener Like). Verhindert Belästigung
    // über beliebige target_user_id-Werte.
    if (!(await hasRelationshipBetween(callerId, targetUserId))) {
      return new Response(JSON.stringify({ ok: false, reason: "no_relationship" }), {
        status: 200, headers: { "Content-Type": "application/json" },
      });
    }
    title = fixed.title;
    text = fixed.body;
  }

  // Einzel-Schalter + Master serverseitig prüfen (Service-Role, RLS-frei).
  const { data: profile } = await admin
    .from("profiles")
    .select("notifications_enabled, notify_matches, notify_likes, notify_messages, notify_dating_hour, fcm_token, up_endpoint")
    .eq("user_id", targetUserId)
    .maybeSingle();

  if (!profile) {
    return new Response(JSON.stringify({ ok: false, reason: "no_profile" }), {
      status: 200, headers: { "Content-Type": "application/json" },
    });
  }
  if (profile.notifications_enabled !== true) {
    return new Response(JSON.stringify({ ok: false, reason: "master_disabled" }), {
      status: 200, headers: { "Content-Type": "application/json" },
    });
  }
  const flagByKind: Record<string, string> = {
    matches: "notify_matches",
    likes: "notify_likes",
    messages: "notify_messages",
    dating_hour: "notify_dating_hour",
  };
  const flag = flagByKind[kind];
  if (flag && profile[flag] !== true) {
    return new Response(JSON.stringify({ ok: false, reason: "kind_disabled" }), {
      status: 200, headers: { "Content-Type": "application/json" },
    });
  }

  // ---- UnifiedPush (Google-frei, F-Droid-Variante) ----
  // Wenn ein Endpunkt hinterlegt ist, geht der Versand DORTHIN (z. B.
  // eigener ntfy-Server) und FCM wird nicht mehr kontaktiert.
  const upEndpoint = (profile.up_endpoint as string | null)?.trim();
  if (upEndpoint) {
    // M-11 (SSRF-Guard): Endpunkt ist client-kontrolliert. Vor dem Fetch
    // https + Host-Checks + DNS-Auflösung gegen private/interne Netze.
    const endpointSafe = await isSafeUpEndpoint(upEndpoint);
    if (!endpointSafe.ok) {
      console.error("UnifiedPush-Endpunkt abgelehnt:", endpointSafe.reason);
      return new Response(JSON.stringify({ ok: false, reason: "up_invalid" }), {
        status: 200, headers: { "Content-Type": "application/json" },
      });
    }
    try {
      const upResp = await fetch(upEndpoint, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          title,
          message: text,
          kind,
          // AUDIT 4 (L-6): keine rohe UUID an den (ggf. öffentlichen)
          // Ntfy-Betreiber - nur die Kurzform zum Unterdrücken im
          // offenen Chat.
          from_hash: await shortIdHash(
            isInternal
              ? String((body as Record<string, unknown>).from_user_id ?? "")
              : callerId,
          ),
        }),
      });
      if (!upResp.ok) {
        console.error("UnifiedPush-Fehler:", upResp.status, await upResp.text());
        return new Response(JSON.stringify({ ok: false, reason: "up_error" }), {
          status: 200, headers: { "Content-Type": "application/json" },
        });
      }
      return new Response(JSON.stringify({ ok: true, transport: "unifiedpush" }), {
        status: 200, headers: { "Content-Type": "application/json" },
      });
    } catch (e) {
      console.error("UnifiedPush-Exception:", e);
      return new Response(JSON.stringify({ ok: false, reason: "up_error" }), {
        status: 200, headers: { "Content-Type": "application/json" },
      });
    }
  }

  // AUDIT 4 (M5): Push-Tokens JE GERÄT (fcm_tokens, Migration 249).
  // Vorher eine Spalte: "alle anderen abmelden" liess den Token des
  // widerrufenen Geräts stehen - FCM-Zustellung braucht keine Session
  // und lieferte weiter dorthin. Rückfallebene: der alte Ein-Spalten-
  // Token, falls noch nichts registriert ist.
  const { data: tokenRows } = await admin
    .from("fcm_tokens")
    .select("token")
    .eq("user_id", targetUserId)
    .order("updated_at", { ascending: false })
    .limit(5);
  const tokens: string[] = (tokenRows ?? []).map((r) => String(r.token));
  if (tokens.length === 0 && profile.fcm_token) {
    tokens.push(String(profile.fcm_token));
  }
  if (tokens.length === 0) {
    return new Response(JSON.stringify({ ok: false, reason: "no_fcm_token" }), {
      status: 200, headers: { "Content-Type": "application/json" },
    });
  }

  const serviceAccount = Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON") ?? "";
  if (!serviceAccount) {
    console.error("FIREBASE_SERVICE_ACCOUNT_JSON not set");
    return new Response(JSON.stringify({ ok: false, reason: "not_configured" }), {
      status: 200, headers: { "Content-Type": "application/json" },
    });
  }

  try {
    const accessToken = await getFcmAccessToken(serviceAccount);
    const projectId = (JSON.parse(serviceAccount) as { project_id?: string }).project_id;
    if (!projectId) throw new Error("project_id fehlt im Service-Account");

    // NUTZERWUNSCH ("Benachrichtigung fehlt, wenn App offen"): Die App
    // zeigt FCM-Nachrichten im VORDERGRUND selbst an - dafür braucht sie
    // die Metadaten (kind + Absender), um den push im offenen Chat des
    // Absenders zu unterdrücken. Nur Metadaten (keine Inhalte, E2E).
    // AUDIT 4 (L-4): als Kurzform, nicht als rohe UUID - Google soll
    // nicht mitlesen, WER mit wem schreibt.
    const fromUserId = isInternal
      ? String((body as Record<string, unknown>).from_user_id ?? "")
      : callerId;
    const fromHash = await shortIdHash(fromUserId);

    let delivered = 0;
    for (const token of tokens) {
      const resp = await fetch(
        `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`,
        {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            Authorization: `Bearer ${accessToken}`,
          },
          body: JSON.stringify({
            message: {
              token,
              notification: { title, body: text },
              // AUDIT 4 (L-4): nur die Kurzform der Absender-ID (fromHash).
              data: { kind: kind, from_hash: fromHash },
              android: {
                priority: "high",
                notification: {
                  // WICHTIG: Ohne icon zeigt Android in der Statusleiste
                  // das App-Launcher-Icon (opakes Viereck). Die weiße
                  // Herz-Silhouette der App ist als Alpha-Maske gebaut.
                  icon: "notification_icon",
                  // Der Kanal der App mit Ton und Vibration (siehe
                  // channelByKind) - ohne ihn landet die Meldung im
                  // stillen FCM-Ersatzkanal "Misc".
                  channel_id: channelByKind[kind] ?? "messages_v2",
                  sound: "default",
                  default_vibrate_timings: true,
                  notification_priority: "PRIORITY_HIGH",
                  // Audit N-16 (wie in der App): nichts Klarmachen auf
                  // dem Sperrbildschirm. Die Texte sind ohnehin generisch
                  // (E2E - niemals Nachrichteninhalte).
                  visibility: "PRIVATE",
                  // Das farbige Logo rechts neben dem Text (große
                  // Ansicht). Die Datei liegt auf der Website - das
                  // Gerät lädt sie, Google sieht nur die URL eines
                  // statischen Bildes, keine Nachrichteninhalte.
                  image: "https://thestia.de/logo.png",
                },
              },
              apns: {
                payload: {
                  aps: {
                    alert: { title, body: text },
                    // OHNE sound ist eine iOS-Benachrichtigung STILL -
                    // der Systemton ist gewollt (NUTZERWUNSCH 19.12.2026).
                    sound: "default",
                    "interruption-level": "active",
                  },
                },
              },
            },
          }),
        },
      );
      const respBody = await resp.text();
      if (resp.ok) {
        delivered++;
        console.log("FCM OK:", respBody.slice(0, 200));
      } else {
        console.error("FCM-Send-Fehler:", resp.status, respBody);
      }
    }
    if (delivered === 0) {
      return new Response(JSON.stringify({ ok: false, reason: "fcm_error" }), {
        status: 200, headers: { "Content-Type": "application/json" },
      });
    }
    return new Response(JSON.stringify({ ok: true, delivered }), {
      status: 200, headers: { "Content-Type": "application/json" },
    });
  } catch (e) {
    console.error("FCM-Exception:", e);
    return new Response(JSON.stringify({ ok: false, reason: "error" }), {
      status: 200, headers: { "Content-Type": "application/json" },
    });
  }
});
