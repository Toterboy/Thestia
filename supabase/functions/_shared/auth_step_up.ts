// Supabase Edge Functions: _shared/auth_step_up.ts
//
// ZWEI FRAGEN VOR JEDER UNWIDERRUFLICHEN ODER ADMIN-NAHEN HANDLUNG:
//
//   1) Hat die Sitzung den ZWEITEN FAKTOR (AAL2), wenn das Konto
//      MFA-Faktoren hat? Ein clientseitiger "MFA ist ok"-Zweig ist
//      umgehbar - geprueft wird serverseitig.
//   2) Ist die Sitzung FRISCH (jünger als 10 Minuten) oder AAL2? Ein
//      gestohlener Access-Token (etwa 1 h gültig) darf keine
//      unwiderrufliche Handlung auslösen.
//
// WARUM EIN GEMEINSAMES MODUL (20.12.2026):
//
//   Die Logik steht in delete-account (M-6/M-14, dort geprüft und
//   belassen). Für die Admin-Funktionen und die selektive Löschung
//   brauchte dieselbe Prüfung - kopiert wäre sie fünfmal zu pflegen,
//   und ein Fehler in einer Kopie fiele genau dort nicht auf, wo er
//   schadet. delete-account behält seine eigene, geprüfte Fassung
//   (die Regressionstests greifen dort auf den Quelltext zu).
//
// FAIL-CLOSED ÜBERALL: was nicht geprüft werden kann, wird abgelehnt.
// Ein Schutz, der bei einem Fehler nachgibt, ist kein Schutz.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.120.1";

type ServiceClient = ReturnType<typeof createClient>;

/** AAL-Claim aus einem bereits verifizierten Access-Token lesen. */
export function aalFromToken(token: string): string | null {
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
export function sessionIdFromToken(token: string): string | null {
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
 * Ist die Sitzung FRISCH (M-6, SECURITY-AUDIT 08.12.2026)?
 *
 * Gelesen wird das Erzeugungsdatum der Sitzung selbst
 * (auth.sessions.created_at): DAS unterscheidet eine frische Anmeldung
 * von einem Token, das ein Angreifer aus einem gestohlenen
 * Refresh-Token erneuert hat (das Token ist dann neu, die Sitzung alt).
 */
export async function sitzungIstFrisch(
  client: ServiceClient,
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
    // Fail-closed: ohne geprüftes Alter keine Handlung.
    console.error("Sitzungsprüfung fehlgeschlagen (fail-closed):", error);
    return false;
  }
  return Date.now() - new Date(sitzung.created_at).getTime() < 10 * 60 * 1000;
}

/**
 * M-14: Hat der Nutzer verifizierte MFA-Faktoren, erfordert die
 * Handlung AAL2.
 *
 * Geprüft wird die ADMIN-API (client.auth.admin.mfa.listFactors) - die
 * Nutzer-API (client.auth.mfa.listFactors) liefert ohne Session immer
 * eine leere Liste und wäre damit ein stummer Freifahrtschein (der
 * BEFUND 04.11.2026 in delete-account). Fail-closed: ohne die API oder
 * bei einem Fehler wird abgelehnt.
 */
export async function mfaSatisfied(
  client: ServiceClient,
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
      // Ohne die API lässt sich nicht feststellen, ob der Nutzer
      // MFA-Faktoren hat. Also blockieren (fail-closed).
      console.error(
        "MFA-Faktor-API nicht verfügbar - Handlung wird blockiert.",
      );
      return false;
    }
    const { data, error } = await listFactors({ userId });
    if (error) {
      console.error("MFA-Faktor-Prüfung fehlgeschlagen (fail-closed):", error);
      return false;
    }
    const factors = data?.factors ?? [];
    const hasVerified = factors.some((f) => f.status === "verified");
    if (hasVerified && aal !== "aal2") return false;
    return true;
  } catch (e) {
    console.error("MFA-Faktor-Prüfung fehlgeschlagen (fail-closed):", e);
    return false;
  }
}

/**
 * Der gebündelte Schritt-Nachweis für Admin-Funktionen und
 * Datenlöschung.
 *
 * Rückgabe: null, wenn der Nachweis erbracht ist - sonst die Antwort,
 * die der Aufrufer direkt zurückgeben soll (403 mfa_required oder
 * 401 reauth_required).
 */
export async function schrittNachweis(
  client: ServiceClient,
  userId: string,
  token: string,
): Promise<Response | null> {
  if (!(await mfaSatisfied(client, userId, token))) {
    return new Response(
      JSON.stringify({
        error: "mfa_required",
        hint: "Bitte zunächst MFA-Challenge abschließen.",
      }),
      { status: 403, headers: { "Content-Type": "application/json" } },
    );
  }
  if (aalFromToken(token) !== "aal2" &&
      !(await sitzungIstFrisch(client, userId, token))) {
    return new Response(
      JSON.stringify({ error: "reauth_required" }),
      { status: 401, headers: { "Content-Type": "application/json" } },
    );
  }
  return null;
}
