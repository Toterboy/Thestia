// Supabase Edge Function: storage-cleanup
//
// Loescht ALTE SPEICHEROBJEKTE ueber die Storage-API - und ist damit die
// einzige Loesch-Instanz fuer die Aufraeum-Crons (Migration 259).
//
// WARUM EINE EIGENE FUNCTION (BEFUND 20.12.2026, F1):
//
//   Die Aufraum-Crons loeschten bisher mit `DELETE FROM storage.objects`
//   direkt in der Datenbank. Die aktuelle Supabase-Version weist diese
//   Anweisung ab ("Use the Storage API instead"), aeltere Versionen
//   hinterliessen dabei die eigentlichen BYTES im Bucket - die Zeile war
//   weg, die Datei blieb. Damit wurden die zugesagten Fristen
//   (20-Minuten-Vorschauen, Verifikationsvideos 30/90 Tage, gemeldete
//   Bilder) NICHT eingehalten.
//
//   Der einzige unterstuetzte Loeschweg ist die Storage-API
//   (storage.from(...).remove(...)). Die ist aber nur aus TypeScript
//   erreichbar, nicht aus SQL. Deshalb dieser Weg:
//
//     pg_cron -> cleanup_*() (SQL, waehlt die Kandidaten aus
//               storage.objects - lesen ist erlaubt)
//             -> net.http_post mit dem internen Secret
//             -> DIESSE Funktion (service_role)
//             -> storage.from(bucket).remove(pfade)
//
//   Die Kandidatenauswahl bleibt in SQL (dort liegen die Regeln fuer
//   Alter, Namensfilter und Freigabe-Zeitpunkt) - diese Funktion ist
//   bewusst nur der Ausfuehrer: sie bekommt EXAKTE Pfade und loescht
//   genau die. Ein Pfad aus einer Quelle, die nicht der eigene Cron ist,
//   ist damit nicht bedienbar (Auth + Whitelist + Pfadform).
//
//   Reihenfolge ist Teil des Schutzes: die Nebenwirkungen (Video-
//   Schluessel loeschen, Bild-Pfad in der Meldung leeren) passieren NUR
//   fuer Objekte, die WIRKLICH entfernt wurden. Ein Schluessel ohne
//   Chiffrat ist wertvoller als beides zusammen - und ein geloeschter
//   Schluessel bei stehengebliebenem Chiffrat waere genau das.
//
// AUTH: nur mit dem internen Secret (x-thestia-internal), wie
// notify-user / security-digest / mail-ingest. Der Aufrufer ist der
// Datenbank-Cron (pg_cron -> net.http_post), nicht die App.
//
// MISSERFOLGE: was nicht geloescht werden konnte, steht in der Antwort
// (`failed`) und die Funktion traegt zusaetzlich ein Sicherheits-Ereignis
// ein (Migration 254). Der Cron meldet zudem - ohne auf die Antwort
// warten zu muessen - Objekte, die nach einem Lauf weiterhin ueber der
// Frist liegen.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.120.1";

const INTERNAL_SECRET = Deno.env.get("THESTIA_INTERNAL_SECRET") ?? "";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";

// API-Keys: sb_-Keys (secret_jwt_template -> service_role). Reihenfolge:
// SUPABASE_SECRET_KEY ('default') zuerst, Reserve SUPABASE_SECRET_KEYS.
// Gleiches Muster wie admin-ban / verification-media / cancel-registration.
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

const SUPABASE_SERVICE_ROLE_KEY = _pickApiKey(
  "SUPABASE_SECRET_KEYS",
  "SUPABASE_SECRET_KEY",
);

const supabaseAdmin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
  auth: { autoRefreshToken: false, persistSession: false },
});

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

// ---------------------------------------------------------------------------
// Die erlaubten Aufraeum-Jobs: Job -> Bucket.
//
// Bewusst eine feste Liste: die Funktion loescht nur dort, wofuer die
// Crons zustaendig sind. 'avatars' fehlt absichtlich - dafuer gibt es
// keinen Alters-Cron, die Kontoloeschung raeumt dort selbst auf
// (delete-account / delete-user-data).
// ---------------------------------------------------------------------------
const JOBS: Record<string, string> = {
  "verification-previews": "verification-videos",
  "verification-videos": "verification-videos",
  "reported-images": "reported-images",
};

// Pro Lauf hoechstens so viele Objekte. Die Crons melden mehrfach nach,
// wenn noetig - ein Riesen-Lauf wuerde nur die Function-Zeit sprengen.
const MAX_PFADE = 200;

// Die Pfadform: Zeichen aus [A-Za-z0-9._/-], kein Ordnerwechsel, kein
// absoluter Pfad, keine Leerzeichen. Die Pfade kommen zwar aus unserer
// eigenen Datenbank - die Form ist trotzdem die billigste Grenze.
const PFAD_REGEX = /^[A-Za-z0-9][A-Za-z0-9._/-]{0,511}$/;

function pfadGueltig(pfad: string): boolean {
  return PFAD_REGEX.test(pfad) &&
    !pfad.includes("..") &&
    !pfad.includes("//") &&
    !pfad.endsWith("/");
}

// Feuer-und-vergiss: ein Protokolleintrag darf nie einen Loeschlauf
// aufhalten oder abbrechen (Muster aus prekeys / admin-ban).
function merkeSecurityEvent(kind: string, detail: string): void {
  Promise.resolve(supabaseAdmin.rpc("log_security_event", {
    p_kind: kind,
    p_detail: detail,
  })).then(() => {}).catch((e: unknown) =>
    console.error("storage-cleanup: log_security_event:", e)
  );
}

