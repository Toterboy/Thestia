#!/usr/bin/env python3
"""Wendet das gemeinsame Web-Design auf alle Seiten in passkey-assets/ an.

NUTZERWUNSCH (27.10.2026): "Die Websites sollen einen Dark und Light Mode
als kleinen Button zum Umschalten besitzen" und "Alle Websites sollen ein
Abgerundetes Design bei Elementen wie Tabellen haben, um zum Design der
App zu passen."

Warum ein Skript und nicht vier Kopien: die vier Seiten teilen sich
dieselben Regeln. Von Hand gepflegt driftet die eine Seite irgendwann ab
- und die Seite mit dem Drift fällt genau dann auf, wenn niemand
hinsieht.

Das Skript ist WIEDERHOLBAR: apply_theme() erkennt an einem Marker, ob
eine Seite schon bearbeitet wurde, und tut sie sonst nur einmal an.

    python tool/web/apply_web_theme.py

Geänderte Seiten: kinderschutz.html, konto-loeschen.html, impressum.html,
dating-sicherheit.html.
Die Datenschutzerklärung wird NICHT hier bearbeitet - sie entsteht aus
docs/recht/DATENSCHUTZ.md über tool/web/make_privacy_policy.py, das dieselben
Regeln aus tool/helpers/web_theme.py zieht.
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

from web_theme import (apply_theme, beschreibung,  # noqa: E402
                       strip_theme)

ASSETS = ROOT / 'passkey-assets'

# index.html ist die Captcha-Seite der App. Sie wird NICHT umgestaltet:
# sie muss zum App-Hintergrund passen, sonst blitzt beim Aufruf ein
# heller Fleck auf.
SEITEN = [
    'kinderschutz.html',
    'eltern.html',
    'eltern-einstellungen.html',
    'daten-loeschen.html',
    'konto-loeschen.html',
    'impressum.html',
    'dating-sicherheit.html',
    'nutzungsbedingungen.html',
]

# datenschutz.html und en/datenschutz.html werden GENERIERT
# (tool/web/make_privacy_policy.py) und bringen das Design schon mit -
# inklusive des Sprachknopfes, den der Generator selbst setzt. Sie
# dürfen hier NICHT laufen: strip_theme() würde die Kopfzeile
# entfernen und apply_theme() eine ohne Sprachknopf einsetzen.

# Die englischen Fassungen liegen unter en/ und tragen dieselben
# Dateinamen. "en/eltern-einstellungen.html" gehört zu
# "eltern-einstellungen.html" - die Adresse "/en/eltern/einstellungen"
# entsteht aus der Rewrite-Regel (BEFUND 23.11.2026: die Datei liegt
# FLACH, weil ein Ordner "en/eltern/" auf dem Server am Schrägstrich
# dreht).
EN_SEITEN = [
    'en/impressum.html',
    'en/kinderschutz.html',
    'en/dating-sicherheit.html',
    'en/konto-loeschen.html',
    'en/daten-loeschen.html',
    'en/eltern.html',
    'en/eltern-einstellungen.html',
    'en/nutzungsbedingungen.html',
]

# Seite -> (deutsche Adresse, englische Adresse).
#
# Die Adressen ohne ".html" entstehen über die Rewrite-Regeln in
# _redirects. Sie stehen hier, damit der Sprachknopf nicht raten muss
# und weil beide Werkzeuge (Theme und _redirects) dieselbe Liste
# brauchen.
SEITEN_URL = {
    'index.html': ('/', '/en/'),
    'impressum.html': ('/impressum', '/en/impressum'),
    'kinderschutz.html': ('/kinderschutz', '/en/kinderschutz'),
    'dating-sicherheit.html': ('/dating-sicherheit', '/en/dating-sicherheit'),
    'konto-loeschen.html': ('/konto-loeschen', '/en/konto-loeschen'),
    'daten-loeschen.html': ('/daten-loeschen', '/en/daten-loeschen'),
    'datenschutz.html': ('/datenschutz', '/en/datenschutz'),
    'eltern.html': ('/eltern', '/en/eltern'),
    'eltern-einstellungen.html': (
        '/eltern/einstellungen', '/en/eltern/einstellungen'),
    'nutzungsbedingungen.html': (
        '/nutzungsbedingungen', '/en/nutzungsbedingungen'),
}


def sprachziel(rel: str) -> tuple[str, str]:
    """(Adresse der anderen Fassung, Kürzel des Ziels) für eine Seite.

    [rel] ist der Pfad relativ zu passkey-assets/ - z. B.
    'impressum.html' oder 'en/impressum.html'.

    Für die englischen Seiten ist der Name die Datei OHNE den Ordner
    'en/' (z. B. 'en/eltern-einstellungen.html' -> 'eltern-einstellungen
    .html'); die Adresse "/en/eltern/einstellungen" kommt aus der
    Rewrite-Regel.
    """
    if rel.startswith('en/'):
        rest = rel[3:]
        eintrag = SEITEN_URL.get(rest)
        if not eintrag:
            return '', ''
        return eintrag[0], 'DE'

    eintrag = SEITEN_URL.get(rel)
    if not eintrag:
        return '', ''
    return eintrag[1], 'EN'

# index.html: die Captcha-Seite. Sie hat ZWEI Ansichten (Sicherheitscheck
# für auth.thestia.de, Landing-Seite für die Wurzel-Domain) und bringt
# ihre eigene Kopfzeile mit. Deshalb bekommt sie nur das gemeinsame CSS,
# keine Kopfzeile und keine Inhalts-Hülle - die würde den
# Sicherheitscheck in eine Karte packen.
NUR_CSS = ['index.html', 'bestaetigt.html', 'en/index.html',
           'en/bestaetigt.html']

# Die Pflichtseiten (Rechtstexte): sie müssen skriptfreie, statische
# Dateien bleiben - "Kein Skript (Projektregel)" in check_web_payload
# und zwei Testdateien wachen darüber. Für sie gibt es deshalb keinen
# Modus-Merker: dort folgt die Seite beim Sprachwechsel dem System.
PFLICHTSEITEN = [
    'impressum.html', 'kinderschutz.html', 'konto-loeschen.html',
    'en/impressum.html', 'en/kinderschutz.html', 'en/konto-loeschen.html',
]


def main() -> int:
    # --force: Das Theme wird VORHER entfernt und neu eingespielt.
    #
    # Warum das nötig ist (31.10.2026): Das Design bekam eine neue
    # Regel - die Seite folgt jetzt der Systemeinstellung (Dark Mode)
    # und der Schalter dreht nur um. Wer das Design nachändert,
    # schreibt die Änderung in web_theme.py und spielt sie mit
    # --force auf alle Seiten ein.
    #
    # apply_theme() entfernt ein vorhandenes Theme zwar ohnehin zuerst -
    # der Schritt ist aber unsichtbar, wenn jemand die Seite
    # zwischendurch von Hand angefasst hat (zusätzliches
    # Inline-CSS, eine eigene Kopfzeile). --force räumt restlos auf:
    # jede Ausführung ergibt dieselbe Seite.
    force = '--force' in sys.argv[1:]
    geaendert = 0
    for name in SEITEN + EN_SEITEN:
        pfad = ASSETS / name
        if not pfad.exists():
            print(f'  {name}: fehlt - uebersprungen')
            continue
        vorher = pfad.read_text(encoding='utf-8')
        quelle = strip_theme(vorher) if force else vorher
        ziel, sprache = sprachziel(name)
        # Die Suchmaschinen-Beschreibung kommt aus der gemeinsamen
        # Tabelle in web_theme.py. Die transienten Seiten (Token-URL)
        # stehen auf noindex - für sie gibt es keine.
        text = beschreibung(name, 'en' if name.startswith('en/') else 'de')
        nachher = apply_theme(
            quelle,
            sprach_ziel=ziel,
            sprache=sprache,
            beschreibung=text,
            # Die Pflichtseiten (Rechtstexte) bleiben skriptfreie,
            # statische Dateien (Projektregel) - für sie kein Merker.
            modus_merker=name not in PFLICHTSEITEN,
        )
        if nachher == vorher:
            print(f'  {name}: bereits bearbeitet - unveraendert')
            continue
        pfad.write_text(nachher, encoding='utf-8', newline='\n')
        print(f'  {name}: Design angewendet')
        geaendert += 1
    for name in NUR_CSS:
        pfad = ASSETS / name
        if not pfad.exists():
            print(f'  {name}: fehlt - uebersprungen')
            continue
        vorher = pfad.read_text(encoding='utf-8')
        quelle = strip_theme(vorher, remove_chrome=False) if force else vorher
        nachher = apply_theme(quelle, insert_chrome=False,
                              beschreibung=beschreibung(
                                  name,
                                  'en' if name.startswith('en/') else 'de'))
        if nachher == vorher:
            print(f'  {name}: bereits bearbeitet - unveraendert')
            continue
        pfad.write_text(nachher, encoding='utf-8', newline='\n')
        print(f'  {name}: Design angewendet (nur CSS)')
        geaendert += 1

    print()
    print(f'{geaendert} Seite(n) angepasst.')
    return 0

if __name__ == '__main__':
    sys.exit(main())
