import { createClient } from "https://esm.sh/@supabase/supabase-js@2.120.1";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
// API-Keys: Selbst-validierende Wahl (kein blinder Fallback!).
//
// Hintergrund (live bewiesen + upstream issue supabase-js#1568): Alte
// supabase-js-Versionen schicken den API-Key als Authorization-Bearer-
// Fallback mit. sb_-Keys sind KEINE JWTs ("Expected 3 parts in JWT")
// und fielen dadurch auf eine Rolle ohne Rechte zurück (fälschlich
// "permission denied" trotz korrekter Grants). Lösung: Raw-Client nur
// mit dem verifizierten Key.
//
// Deshalb wird hier NICHT geraten, sondern GEMESSEN: Jeder Kandidat
// (sb_ aus Auto-Dict, SUPABASE_SECRET_KEY) wird mit einem harmlosen
// Service-Read (profiles head-count: service_role OK, anon denied)
// geprüft. Der erste funktionierende Key gewinnt und wird für die
// Isolate-Lebensdauer gecacht. Legacy-JWTs sind entfernt (vgl.
// _pickApiKey in den übrigen Functions).
type _KeyCand = { key: string; source: string };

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
 * INNERHALB von _keyCandidates und war von purgeUserRows aus nicht
 * erreichbar (ReferenceError) - jede Kontoloeschung endete mit 500.
 * Deshalb steht sie jetzt auf Modulebene, wo alle Aufrufer sie sehen.
 */
function escapeLike(value: string): string {
  return value.replace(/[\\%_]/g, (m) => `\\${m}`);
}

function _keyCandidates(): _KeyCand[] {
  const out: _KeyCand[] = [];
  try {
    const dict = JSON.parse(
      Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}",
    ) as Record<string, unknown>;
    const named = dict["default"];
    if (typeof named === "string" && named.length > 0) {
      out.push({ key: named, source: "auto-dict" });
    }
  } catch (_) {}
  const single = Deno.env.get("SUPABASE_SECRET_KEY") ?? "";
  if (single.length > 0) out.push({ key: single, source: "sbcustom" });
  return out;
}

