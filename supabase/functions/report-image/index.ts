// Edge Function: report-image
//
// Bild-Meldung - mit serverseitiger Bild-Ablegung für die manuelle
// Prüfung durch den Betreiber.
//
// Ablauf:
//  1. Client (meldender Nutzer) sendet das lokal entschlüsselte Chat-Bild
//     (Base64) + Grund. Chat-Bilder werden NIE automatisch gescannt -
//     ausschließlich im Rahmen einer Meldung (berechtigtes Interesse).
//  2. Das Bild wird auf echte Bildinhalte geprüft (Magic Bytes) und der
//     Herkunftsnachweis geführt (das Bild muss wirklich vom Gemeldeten
//     in genau diesem Chat versendet worden sein).
//  3. Das Bild wird im PRIVATEN Bucket "reported-images" abgelegt (nur
//     service_role - kein Client-Zugriff). Der Pfad steht in der
//     photo_moderation-Zeile (Migration 255: reported_image_path) - so
//     kann der Betreiber das Bild im Admin-Screen ansehen.
//  4. Die NSFW-Prüfung erfolgt LOKAL beim Betreiber im Admin-Screen
//     (On-Device-Modell des Admin-Geräts, ImageSafetyService). Es gibt
//     KEINE Cloud-Prüfung mehr - Nutzerbilder gehen nicht an Dritte.
//     Der Status ist deshalb immer "pending_review" (manuelle Prüfung).
//  5. Der Betreiber erhält eine E-Mail via Brevo (Bild als Anhang +
//     Report). Der Client erhält die Antwort in der alten Form
//     ({available, nsfw, score, label, notified}) - available:false und
//     label:"local_admin_review" stehen für "wird manuell geprüft".
//
// Secrets: BREVO_API_KEY (Pflicht).
// Mail-Adresse des Betreibers: MODERATION_EMAIL (Default s.u.).

import { decodeBase64, endungFuer, pruefeAufBild } from "../_shared/image_guard.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.120.1";

const MODERATION_EMAIL = Deno.env.get("MODERATION_EMAIL") ?? "moderation@thestia.de";
const BREVO_API_KEY = Deno.env.get("BREVO_API_KEY") ?? "";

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

// In-Memory Rate Limiter: 10 Bild-Meldungen pro User pro Stunde
// (Eskalationen zählen mit - verhindert Mail-Kontingent-DoS).
const rateMap = new Map<string, number[]>();
const RATE_LIMIT = 10;
const RATE_WINDOW_MS = 60 * 60 * 1000;

function isRateLimited(userId: string): boolean {
  const now = Date.now();
  const timestamps = rateMap.get(userId)?.filter((t) => now - t < RATE_WINDOW_MS) ?? [];
  timestamps.push(now);
  rateMap.set(userId, timestamps);
  return timestamps.length > RATE_LIMIT;
}

