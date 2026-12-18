import { createClient } from "https://esm.sh/@supabase/supabase-js@2.120.1";

// Von Supabase automatisch injected (niemals manuell setzen!)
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
  auth: { persistSession: false },
});

// In-Memory Rate-Limiting pro User/IP (Cold-Start reset ist akzeptabel,
// da es nur um Abschwächung von Missbrauch geht).
const rateMap = new Map<string, number[]>();
const RATE_LIMIT = 30;        // Aufrufe pro Zeitfenster
const RATE_WINDOW_MS = 60_000; // 1 Minute

/**
 * Client-IP robust bestimmen (Security 2026-09-26).
 *
 * BUG VORHER: `req.headers.get("x-forwarded-for")` liefert die GESAMTE
 * Komma-Liste als String. Der Angreifer rotiert den Header-Wert einfach
 * ("1.2.3.4, 5.6.7.8, ...") - der Rate-Limit-Key wechselt damit und das
 * Limit ist wirkungslos.
 *
 * Reihenfolge: x-client-ip / cf-connecting-ip (von der Plattform gesetzt)
 * -> ERSTER Eintrag aus x-forwarded-for. "unknown" nur, wenn nichts da ist.
 */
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

function rateLimitKey(req: Request, userId?: string): string {
  if (userId) return `user:${userId}`;
  return `ip:${clientIp(req)}`;
}

function isRateLimited(key: string): boolean {
  const now = Date.now();
  const timestamps = rateMap.get(key)?.filter((t) => now - t < RATE_WINDOW_MS) ?? [];
  timestamps.push(now);
  rateMap.set(key, timestamps);
  return timestamps.length > RATE_LIMIT;
}

// OWASP-Check (18.12.2026, A09): Auch die Rate-Limit-Treffer werden
// persistent protokolliert (Migration 254) - vorher landeten sie nur in
// den Plattform-Logs. Feuer-und-vergiss: ein Protokolleintrag darf nie
// einen Hauptweg aufhalten oder abbrechen.
function merkeSecurityEvent(kind: string, detail: string, ip: string): void {
  Promise.resolve(supabaseAdmin.rpc("log_security_event", {
    p_kind: kind,
    p_detail: detail,
    p_ip: ip,
  })).then(() => {}).catch((e: unknown) =>
    console.error("prekeys: log_security_event:", e)
  );
}

interface PreKeyBundle {
  identityKeyPublic: string;
  registrationId: number;
  preKeyId: number;
  preKeyPublic: string;
  signedPreKeyId: number;
  signedPreKeyPublic: string;
  signedPreKeySignature: string;
}