async function _probeServiceKey(key: string): Promise<boolean> {
  // ECHTER Rechte-Nachweis (kein SELECT-Indiz!): Ein No-op-DELETE auf
  // bug_reports. service_role hat DELETE (Grant live verifiziert) und
  // trifft mit der unmöglichen UUID 0 Zeilen; anon (und alles, was
  // fälschlich als anon läuft, z. B. nicht erkannte sb_-Keys) bekommt
  // SOFORT "permission denied". SELECT-Tests taugen nicht: anon hat
  // mancherorts SELECT-Recht und würde fälschlich bestehen.
  try {
    const t = createClient(SUPABASE_URL, key, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const { error } = await t
      .from("bug_reports")
      .delete()
      .eq("user_id", "00000000-0000-0000-0000-000000000000");
    return error == null;
  } catch (_) {
    return false;
  }
}

let _adminCache: {
  client: ReturnType<typeof createClient>;
  source: string;
} | null = null;

/** Pro-Kandidat-Ergebnis der letzten Key-Wahl (Diagnose). */
let _lastKeyReport = "none";

/** Service-Client mit verifiziertem Key (selbstheilend, gecacht). */
async function admin(): Promise<{
  client: ReturnType<typeof createClient>;
  source: string;
}> {
  if (_adminCache) return _adminCache;
  const seen: string[] = [];
  for (const c of _keyCandidates()) {
    if (await _probeServiceKey(c.key)) {
      console.error(`delete-account: service-key OK (${c.source})`);
      seen.push(`${c.source}:ok`);
      _lastKeyReport = seen.join(",");
      _adminCache = {
        client: createClient(SUPABASE_URL, c.key, {
          auth: { autoRefreshToken: false, persistSession: false },
        }),
        source: c.source,
      };
      return _adminCache;
    }
    console.error(`delete-account: service-key unbrauchbar (${c.source})`);
    seen.push(`${c.source}:denied`);
  }
  _lastKeyReport = seen.length > 0 ? seen.join(",") : "no-candidates";
  console.error("delete-account: KEIN Service-Key verifiziert");
  // Ohne verifizierten Key läuft die Purge-Kette bewusst ins Leere und
  // liefert die Diagnose (key=none-verified|keys=...) im Fehlerpfad.
  _adminCache = {
    client: createClient(SUPABASE_URL, "", {
      auth: { autoRefreshToken: false, persistSession: false },
    }),
    source: "none-verified",
  };
  return _adminCache;
}

// Buckets mit nutzerbezogenen Objekten (Ordner = User-ID), die bei der
// Account-Löschung mit entfernt werden müssen (Audit M-1: Storage hat
// keinen FK auf auth.users - CASCADE greift hier nicht).
//
// BEFUND 20.12.2026 (F2): 'reported-images' fehlte. Die gemeldeten
// Chat-Bilder (Migration 255) liegen unter
// `<gemeldete-user-id>/<sha256><endung>` - also GENAU im Ordner des
// Kontos. Ohne den Eintrag überlebten die Beweisbilder die
// Kontolöschung.
const USER_SCOPED_BUCKETS = [
  "avatars",
  "verification-videos",
  "reported-images",
];

/** Best-Effort: alle Objekte unter `<bucket>/<userId>/` löschen. */
async function purgeUserStorage(
  client: ReturnType<typeof createClient>,
  userId: string,
): Promise<string[]> {
  const warnings: string[] = [];
  for (const bucket of USER_SCOPED_BUCKETS) {
    try {
      const { data: files, error: listError } = await client.storage
        .from(bucket)
        .list(userId, { limit: 1000 });
      if (listError) {
        // SECURITY-AUDIT 08.12.2026 (L-7) / BEFUND 20.12.2026 (F14):
        // nur die Kategorie nach aussen - die Storage-Fehlertexte
        // bleiben im Server-Log.
        warnings.push(`${bucket}: list_failed`);
        console.error(`${bucket}: list fehlgeschlagen:`, listError);
        continue;
      }
      const paths = (files ?? [])
        .filter((f) => f.name)
        .map((f) => `${userId}/${f.name}`);
      if (paths.length === 0) continue;
      const { error: removeError } = await client.storage
        .from(bucket)
        .remove(paths);
      if (removeError) {
        // Zweiter Versuch (transiente Fehler), dann Warnung.
        const retry = await client.storage.from(bucket).remove(paths);
        if (retry.error) {
          // SECURITY-AUDIT 08.12.2026 (L-7): nur die Kategorie nach
          // aussen - die Storage-Fehlertexte bleiben im Server-Log.
          warnings.push(`${bucket}: remove_failed`);
          console.error(`${bucket}: remove fehlgeschlagen:`, retry.error);
        }
      }
    } catch (e) {
      warnings.push(`${bucket}: remove_failed`);
      console.error(`${bucket}: unerwarteter Fehler:`, e);
    }
  }
  return warnings;
}

/**
 * Löscht Nutzerzeilen, die KEIN ON DELETE CASCADE haben (DSGVO Art. 17,
 * live per pg_constraint verifiziert). Rückgabe: { ok, warnings }.
 * Bei ok === false darf der Aufrufer NICHT löschen (Retry möglich).
 */
async function purgeUserRows(
  client: ReturnType<typeof createClient>,
  userId: string,
  email: string | null,
): Promise<{ ok: boolean; warnings: string[]; failedStep: string | null }> {
  const warnings: string[] = [];
  // Eigene Bug-Reports (Beschreibung + Geräteinfos).
  const { error: bugError } = await client
    .from("bug_reports")
    .delete()
    .eq("user_id", userId);
  if (bugError) {
    console.error("purge bug_reports error:", bugError);
    return {
      ok: false,
      warnings,
      failedStep: `bug_reports: ${bugError.message ?? "?"}`,
    };
  }
  // Meldungen GEGEN den Nutzer (Beschreibung + Chat-Auszüge über ihn).
  // Eigene Meldungen (reporter_id) laufen über CASCADE.
  const { error: repError } = await client
    .from("user_reports")
    .delete()
    .eq("reported_user_id", userId);
  if (repError) {
    console.error("purge user_reports error:", repError);
    return {
      ok: false,
      warnings,
      failedStep: `user_reports: ${repError.message ?? "?"}`,
    };
  }
  // Operative Rate-Limit-Zähler mit User-ID/E-Mail im Schlüssel.
  // BEFUND 04.11.2026: Das Muster wird maskiert - ein "%" oder
  // "_" in der E-Mail-Adresse waere sonst ein LIKE-Platzhalter und
  // wuerde fremde Rate-Limit-Buckets mitloeschen.
  const patterns = [`%${escapeLike(userId)}%`];
  if (email) patterns.push(`%${escapeLike(email)}%`);
  for (const p of patterns) {
    const { error: rlError } = await client
      .from("rate_limit_hits")
      .delete()
      .like("bucket_key", p);
    if (rlError) {
      // SECURITY-AUDIT 08.12.2026 (L-7) / BEFUND 20.12.2026 (F14):
      // keine PostgREST-Rohtexte in der HTTP-Antwort.
      warnings.push("rate_limit_hits: delete_failed");
      console.error("rate_limit_hits loeschen fehlgeschlagen:", rlError);
    }
  }
  // Foto-Wiedererkennung (Migration 251): die SHA-256-Hashes der
  // Profilbilder und die Wiederverwendungen haengen am Konto. BEFUND
  // 20.12.2026 (F3): die Zuordnung ueberlebte die Kontoloeschung.
  // Seit Migration 260 gibt es ON DELETE CASCADE - hier steht die
  // Loeschung zusaetzlich explizit, damit die Vollstaendigkeit nicht
  // an EINER Kaskade haengt. Wie bug_reports: ein Fehler bricht die
  // Loeschung ab (nichts halb geloescht), die Daten duerfen nicht
  // bleiben.
  const { error: hashError } = await client
    .from("profile_photo_hashes")
    .delete()
    .eq("user_id", userId);
  if (hashError) {
    console.error("purge profile_photo_hashes error:", hashError);
    return {
      ok: false,
      warnings,
      failedStep: `profile_photo_hashes: ${hashError.message ?? "?"}`,
    };
  }
  const { error: reuse1Error } = await client
    .from("profile_photo_reuse")
    .delete()
    .eq("first_user", userId);
  const { error: reuse2Error } = await client
    .from("profile_photo_reuse")
    .delete()
    .eq("second_user", userId);
  if (reuse1Error || reuse2Error) {
    const ursache = reuse1Error ?? reuse2Error;
    console.error("purge profile_photo_reuse error:", ursache);
    return {
      ok: false,
      warnings,
      failedStep: `profile_photo_reuse: ${ursache?.message ?? "?"}`,
    };
  }
  return { ok: true, warnings, failedStep: null };
}

/** AAL-Claim aus einem bereits verifizierten Access-Token lesen. */
function aalFromToken(token: string): string | null {
  try {
    const payload = JSON.parse(atob(
      token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/"),
    ));
    return typeof payload.aal === "string" ? payload.aal : null;
  } catch {
    return null;
  }
}

/** Session-ID aus einem bereits verifizierten Access-Token lesen. */
function sessionIdFromToken(token: string): string | null {
  try {
    const payload = JSON.parse(atob(
      token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/"),
    ));
    return typeof payload.session_id === "string" ? payload.session_id : null;
  } catch {
    return null;
  }
}

/**
 * SECURITY-AUDIT 08.12.2026 (M-6): Ist die Sitzung FRISCH?
 *
 * Die Löschung braucht einen frischen Beweis - ein gestohlener
 * Access-Token (~1 h gültig) darf das Konto nicht unwiderruflich
 * löschen. Gelesen wird das Erzeugungsdatum der Sitzung selbst
 * (auth.sessions.created_at): DAS unterscheidet eine frische Anmeldung
 * von einem Token, das ein Angreifer aus einem gestohlenen
 * Refresh-Token erneuert hat (das Token ist dann neu, die Sitzung alt).
 *
 * Gelesen wird DIREKT aus auth.sessions - dieselbe Weise, wie
 * notify-new-login auth.users liest. Die admin.listSessions-API wird
 * bewusst nicht benutzt: die mfa.listFactors-API war in dieser Datei
 * einmal tot, weil die Oberfläche fehlte (siehe mfaSatisfied).
 */
async function sitzungIstFrisch(
  client: ReturnType<typeof createClient>,
  userId: string,
  token: string,
): Promise<boolean> {
  const sessionId = sessionIdFromToken(token);
  if (!sessionId) return false;
  const { data: sitzung, error } = await client
    .from("auth.sessions")
    .select("created_at")
    .eq("id", sessionId)
    .eq("user_id", userId)
    .maybeSingle();
  if (error || !sitzung?.created_at) {
    // Fail-closed: ohne geprüftes Alter keine Löschung.
    console.error("delete-account: Sitzungsprüfung fehlgeschlagen (fail-closed):", error);
    return false;
  }
  return Date.now() - new Date(sitzung.created_at).getTime() < 10 * 60 * 1000;
}

/**
 * M-14: Hat der Nutzer verifizierte MFA-Faktoren, erfordert die
 * Account-Loeschung AAL2 (Client-seitige MFA-Umleitung ist umgehbar).
 *
 * BEFUND 04.11.2026 - DIESER CHECK WAR TOT:
 *
 * Der Aufruf war `client.auth.mfa.listFactors(userId)`. Das ist aber
 * die NUTZER-API:
 *
 *   client.auth.mfa.listFactors()
 *     -> GET /user  (braucht eine Session des Clients)
 *     -> beim Service-Key-Client gibt es keine Session
 *     -> { data: null, error: AuthSessionMissingError }
 *     -> data?.factors ?? []  =>  []
 *     -> hasVerified === false  =>  "MFA erfuellt"
 *
 * Die userId wurde als Argument uebergeben und einfach IGNORIERT - die
 * Funktion nimmt kein Argument. Und die Antwortform
 * ({ data: { factors: [...] } }) ist die der ADMIN-API.
 *
 * Die Folge: Ein Nutzer mit aktiviertem TOTP konnte sein Konto mit
 * einem einfachen aal1-Token unwiderruflich loeschen. Der dokumentierte
 * M-14-Schutz existierte faktisch nicht.
 *
 * Richtig ist die ADMIN-API:
 *
 *   client.auth.admin.mfa.listFactors({ userId })
 *     -> GET /admin/users/{userId}/factors
 *     -> { data: { factors: [...] }, error }
 *
 * Und fail-closed: Wenn die API fehlt oder fehlschlaegt, wird die
 * Loeschung blockiert. Ein Schutz, der bei einem Fehler nachgibt, ist
 * kein Schutz.
 */
async function mfaSatisfied(
  client: ReturnType<typeof createClient>,
  userId: string,
  token: string,
): Promise<boolean> {
  const aal = aalFromToken(token);
  if (aal === "aal2") return true;

  try {
    const adminApi = client.auth.admin as unknown as {
      mfa?: {
        listFactors?: (params: { userId: string }) => Promise<{
          data?: { factors?: { status?: string }[] } | null;
          error?: { message?: string } | null;
        }>;
      };
    };
    const listFactors = adminApi.mfa?.listFactors;
    if (typeof listFactors !== "function") {
      // Ohne die API laesst sich nicht feststellen, ob der Nutzer
      // MFA-Faktoren hat. Also blockieren (fail-closed) - sonst waere
      // der MFA-Schutz wieder nur eine Behauptung.
      console.error(
        "MFA-Faktor-API nicht verfuegbar - Account-Loeschung wird blockiert.",
      );
      return false;
    }
    const { data, error } = await listFactors({ userId });
    if (error) {
      console.error("MFA-Faktor-Pruefung fehlgeschlagen (fail-closed):", error);
      return false;
    }
    const factors = data?.factors ?? [];
    const hasVerified = factors.some((f) => f.status === "verified");
    if (hasVerified && aal !== "aal2") return false;
    return true;
  } catch (e) {
    console.error("MFA-Faktor-Pruefung fehlgeschlagen (fail-closed):", e);
    return false;
  }
}

Deno.serve(async (req) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405,
      headers: { "Content-Type": "application/json" },
    });
  }

  // Service-Client EINMALIG mit verifiziertem Key auflösen (s. oben):
  // Alle Helfer darunter nutzen diese Instanz - kein blinder Secret.
  const { client: supabaseAdmin, source: KEY_SOURCE } = await admin();

  const authHeader = req.headers.get("Authorization") ?? "";
  const token = authHeader.replace(/^Bearer\s+/i, "");
  if (!token) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), {
      status: 401,
      headers: { "Content-Type": "application/json" },
    });
  }

    const { data: { user }, error: authError } = await supabaseAdmin.auth.getUser(token);
    if (authError || !user) {
      console.error("delete-account: getUser fehlgeschlagen:", authError?.message ?? "kein User");
      return new Response(JSON.stringify({ error: "Sitzung ungueltig - bitte neu anmelden" }), {
        status: 401,
        headers: { "Content-Type": "application/json" },
      });
    }

  // M-14: MFA-Geräte müssen die zweite Faktor-Ebene nachweisen.
  if (!(await mfaSatisfied(supabaseAdmin, user.id, token))) {
    return new Response(
      JSON.stringify({ error: "mfa_required", hint: "Bitte zunächst MFA-Challenge abschließen." }),
      { status: 403, headers: { "Content-Type": "application/json" } },
    );
  }

  // SECURITY-AUDIT 08.12.2026 (M-6): Zusätzlich ein FRISCHER Beweis.
  // Ein gestohlener Access-Token löschte bisher unwiderruflich das
  // Konto. Akzeptiert: AAL2 (zweiter Faktor) oder eine Sitzung jünger
  // als 10 Minuten (der Nutzer hat sich gerade mit dem Passwort neu
  // angemeldet). Sonst antwortet die Funktion mit reauth_required -
  // der Client fragt dann das Passwort und meldet sich neu an.
  if (aalFromToken(token) !== "aal2" &&
      !(await sitzungIstFrisch(supabaseAdmin, user.id, token))) {
    return new Response(
      JSON.stringify({ error: "reauth_required" }),
      { status: 401, headers: { "Content-Type": "application/json" } },
    );
  }

  // BEFUND 20.12.2026 (F15): Bremse wie bei den uebrigen Funktionen.
  // Ein gekaperter Token darf die Kontoloeschung nicht im Sekundentakt
  // ausloesen - 5 Loeschversuche pro Stunde und Konto reichen fuer den
  // Menschen, nicht fuer ein Skript. Fail-closed wie in
  // cancel-registration: faellt die Zaehler-RPC aus, wird nicht
  // geloescht (sonst waere jeder Stoerfall ein offenes Tor).
  const { data: limitOk, error: limitError } = await supabaseAdmin.rpc(
    "consume_rate_limit",
    {
      p_key: `delete-account:${user.id}`,
      p_max_hits: 5,
      p_window_seconds: 3600,
    },
  );
  if (limitError) {
    console.error("delete-account: Rate-Limit-RPC fehlgeschlagen:", limitError);
    return new Response(JSON.stringify({ error: "server_error" }), {
      status: 503,
      headers: { "Content-Type": "application/json" },
    });
  }
  if (limitOk !== true) {
    return new Response(
      JSON.stringify({ error: "Zu viele Versuche. Bitte spaeter erneut." }),
      { status: 429, headers: { "Content-Type": "application/json" } },
    );
  }

  try {
    // M-1: Storage-Objekte VOR dem User-Delete entfernen (danach fehlt
    // der Ordner-Bezug und Objekte würden unbegrenzt erhalten bleiben).
    const warnings = await purgeUserStorage(supabaseAdmin, user.id);

    // Vollständige Löschung (DSGVO Art. 17): Was kein ON DELETE CASCADE
    // hat (live per pg_constraint verifiziert), wird hier explizit
    // gelöscht - VOR dem Auth-User, damit ein Fehler den Abbruch noch
    // erlaubt (Retry möglich, nichts halb gelöscht):
    // - bug_reports (eigene Meldungen + Geräteinfos, SET NULL-Spalte),
    // - user_reports gegen den Nutzer (Beschreibung + Chat-Auszüge über
    //   ihn, reported_user_id wird sonst nur anonymisiert),
    // - rate_limit_hits (operative Zähler mit der User-ID im Schlüssel),
    // - profile_photo_hashes / profile_photo_reuse (Foto-Wiedererkennung,
    //   BEFUND 20.12.2026 F3 - seit Migration 260 zusätzlich per
    //   CASCADE, hier als zweite Tür).
    // Automatisch per CASCADE gehen u. a.: profiles, likes (beide
    // Richtungen), matches (beide Seiten, inkl. match_quiz_state,
    // meet_intents, match_bucket_list darüber), prekeys, dating_hour_*,
    // user_mood, eigene user_reports, random_chat_sessions,
    // quiz_*/match_* (inkl. Antworten), blocked_users (beide Seiten),
    // auth_devices, direct_message_relay (beide Seiten), transit_*
    // (über profiles), profile_photo_appeals (über profiles) sowie das
    // komplette auth-Schema (Sessions, MFA, Passkeys/WebAuthn).
    // Bewusst erhalten: Tombstone-Hash in deleted_users (nur md5 der
    // UUID, keine personenbezogenen Daten), reviewed_by-Auditspalten
    // (Admin-Handeln), banned_emails (Sperrliste).
    // Hinweis: Der Service-Key selbst wurde beim Request-Start über
    // admin() verifiziert (Protokoll: "service-key OK (<Quelle>)").
    // Schlägt der Purge trotzdem fehl, liegt es an der Tabelle
    // (failedStep), nicht am Key.
    const dataPurge = await purgeUserRows(
      supabaseAdmin,
      user.id,
      user.email ?? null,
    );
    if (!dataPurge.ok) {
      // SECURITY-AUDIT 08.12.2026 (L-7): Der Fehler trug bisher
      // failedStep (PostgREST-Rohtext), die Service-Key-Quelle und den
      // Key-Report in die HTTP-Antwort - Recon-Futter fuer Folge-
      // angriffe. Nach aussen nur noch ein stabiler Code, die Details
      // bleiben im Log.
      console.error(
        `Delete user error: Zeilen-Purge fehlgeschlagen ` +
        `(${dataPurge.failedStep ?? "?"}|key=${KEY_SOURCE}|keys=${_lastKeyReport})`,
      );
      return new Response(
        JSON.stringify({ error: "purge_failed" }),
        {
          status: 500,
          headers: { "Content-Type": "application/json" },
        },
      );
    }

    // Löscht den Auth-User (CASCADE s. o.).
    const { error: deleteError } = await supabaseAdmin.auth.admin.deleteUser(user.id);
    if (deleteError) {
      console.error("Delete user error:", deleteError);
      return new Response(JSON.stringify({ error: "User-Delete fehlgeschlagen" }), {
        status: 500,
        headers: { "Content-Type": "application/json" },
      });
    }

    const allWarnings = [...warnings, ...dataPurge.warnings];
    if (allWarnings.length > 0) {
      console.warn("Storage-Cleanup-Warnungen bei Löschung", user.id, ":", allWarnings);
    }

    return new Response(
      JSON.stringify({ userId: user.id, deleted: true, storageWarnings: allWarnings }),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  } catch (e) {
    console.error("Unexpected error:", e);
    return new Response(JSON.stringify({ error: "Internal error" }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  }
});
