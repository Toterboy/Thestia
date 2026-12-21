"""Repariert die durch PowerShell-Round-Trips oder fremde Editoren
zerstörte UTF-8-Kodierung im Repo.

URSACHE
-------
In PowerShell 5.1 liest `Get-Content -Raw` eine UTF-8-Datei OHNE BOM als
System-Codepage (cp1252), nicht als UTF-8. Schreibt man das Ergebnis
mit `Set-Content -Encoding UTF8` zurück, ist jeder Umlaut doppelt
kodiert: aus "u-umlaut" (UTF-8 C3 BC) wird erst "A-circumflex" +
"one-quarter" (cp1252-Lesung) und dann wieder UTF-8 geschrieben.

Ursache (siehe im Detail unten): zwei Varianten derselben
PowerShell-Fehllesung - cp1252 ("A-circumflex"-Klasse) und cp850
(OEM-Konsole, "box drawings"-Klasse, sichtbar als "├╝" im Text).

WIRKUNG
-------
Der Defekt fällt im Quelltext nicht auf. In
tool/scripts/make_feature_graphic.py stand wörtlich `verschlA-...-sselt` in
einem Python-String - der Code lief, die Tests waren grün, nichts hat
gemeckelt. Sichtbar wurde es erst auf dem gerenderten Play-Banner.
Eine Fehlerklasse, die nur im Artefakt auftaucht, braucht eine
Prüfung an der Quelle: check_mojibake.py.

AUSSCHLÖSSE - WICHTIG
----------------------
Nicht jede Doppelkodierung ist ein Fehler. test/l10n_test.dart enthält
absichtlich die Zeichen U+00C3 und U+00C2, weil der Test damit in
app_strings.dart nach Doppelkodierungs-Resten sucht. Wird diese Datei
"repariert", zerstört man das Prüfmittel und der Test läuft ins Leere.
Ähnlich tool/checks/check_mojibake.py, das dieselben Zeichen in seiner
Dokumentation zeigt.

Deshalb ist die Ausschlussliste Teil des Werkzeugs und nicht eine
Nebenbemerkung.

Aufruf:
    python tool/scripts/fix_mojibake.py            # nur melden
    python tool/scripts/fix_mojibake.py --apply    # reparieren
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

OUT = pathlib.Path(r'C:\Users\Thoralf\AppData\Local\Temp\opencode\fix_mojibake_report.txt')

SUFFIXES = {'.py', '.md', '.dart', '.yml', '.yaml', '.toml', '.txt', '.sql',
            '.json', '.html', '.properties', '.gradle', '.kts', '.ps1', '.cfg'}
SKIP_DIRS = {'build', '.git', '.dart_tool', 'node_modules', 'releases',
             'third_party', 'ios', 'android'}

# Dateien, die die Fehlzeichen ABSICHTLICH enthalten
EXCLUDE_FILES = {
    'test/technical/l10n_test.dart',      # sucht selbst nach U+00C3 / U+00C2
    'tool/checks/check_mojibake.py',   # zeigt sie in der Doku
    'tool/scripts/fix_mojibake.py',     # dieses Skript
}

# Nicht versionierte Wegwerf-Ausgaben unter tool/ (gitignored)
EXCLUDE_PREFIXES = ('tool/notes/',)

# Beide Mengen werden ABGELEITET, nicht handgeschrieben. Grund: cp1252
# bildet die Bytes 0x80-0x9F auf typografische Sonderzeichen ab - 0x80 ist
# "Euro", 0x93/0x94 sind Gänstriche, 0x96/0x97 Gedankenstriche. Eine
# handgeschriebene Menge 0x80-0xBF erfasst damit UTF-8-Dreibytezeichen
# wie "em dash" gar nicht: sie zerfallen in "a-circumflex" + "Euro" +
# '"', und der Lauf bricht nach einem Byte ab, weil U+20AC nicht im
# Bereich liegt. Genau das ergab 8 unaufgelöste Stellen.
#
# Ausgangspunkt ist die Bytezahl, nicht das Zeichen: jedes Byte, das
# cp1252 als verwertbares Zeichen kennt, wird zu dem Zeichen, das diese
# Fehlkodierung erzeugt hat.
CONT: set[str] = set()
for _b in range(0x80, 0xC0):
    try:
        CONT.add(bytes([_b]).decode('cp1252'))
    except UnicodeDecodeError:
        pass

# Startbytes zweier- und dreier UTF-8-Sequenzen: 0xC2-0xDF bzw.
# 0xE0-0xEF. U+00C3 ('A-tilde') ist die cp1252-Lesung von 0xC3,
# U+00E2 ('a-circumflex') die von 0xE2.
LEAD: set[str] = set()
for _b in list(range(0xC2, 0xE0)) + list(range(0xE0, 0xF0)):
    try:
        LEAD.add(bytes([_b]).decode('cp1252'))
    except UnicodeDecodeError:
        pass

MAX_RUN = 4
REPLACEMENT = chr(0xFFFD)

# ZWEITE FEHLERKLASSE - cp850 (OEM-Konsole)
# -----------------------------------------
# PowerShell 5.1 schreibt Umleitungen (`>`) und manche Set-Content-Wege
# in der OEM-Codepage (cp850), nicht in UTF-8. Aus "u-umlaut"
# (UTF-8 C3 BC) wird dann "box drawings light vertical and horizontal"
# + "box drawings double down and left" - sichtbar als "├╝" im Text.
# Dieselbe Ursache wie oben, andere Codepage: die Bytes werden als
# cp850 gelesen statt als cp1252. Die Umkehrung ist deshalb
# `zeichenkette.encode('cp850').decode('utf-8')`.
#
# ERKENNUNG: ein Lauf von Nicht-ASCII-Zeichen, dessen cp850-Bytes
# wieder gültiges UTF-8 ergeben. Echte Umlaute ("äöü") ergeben als
# cp850-Bytes Einzelbyte-Werte oberhalb 0x7F und sind KEIN gültiges
# UTF-8 - die Rundreise schlägt fehl, nichts wird angefasst.
#
# ZIELFILTER: eine Rundreise kann auch bei zufälligem Text gelingen
# (Beispiel: "Ã¼" aus der cp1252-Klasse würde als cp850-Bytes zu
# U+01AC). Deshalb wird nur repariert, wenn das Ergebnis aus ASCII
# plus deutschen/typografischen Zeichen besteht - die einzigen
# Zeichen, die in diesem Projekt erlaubt sind.
ZIEL_ZUSATZ = set('äöüÄÖÜßẞ'
                  '–—…„“‚‘’•·−€™°±µ§')

# Nur für die Meldung: was eine Rundreise ergeben muss, um als
# Reparatur zu gelten (siehe ZIEL_ZUSATZ).
def _ziel_erlaubt(ziel: str) -> bool:
    return all((ord(c) < 128 and c not in '\r\n') or c in ZIEL_ZUSATZ
               for c in ziel)


# Nackte Startzeichen, die es im Deutschen/Englischen nicht gibt -
# ein einzelnes Vorkommen ist bereits eine Spur (siehe check_mojibake).
VERDACHT = {chr(0xC2), chr(0xC3), chr(0xE2)}


def _cp850_umkehr(lauf: str) -> str | None:
    """Umkehrung der cp850-Fehllesung - oder None."""
    try:
        ziel = lauf.encode('cp850').decode('utf-8')
    except (UnicodeEncodeError, UnicodeDecodeError):
        return None
    if not ziel or not _ziel_erlaubt(ziel):
        return None
    return ziel


def excluded(rel: str) -> bool:
    if rel in EXCLUDE_FILES:
        return True
    return any(rel.startswith(p) for p in EXCLUDE_PREFIXES)


def repair_line(line: str) -> tuple[str, int, int]:
    out: list[str] = []
    fixed = 0
    unresolved = 0
    i = 0
    while i < len(line):
        if ord(line[i]) < 128:
            out.append(line[i])
            i += 1
            continue
        # Ein Lauf von Nicht-ASCII-Zeichen - hier liegen beide
        # Fehlerklassen (cp1252 wie cp850) geschlossen vor.
        j = i
        while j < len(line) and ord(line[j]) >= 128:
            j += 1
        lauf = line[i:j]
        k = 0
        while k < len(lauf):
            # (1) cp850-Klasse: längstes Fenster zuerst, damit
            # Mehrzeichen-Folgen ("Äß" = vier Zeichen) zusammen
            # repariert werden und nicht in zwei Schnipsel zerfallen.
            ersatz = None
            for ln in range(min(MAX_RUN, len(lauf) - k), 1, -1):
                ziel = _cp850_umkehr(lauf[k:k + ln])
                if ziel is not None:
                    ersatz = (ziel, ln)
                    break
            if ersatz is not None:
                out.append(ersatz[0])
                fixed += ersatz[1]
                k += ersatz[1]
                continue
            # (2) cp1252-Klasse wie bisher: Startzeichen plus
            # Fortsetzungszeichen als ein Lauf.
            if lauf[k] in LEAD:
                m = k + 1
                while (m < len(lauf) and lauf[m] in CONT
                       and (m - k) < MAX_RUN):
                    m += 1
                run = lauf[k:m]
                try:
                    out.append(run.encode('cp1252').decode('utf-8'))
                    fixed += len(run)
                except (UnicodeEncodeError, UnicodeDecodeError):
                    out.append(run)
                    # ZÄHLUNG NUR BEI ECHTER SPUR: ein nacktes "ä",
                    # "Ü" oder "ß" ist ein normales Zeichen und kein
                    # unaufgelöster Defekt - sonst steht am Ende eine
                    # Zahl, die jedes deutsche Wort mit Umlaut zählt.
                    if len(run) > 1 or run[0] in VERDACHT:
                        unresolved += 1
                assert m > k, 'Fortschrittsgarantie verletzt'
                k = m
            else:
                out.append(lauf[k])
                k += 1
        i = j
    return ''.join(out), fixed, unresolved


def walk_files():
    """Alle relevanten Dateien, mit Pruning beim Wandern.

    pathlib.Path.rglob('*') durchsucht auch build/, .git/, android/ und
    ios/ und filtert erst DANACH nach Namen. Das sind zehntausende
    Dateien, der Lauf hängt. Deshalb os.walk mit Entfernen der
    Verzeichnisse aus dem Suchbaum - das bricht sie gar nicht erst auf.
    """
    import os
    for dirpath, dirnames, filenames in os.walk(ROOT):
        dirnames[:] = [d for d in dirnames
                       if d not in SKIP_DIRS and not d.endswith('.git')]
        for name in filenames:
            p = pathlib.Path(dirpath) / name
            if p.suffix.lower() in SUFFIXES:
                yield p


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument('--apply', action='store_true',
                    help='schreiben statt nur melden')
    args = ap.parse_args()

    lines_out: list[str] = []
    total_files = 0
    total_fixed = 0
    total_unresolved = 0

    for p in sorted(walk_files()):
        rel = p.relative_to(ROOT).as_posix()
        if excluded(rel):
            continue
        try:
            raw = p.read_bytes()
            text = raw.decode('utf-8-sig')
        except (UnicodeDecodeError, OSError):
            continue
        src_lines = text.splitlines(keepends=True)
        new_lines: list[str] = []
        file_fixed = 0
        file_unresolved = 0
        for line in src_lines:
            body = line.rstrip('\n')
            tail = line[len(body):]
            fixed_body, n, u = repair_line(body)
            new_lines.append(fixed_body + tail)
            file_fixed += n
            file_unresolved += u
        if file_fixed:
            total_files += 1
            total_fixed += file_fixed
            total_unresolved += file_unresolved
            lines_out.append(f'{rel}: {file_fixed} Zeichen repariert'
                             + (f', {file_unresolved} unaufgeloest'
                                if file_unresolved else ''))
            if args.apply:
                # UTF-8 ohne BOM: der BOM kam aus demselben
                # PowerShell-Round-Trip und stört andere Werkzeuge.
                p.write_text(''.join(new_lines), encoding='utf-8', newline='\n')

    lines_out.insert(0, f'{"REPARIERT" if args.apply else "GEMELDET"}: '
                        f'{total_files} Datei(en), {total_fixed} Zeichen, '
                        f'{total_unresolved} unaufgeloest')
    lines_out.append('')
    lines_out.append('Ausgeschlossen (enthalten die Fehlzeichen absichtlich):')
    for f in sorted(EXCLUDE_FILES):
        lines_out.append(f'  {f}')
    lines_out.append('  tool/*.txt (gitignorierte Wegwerf-Ausgaben)')

    OUT.write_text('\n'.join(lines_out) + '\n', encoding='utf-8')
    print('report written')
    print(f'  {total_files} Datei(en), {total_fixed} Zeichen'
          + (' - geschrieben' if args.apply else ' - nur gemeldet'))
    return 1 if total_unresolved else 0


if __name__ == '__main__':
    sys.exit(main())
