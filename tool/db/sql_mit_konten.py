#!/usr/bin/env python3
"""Führt eine SQL-Datei aus tool/db/ mit den echten Konten aus.

WOFÜR: Die SQL-Werkzeuge (cleanup_transit_testdata.sql,
measure_push_duplicates.sql) arbeiten mit psql-Variablen
(`:'konto_a'`/`:'konto_b'`), weil die Konten-UUIDs Betriebsgeheimnisse
sind und nicht ins Repository gehören (siehe docs/betrieb/ADMIN-UUID.md,
lokal). Wer psql hat, übergibt sie per `-v`. Dieses Werkzeug ersetzt sie
für alle anderen: es liest die Werte aus der Umgebung bzw. der .env
(LIVE_KONTO_A/LIVE_KONTO_B) und ruft die Supabase-CLI auf.

AUFRUF::

    python tool/db/sql_mit_konten.py tool/db/cleanup_transit_testdata.sql

FEHLEN DIE KONTO-WERTE: Es wird sauber abgebrochen (Hinweis, kein
Fehler) - niemals raten und niemals einen Musterwert gegen die
Produktivdatenbank schicken.
"""

import pathlib
import subprocess
import sys
import tempfile

sys.stdout.reconfigure(encoding='utf-8', errors='replace')

#: Der Helfer mit den Konten-Werten liegt in tool/helpers/.
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / 'helpers'))
import konten  # noqa: E402


def main() -> int:
    if len(sys.argv) != 2:
        print('Aufruf: python tool/db/sql_mit_konten.py <sql-datei>')
        print('        (die Konten kommen aus LIVE_KONTO_A/LIVE_KONTO_B)')
        return 2

    ziel = pathlib.Path(sys.argv[1])
    if not ziel.exists():
        print('FEHLER: %s gibt es nicht.' % ziel)
        return 2

    konto_a, konto_b = konten.konten()
    if not konto_a or not konto_b:
        print('SKIP: LIVE_KONTO_A/LIVE_KONTO_B sind nicht hinterlegt.')
        print('      Ohne Konten-Werte laesst sich die Datei nicht ausfuehren.')
        return 0

    text = ziel.read_text(encoding='utf-8')
    try:
        text = konten.sql_mit_konten(text, konto_a, konto_b)
    except ValueError as fehler:
        print('FEHLER: %s' % fehler)
        return 2

    # Die Supabase-CLI kennt keine psql-Variablen - die ersetzte Fassung
    # geht deshalb über eine Temporärdatei (die Werte landen nie im Repo).
    with tempfile.NamedTemporaryFile(
            'w', suffix='.sql', encoding='utf-8', delete=False) as tmp:
        tmp.write(text)
        tmp_pfad = tmp.name

    cli = 'supabase.cmd' if sys.platform == 'win32' else 'supabase'
    erg = subprocess.run(
        [cli, 'db', 'query', '--linked', '--file', tmp_pfad],
        capture_output=True, text=True, encoding='utf-8', errors='replace')
    pathlib.Path(tmp_pfad).unlink(missing_ok=True)
    print(erg.stdout)
    if erg.stderr:
        print(erg.stderr)
    return erg.returncode


if __name__ == '__main__':
    sys.exit(main())