Deno.serve(async (req) => {
  // CORS: Bewusst KEINE CORS-Header (Audit M7) – die Funktion wird nur von
  // der nativen App aufgerufen; Browser-Zugriffe werden dadurch geblockt.
  // OPTIONS fällt ins Method-not-allowed (405).

  const url = new URL(req.url);
  const pathParts = url.pathname.split("/").filter(Boolean);

  // Rate-Limit für alle Operationen prüfen (schon vor Auth, da billig).
  if (isRateLimited(rateLimitKey(req))) {
    merkeSecurityEvent(
      "rate_limit_prekeys",
      "In-Memory-Limit getroffen (alle Operationen)",
      clientIp(req),
    );
    return new Response(
      JSON.stringify({ error: "Too many requests" }),
      { status: 429, headers: { "Content-Type": "application/json" } },
    );
  }

  // Route: GET /prekeys/:userId
  // Die Edge-Function-URL ist /functions/v1/prekeys, der Pfad danach
  // enthält ggf. die userId. Beispiel: .../prekeys/abc-123
  if (req.method === "GET" && pathParts.length >= 1) {
    // Audit E3: Auch der Bundle-Abruf erfordert einen gültigen JWT.
    // Ohne Prüfung genügte der öffentliche Anon-Key am Gateway, um
    // PreKey-Bundles abzurufen und existierende User-IDs zu enumerieren.
    const authHeader = req.headers.get("Authorization");
    if (!authHeader || !authHeader.startsWith("Bearer ")) {
      return new Response(
        JSON.stringify({ error: "Nicht authentifiziert." }),
        { status: 401, headers: { "Content-Type": "application/json" } },
      );
    }
    const callerToken = authHeader.slice(7);
    const { data: callerAuth, error: callerError } = await supabaseAdmin.auth
      .getUser(callerToken);
    if (callerError || !callerAuth?.user) {
      return new Response(
        JSON.stringify({ error: "Ungültiger Token." }),
        { status: 401, headers: { "Content-Type": "application/json" } },
      );
    }

    const userId = pathParts[pathParts.length - 1];
    if (!userId || userId === "prekeys") {
      return new Response(
        JSON.stringify({ error: "userId erforderlich." }),
        { status: 400, headers: { "Content-Type": "application/json" } },
      );
    }

    // Strikt validieren: nur UUIDs sind erlaubte Pfad-Parameter.
    const UUID_REGEX =
      /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
    if (!UUID_REGEX.test(userId)) {
      return new Response(
        JSON.stringify({ error: "userId muss eine UUID sein." }),
        { status: 400, headers: { "Content-Type": "application/json" } },
      );
    }

    // Zusätzliches Rate-Limit pro authentifiziertem User.
    if (isRateLimited(rateLimitKey(req, callerAuth.user.id))) {
      merkeSecurityEvent(
        "rate_limit_prekeys",
        "In-Memory-Limit getroffen (Bundle-Abruf)",
        clientIp(req),
      );
      return new Response(
        JSON.stringify({ error: "Too many requests" }),
        { status: 429, headers: { "Content-Type": "application/json" } },
      );
    }

    // M-23: Persistentes DB-Rate-Limit (überlebt Cold Starts).
    // 240/h statt 60/h: Der Client pollt beim Warten auf ein Partner-
    // Bundle (404) ~2 GETs je 75 s (Partner-Fetch + Self-Heal-Check des
    // eigenen Bundles) - mit 60/h griff das Limit nach ~40 Min Wartezeit
    // und erzeugte ein scheinbares "der Fehler kommt wieder" (429).
    // Missbrauchsschutz bleibt der In-Memory-Burst-Limiter (30/min).
    const { data: dbRateOk } = await supabaseAdmin.rpc("consume_rate_limit", {
      p_key: `prekeys_get:${callerAuth.user.id}`,
      p_max_hits: 240,
      p_window_seconds: 3600,
    });
    if (dbRateOk !== true) {
      merkeSecurityEvent(
        "rate_limit_prekeys",
        "DB-Limit getroffen (Bundle-Abruf)",
        clientIp(req),
      );
      return new Response(
        JSON.stringify({ error: "Too many requests" }),
        { status: 429, headers: { "Content-Type": "application/json" } },
      );
    }

    // ---------------------------------------------------------------
    // SECURITY (2026-09-26): Beziehungspruefung.
    //
    // BEFUND: Vorher konnte JEDER angemeldete Nutzer ueber eine beliebige
    // UUID das Identity-Key-Bundle jedes anderen Nutzers laden - also genau
    // das Schluesselmaterial fuer den Erstkontakt. Die Funktion nutzt
    // durchgehend `supabaseAdmin` (Service-Role), die RLS-Festung auf
    // `prekeys` (061:30-35) wirkte daher nicht. 404 vs. 200 war zusaetzlich
    // ein User-Existenzorakel.
    //
    // Erlaubt sind exakt die Wege, ueber die der Client eine E2E-Session
    // aufbaut (p2p_chat_service.connect / relay_service.send):
    //   eigenes Bundle (Self-Heal), Match-Partner, aktive Zufallschat- oder
    //   Dating-Hour-Session, laufendes Transit-Signal-Paar.
    // Alles andere: 404 OHNE Aussage darueber, ob der Nutzer existiert.
    // ---------------------------------------------------------------
    const callerId = callerAuth.user.id;
    let related = userId === callerId;

    if (!related) {
      const { data: m } = await supabaseAdmin
        .from("matches")
        .select("id")
        .or(
          `and(user_one_id.eq.${callerId},user_two_id.eq.${userId}),` +
          `and(user_two_id.eq.${callerId},user_one_id.eq.${userId})`,
        )
        .limit(1)
        .maybeSingle();
      related = !!m;
    }

    if (!related) {
      const { data: rc } = await supabaseAdmin
        .from("random_chat_sessions")
        .select("id")
        .eq("status", "active")
        .or(
          `and(user_a.eq.${callerId},user_b.eq.${userId}),` +
          `and(user_a.eq.${userId},user_b.eq.${callerId})`,
        )
        .limit(1)
        .maybeSingle();
      related = !!rc;
    }

    if (!related) {
      const { data: dh } = await supabaseAdmin
        .from("dating_hour_session")
        .select("id")
        .is("ended_at", null)
        .or(
          `and(user_a.eq.${callerId},user_b.eq.${userId}),` +
          `and(user_b.eq.${callerId},user_a.eq.${userId})`,
        )
        .limit(1)
        .maybeSingle();
      related = !!dh;
    }

    if (!related) {
      const { data: tr } = await supabaseAdmin
        .from("transit_signals")
        .select("id")
        .in("status", ["pending", "matched"])
        .or(
          `and(user_id.eq.${callerId},matched_with.eq.${userId}),` +
          `and(user_id.eq.${userId},matched_with.eq.${callerId})`,
        )
        .limit(1)
        .maybeSingle();
      related = !!tr;
    }

    if (!related) {
      return new Response(
        JSON.stringify({ error: "nicht verfuegbar" }),
        { status: 404, headers: { "Content-Type": "application/json" } },
      );
    }

    const { data, error } = await supabaseAdmin
      .from("prekeys")
      .select("bundle")
      .eq("user_id", userId)
      .maybeSingle();

    if (error) {
      console.error("PreKey-Fetch DB-Fehler:", error);
      return new Response(
        JSON.stringify({ error: "Datenbankfehler beim Abruf." }),
        { status: 500, headers: { "Content-Type": "application/json" } },
      );
    }

    if (!data) {
      return new Response(
        // Neutral formuliert: gibt keine Auskunft darueber, ob der Nutzer
        // existiert (kein Enumeration-Signal).
        JSON.stringify({ error: "Kein Bundle verfügbar." }),
        { status: 404, headers: { "Content-Type": "application/json" } },
      );
    }

    return new Response(
      JSON.stringify(data.bundle),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  }

  // Route: POST /prekeys
  // Legt ein neues Bundle an oder aktualisiert ein bestehendes.
  // Authentifizierung: User-Token aus Authorization-Header extrahieren.
  if (req.method === "POST") {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader || !authHeader.startsWith("Bearer ")) {
      return new Response(
        JSON.stringify({ error: "Nicht authentifiziert." }),
        { status: 401, headers: { "Content-Type": "application/json" } },
      );
    }

    const token = authHeader.slice(7);
    const { data: authData, error: authError } = await supabaseAdmin.auth.getUser(token);

    if (authError || !authData?.user) {
      return new Response(
        JSON.stringify({ error: "Ungültiger Token." }),
        { status: 401, headers: { "Content-Type": "application/json" } },
      );
    }

    const userId = authData.user.id;

    // Zusätzliches Rate-Limit pro authentifiziertem User.
    if (isRateLimited(rateLimitKey(req, userId))) {
      merkeSecurityEvent(
        "rate_limit_prekeys",
        "In-Memory-Limit getroffen (Bundle-Ablage)",
        clientIp(req),
      );
      return new Response(
        JSON.stringify({ error: "Too many requests" }),
        { status: 429, headers: { "Content-Type": "application/json" } },
      );
    }

    // M-23: Persistentes DB-Rate-Limit (überlebt Cold Starts).
    const { data: dbRateOk } = await supabaseAdmin.rpc("consume_rate_limit", {
      p_key: `prekeys_post:${userId}`,
      p_max_hits: 30,
      p_window_seconds: 3600,
    });
    if (dbRateOk !== true) {
      merkeSecurityEvent(
        "rate_limit_prekeys",
        "DB-Limit getroffen (Bundle-Ablage)",
        clientIp(req),
      );
      return new Response(
        JSON.stringify({ error: "Too many requests" }),
        { status: 429, headers: { "Content-Type": "application/json" } },
      );
    }

    let bundle: PreKeyBundle;
    try {
      bundle = await req.json() as PreKeyBundle;
    } catch {
      return new Response(
        JSON.stringify({ error: "Ungültiges JSON im Body." }),
        { status: 400, headers: { "Content-Type": "application/json" } },
      );
    }

    // Schema-Validierung: alle öffentlichen Felder müssen vorhanden und
    // vom erwarteten Typ sein. Verhindert Bundle-Injection/Format-Angriffe.
    const requiredFields: { [key: string]: string } = {
      identityKeyPublic: "string",
      registrationId: "number",
      preKeyId: "number",
      preKeyPublic: "string",
      signedPreKeyId: "number",
      signedPreKeyPublic: "string",
      signedPreKeySignature: "string",
    };

    // POST-QUANTEN (15.12.2026): der oeffentliche ML-KEM-Schluessel des
    // Senders. OPTIONAL - alte Clients schicken ihn nicht. Wenn er da
    // ist, gilt dasselbe Base64-Regime mit einer eigenen Obergrenze
    // (ML-KEM-768: 1184 Byte roh = 1580 Zeichen Base64).
    // BINDUNG (15.12.2026): pqKemSig ist die Signatur des Identity-Keys
    // ueber den KEM-Schluessel (XEdDSA, 64 Byte roh = 88 Zeichen
    // Base64). Ohne sie startet die PQ-Ebene des Empfaengers nicht -
    // der Server prueft die Signatur NICHT, er transportiert sie nur.
    const optionaleFelder = new Set(["pqKemKey", "pqKemSig"]);
    const MAX_BASE64_PQ = 2048;
    for (const [field, expectedType] of Object.entries(requiredFields)) {
      const value = (bundle as unknown as Record<string, unknown>)[field];
      if (value === undefined || value === null || typeof value !== expectedType) {
        return new Response(
          JSON.stringify({ error: `Feld ${field} fehlt oder hat ungültigen Typ.` }),
          { status: 400, headers: { "Content-Type": "application/json" } },
        );
      }
    }

    // BEFUND 04.11.2026: Die Typpruefung allein war zu schwach. Sie
    // akzeptierte JEDE Zeichenkette als "string" und JEDE Zahl als
    // "number" - ein Bundle mit 10 MB Text im Schluesselfeld landete
    // ungeprueft in der Datenbank (Spalte prekeys.bundle, JSONB), und
    // zusaetzliche Felder wurden MITgespeichert.
    //
    // Jetzt wird der Inhalt geprueft:
    //   * nur die sieben bekannten Felder (keine Extras)
    //   * die Schluessel-Felder sind Base64 in plausible Laengen
    //   * die Zahlen sind ganze Zahlen im uint32-Bereich
    //
    // Die Laengen sind absichtlich grosszuegig (Signal-Schluessel
    // sind 33 bzw. 64 Byte roh, also 44 bzw. 88 Zeichen Base64), aber
    // klein genug, dass die Datenbank nicht zugeballt wird.
    const MAX_BASE64 = 200;
    const MAX_ID = 2147483647;

    const erlaubteFelder = new Set([
      ...Object.keys(requiredFields),
      ...optionaleFelder,
    ]);
    for (const feld of Object.keys(bundle as unknown as Record<string, unknown>)) {
      if (!erlaubteFelder.has(feld)) {
        return new Response(
          JSON.stringify({ error: `Unbekanntes Feld ${feld}.` }),
          { status: 400, headers: { "Content-Type": "application/json" } },
        );
      }
    }

    const base64Felder = [
      "identityKeyPublic",
      "preKeyPublic",
      "signedPreKeyPublic",
      "signedPreKeySignature",
    ];
    for (const feld of base64Felder) {
      const wert = (bundle as unknown as Record<string, unknown>)[feld] as string;
      if (wert.length === 0 || wert.length > MAX_BASE64) {
        return new Response(
          JSON.stringify({ error: `Feld ${feld}: Laenge 1-${MAX_BASE64}.` }),
          { status: 400, headers: { "Content-Type": "application/json" } },
        );
      }
      if (!/^[A-Za-z0-9+/]+={0,2}$/.test(wert)) {
        return new Response(
          JSON.stringify({ error: `Feld ${feld}: kein Base64.` }),
          { status: 400, headers: { "Content-Type": "application/json" } },
        );
      }
    }

    // POST-QUANTEN (15.12.2026): die optionalen PQ-Felder -
    // gleiches Regime, eigene Obergrenze. Die Signatur (pqKemSig) ist
    // kuerzer als der Schluessel, dieselbe Obergrenze deckt beide ab.
    for (const pqFeld of ["pqKemKey", "pqKemSig"]) {
      const pqWert = (bundle as unknown as Record<string, unknown>)[pqFeld];
      if (pqWert !== undefined && pqWert !== null) {
        if (
          typeof pqWert !== "string" ||
          pqWert.length === 0 ||
          pqWert.length > MAX_BASE64_PQ
        ) {
          return new Response(
            JSON.stringify({ error: `Feld ${pqFeld}: Laenge 1-${MAX_BASE64_PQ}.` }),
            { status: 400, headers: { "Content-Type": "application/json" } },
          );
        }
        if (!/^[A-Za-z0-9+/]+={0,2}$/.test(pqWert)) {
          return new Response(
            JSON.stringify({ error: `Feld ${pqFeld}: kein Base64.` }),
            { status: 400, headers: { "Content-Type": "application/json" } },
          );
        }
      }
    }

    const idFelder = ["registrationId", "preKeyId", "signedPreKeyId"];
    for (const feld of idFelder) {
      const wert = (bundle as unknown as Record<string, unknown>)[feld] as number;
      if (!Number.isInteger(wert) || wert < 0 || wert > MAX_ID) {
        return new Response(
          JSON.stringify({ error: `Feld ${feld}: keine gueltige ID.` }),
          { status: 400, headers: { "Content-Type": "application/json" } },
        );
      }
    }

    const { error: upsertError } = await supabaseAdmin
      .from("prekeys")
      .upsert({
        user_id: userId,
        bundle,
        updated_at: new Date().toISOString(),
      }, { onConflict: "user_id" });

    if (upsertError) {
      console.error("PreKey-Upsert DB-Fehler:", upsertError);
      return new Response(
        JSON.stringify({ error: "Datenbankfehler beim Speichern." }),
        { status: 500, headers: { "Content-Type": "application/json" } },
      );
    }

    return new Response(
      JSON.stringify({ ok: true }),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  }

  return new Response(
    JSON.stringify({ error: "Method not allowed" }),
    { status: 405, headers: { "Content-Type": "application/json" } },
  );
});
