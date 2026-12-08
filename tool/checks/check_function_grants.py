#!/usr/bin/env python3
"""Prüft, ob jede Funktion, die die App aufruft, auch aufrufbar ist.

BEFUND (07.11.2026, Betreiber): "Blockierte-Liste mit Entblockieren" -
die Liste war da, aber das Entblockieren hat NIE funktioniert.

DIE URSACHE (live gemessen): Der Aufruf antwortete mit
  HTTP 403  permission denied for function unblock_user
Die Funktion public.unblock_user ist SECURITY DEFINER und existiert -
aber die Rolle "authenticated" hat KEIN Ausführungsrecht darauf.
Bei der Rechte-Revoke-Migration (123) wurde sie vergessen: Ihre
Schwester block_user hat das Recht, unblock_user nicht.

WARUM DARAUS EIN WERKZEUG STATT EINES EINZELFIXES: Der Fehler ist
still. Die App zeigt "Entblockieren fehlgeschlagen", der Nutzer glaubt,
es liege an ihm. Und es kann an jeder der ~180 Funktionen passieren -
ein fehlendes GRANT sieht man im Quelltext nicht.

Diese Prüfung macht das sichtbar:
  1. Sie sammelt ALLE RPC-Namen, die der Client (Dart) und die
     Edge Functions (TypeScript) aufrufen.
  2. Sie fragt die PRODUKTIVDATENBANK, welche Rechte die Rolle
     "authenticated" tatsächlich hat.
  3. Jede aufgerufene Funktion ohne Ausführungsrecht wird gemeldet.

Aufruf::

    python tool/checks/check_function_grants.py
"""

import json
import pathlib
import re
import shutil
import subprocess
import sys

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

#: Die Wurzel des Projekts - der Ordner mit der pubspec.yaml.
#:
#: DER GRUND: Die Skripte liegen in Unterordnern von tool/. Statt
#: feste Ebenen zu zählen, wird die Wurzel gesucht - so brechen die
#: Pfade nicht, wenn sich die Tiefe ändert.
def _projektwurzel() -> pathlib.Path:
    for kandidat in pathlib.Path(__file__).resolve().parents:
        if (kandidat / 'pubspec.yaml').exists():
            return kandidat
    # DER NOTFALL: Der Ordner mit den Migrationen - den hat auch das
    # kleine Test-Repo der Selbsttests (dort gibt es keine pubspec).
    for kandidat in pathlib.Path(__file__).resolve().parents:
        if (kandidat / 'supabase' / 'migrations').is_dir():
            return kandidat
    return pathlib.Path(__file__).resolve().parent.parent


ROOT = _projektwurzel()


SQL = """
SELECT p.proname,
       p.oid::regprocedure::text AS sig,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS darf_auth,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS darf_anon,
       has_function_privilege('service_role', p.oid, 'EXECUTE') AS darf_service,
       p.prosecdef AS security_definer
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
 ORDER BY p.proname, sig;
"""

# Die Ausnahmen: Funktionen, die bewusst für "anon" offen sind.
#
# * check_email_ban_status - wird VOR der Anmeldung geprüft
#   (Registrierung: ist diese E-Mail gesperrt?).
# * distance_bucket_km, snap_location_to_grid - reine Rechnungen, sie
#   lesen und schreiben nichts.
#
# Alles andere, was der Client aufruft, gehört einem angemeldeten
# Nutzer: sonst kännte jemand ohne Konto Likes setzen, Funken
# erzeugen oder Nachrichten zustellen.
ANON_ERLAUBT = {
    "check_email_ban_status": "wird vor der Anmeldung geprueft",
    "distance_bucket_km": "reine Rechnung, liest nichts",
    "snap_location_to_grid": "reine Rechnung, liest nichts",
}

# SECURITY-AUDIT 08.12.2026 (H-2/M-1): Diese Funktionen sind INNERHALB
# des Servers gedacht (Edge Functions mit service_role, Trigger). Fuer
# "authenticated" duerfen sie NICHT ausfuehrbar sein.
#
# BEFUND: 123_revoke_public_execute.sql hatte beide ueber die Allowlist
# wieder freigegeben. Damit konnte jeder Angemeldete
#   * fremde Rate-Limit-Buckets fuellen ('likes_hourly:<fremde-uuid>',
#     'admin-review:<fremde-uuid>') - ein Cross-User-DoS, der auch die
#     Verifikations-Moderation von Admins lahmlegte (H-2),
#   * die komplette Ban-Listen-Abfrage fahren - ein Personen-Orakel,
#     das check_email_ban_status bewusst verhindern wollte (M-1).
AUTH_VERBOTEN = {
    "consume_rate_limit": "fremde Buckets befuellbar (Audit H-2)",
    "is_email_banned": "Ban-Listen-Orakel (Audit M-1)",
}


