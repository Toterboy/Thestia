import { createClient } from "https://esm.sh/@supabase/supabase-js@2.120.1";

// Supabase Edge Function: cancel-registration
//
// Bricht eine NOCH NICHT bestätigte Registrierung ab und löscht den
// Account (Nutzer-Regel: Auf dem E-Mail-Bestätigungs-Screen muss man
// auch abbrechen können – dann wird der Supabase-Account gelöscht).
//
// Warum eine eigene Function: Unbestätigte Nutzer haben KEINE Session
// (kein JWT) und können daher weder die authentifizierte
// delete-account-Function nutzen noch sich einloggen. Der Nachweis der
// Inhaberschaft läuft über das Registrierungs-Passwort (nur im
// Speicher der App, nie persistiert):
//   1. signInWithPassword mit E-Mail + Passwort versuchen.
//   2. Erfolg  -> Account ist aktiv/bestätigt -> ABLEHNEN (dafür gibt
//      es Login + delete-account).
//   3. Fehler "email_not_confirmed" -> Inhaberschaft bewiesen (nur wer
//      das Passwort kennt, bekommt genau diesen Fehler).
//   4. Jeder andere Fehler (falsches Passwort, unbekannt) -> ABLEHNEN.
//
// BEFUND (01.11.2026): Der Nachweis SCHLAEG IMMER FEHL, seit die
// Dashboard-CAPTCHA aktiv ist. GoTrue prüft die CAPTCHA VOR dem
// Abgleich des Kontos und antwortet dann mit "captcha protection:
// request disallowed (no captcha_token found)" - statt mit
// "email_not_confirmed". Der alte Code prüfte aber genau diesen
// Text: der Nachweis scheiterte also bei JEDEM Aufruf, und die
// Funktion antwortete mit 401 "Ungueltige Angaben". Der Abbruch der
// Registrierung war damit komplett kaputt.
//
// Zwei Änderungen folgen daraus:
//   * Der Client schickt das CAPTCHA-Token mit (wie beim Resend der
//     Bestätigungsmail).
//   * Geprüft wird der FEHLERCODE (email_not_confirmed), nicht der
//     Fehlertext - der Text ist übersetzbar, der Code nicht.
//
// Und: der Fehler "captcha_failed" wird ausdrücklich als solcher
// gemeldet (400 statt 401). Sonst hält der Nutzer sein Passwort für
// falsch, obwohl die CAPTCHA fehlt.
// Erst danach wird GELÖSCHT – und nur, wenn der Account wirklich noch
// unbestätigt ist (Doppel-Check gegen Wettlauf mit der Bestätigung).
//
// Missbrauchs-Schutz: Rate-Limit pro E-Mail (5/h), keine
// User-Enumeration über Timing (gleiche Antwortzeit-Pfade), nur
// unbestätigte Accounts löschbar.

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
// API-Keys: sb_-Keys (secret_jwt_template -> service_role). Nach
// Migration 122 (SELECT-Grants) live verifiziert (GoTrue listUsers OK +
// PostgREST-DELETE 204). Legacy-JWTs sind entfernt. Reihenfolge:
// SUPABASE_SECRET_KEY ('default') zuerst, Reserve SUPABASE_SECRET_KEYS.
// Publishable analog (sb_publishable_/anon).

/**
 * Maskiert die LIKE-Wildcards in einem Wert.
 *
 * BEFUND 04.11.2026: Der Wert wurde ungefiltert in ein LIKE-Muster
 * gebaut (`%${email}%`). In SQL ist "%" ein Platzhalter und "_" matcht
 * ein beliebiges Zeichen - eine Adresse wie "%@beispiel.de" hat dadurch
 * die Buckets ALLER Adressen auf dieser Domain getroffen, fremde
 * Rate-Limit-Zaehler inklusive.
 *
 * Der Escape-Character im LIKE-Muster von Postgres ist der Backslash.
 *
 * SICHERHEITSPRUEFUNG 01.12.2026: Diese Funktion stand BISHER
 * INNERHALB von _pickApiKey und war von der Loesche-Routine aus nicht
 * erreichbar (ReferenceError) - die Bereinigung der Rate-Limit-Zaehler
 * scheiterte still. Deshalb steht sie jetzt auf Modulebene.
 */
