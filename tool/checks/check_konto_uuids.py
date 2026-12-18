#!/usr/bin/env python3
"""Keine echten Konto-UUIDs im Repository.

BEGRÜNDUNG (19.12.2026): Die UUIDs der beiden Testkonten (echte Konten
des Betreibers) hatten sich über mehrere Dateien verteilt ins Repo
geschlichen - eine Migration, Tests, Live-Werkzeuge, SQL-Werkzeuge.
Sie identifizieren echte Konten und gehören nicht in ein öffentliches
Repository (Grundregel siehe docs/betrieb/ADMIN-UUID.md, lokal).

DIE REGEL: In den Ordnern, in denen Konten-IDs vorkommen könnten -
`supabase/`, `tool/`, `test/support/`, `test/chat/` - darf keine UUID
stehen, die nicht auf der Ausnahmeliste steht. Die Ausnahmen sind
offensichtliche Musterwerte (Test-Fixtures wie '00000000-...'), die als
Platzhalter in SQL- und Prüfcode stehen.

WARUM NICHT ALLE ORDNER: In `test/` liegen viele Muster-UUIDs als ganz
gewöhnliche Test-Fixtures (Profile, Einstellungen). Die echten Konten-
Werte tauchen nur in den oben genannten Ordnern auf - dort schlägt das
Gate an, hier wäre es Dauerfehlalarm. Wird eine echte UUID woanders
benötigt, gehört der Ort in diese Liste - mit Begründung.

AUFRUF::

    python tool/checks/check_konto_uuids.py               # prüft das Repo
    python tool/checks/check_konto_uuids.py --selbsttest   # prüft den Prüfer
    python tool/checks/check_konto_uuids.py --root <baum>  # prüft einen Baum

Der Selbsttest ist der Beweis, dass der Prüfer echte Fehler findet und
keine Fehlalarme macht (die Musterwerte dafür werden zusammengesetzt,
damit kein "schlechtes" Beispiel als Literal im Repo liegt).
"""

import pathlib
import re
import subprocess
import sys
import tempfile

sys.stdout.reconfigure(encoding='utf-8', errors='replace')

#: Die Wurzel des Projekts - der Ordner mit der pubspec.yaml.
#:
#: DER GRUND: Die Skripte liegen in Unterordnern von tool/. Statt
#: feste Ebenen zu zählen, wird die Wurzel gesucht - so brechen die
#: Pfade nicht, wenn sich die Tiefe ändert.
def _projektwurzel() -> pathlib.Path:
    for kandidat in pathlib.Path(__file__).resolve().parents:
        if (kandidat / 'pubspec.yaml').exists():
            return kandidat
    # DER NOTFALL: der Ordner mit den Migrationen - den hat auch das
    # kleine Test-Repo der Selbsttests (dort gibt es keine pubspec).
    for kandidat in pathlib.Path(__file__).resolve().parents:
        if (kandidat / 'supabase' / 'migrations').is_dir():
            return kandidat
    return pathlib.Path(__file__).resolve().parent.parent


ROOT = _projektwurzel()

#: Wo könnten echte Konten-IDs landen? (Siehe die Begründung oben.)
BEREICHE = ('supabase', 'tool', 'test/support', 'test/chat')

#: Erlaubte UUIDs: offensichtliche Musterwerte aus Test-Fixtures und
#: Platzhaltern. Jede UUID, die hier NICHT steht, wird gemeldet.
ERLAUBT = {
    # Platzhalter in SQL und Prüfcode:
    '00000000-0000-0000-0000-000000000000',
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-0000000000ff',
    '11111111-2222-3333-4444-555555555555',
    '33333333-4444-5555-6666-777777777777',
    '44444444-5555-6666-7777-888888888888',
    '66666666-7777-8888-9999-aaaaaaaaaaaa',
    # Test-Fixtures in test/chat/ (Peer-IDs, PreKeys, Signatur-Tests):
    '11111111-1111-4111-8111-111111111111',
    '123e4567-e89b-42d3-a456-426614174000',
    'a1b2c3d4-e5f6-7890-abcd-ef1234567890',
    'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
    'aaaaaaa1-0000-0000-0000-000000000001',
    'bbbbbbb2-0000-0000-0000-000000000002',
}

MUSTER = re.compile(
    r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
    r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}')