def sammle_rpc_namen() -> dict:
    """Alle RPC-Namen, die der Client aufruft - nach Aufrufort."""
    namen = {"client": set(), "edge": set()}

    # Dart: rpc('name' ...) und .rpc('name')
    muster_dart = re.compile(r"\.rpc\(\s*'([a-zA-Z0-9_]+)'")
    for datei in list((ROOT / "lib").rglob("*.dart")) + list(
        (ROOT / "test").rglob("*.dart")
    ):
        text = datei.read_text(encoding="utf-8", errors="replace")
        for treffer in muster_dart.finditer(text):
            namen["client"].add(treffer.group(1))

    # TypeScript (Edge Functions): .rpc("name"
    muster_ts = re.compile(r"\.rpc\(\s*[\"']([a-zA-Z0-9_]+)[\"']")
    funktionen = ROOT / "supabase" / "functions"
    if funktionen.exists():
        for datei in funktionen.rglob("*.ts"):
            text = datei.read_text(encoding="utf-8", errors="replace")
            for treffer in muster_ts.finditer(text):
                namen["edge"].add(treffer.group(1))

    return namen


def supabase_cli():
    """Findet die Supabase-CLI plattformunabhängig.

    Windows kennt `supabase.cmd`, Linux/macOS nur `supabase`. Ein
    fester Windows-Name hätte diesen Prüfer genau wie seinen Zwilling
    check_function_returns in der CI (ubuntu-latest) abstürzen lassen -
    deshalb ausdrücklich: gefunden = prüfen, nicht gefunden = SKIP.
    """
    for name in ("supabase.cmd", "supabase"):
        pfad = shutil.which(name)
        if pfad:
            return pfad
    return None


def hole_funktionen(cli):
    sql = ROOT / "supabase" / "_pruef_grants.sql"
    sql.write_text(SQL, encoding="utf-8")
    ergebnis = subprocess.run(
        [cli, "db", "query", "--linked", "--file", str(sql)],
        capture_output=True, text=True, encoding="utf-8", errors="replace",
    )
    sql.unlink(missing_ok=True)
    kombi = ergebnis.stdout + ergebnis.stderr
    start = kombi.find("\n{")
    if start < 0:
        start = kombi.find("{")
    if start < 0:
        return None, kombi[:400]
    zeile = kombi[start:]
    try:
        obj = json.loads(zeile[:zeile.rfind("}") + 1])
    except Exception as e:  # noqa: BLE001
        return None, "%s | %s" % (e, kombi[:300])
    if obj.get("_tag") == "Error":
        return None, json.dumps(obj)[:400]
    return obj.get("rows", []), None


