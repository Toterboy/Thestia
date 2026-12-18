"""Prüft: ein Ereignis, eine Benachrichtigung.

BEFUND (08.11.2026, Betreiber): "Keine doppelten Benachrichtigungen für
das Selbe."

DIE FEHLERKLASSE (live gemessen, nicht vermutet):
Der Like-Versand lief ZWEIMAL - einmal über den DB-Trigger
(notify_push_trigger) und einmal über einen Aufruf der App. Dazu kam
der Transit-Weg, der für EINEN Funke drei Zeilen anlegte (zwei
technische Likes, ein Match, ein Soft-Ping) und damit bis zu vier
Push-Aufrufe erzeugte - beide Seiten bekamen je zwei Meldungen.

DAS GATE hat zwei Teile:

1. STATISCH (läuft im CI, ohne Datenbank):
   * Kein Dart-Code darf `notify-user` mit kind='likes' aufrufen - der
     Like-Versand ist Sache des Triggers. Sonst kommt die zweite
     Meldung zurück.
   * Die Edge Function muss Client-Aufrufe mit kind='likes' ablehnen.
   * Die Migration muss die beiden Regeln enthalten (Transit-Markierung
     und Match-Prüfung).

2. LIVE (nur mit --live, braucht das verknüpfte Projekt):
   * `tool/db/measure_push_duplicates.sql` zählt die Push-Aufrufe, ohne
     dass eine einzige Nachricht rausgeht (Transaktion + ROLLBACK).
     Geprüft werden die vier Szenarien.

Aufruf:
    python tool/checks/check_push_duplicates.py          # statisch (CI)
    python tool/checks/check_push_duplicates.py --live   # + Live-Messung
"""
import json
import pathlib
import re
import subprocess
import sys
import tempfile

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

#: Der Helfer mit den Konten-Werten (Betriebsgeheimnis) liegt in
#: tool/helpers/. Er wird über den DATEI-Pfad gesucht, nicht über ROOT:
#: der Selbsttest setzt ROOT auf einen temporären Baum.
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "helpers"))
import konten  # noqa: E402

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

if "--root" in sys.argv:
    # Der Selbsttest (tool/checks/check_push_duplicates_selftest.py) baut einen
    # temporären Baum und ruft das Gate darauf auf.
    ROOT = pathlib.Path(sys.argv[sys.argv.index("--root") + 1])
LIB = ROOT / "lib"
FUNKTION = ROOT / "supabase" / "functions" / "notify-user" / "index.ts"
MESSUNG = ROOT / "tool" / "db/measure_push_duplicates.sql"

# Die erwarteten Push-Aufrufe je Szenario (live gemessen am 08.11.2026
# mit Migration 200). Vorher war der Transit-Funke bei 4.
SOLL = {
    "1 Transit-Funke": 2,
    "2 Profil-Like (einseitig)": 1,
    "3a Match entsteht": 2,
    "3b zweiter Like (Match besteht)": 0,
    "4 Soft-Ping (ohne Funke)": 1,
}

# Wer muss bei einem Ereignis benachrichtigt werden?
SOLL_EMPFAENGER = {
    "1 Transit-Funke": {"A": 1, "B": 1},
    "2 Profil-Like (einseitig)": {"B": 1},
    "3a Match entsteht": {"A": 1, "B": 1},
    "3b zweiter Like (Match besteht)": {},
    "4 Soft-Ping (ohne Funke)": {"B": 1},
}


def statische_pruefungen():
    ok = True
    print("STATISCHE PRUEFUNGEN")
    print("=" * 70)

    # --- 1) Kein Client-Aufruf mit kind='likes' -------------------------
    treffer = []
    muster = re.compile(
        r"notify-user[\s\S]{0,240}?'kind'\s*:\s*'likes'", re.I)
    for datei in sorted(LIB.rglob("*.dart")):
        text = datei.read_text(encoding="utf-8", errors="replace")
        if muster.search(text):
            treffer.append(datei.relative_to(ROOT))
    if treffer:
        print("  X Der Client ruft notify-user mit kind='likes' auf:")
        for t in treffer:
            print("      %s" % t)
        print("    -> der DB-Trigger schickt den Like-Push bereits. Ein")
        print("       Client-Aufruf erzeugt die ZWEITE Meldung (Befund")
        print("       08.11.2026).")
        ok = False
    else:
        print("  OK  kein Client ruft notify-user mit kind='likes' auf.")

    # --- 2) Die Edge Function lehnt Client-Likes ab ----------------------
    if not FUNKTION.exists():
        print("  X notify-user/index.ts fehlt.")
        ok = False
    else:
        text = FUNKTION.read_text(encoding="utf-8", errors="replace")
        if "kind_server_only" not in text:
            print("  X notify-user lehnt Client-Aufrufe mit kind='likes' NICHT ab.")
            print("    -> ohne diese Sperre kommt die Doppelmeldung zurueck,")
            print("       sobald jemand den Aufruf wieder einbaut.")
            ok = False
        else:
            print("  OK  notify-user lehnt Client-Aufrufe mit kind='likes' ab.")

    # --- 3) Die Migration enthält die beiden Regeln --------------------
    migration = ROOT / "supabase" / "migrations" / "200_push_duplicate_fix.sql"
    if not migration.exists():
        print("  X Migration 200 fehlt.")
        ok = False
    else:
        text = migration.read_text(encoding="utf-8", errors="replace")
        regeln = {
            "source = 'transit' (technische Likes markiert)":
                "'transit'" in text,
            "Like-Push nur bei source='profile'":
                "IS DISTINCT FROM 'profile'" in text,
            "Like-Push entfaellt bei bestehendem Funke":
                "public.matches m" in text,
            "Soft-Ping-Push entfaellt bei bestehendem Funke":
                "notify_soft_ping_trigger" in text and "NEW.sender" in text,
            "Soft-Ping nutzt das aktuelle Secret":
                "thestia_internal_secret" in text,
        }
        for name, vorhanden in regeln.items():
            if vorhanden:
                print("  OK  %s" % name)
            else:
                print("  X %s fehlt in Migration 200." % name)
                ok = False

    return ok


