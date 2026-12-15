"""Aktualisiert die Prüfsummen in der Testanleitung UND den
Release-Notes.

Nach einem neuen Build sind die SHA-256-Summen der APKs alt. Sie
stehen in der Testanleitung, damit der Betreiber prüfen kann, ob
die Datei auf dem Handy die richtige ist (ein gekürzter Download
lässt sich sonst schwer vom Original unterscheiden).

BEFUND (11.11.2026): Die Release-Notes hatten einen EIGENEN
Prüfsummen-Block, den dieses Skript nicht angefasst hat - er
stand nach dem Build 52 noch auf den Summen von Build 51. Die
Release-Notes werden ja auf GitHub veröffentlicht - dort standen
also falsche Summen. Deshalb werden jetzt BEIDE Dokumente
gepflegt.

Das Skript rechnet die Summen der Dateien im Release-Ordner neu und
baut den Abschnitt "Prüfsummen (SHA-256)" neu auf. Zwei Blöcke:
einen für die öffentlichen Artefakte, einen für die
Admin-Builds (nur Team-intern).

Aufruf::

    python tool/release/update_release_checksums.py
"""

import hashlib
import pathlib
import re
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



def _release_ordner() -> pathlib.Path:
    """Der Release-Ordner gehört zur Version aus pubspec.yaml.

    BEFUND (09.11.2026): Hier stand fest 'v0.10.0'. Mit dem
    Versionswechsel (0.11.0) wäre der Ordner falsch gewesen - und
    die Prüfsummen wären stillschweigend im alten Ordner gelandet.
    Der Ordner gehört jetzt zur Version, die gebaut wird.
    """
    text = (ROOT / "pubspec.yaml").read_text(encoding="utf-8")
    m = re.search(r"^version:\s*([0-9.]+)\+[0-9]+", text, re.M)
    if not m:
        return ROOT / "releases" / "v0.10.0"
    return ROOT / "releases" / ("v" + m.group(1))


RELEASE = _release_ordner()
ANLEITUNG = RELEASE / "TESTANLEITUNG.md"
# BEFUND (11.11.2026): Auch die Release-Notes tragen Prüfsummen
# (sie werden auf GitHub veröffentlicht).
NOTES = RELEASE / "RELEASE_NOTES.md"

# BEFUND (10.11.2026): Das Skript suchte exakt "## 5) Prüfsummen
# (SHA-256)" - die Testanleitung schreibt aber "## 5) Prüfsummen (SHA-256)"
# (mit Umlaut). Dadurch wurde der Abschnitt nicht gefunden und die
# Prüfsummen blieben auf dem alten Stand. Die Suche ist jetzt tolerant:
# beide Schreibweisen werden erkannt.
KOPF = "## 5) Pruefsummen (SHA-256)"
KOPF_UMLAUT = "## 5) Prüfsummen (SHA-256)"
ENDE = "## 6) Wenn etwas nicht geht"

def sha256(datei: pathlib.Path) -> str:
    h = hashlib.sha256()
    with datei.open("rb") as f:
        for stueck in iter(lambda: f.read(1024 * 1024), b""):
            h.update(stueck)
    return h.hexdigest()


def main() -> int:
    if not RELEASE.exists():
        print("  ! Der Release-Ordner fehlt: %s" % RELEASE)
        return 1

    # Die APKs und das AAB im Hauptordner.
    oeffentlich = sorted(
        p for p in RELEASE.iterdir() if p.suffix in (".apk", ".aab")
    )
    # Die Admin-Builds liegen in admin/.
    admin = []
    adminordner = RELEASE / "admin"
    if adminordner.exists():
        admin = sorted(p for p in adminordner.iterdir() if p.suffix == ".apk")

    if not oeffentlich:
        print("  ! Keine Artefakte gefunden.")
        return 1

    print("  %d oeffentliche Artefakte, %d Admin-Builds:"
          % (len(oeffentlich), len(admin)))
    zeilen_oeffentlich = []
    for datei in oeffentlich:
        summe = sha256(datei)
        print("    %-42s %6.1f MB  %s"
              % (datei.name, datei.stat().st_size / (1024 * 1024), summe[:16]))
        zeilen_oeffentlich.append("%s  %s" % (summe, datei.name))
    zeilen_admin = []
    for datei in admin:
        summe = sha256(datei)
        print("    %-42s %6.1f MB  %s (Admin)"
              % (datei.name, datei.stat().st_size / (1024 * 1024), summe[:16]))
        zeilen_admin.append("%s  %s" % (summe, datei.name))

    if not ANLEITUNG.exists():
        print("  ! Die Testanleitung fehlt: %s" % ANLEITUNG)
        return 1

    text = ANLEITUNG.read_text(encoding="utf-8")
    i = text.find(KOPF)
    if i == -1:
        i = text.find(KOPF_UMLAUT)
    j = text.find(ENDE)
    if i < 0 or j < 0 or j < i:
        print("  ! Der Abschnitt mit den Pruefsummen wurde nicht gefunden.")
        return 1

    # DER WEG: Geschrieben wird die Überschrift MIT Umlaut (die
    # Testanleitung schreibt sie so) - gesucht wird beide Schreibweisen.
    abschnitt = KOPF_UMLAUT + """

Damit die Übertragung auf die Handys geprüt werden kann (ein
gekürzter Download lässt sich sonst schwer vom Original
unterscheiden):

```
%s
```
""" % "\n".join(zeilen_oeffentlich)

    if zeilen_admin:
        abschnitt += """
Und die Admin-Builds (nur Team-intern, **nicht** verteilen):

```
%s
```
""" % "\n".join(zeilen_admin)

    abschnitt += """
Prüfen in PowerShell:

```powershell
Get-FileHash .\\Thestia-v0.10.0-play.apk -Algorithm SHA256
```

Auf dem Handy (ohne PC): die Datei mit der App "Dateiinfo" öffnen
oder mit `adb shell sha256sum <datei>`.

"""

    text = text[:i] + abschnitt + text[j:]
    ANLEITUNG.write_text(text, encoding="utf-8", newline="\n")
    print("  Die Pruefsummen in der Testanleitung sind aktualisiert.")

    _notes_aktualisieren(zeilen_oeffentlich, zeilen_admin)
    return 0


