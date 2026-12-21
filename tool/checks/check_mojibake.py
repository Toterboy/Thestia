"""Findet Mojibake in Textdateien des Repos.

Mojibake entsteht, wenn eine UTF-8-Datei ohne BOM als System-Codepage
(cp1252) gelesen und wieder als UTF-8 geschrieben wird. In Windows
PowerShell 5.1 ist das der Normalfall bei

    (Get-Content -Raw) | Set-Content -Encoding UTF8

Korrekt wäre Get-Content -Raw -Encoding UTF8, oder man fasst die Datei
gar nicht über die Shell an.

Warum ein eigener Checker nötig ist
------------------------------------
Der Defekt fällt im Quelltext nicht auf. In tool/scripts/make_feature_graphic.py
stand wörtlich `E2E-verschlA-circumflex-one-quarter-sselt` in einem
Python-String - der Code lief, die Tests waren grün, nichts hat
gemeckelt. Sichtbar wurde es erst auf dem gerenderten Play-Banner, in
dem plötzlich "verschl\u00C3\u00BCsselt" stand. Eine Fehlerklasse, die nur im
Artefakt auftaucht, braucht eine Prüfung an der Quelle.

Alle gesuchten Zeichen sind als Codepoint notiert, nicht als Literal:
sonst würde genau diese Datei beim Schreiben durch dieselbe Shell
zerstört, die sie diagnostizieren soll.
"""
from __future__ import annotations

import argparse
import pathlib
import sys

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

SUFFIXES = {'.py', '.md', '.dart', '.yml', '.yaml', '.toml', '.txt', '.sql',
            '.json', '.html', '.properties', '.gradle', '.kts', '.ps1', '.cfg'}
SKIP = {'build', '.git', '.dart_tool', 'node_modules', 'releases',
        'third_party', 'notes'}

# U+00C2, U+00C3, U+00E2 sind die cp1251/cp1252-Umschrift der
# UTF-8-Startbytes C2, C3, E2. Fehlt danach ein Fortsetzungsbyte
# (0x80-0xBF), ist es ein echter Treffer; folgt eines, ist es fast
# sicher Mojibake eines Mehrbyte-Zeichens.
LEAD = {chr(0xC2), chr(0xC3), chr(0xE2)}
CONT = {chr(c) for c in range(0x80, 0xC0)}
REPL = chr(0xFFFD)
MAX_RUN = 4

# ZWEITE FEHLERKLASSE (cp850, OEM-Konsole): "├╝" statt "u-umlaut".
# Die Reparatur-Seite samt Erklärung liegt in tool/scripts/fix_mojibake.py
# (Funktion _cp850_umkehr) - hier steht die gleiche Prüfung, weil ein
# Check ohne Werkzeugabhängigkeiten laufen muss.
ZIEL_ZUSATZ = set('äöüÄÖÜßẞ'
                  '–—…„“‚‘’•·−€™°±µ§')


def _cp850_umkehr(lauf: str) -> str | None:
    """Umkehrung der cp850-Fehllesung - oder None."""
    try:
        ziel = lauf.encode('cp850').decode('utf-8')
    except (UnicodeEncodeError, UnicodeDecodeError):
        return None
    if not ziel:
        return None
    if not all((ord(c) < 128 and c not in '\r\n') or c in ZIEL_ZUSATZ
               for c in ziel):
        return None
    return ziel