def main() -> int:
    print("=" * 70)
    print("FUNKTIONS-RECHTE: kann der Server jeden Aufruf bedienen?")
    print("=" * 70)

    aufgerufen = sammle_rpc_namen()
    print()
    print("  Der Client ruft %d RPCs auf, die Edge Functions %d."
          % (len(aufgerufen["client"]), len(aufgerufen["edge"])))

    cli = supabase_cli()
    if not cli:
        print()
        print("  SKIP: supabase-CLI nicht gefunden - die Rechte-Frage")
        print("        wird nur auf einem Rechner mit Live-Zugang")
        print("        geprüft (Betreiber-Maschine, nicht die CI).")
        return 0

    funktionen, fehler = hole_funktionen(cli)
    if funktionen is None:
        print("  ! Die Funktionen sind nicht lesbar: %s" % (fehler or "")[:300])
        return 1

    # Nach Namen gruppieren: eine Funktion kann mehrere Überladungen
    # haben (z. B. match_proximity_spark mit 5 und 6 Parametern).
    nach_name = {}
    for f in funktionen:
        nach_name.setdefault(f["proname"], []).append(f)

    fehlend = []
    for name in sorted(aufgerufen["client"]):
        eintraege = nach_name.get(name)
        if not eintraege:
            fehlend.append((name, None, "Die Funktion gibt es nicht."))
            continue
        # Der Dart-Client nutzt den öffentlichen Schlüssel. Ohne
        # Anmeldung ist das die Rolle "anon", mit Anmeldung
        # "authenticated". Mindestens EINE der beiden muss die Funktion
        # ausführen dürfen - und mindestens EINE Überladung.
        if not any(e["darf_auth"] or e["darf_anon"] for e in eintraege):
            fehlend.append((name, eintraege, "kein Ausfuehrungsrecht"))

    # Die Edge Functions laufen mit der Service-Role - für sie zählt
    # nur das Recht dieser Rolle.
    for name in sorted(aufgerufen["edge"] - aufgerufen["client"]):
        eintraege = nach_name.get(name)
        if not eintraege:
            continue
        if not any(
            e["darf_service"] or e["darf_auth"] or e["darf_anon"]
            for e in eintraege
        ):
            fehlend.append(
                (name, eintraege, "kein Ausfuehrungsrecht (Edge Function)")
            )

    fehler = 0
    # Und die Gegenseite: eine Funktion, die der Client aufruft, darf
    # NICHT für "anon" (also ohne Anmeldung) aufrufbar sein.
    #
    # BEFUND (07.11.2026): Zwei Like-Funktionen waren für jeden
    # aufrufbar - auch ohne Konto. Das fiel nur auf, weil eine
    # Migration die Funktion per DROP/CREATE ersetzt hat: beim DROP
    # gehen die Rechte verloren.
    zu_offen = []
    for name in sorted(aufgerufen["client"]):
        if name in ANON_ERLAUBT:
            continue
        for e in nach_name.get(name, []):
            if e["darf_anon"]:
                zu_offen.append((name, e))

    print()
    if zu_offen:
        print("  X %d aufgerufene Funktion(en) ist fuer die Rolle 'anon'"
              " aufrufbar - also OHNE Anmeldung:" % len(zu_offen))
        print("    (Jeder koennte sie benutzen - etwa Likes setzen,"
              " Funken erzeugen")
        print("     oder Nachrichten zustellen.)")
        for name, e in zu_offen:
            print()
            print("      %s" % e["sig"])
            print("        -> fuer anon aufrufbar")
        print()
        print("    Loesung: REVOKE ALL ON FUNCTION ... FROM PUBLIC, anon;")
        print("             GRANT EXECUTE ON FUNCTION ... TO authenticated;")
        print()
        print("    ACHTUNG: Nach einem DROP/CREATE sind die Rechte weg -")
        print("    die Migration muss sie ausdruecklich wieder setzen.")
        fehler += len(zu_offen)

    # SECURITY-AUDIT 08.12.2026 (H-2/M-1): die Gegenrichtung fuer
    # INNERE Funktionen - sie duerfen fuer Client-Rollen gerade NICHT
    # ausfuehrbar sein. 123_revoke_public_execute.sql hatte beide ueber
    # die Allowlist wieder freigegeben (still, ohne dass es auffiel).
    verboten = []
    for name, grund in sorted(AUTH_VERBOTEN.items()):
        for e in nach_name.get(name, []):
            if e["darf_auth"] or e["darf_anon"]:
                verboten.append((name, e, grund))

    print()
    if verboten:
        print("  X %d innere Funktion(en) ist fuer Client-Rollen"
              " ausfuehrbar:" % len(verboten))
        print("    (Konkret: fremde Rate-Limit-Buckets befuellbar und")
        print("     die Ban-Liste als Personen-Orakel - Audit H-2/M-1)")
        for name, e, grund in verboten:
            print()
            print("      %s" % e["sig"])
            print("        -> %s" % grund)
        print()
        print("    Loesung: REVOKE EXECUTE ON FUNCTION ... FROM")
        print("             PUBLIC, anon, authenticated;")
        print("             GRANT EXECUTE ON FUNCTION ... TO service_role;")
        print("    Siehe 231_service_only_rate_limit_and_ban_oracle.sql.")

    print()
    if fehlend:
        print("  X %d aufgerufene Funktion(en) kann der Server NICHT ausfuehren:"
              % len(fehlend))
        print("    (403 permission denied - die App zeigt nur einen")
        print("     Fehlertext, der Nutzer glaubt, es liege an ihm)")
        for name, eintraege, grund in fehlend:
            print()
            print("      %s  (%s)" % (name, grund))
            if eintraege:
                for e in eintraege:
                    print("        %-44s security_definer=%s"
                          % (e["sig"], e["security_definer"]))
        return 1

    if zu_offen or verboten:
        # Die Meldung ist schon gedruckt - der Exit-Code muss aber
        # ebenfalls_signalisieren, dass ein Release gestoppt ist.
        return 1

    print("  OK: jede aufgerufene Funktion ist aufrufbar - und weder"
          " fuer 'anon' offen noch unerlaubt fuer Client-Rollen.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