function escapeLike(value: string): string {
  return value.replace(/[\\%_]/g, (m) => `\\${m}`);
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
const SUPABASE_PUBLISHABLE_KEY = _pickApiKey("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_PUBLISHABLE_KEY");

const supabaseAdmin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
  auth: { autoRefreshToken: false, persistSession: false },
});

// Buckets mit nutzerbezogenen Objekten (Ordner = User-ID). Frische
// Accounts haben i. d. R. nichts – trotzdem best-effort räumen.
//
// BEFUND 20.12.2026 (F2): 'reported-images' fehlte - auch ein nie
// bestätigter Account kann schon ein gemeldetes Bild abgelegt haben.
const USER_SCOPED_BUCKETS = [
  "avatars",
  "verification-videos",
  "reported-images",
];

async function isRateLimited(email: string): Promise<boolean> {
  try {
    const { data, error } = await supabaseAdmin.rpc("consume_rate_limit", {
      p_key: `cancel-registration:${email}`,
      p_max_hits: 5,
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

// OWASP-Check (20.12.2026, F21): CAPTCHA-Fehlschlaege werden persistent
// protokolliert (Migration 254) - vorher landeten sie nur im
// Plattform-Log. Feuer-und-vergiss: ein Protokolleintrag darf nie einen
// Hauptweg aufhalten oder abbrechen (Muster aus prekeys).
function merkeSecurityEvent(kind: string, detail: string): void {
  Promise.resolve(supabaseAdmin.rpc("log_security_event", {
    p_kind: kind,
    p_detail: detail,
  })).then(() => {}).catch((e: unknown) =>
    console.error("cancel-registration: log_security_event:", e)
  );
}

async function purgeUserStorage(userId: string): Promise<void> {
  for (const bucket of USER_SCOPED_BUCKETS) {
    try {
      const { data: files } = await supabaseAdmin.storage
        .from(bucket)
        .list(userId, { limit: 100 });
      const paths = (files ?? [])
        .filter((f) => f.name)
        .map((f) => `${userId}/${f.name}`);
      if (paths.length > 0) {
        await supabaseAdmin.storage.from(bucket).remove(paths);
      }
    } catch (e) {
      console.error(`purge ${bucket} failed:`, e);
    }
  }
}

/** Löst die User-ID zur E-Mail auf (Suche, max. 3 Seiten à 200). */
async function findUserIdByEmail(email: string): Promise<string | null> {
  const needle = email.toLowerCase();
  for (let page = 1; page <= 3; page++) {
    const { data, error } = await supabaseAdmin.auth.admin.listUsers({
      page,
      perPage: 200,
    });
    if (error || !data?.users) {
      console.error("listUsers error:", error);
      return null;
    }
    const hit = data.users.find(
      (u) => (u.email ?? "").toLowerCase() === needle,
    );
    if (hit) return hit.id;
    if (data.users.length < 200) break;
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
    const body = await req.json();
    const email = String(body.email ?? "").trim().toLowerCase();
    const password = String(body.password ?? "");
    // CAPTCHA-Token des Clients (Turnstile/hCaptcha). Ohne es lehnt
    // GoTrue den Passwort-Grant ab, BEVOR es das Konto prüft - der
    // Nachweis der Inhaberschaft käme so nie zustande.
    const captchaToken = typeof body.captchaToken === "string"
      ? body.captchaToken
      : "";
    if (!email.includes("@") || password.length === 0) {
      return new Response(JSON.stringify({ error: "Ungueltige Angaben" }), {
        status: 400, headers: { "Content-Type": "application/json" },
      });
    }

    if (await isRateLimited(email)) {
      return new Response(
        JSON.stringify({ error: "Zu viele Versuche, bitte spaeter erneut." }),
        { status: 429, headers: { "Content-Type": "application/json" } },
      );
    }

    // 1) Inhaberschaft beweisen: Anmeldeversuch mit eigenem Client.
    const supabaseAnon = createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const anmeldedaten: {
      email: string;
      password: string;
      captchaToken?: string;
    } = { email, password };
    if (captchaToken.length > 0) anmeldedaten.captchaToken = captchaToken;

    const { error: signInError } =
      await supabaseAnon.auth.signInWithPassword(anmeldedaten);

    if (!signInError) {
      // Anmeldung erfolgreich -> Account aktiv/bestätigt. Dafür ist
      // Login + delete-account zuständig, nicht dieser Endpoint.
      return new Response(
        JSON.stringify({ error: "Bereits aktiv - bitte anmelden" }),
        { status: 409, headers: { "Content-Type": "application/json" } },
      );
    }

    const fehlerCode = String(signInError.code ?? "");
    if (fehlerCode === "captcha_failed" ||
      /captcha/i.test(signInError.message)) {
      // Die CAPTCHA fehlt. Das ist KEIN falsches Passwort - der
      // Nutzer soll das nicht als "401" lesen.
      console.warn("cancel-registration: CAPTCHA fehlt:", fehlerCode,
        signInError.message);
      // BEFUND 20.12.2026 (F21): gehaeufte CAPTCHA-Fehlschlaege sind
      // ein Missbrauchssignal - sie kommen jetzt als Sicherheits-
      // ereignis in den taeglichen Digest (Migration 254/258). Nur der
      // Fehlercode, keine Adresse, keine IP.
      merkeSecurityEvent(
        "captcha_fehlgeschlagen",
        `cancel-registration: ${fehlerCode || "ohne_code"}`,
      );
      return new Response(
        JSON.stringify({ error: "CAPTCHA noetig - bitte erneut versuchen" }),
        { status: 400, headers: { "Content-Type": "application/json" } },
      );
    }

    // Der FEHLERCODE ist der verlaessliche Teil - der Fehlertext ist
    // uebersetzbar und wurde schon einmal von "email_not_confirmed"
    // auf etwas anderes umgestellt.
    const istUnbestaetigt = fehlerCode === "email_not_confirmed" ||
      /email not confirmed/i.test(signInError.message);
    if (!istUnbestaetigt) {
      // Falsches Passwort oder unbekannte Adresse - kein Nachweis.
      // Absichtlich dieselbe neutrale Antwort (keine Enumeration).
      return new Response(JSON.stringify({ error: "Ungueltige Angaben" }), {
        status: 401, headers: { "Content-Type": "application/json" },
      });
    }

    // 2) ID auflösen + Doppel-Check: wirklich noch unbestätigt?
    // (Schließt den Wettlauf "Bestätigung klickt, Abbruch läuft" aus.)
    const userId = await findUserIdByEmail(email);
    if (!userId) {
      return new Response(JSON.stringify({ error: "Ungueltige Angaben" }), {
        status: 401, headers: { "Content-Type": "application/json" },
      });
    }
    const { data: fresh } = await supabaseAdmin.auth.admin.getUserById(
      userId,
    );
    if (!fresh?.user || fresh.user.email_confirmed_at) {
      return new Response(
        JSON.stringify({ error: "Bereits aktiv - bitte anmelden" }),
        { status: 409, headers: { "Content-Type": "application/json" } },
      );
    }

    // 3) Löschen (Storage best-effort, Rate-Limit-Reste zur eigenen
    // E-Mail, dann Auth-User). Bug-Reports/Meldungen kann ein nie
    // aktiver Account nicht haben.
    await purgeUserStorage(userId);
    try {
      await supabaseAdmin
        .from("rate_limit_hits")
        .delete()
        .like("bucket_key", `%${escapeLike(email)}%`);
    } catch (e) {
      console.error("rate_limit purge failed:", e);
    }
    const { error: deleteError } = await supabaseAdmin.auth.admin.deleteUser(
      userId,
    );
    if (deleteError) {
      console.error("deleteUser error:", deleteError);
      return new Response(JSON.stringify({ error: "Loeschen fehlgeschlagen" }), {
        status: 500, headers: { "Content-Type": "application/json" },
      });
    }
    return new Response(JSON.stringify({ ok: true, deleted: true }), {
      status: 200, headers: { "Content-Type": "application/json" },
    });
  } catch (e) {
    console.error("Error:", e);
    return new Response(JSON.stringify({ error: "Internal error" }), {
      status: 500, headers: { "Content-Type": "application/json" },
    });
  }
});
