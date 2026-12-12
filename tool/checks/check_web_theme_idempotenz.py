"""
tool/checks/check_web_theme_idempotenz.py
==================================
Prüft, dass die Web-Werkzeuge WIEDERHOLBAR sind: ein zweiter
Durchlauf darf an den Seiten NICHTS ändern.

ANLASS (01.11.2026): Der Betreiber musste den ganzen Ordner
passkey-assets/ bei JEDER Änderung neu hochladen. Ursache war nicht
der Netlify-Upload, sondern die Werkzeuge: apply_theme() war nicht
idempotent.

Zwei Stellen sammelten Zeilen an:

  1) Der CSS-Block. THEME_CSS beginnt mit einem Umbruch und einer
     Einrückung, und der Marker sitzt erst an Position 5 des
     CSS-Blocks. strip_theme() entfernte ab dem Marker - der Rest
     blieb stehen und kam bei jedem Lauf dazu.

  2) Die Kopfzeile. apply_theme() setzte einen Umbruch zwischen
     <body> und der Kopfzeile; strip_theme() entfernte die Kopfzeile,
     aber nicht diesen Umbruch.

Das Ergebnis: die Seite war nach jedem Durchlauf eine Zeile länger.
Weil die Datei sich damit änderte, meldete
check_privacy_deployment.py eine Abweichung - und der Betreiber
musste alles neu hochladen, obwohl sich an den Seiten nichts
geändert hatte.

Dieser Selbsttest macht genau das messbar, was vorher nur
auffällig war: Er prüft, dass ein zweiter Durchlauf die Dateien
byte-identisch lässt.

Aufruf:
    python tool/checks/check_web_theme_idempotenz.py

Exit 0 = alle Seiten sind wiederholbar.
"""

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

sys.path.insert(0, str(ROOT / 'tool' / 'helpers'))
# Das Werkzeug apply_web_theme.py liegt in tool/web//.
sys.path.insert(0, str(ROOT / 'tool' / 'web'))

from web_theme import apply_theme, strip_theme  # noqa: E402

# Die SeitENlisten und die Sprachlogik kommen aus apply_web_theme.py -
# sonst prüft dieser Selbsttest etwas anderes als das echte Werkzeug.
# Das war die Ursache für einen Fehlalarm: apply_theme() ohne den
# Sprachknopf entfernt ihn, und die Seite war damit "verändert".
from apply_web_theme import (  # noqa: E402
    EN_SEITEN,
    NUR_CSS,
    PFLICHTSEITEN,
    SEITEN,
    sprachziel,
)

ASSETS = ROOT / 'passkey-assets'

FEHLER = []


def pruefe_seite(name: str, nur_css: bool) -> None:
    pfad = ASSETS / name
    if not pfad.exists():
        FEHLER.append(f'{name}: fehlt')
        return

    vorher = pfad.read_text(encoding='utf-8')
    ziel, sprache = sprachziel(name)

    # 1) Ohne --force: der Normalfall. apply_theme() entfernt ein
    #    vorhandenes Theme und spielt es neu ein.
    nachher = apply_theme(vorher,
                          insert_chrome=not nur_css,
                          sprach_ziel=ziel,
                          sprache=sprache,
                          modus_merker=name not in PFLICHTSEITEN)
    if nachher != vorher:
        FEHLER.append(
            f'{name}: ein Durchlauf aendert die Datei '
            f'({len(vorher)} -> {len(nachher)} Zeichen)')

    # 2) Mit --force: der Weg, den apply_web_theme.py nimmt. Erst
    #    strip_theme(), dann apply_theme() - das Ergebnis muss
    #    dasselbe sein.
    quelle = strip_theme(vorher, remove_chrome=not nur_css)
    erzwungen = apply_theme(quelle,
                            insert_chrome=not nur_css,
                            sprach_ziel=ziel,
                            sprache=sprache,
                            modus_merker=name not in PFLICHTSEITEN)
    if erzwungen != nachher:
        FEHLER.append(f'{name}: --force ergibt ein anderes Ergebnis '
                      f'als der Normalfall')


def main() -> int:
    print('=' * 70)
    print('SELBSTTEST: Web-Werkzeuge muessen wiederholbar sein')
    print('=' * 70)

    for name in SEITEN + EN_SEITEN:
        pruefe_seite(name, nur_css=False)
    for name in NUR_CSS:
        pruefe_seite(name, nur_css=True)

    # Zugriff auf die Beispieldatei: die Werkzeuge an sich müssen
    # auch auf einer frischen Seite stabil sein.
    beispiel = (
        '<!DOCTYPE html>\n<html>\n<head>\n<style>\nbody { margin: 0; }\n'
        '</style>\n</head>\n<body>\n\n<h1>Test</h1>\n\n</body>\n</html>\n')
    einmal = apply_theme(beispiel)
    zweimal = apply_theme(einmal)
    if einmal != zweimal:
        FEHLER.append('Beispielseite: zweiter Durchlauf aendert sie')
    else:
        print('  OK    Beispielseite ist wiederholbar')

    if FEHLER:
        print()
        print('FEHLER:')
        for f in FEHLER:
            print('  X', f)
        print()
        print('Ein nicht wiederholbares Werkzeug zwingt zum Neuladen des')
        print('GANZEN Publish-Ordners - bei jeder kleinen Aenderung.')
        return 1

    print()
    print('OK  alle Seiten sind wiederholbar - ein zweiter Durchlauf')
    print('    aendert nichts. Es muss also nur hochgeladen werden, was')
    print('    sich wirklich geaendert hat.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