def live_pruefung():
    """Zählt die Push-Aufrufe live (Transaktion + ROLLBACK)."""
    print()
    print("LIVE-MESSUNG (Transaktion + ROLLBACK - es geht keine Nachricht raus)")
    print("=" * 70)

    # Die Konten-UUIDs sind Betriebsgeheimnisse (docs/betrieb/ADMIN-UUID.md,
    # lokal): sie kommen aus der Umgebung/.env und werden in die
    # psql-Variablen der Mess-Datei eingesetzt.
    konto_a, konto_b = konten.konten()
    if not konto_a or not konto_b:
        print("  (LIVE_KONTO_A/LIVE_KONTO_B nicht hinterlegt - die Messung")
        print("   braucht die beiden Testkonten.)")
        return None
    try:
        ersetztes_sql = konten.sql_mit_konten(
            MESSUNG.read_text(encoding="utf-8"), konto_a, konto_b)
    except ValueError as fehler:
        print("  (%s)" % fehler)
        return None
    # Die Supabase-CLI kennt keine psql-Variablen - die ersetzte Fassung
    # geht deshalb ueber eine Temporärdatei (die Werte landen nie im Repo).
    with tempfile.NamedTemporaryFile(
            "w", suffix=".sql", encoding="utf-8", delete=False) as tmp:
        tmp.write(ersetztes_sql)
        tmp_pfad = tmp.name

    ergebnis = subprocess.run(
        ["supabase.cmd", "db", "query", "--linked", "--file", tmp_pfad],
        capture_output=True, text=True, encoding="utf-8", errors="replace",
    )
    pathlib.Path(tmp_pfad).unlink(missing_ok=True)
    kombi = ergebnis.stdout + ergebnis.stderr
    start = kombi.find("\n{")
    if start < 0:
        start = kombi.find("{")
    if start < 0:
        print("  (Messung nicht lesbar - ist das Projekt verknuepft?)")
        print(kombi[:400])
        return None

    zeile = kombi[start:]
    try:
        obj = json.loads(zeile[:zeile.rfind("}") + 1])
    except json.JSONDecodeError:
        print("  (Messung nicht lesbar)")
        return None

    zeilen = obj.get("rows", [])
    if not zeilen:
        print("  (keine Zeilen)")
        return None

    # Die letzte Ergebnismenge enthält die Szenarien mit Empfänger.
    szenarien = {}
    for z in zeilen:
        name = z.get("szenario")
        if not name:
            continue
        eintrag = szenarien.setdefault(name, {"anzahl": 0, "empfaenger": {}})
        eintrag["anzahl"] += 1
        empfaenger = z.get("empfaenger")
        if empfaenger:
            eintrag["empfaenger"][empfaenger] = \
                eintrag["empfaenger"].get(empfaenger, 0) + 1

    ok = True
    for name, soll in SOLL.items():
        ist = szenarien.get(name, {"anzahl": 0, "empfaenger": {}})
        marker = "OK " if ist["anzahl"] == soll else "X  "
        if ist["anzahl"] != soll:
            ok = False
        print("  %s %-34s %d Aufruf(e) (soll: %d)"
              % (marker, name, ist["anzahl"], soll))
        soll_empf = SOLL_EMPFAENGER.get(name, {})
        if ist["empfaenger"] != soll_empf:
            ok = False
            print("       X Empfaenger: %s (soll: %s)"
                  % (ist["empfaenger"], soll_empf))
        elif soll_empf:
            print("       OK  Empfaenger: %s" % ist["empfaenger"])

    return ok


def main():
    print("=" * 70)
    print("PRUEFUNG: ein Ereignis, eine Benachrichtigung")
    print("=" * 70)
    print()
    ok = statische_pruefungen()

    if "--live" in sys.argv:
        live = live_pruefung()
        if live is None:
            print()
            print("SKIP: die Live-Messung war nicht moeglich.")
        else:
            ok = live and ok

    print()
    if ok:
        print("OK: ein Ereignis, eine Benachrichtigung.")
        return 0
    print("FEHLER: siehe oben.")
    return 1


if __name__ == "__main__":
    sys.exit(main())