// SECURITY (2026-09-26): PERSISTENTES Rate-Limit als Primaer-Limiter.
//
// BEFUND: Oben steht ein reiner In-Memory-Zaehler. Supabase Edge Functions
// skalieren instanzenweise - jeder Cold-Start setzt die Map zurueck, das
// Limit war also aushebbar. Pro bestandenem Aufruf feuern
// KOSTENPFLICHTIGE Folgekosten: eine Brevo-Mail mit dem vollstaendigen
// Bild im Klartext (Anhang) und ein Storage-Upload fuer die
// Admin-Sichtung. Das ist ein Kontingent-DoS mit Bremsbelag.
//
// fail-closed: Lieber eine Meldung zu viel als unbegrenzte Kosten.
async function isPersistentRateLimited(userId: string): Promise<boolean> {
  try {
    const { data, error } = await supabaseAdmin.rpc("consume_rate_limit", {
      p_key: `report_image:${userId}`,
      p_max_hits: 5,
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

function escapeHtml(s: string): string {
  return s
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

Deno.serve(async (req) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405, headers: { "Content-Type": "application/json" },
    });
  }

  // JWT-Pflicht (verify_jwt = true in config.toml) + Defense-in-Depth.
  const authHeader = req.headers.get("Authorization") ?? "";
  const token = authHeader.replace(/^Bearer\s+/i, "");
  const { data: authData, error: authError } = await supabaseAdmin.auth.getUser(token);
  if (authError || !authData?.user) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), {
      status: 401, headers: { "Content-Type": "application/json" },
    });
  }
  const reporter = authData.user;

  // Bursts bleiben in-memory (schuetzen die Instanz), die eigentliche
  // Begrenzung ist persistent und ueberlebt Cold Starts.
  if (isRateLimited(reporter.id) ||
      await isPersistentRateLimited(reporter.id)) {
    return new Response(JSON.stringify({ error: "Too many requests" }), {
      status: 429, headers: { "Content-Type": "application/json" },
    });
  }

  try {
    const body = await req.json();
    const imageBase64 = typeof body.imageBase64 === "string" ? body.imageBase64 : "";
    const reportedUserId = typeof body.reportedUserId === "string" ? body.reportedUserId : "";
    const reason = typeof body.reason === "string" ? body.reason.slice(0, 200) : "";
    const details = typeof body.details === "string" ? body.details.slice(0, 2000) : "";
    const escalate = body.escalate === true;

    if (imageBase64.length < 100 || imageBase64.length > 3 * 1024 * 1024) {
      return new Response(JSON.stringify({ error: "Bild: 100 Bytes bis 3 MB (Base64)." }), {
        status: 400, headers: { "Content-Type": "application/json" },
      });
    }

    // BEFUND 04.11.2026: Geprueft wurde nur die LAENGE des Base64-
    // Strings. Damit konnte jeder beliebige Byte-Haufen als "Bild"
    // eingereicht werden - ein PDF, ein Skript, eine ZIP-Datei. Der
    // Anhang ging als "reported_image.jpg" an die Moderation.
    //
    // Jetzt wird der Dateityp an den Magic Bytes geprueft. Das ist
    // die serverseitige Haelfte von "wenn nur Bilder hochgeladen
    // werden duerfen, dann nur Bilder" - der Client-Picker allein
    // waere eine Empfehlung, keine Grenze.
    const bildTyp = pruefeAufBild(imageBase64);
    if (!bildTyp) {
      return new Response(
        JSON.stringify({ error: "Nur Bilder (JPEG, PNG, WebP) sind erlaubt." }),
        { status: 400, headers: { "Content-Type": "application/json" } },
      );
    }
    // SICHERHEITSPRUEFUNG 01.12.2026: strikte UUID (wie in match-media).
    // Das alte Muster [0-9a-f-]{36} liess auch 36 Bindestriche durch -
    // kein Filter-Loch (die Zeichenklasse schliesst Komma und Punkt aus),
    // aber eine abweichende Formel fuer dieselbe Pruefung.
    const UUID_REGEX =
      /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
    if (!UUID_REGEX.test(reportedUserId)) {
      return new Response(JSON.stringify({ error: "Ungültige reportedUserId." }), {
        status: 400, headers: { "Content-Type": "application/json" },
      });
    }
    // Selbst-Meldungen blocken (sinnlos + Mail-Kontingent-Missbrauch).
    if (reportedUserId.toLowerCase() === reporter.id.toLowerCase()) {
      return new Response(JSON.stringify({ error: "Selbst-Meldung nicht möglich." }), {
        status: 400, headers: { "Content-Type": "application/json" },
      });
    }
    if (!escalate && reason.trim().length === 0) {
      return new Response(JSON.stringify({ error: "Grund erforderlich." }), {
        status: 400, headers: { "Content-Type": "application/json" },
      });
    }

    // Hash über die ROHEN Bildbytes (konsistent zur Client-Registrierung:
    // Der Sender registriert SHA-256 der Bytes beim Versand - Migration
    // 068, Tabelle chat_image_hashes).
    // SICHERHEITSPRUEFUNG 01.12.2026: decodeBase64 statt atob - der
    // Bild-Check oben toleriert ein data:-Praefix, atob dagegen wirft
    // davor (500 statt 400). Der gemeinsame Leser kann beides.
    const imageBytes = decodeBase64(imageBase64);
    if (imageBytes === null) {
      return new Response(JSON.stringify({ error: "Bild nicht lesbar." }), {
        status: 400, headers: { "Content-Type": "application/json" },
      });
    }
    const photoHashHex = Array.from(
      new Uint8Array(await crypto.subtle.digest("SHA-256", imageBytes)),
    )
      .map((b) => b.toString(16).padStart(2, "0"))
      .join("");

    // Lückenfix: NACHWEIS, dass das Bild wirklich VOM GEMELDETEN an den
    // Meldenden geflossen ist (sonst könnten beliebige fremde Bilder
    // untergeschoben werden). Die Hash-Registrierung passiert beim Senden
    // UND beim Empfang (register_chat_image_hash /
    // register_received_chat_image_hash, Migration 068/240) - nur
    // Hashes, keine Bilder.
    //
    // BEFUND (Security-Audit Teil 3, M-2): Zwei Lücken. (1) Nur der
    // Sender registrierte - ein gepatchter Client ließ die Registrierung
    // weg und machte sein Bild damit unmeldbar; der Empfang registriert
    // ab Migration 240 ebenfalls. (2) Die Suche fand das Bild in BEIDEN
    // Richtungen - damit konnte der Absender sein eigenes Bild "zurück"
    // an den Empfänger melden (Rahmung). Verlangt wird jetzt die Zeile,
    // in der der Gemeldete der ABSENDER war.
    const { data: knownRows, error: knownErr } = await supabaseAdmin
      .from("chat_image_hashes")
      .select("id")
      .eq("sender_id", reportedUserId)
      .eq("receiver_id", reporter.id)
      .eq("photo_hash", photoHashHex)
      .limit(1);
    if (knownErr) {
      console.error("chat_image_hashes lookup failed:", knownErr);
    }
    const knownInChat = !knownErr && (knownRows?.length ?? 0) > 0;
    if (!knownInChat) {
      return new Response(
        JSON.stringify({
          error:
            "Dieses Bild konnte diesem Chat nicht zugeordnet werden. " +
            "Nur tatsächlich in diesem Chat versendete/empfangene Bilder " +
            "können gemeldet werden.",
        }),
        { status: 400, headers: { "Content-Type": "application/json" } },
      );
    }

    // AUDIT 4 (C2): Der Hash-Nachweis allein genügt NICHT für Zeilen
    // aus der Zeit VOR Migration 246 - die konnten gefälscht werden
    // (register_received_chat_image_hash ohne Beziehungsprüfung).
    // Zusätzlich muss zwischen beiden JEDEMALS eine echte Beziehung
    // bestanden haben (Match, Zufallschat, Dating Hour, Relay).
    const { data: histOk, error: histErr } = await supabaseAdmin.rpc(
      "chat_pair_has_history",
      { p_a: reporter.id, p_b: reportedUserId },
    );
    if (histErr || histOk !== true) {
      return new Response(
        JSON.stringify({
          error:
            "Dieses Bild konnte diesem Chat nicht zugeordnet werden. " +
            "Nur tatsächlich in diesem Chat versendete/empfangene Bilder " +
            "können gemeldet werden.",
        }),
        { status: 400, headers: { "Content-Type": "application/json" } },
      );
    }

    // BILDABLEGUNG (Nutzerwunsch 17.12.2026): Das gemeldete Bild wird
    // serverseitig FUER DEN ADMIN abgelegt - der Betreiber sieht es im
    // Admin-Screen (Tab "Foto-Moderation") und prueft es dort mit der
    // lokalen On-Device-KI seines Geraets.
    //
    // Der Bucket "reported-images" ist privat (Migration 255): ohne
    // Policy kein Zugriff, nur service_role kommt an die Bytes. Der
    // Pfad faengt mit der User-ID des GEMELDETEN an - die Ordnerstruktur
    // bleibt damit dem Muster der anderen Buckets gleich.
    const imagePath =
      `${reportedUserId}/${photoHashHex}${endungFuer(bildTyp)}`;
    let reportedImagePath: string | null = imagePath;
    const { error: uploadError } = await supabaseAdmin.storage
      .from("reported-images")
      .upload(imagePath, imageBytes, {
        contentType: bildTyp,
        // upsert: dieselbe Meldung desselben Bildes (z. B. erneute
        // Meldung oder Eskalation) landet auf demselben Pfad - statt
        // eine zweite Kopie anzulegen.
        upsert: true,
      });
    if (uploadError) {
      // Weiter machen - die E-Mail mit Anhang ist die Evidenzreserve -
      // aber der Fehler steht jetzt im Log statt spurlos zu verschwinden.
      console.error("reported-images upload failed:", uploadError);
      reportedImagePath = null;
    }

    // 2) DB-Eintrag (Service-Role; Migration 064 + 069 + 255).
    // Status: IMMER "pending_review" (manuelle Prüfung) - die
    // automatische NSFW-Prüfung ist entfallen, die Prüfung erfolgt
    // lokal beim Betreiber im Admin-Screen. Die hf_-Spalten bleiben
    // leer (null): sie dokumentierten den entfernten Cloud-Scan.
    // Pseudonymisierung (H-06): reporter_id nur als SHA-256-Hash - der
    // Gemeldete könnte seine eigene Zeile via RLS lesen und darf die
    // Identität des Meldenden NICHT sehen.
    const status = "pending_review";
    const reporterHash = Array.from(
      new Uint8Array(
        await crypto.subtle.digest(
          "SHA-256",
          new TextEncoder().encode(reporter.id),
        ),
      ),
    )
      .map((b) => b.toString(16).padStart(2, "0"))
      .join("");
    // AUDIT 4 (H5): Das Eingabeergebnis PRÜFEN. supabase-js wirft bei
    // 400 nicht - der Trigger aus 016 liess service-Inserts an der
    // NOT-NULL-Regel scheitern, und der alte try/catch verschluckte
    // das still: jede Bild-Meldung erzeugte KEINEN Moderations-Eintrag
    // (keine Admin-Warteschlange, keine Evidenz, keine Eskalation).
    // Der Trigger ist ab 246 rollenbewusst - und Fehler sind sichtbar.
    const { error: dbErr } = await supabaseAdmin.from("photo_moderation").insert({
      user_id: reportedUserId,
      photo_hash: photoHashHex,
      status,
      hf_categories: null,
      hf_label: null,
      reported_image_path: reportedImagePath,
      reporter_id: reporterHash,
      report_reason: reason,
      report_details: details || null,
      escalated: escalate,
      escalated_at: escalate ? new Date().toISOString() : null,
    });
    if (dbErr) {
      console.error("photo_moderation insert failed:", dbErr);
      // Weiter machen - die E-Mail ist das wichtigste Element - aber
      // der Fehler steht jetzt im Log statt spurlos zu verschwinden.
    }

    // 3) Betreiber-Mail via Brevo (Bild als Anhang).
    let notified = false;
    if (BREVO_API_KEY) {
      // Die Prüf-Zeile: es gibt keinen Cloud-Scan mehr - die
      // NSFW-Prüfung erfolgt lokal beim Betreiber im Admin-Screen.
      const aiText =
        "Die NSFW-Prüfung erfolgt lokal beim Betreiber im Admin-Screen.";
      const escalationText = escalate
        ? "<p style='color:#c0392b'><strong>Eskaliert:</strong> Der Meldende hat die Meldung zur beschleunigten manuellen Prüfung weitergeleitet.</p>"
        : "";
      const now = new Date().toISOString();

      const htmlContent = `<!DOCTYPE html>
<html lang="de"><head><meta charset="UTF-8"></head>
<body style="margin:0;padding:0;background:#f4f4f8;font-family:'Helvetica Neue',Arial,sans-serif">
<table width="100%" cellpadding="0" cellspacing="0" style="padding:40px 0"><tr><td align="center">
<table width="480" cellpadding="0" cellspacing="0" style="max-width:480px;background:#fff8f5;border-radius:16px;overflow:hidden;box-shadow:0 2px 16px rgba(0,0,0,0.06)">
  <tr><td style="background:linear-gradient(135deg,#ff8fab 0%,#ff6b9d 100%);padding:28px 30px;text-align:center">
    <h1 style="color:#fff;font-size:24px;margin:0;font-weight:600">Bild-Meldung${escalate ? " (eskaliert)" : ""}</h1>
  </td></tr>
  <tr><td style="padding:30px;text-align:left">
    <p style="color:#666;font-size:14px;margin:0 0 12px"><strong>Datum:</strong> ${escapeHtml(now)}</p>
    <p style="color:#666;font-size:14px;margin:0 0 12px"><strong>Gemeldeter Nutzer:</strong> ${escapeHtml(reportedUserId)}</p>
    <p style="color:#666;font-size:14px;margin:0 0 12px"><strong>Meldender Nutzer:</strong> ${escapeHtml(reporter.id)}</p>
    <p style="color:#666;font-size:14px;margin:0 0 12px"><strong>Grund:</strong> ${escapeHtml(reason)}</p>
    ${details ? `<div style="background:#fff;border:1px solid #f0d0d8;border-radius:8px;padding:14px;margin:0 0 16px"><p style="color:#999;font-size:12px;margin:0 0 4px">Details des Meldenden</p><p style="color:#2d2d2d;font-size:14px;margin:0">${escapeHtml(details)}</p></div>` : ""}
    <div style="background:#fff;border:1px solid #f0d0d8;border-radius:8px;padding:14px;margin:0 0 16px">
      <p style="color:#999;font-size:12px;margin:0 0 4px">NSFW-Prüfung</p>
      <p style="color:#2d2d2d;font-size:14px;margin:0">${aiText}</p>
    </div>
    ${escalationText}
    <p style="color:#999;font-size:13px;margin:16px 0 0">Das gemeldete Bild ist dieser E-Mail angehängt (reported_image.jpg).</p>
  </td></tr>
  <tr><td style="background:#fdf0ee;padding:18px 30px;text-align:center">
    <p style="color:#b0b0b0;font-size:12px;margin:0">Thestia &middot; Bild-Moderation</p>
  </td></tr>
</table>
</td></tr></table></body></html>`;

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
          subject: `Bild-Meldung${escalate ? " - eskaliert" : ""} – ${now.slice(0, 10)}`,
          htmlContent,
          attachment: [{
          name: `reported_image${endungFuer(bildTyp)}`,
          content: imageBase64,
        }],
        }),
      });
      if (!brevoResp.ok) {
        console.error("Brevo error:", brevoResp.status, await brevoResp.text());
      } else {
        notified = true;
      }
    }

    // DIE ANTWORT: gleiche Form wie bisher ({available, nsfw, score,
    // label, notified}), damit der Client unverändert bleibt. Ohne
    // Cloud-Scan gilt immer: available:false, label:"local_admin_review"
    // - die App zeigt das als "wird manuell geprüft".
    return new Response(
      JSON.stringify({
        available: false,
        nsfw: false,
        score: 0,
        label: "local_admin_review",
        notified,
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