# Der Abschnitt in den Release-Notes. Er wird an beiden Schreibweisen
# erkannt (mit und ohne Umlaut).
NOTES_KOPF = "## Prüfsummen (SHA-256)"
NOTES_KOPF_ASCII = "## Pruefsummen (SHA-256)"


def _notes_aktualisieren(zeilen_oeffentlich, zeilen_admin) -> None:
    """Ersetzt die Prüfsummen-Blöcke in den Release-Notes.

    BEFUND (11.11.2026): Die Release-Notes hatten einen eigenen
    Prüfsummen-Block, der beim Build nicht mitgepflegt wurde - auf
    GitHub standen dadurch falsche Summen.
    """
    if not NOTES.exists():
        print("  (keine Release-Notes - uebersprungen)")
        return

    text = NOTES.read_text(encoding="utf-8")
    i = text.find(NOTES_KOPF)
    if i == -1:
        i = text.find(NOTES_KOPF_ASCII)
    if i == -1:
        print("  ! In den Release-Notes wurde kein Pruefsummen-Abschnitt "
              "gefunden.")
        return

    # Das Ende des Abschnitts: die nächste Überschrift der Ebene 2.
    j = text.find("\n## ", i + 1)
    if j == -1:
        j = len(text)

    abschnitt = text[i:j]

    # Die Code-Blöcke finden. Es sind (normalerweise) zwei: der erste
    # trägt die öffentlichen Artefakte, der zweite die Admin-Builds.
    #
    # BEFUND (11.11.2026): Die erste Fassung dieser Funktion hat den
    # Admin-Block in den ERSTEN Code-Block geschrieben - und dadurch
    # die öffentlichen Summen aus den Release-Notes verdrängt. Jetzt
    # werden die Blöcke anhand ihrer Position bestimmt, nicht durch
    # wiederholtes Suchen.
    zaeunf = []
    pos = 0
    while True:
        k = abschnitt.find("```", pos)
        if k == -1:
            break
        zaeunf.append(k)
        pos = k + 3

    if len(zaeunf) < 2:
        print("  ! In den Release-Notes wurde kein Code-Block gefunden.")
        return

    def _inhalt(start: int, ende: int) -> str:
        """Der Text zwischen zwei Zäunen (ohne die Zäune selbst)."""
        a = abschnitt.find("\n", start) + 1
        b = abschnitt.find("```", a)
        return abschnitt[a:b]

    bloecke = []
    for k in range(0, len(zaeunf) - 1, 2):
        bloecke.append((zaeunf[k], zaeunf[k + 1]))

    if len(bloecke) < 1:
        print("  ! Der Code-Block in den Release-Notes ist nicht zu.")
        return

    # Von hinten nach vorn ersetzen, damit die Positionen gültig
    # bleiben. Der erste Block: die öffentlichen Artefakte. Der
    # zweite (falls vorhanden): die Admin-Builds.
    ersetzungen = [(bloecke[0][0], bloecke[0][1], zeilen_oeffentlich)]
    if len(bloecke) >= 2 and zeilen_admin:
        ersetzungen.append((bloecke[1][0], bloecke[1][1], zeilen_admin))

    for start, ende, inhalt in reversed(ersetzungen):
        abschnitt = (abschnitt[:start]
                     + "```\n" + "\n".join(inhalt) + "\n"
                     + abschnitt[ende:])

    if zeilen_admin and len(bloecke) < 2:
        # BEFUND (15.12.2026): Die Release-Notes waren ÄLTER als die
        # Admin-Builds und hatten nur EINEN Code-Block - der zweite
        # wurde dann still nie geschrieben, und der Prüfsummen-Check
        # meldete "nicht genannt". Der Admin-Block kommt jetzt hinter
        # den ersten (beim nächsten Lauf ersetzen ihn die Blöcke
        # oben wieder - das ist damit idempotent).
        schliessen = bloecke[0][1] + 3
        admin_block = (
            "\n\nUnd die Admin-Builds (nur Team-intern, "
            "**nicht** verteilen):\n\n```\n"
            + "\n".join(zeilen_admin)
            + "\n```"
        )
        abschnitt = (
            abschnitt[:schliessen] + admin_block + abschnitt[schliessen:]
        )

    text = text[:i] + abschnitt + text[j:]
    NOTES.write_text(text, encoding="utf-8", newline="\n")
    print("  Die Pruefsummen in den Release-Notes sind aktualisiert.")


if __name__ == "__main__":
    sys.exit(main())