def inspect(text: str) -> list[tuple[int, str]]:
    """Zeilen mit Mojibake-Spuren: (Zeilennummer, Beispielkette)."""
    hits = []
    for i, line in enumerate(text.splitlines(), 1):
        treffer = None
        j = 0
        while j < len(line) and treffer is None:
            ch = line[j]
            if ch == REPL:
                treffer = 'U+FFFD replacement character'
                break
            if ord(ch) < 128:
                j += 1
                continue
            # Ein Lauf von Nicht-ASCII-Zeichen - beide Fehlerklassen
            # liegen als geschlossene Läufe vor.
            k = j
            while k < len(line) and ord(line[k]) >= 128:
                k += 1
            lauf = line[j:k]
            # (1) cp850-Klasse: die Rundreise über cp850 muss gelingen.
            ziel = _cp850_umkehr(lauf) if len(lauf) >= 2 else None
            if ziel is not None:
                treffer = f'cp850: {lauf!r} -> {ziel!r}'
                break
            # (2) cp1252-Klasse wie bisher: Startzeichen mit
            # Fortsetzungszeichen, Rückdekodierung muss gelingen.
            for m in range(j, k):
                if line[m] not in LEAD:
                    continue
                n = m + 1
                while (n < k and line[n] in CONT and (n - m) < MAX_RUN):
                    n += 1
                run = line[m:n]
                try:
                    decoded = run.encode('cp1252').decode('utf-8')
                except (UnicodeEncodeError, UnicodeDecodeError):
                    # Ohne Fortsetzungsbyte ist es ein echter Treffer
                    # (ein nacktes Startzeichen hat hier nichts
                    # verloren); mit Fortsetzungsbyte, aber ohne
                    # gültige Rückdekodierung, ist es ein harmloses
                    # Zeichen wie "a-circumflex" in spanischem Text.
                    if len(run) == 1:
                        treffer = f'U+{ord(run[0]):04X} -> {run!r}'
                    break
                treffer = f'U+{ord(run[0]):04X} -> {decoded!r}'
                break
            j = k
        if treffer is not None:
            hits.append((i, treffer))
    return hits


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument('--skip-known', action='store_true',
                    help='Dateien auslassen, die die Fehlzeichen absichtlich '
                         'enthalten (Pruefmittel und Dokumentation)')
    args = ap.parse_args()

    # Ausschlussliste aus dem Reparaturskript beziehen, damit beide
    # Werkzeuge dieselbe Quelle truth. Zweimal getippte Ausschlusslisten
    # driften auseinander - und eine zu weite ausschliesst echte Fehler.
    known: set[str] = set()
    prefix_excluded = None
    if args.skip_known:
        import importlib.util
        spec = importlib.util.spec_from_file_location(
            'fixmoji',
            pathlib.Path(__file__).resolve().parent.parent
            / 'scripts'
            / 'fix_mojibake.py',
        )
        mod = importlib.util.module_from_spec(spec)
        try:
            spec.loader.exec_module(mod)
            known = set(mod.EXCLUDE_FILES)
            prefix_excluded = mod.excluded
        except Exception:  # noqa: BLE001
            print('WARNUNG: Ausschlussliste nicht ladbar, pruefe alle Dateien.')

    print('=' * 72)
    print('MOJIBAKE-CHECK')
    print('=' * 72)
    by_file: dict[str, list[tuple[int, str]]] = {}
    scanned = 0
    for p in sorted(ROOT.rglob('*')):
        if not p.is_file() or p.suffix.lower() not in SUFFIXES:
            continue
        if any(part in SKIP for part in p.parts):
            continue
        rel = p.relative_to(ROOT).as_posix()
        if rel in known:
            continue
        if prefix_excluded is not None and prefix_excluded(rel):
            continue
        try:
            text = p.read_text(encoding='utf-8-sig')
        except (UnicodeDecodeError, OSError):
            continue
        scanned += 1
        hits = inspect(text)
        if hits:
            by_file[rel] = hits

    print(f'\n{scanned} Textdateien geprueft.'
          + (f' ({len(known)} mit absichtlichen Fehlzeichen ausgenommen)'
             if known else ''))
    if not by_file:
        print('\nOK: keine Mojibake-Spuren.')
        return 0
    total = sum(len(v) for v in by_file.values())
    print(f'\n{total} Fundstellen in {len(by_file)} Datei(en):\n')
    for f, hits in by_file.items():
        print(f'  {f}  ({len(hits)}x)')
        for i, detail in hits[:4]:
            print(f'    Zeile {i}: {detail}')
        if len(hits) > 4:
            print(f'    ... und {len(hits) - 4} weitere')
        print()
    print('Reparatur: python tool/scripts/fix_mojibake.py')
    return 1


if __name__ == '__main__':
    sys.exit(main())