def _dateien(root: pathlib.Path) -> list:
    """Die zu prüfenden Dateien: getrackt, wenn es ein Git-Baum ist."""
    try:
        erg = subprocess.run(['git', 'ls-files'],
                             capture_output=True, text=True, encoding='utf-8',
                             cwd=str(root), check=True)
        pfade = [root / z for z in erg.stdout.splitlines() if z.strip()]
        return [p for p in pfade if p.exists()]
    except (subprocess.CalledProcessError, OSError):
        # Kein Git-Baum (Selbsttest mit Temporärbaum): alles nehmen.
        return [p for p in root.rglob('*') if p.is_file()]


def _im_bereich(pfad: pathlib.Path, root: pathlib.Path) -> bool:
    rel = pfad.relative_to(root).as_posix()
    return any(rel.startswith(b + '/') for b in BEREICHE)


def pruefen(root: pathlib.Path) -> bool:
    """Meldet jede UUID in den Bereichen, die nicht auf der Liste steht."""
    funde = []
    for pfad in _dateien(root):
        if not _im_bereich(pfad, root):
            continue
        roh = pfad.read_bytes()
        if b'\x00' in roh[:2048]:
            continue  # Binärdatei
        text = roh.decode('utf-8', errors='replace')
        for treffer in MUSTER.finditer(text):
            wert = treffer.group(0).lower()
            if wert in ERLAUBT:
                continue
            zeile = text[:treffer.start()].count('\n') + 1
            funde.append((pfad.relative_to(root).as_posix(), zeile, wert))

    if not funde:
        print('OK: keine Konto-UUIDs im Repository (Bereiche: %s).'
              % ', '.join(BEREICHE))
        return True

    print('X Echte UUID(s) in Dateien, die ins Repository gelangen:')
    for rel, zeile, wert in funde:
        print('    %s:%d  %s' % (rel, zeile, wert))
    print('  -> Konten-UUIDs sind Betriebsgeheimnis und stehen nur in')
    print('     der .env (LIVE_KONTO_A/LIVE_KONTO_B) bzw. in den')
    print('     Umgebungsvariablen der CI.')
    print('     Fuer neue Musterwerte: ERLAUBT in diesem Pruefer ergaenzen.')
    return False


def _schlechter_wert() -> str:
    """Ein Beispielwert, der wie eine echte UUID aussieht - aber nie als
    Literal ins Repo gelangt (er wird hier zusammengesetzt)."""
    return '87654321-4321-4321-4321-' + 'abcdefabcdef'


def selbsttest() -> bool:
    """Der Prüfer muss Fehler finden UND Musterwerte durchlassen."""
    print('SELBSTTEST: check_konto_uuids.py')
    print('=' * 70)
    ok = True

    with tempfile.TemporaryDirectory() as tmp:
        root = pathlib.Path(tmp)

        # 1) Musterwert in einem Bereich: darf NICHT melden.
        (root / 'supabase').mkdir()
        datei = root / 'supabase' / 'fixture.sql'
        datei.write_text(
            "SELECT '00000000-0000-0000-0000-000000000000';\n",
            encoding='utf-8')
        if pruefen(root):
            print('  OK  Musterwerte laufen durch.')
        else:
            print('  X Musterwerte wurden faelschlich gemeldet.')
            ok = False

        # 2) Schlechter Wert in einem Bereich: MUSS melden.
        datei.write_text(
            "SELECT '%s';\n" % _schlechter_wert(), encoding='utf-8')
        if not pruefen(root):
            print('  OK  ein fremder Wert wird gefunden.')
        else:
            print('  X ein fremder Wert wurde NICHT gefunden.')
            ok = False

        # 3) Schlechter Wert AUSSERHALB der Bereiche: darf nicht melden
        #    (bewusster Geltungsbereich, siehe Dokumentation).
        datei.write_text('', encoding='utf-8')
        (root / 'test' / 'profile').mkdir(parents=True)
        (root / 'test' / 'profile' / 'fixture_test.dart').write_text(
            "const k = '%s';\n" % _schlechter_wert(), encoding='utf-8')
        if pruefen(root):
            print('  OK  ausserhalb der Bereiche wird nicht gemeldet.')
        else:
            print('  X ausserhalb der Bereiche wurde faelschlich gemeldet.')
            ok = False

    print('=' * 70)
    print('SELBSTTEST: %s' % ('OK' if ok else 'FEHLER'))
    return ok


def main() -> int:
    args = sys.argv[1:]
    if '--selbsttest' in args or '--selftest' in args:
        return 0 if selbsttest() else 1
    root = ROOT
    if '--root' in args:
        root = pathlib.Path(args[args.index('--root') + 1])
    print('=' * 70)
    print('PRUEFUNG: keine Konto-UUIDs im Repository')
    print('=' * 70)
    return 0 if pruefen(root) else 1


if __name__ == '__main__':
    sys.exit(main())
