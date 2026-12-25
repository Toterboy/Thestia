"""Die Testkonten: Werte aus der Umgebung, NIE aus dem Repository.

BEGRÜNDUNG (19.12.2026): Die UUIDs der beiden Testkonten (echte Konten
des Betreibers) waren über mehrere Dateien verteilt ins Repo gelandet -
Migration, Tests, Live-Werkzeuge. Sie identifizieren echte Konten und
gehören nicht in ein öffentliches Repository (siehe
docs/betrieb/ADMIN-UUID.md, lokal). Die Werte stehen deshalb nur in der
lokalen .env bzw. in den Umgebungsvariablen der CI:

    LIVE_KONTO_A=<uuid des ersten Testkontos>
    LIVE_KONTO_B=<uuid des zweiten Testkontos>

AUFRUF aus den Checks (so wie tool/helpers/keystore_secrets):

    sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / 'helpers'))
    import konten

    konto_a, konto_b = konten.konten()

FEHLEN DIE WERTE: Die Live-Werkzeuge überspringen sich dann sauber
(Verzicht mit Hinweis) - niemals raten und niemals einen Musterwert
gegen die Produktivdatenbank schicken.
"""

import os
import pathlib

#: Die Namen der Umgebungsvariablen mit den Konten-UUIDs.
KONTO_A_NAME = 'LIVE_KONTO_A'
KONTO_B_NAME = 'LIVE_KONTO_B'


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


def _aus_env_datei() -> dict:
    werte = {}
    # .env zuerst, dann .env.secrets (die Admin-Geheimnisse - die App
    # lädt diese Datei nie, nur Tests und Werkzeuge).
    for name in ('.env', '.env.secrets'):
        datei = _projektwurzel() / name
        if not datei.exists():
            continue
        for zeile in datei.read_text(encoding='utf-8', errors='replace').splitlines():
            if '=' in zeile and not zeile.strip().startswith('#'):
                schluessel, wert = zeile.split('=', 1)
                werte[schluessel.strip()] = wert.strip()
    return werte


def _wert(name: str) -> str:
    aus_prozess = (os.environ.get(name) or '').strip()
    if aus_prozess:
        return aus_prozess
    return (_aus_env_datei().get(name) or '').strip()


def konten() -> tuple:
    """Liefert ``(konto_a, konto_b)`` - leer, wenn nicht hinterlegt."""
    return _wert(KONTO_A_NAME), _wert(KONTO_B_NAME)


def sql_mit_konten(text: str, konto_a: str, konto_b: str) -> str:
    """Ersetzt die psql-Variablen ``:'konto_a'``/``:'konto_b'`` durch die
    echten Werte (für Werkzeuge, die kein psql-Variablen-Feature kennen,
    z. B. `supabase db query`). Die Werte sind UUIDs - sie enthalten
    keine Anführungszeichen, das Setzen in '...' ist deshalb eindeutig.
    """
    if not konto_a or not konto_b:
        raise ValueError(
            'Beide Konten werden gebraucht (%s/%s) - die Werte fehlen.'
            % (KONTO_A_NAME, KONTO_B_NAME))
    return text.replace(":'konto_a'", "'%s'" % konto_a).replace(
        ":'konto_b'", "'%s'" % konto_b)