/** Basis-64 der Bytes eines Namensstuecks brauchen wir hier nicht. */
function userIdAusPfad(pfad: string): string | null {
  const stueck = pfad.split("/")[0] ?? "";
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
      .test(stueck)
    ? stueck.toLowerCase()
    : null;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const header = req.headers.get("x-thestia-internal") ?? "";
  if (
    INTERNAL_SECRET === "" || header === "" ||
    !timingSafeEqual(header, INTERNAL_SECRET)
  ) {
    return json({ error: "Unauthorized" }, 401);
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch (_) {
    return json({ error: "Invalid JSON" }, 400);
  }

  const job = String(body.job ?? "");
  const bucket = JOBS[job];
  if (!bucket) {
    return json({ error: "unbekannter_job" }, 400);
  }

  const roh = Array.isArray(body.paths) ? body.paths : [];
  const pfade = roh
    .map((p) => String(p ?? "").trim())
    .filter((p) => p.length > 0);
  if (pfade.length === 0) return json({ error: "keine_pfade" }, 400);
  if (pfade.length > MAX_PFADE) return json({ error: "zu_viele_pfade" }, 400);
  const ungueltig = pfade.filter((p) => !pfadGueltig(p));
  if (ungueltig.length > 0) {
    merkeSecurityEvent(
      "storage_cleanup_pfad_abgelehnt",
      `${job}: ${ungueltig.length} ungueltige(r) Pfad(e)`,
    );
    return json({ error: "pfad_abgelehnt" }, 400);
  }

  // 1) Die Objekte selbst - ueber die Storage-API, den einzigen
  //    unterstuetzten Loeschweg.
  const entfernt: string[] = [];
  const fehlgeschlagen: string[] = [];
  try {
    const { error: removeError } = await supabaseAdmin.storage
      .from(bucket)
      .remove(pfade);
    if (removeError) {
      // Zweiter Versuch (transiente Fehler) - wie in delete-account.
      const retry = await supabaseAdmin.storage.from(bucket).remove(pfade);
      if (retry.error) {
        console.error("storage-cleanup: remove fehlgeschlagen:", retry.error);
        for (const p of pfade) fehlgeschlagen.push(p);
      } else {
        for (const p of pfade) entfernt.push(p);
      }
    } else {
      for (const p of pfade) entfernt.push(p);
    }
  } catch (e) {
    console.error("storage-cleanup: unerwarteter Fehler:", e);
    for (const p of pfade) fehlgeschlagen.push(p);
  }

  // 2) NEBENWIRKUNGEN - nur fuer das, was wirklich weg ist.
  let schluesselGeloescht = 0;
  let pfadeGeleert = 0;
  if (job === "verification-videos" && entfernt.length > 0) {
    // Der Schluessel gehoert zum Chiffrat. Ohne Chiffrat ist er die
    // wertvollere Haelfte eines Paares, das es nicht mehr gibt.
    const nutzer = [...new Set(
      entfernt.map(userIdAusPfad).filter((u): u is string => u !== null),
    )];
    if (nutzer.length > 0) {
      try {
        const { error } = await supabaseAdmin
          .from("verification_video_keys")
          .delete()
          .in("user_id", nutzer);
        if (error) {
          console.error("storage-cleanup: Schluessel loeschen:", error);
          merkeSecurityEvent(
            "storage_cleanup_nebenwirkung_fehlgeschlagen",
            "verification_video_keys",
          );
        } else {
          schluesselGeloescht = nutzer.length;
        }
      } catch (e) {
        console.error("storage-cleanup: Schluessel loeschen:", e);
      }
    }
  }
  if (job === "reported-images" && entfernt.length > 0) {
    // Die Meldungs-Zeile bleibt als Nachweis der Entscheidung stehen -
    // nur der Pfad wird geleert, damit nirgends auf ein verschwundenes
    // Bild gezeigt wird.
    try {
      const { error } = await supabaseAdmin
        .from("photo_moderation")
        .update({ reported_image_path: null })
        .in("reported_image_path", entfernt);
      if (error) {
        console.error("storage-cleanup: Pfade leeren:", error);
        merkeSecurityEvent(
          "storage_cleanup_nebenwirkung_fehlgeschlagen",
          "photo_moderation.reported_image_path",
        );
      } else {
        pfadeGeleert = entfernt.length;
      }
    } catch (e) {
      console.error("storage-cleanup: Pfade leeren:", e);
    }
  }

  if (fehlgeschlagen.length > 0) {
    // MISSERFOLG-MELDUNG (F1): das bleibt nicht im Function-Log haengen,
    // sondern wird zum Sicherheits-Ereignis - das der taegliche
    // Security-Digest dem Betreiber meldet (Migration 258).
    merkeSecurityEvent(
      "storage_cleanup_fehlgeschlagen",
      `${job}: ${fehlgeschlagen.length}/${pfade.length} Objekte blieben liegen`,
    );
    return json({
      ok: false,
      entfernt,
      fehlgeschlagen,
      schluesselGeloescht,
      pfadeGeleert,
    }, 500);
  }

  return json({
    ok: true,
    entfernt,
    fehlgeschlagen,
    schluesselGeloescht,
    pfadeGeleert,
  });
});
