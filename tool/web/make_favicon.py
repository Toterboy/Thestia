"""Erzeugt die Bilder der Website (Favicons und Logo) und der Web-App.

QUELLE ist immer `assets/images/thestia_icon_base.png` - das
Komplett-Logo (identisch mit `website/logo.png`). Farben und Inhalt
dürfen von keiner abgeleiteten Datei abweichen; gesichert wird das
durch `python tool/checks/check_logo_konsistenz.py`.

WARUM (06.11.2026, Betreiber): In der Google-Suche erschien neben
"Thestia" ein allgemeiner Globus-Knopf statt des Logos - die Seite hat
kein Favicon. Das ist, was die Suche als "Bild" anzeigt.

BEFUND (09.11.2026, Betreiber): "das Logo ist nur ein Herz und nicht das
ThestiaIcon Logo. Das Runde sollte dabei auch die Farben von dem
Abgerundeten haben (Hier muss das Bild Rund sein)."

DAS WAR ZWEI FEHLER IN EINER:

  1) `favicon.svg` war die MARKE (nur ein Herz). Und weil das SVG im
     HTML als Icon deklariert war, zeigte der Browser-Tab genau das:
     ein Herz. Der Browser nimmt das LETZTE passende Icon - das SVG
     gewinnt also gegen die PNG.

  2) Das Legacy-Launcher-Icon (rund) war blass. Zwei Ursachen: Der
     Hintergrund-Kreis wurde in eine kleinere Maske gelegt (sichtbar
     blieb nur die Mitte des Verlaufs), und das Herz war halbtransparent
     (die Alpha-Schwelle in `generate_launcher_icon.py`).

DIE DATEIEN - alle aus EINER Quelle, `assets/images/thestia_icon_base.png`
(die einzige Logo-Quelle im Projekt). Seit dem 23.11.2026 sind sie
ALLE ABGERUNDET (nicht rund):

  favicon.png   192x192  - das ThestiaIcon, abgerundet
  favicon.ico   16/32/48/64/128/256 - dasselbe, abgerundet. Das ist der
                Weg, den die Suche nimmt (sie fragt /favicon.ico).
  favicon.svg   dasselbe als SVG (mit dem PNG eingebettet) - für
                Browser, die SVG-Icons bevorzugen. Ohne diese Datei
                nimmte der Browser das Herz.
  logo.png      256x256  - dasselbe Bild für die Kopfzeile und die
                Karte jeder Seite (23.11.2026, Betreiber: "Bei allen
                Websites und auch auth.thestia soll statt diesem Herz
                Icon das richtige App logo da sein, also dieses
                abgerundete, aber nicht ganz runde").

DIE ENTSCHEIDUNG VOM 09.11.2026 ("Hier muss das Bild Rund sein") ist
damit überholt (23.11.2026, Betreiber): "Das Icon sollte außerdem
nicht rund sein. Es soll so sein wie thestia_icon_base.png aus
assets/images." Die Quelle hat bereits abgerundete, transparente Ecken
- es wird nur skaliert, nicht mehr in einen Kreis geschnitten.

WARUM EIN WERKZEUG FÜR BEIDES: Der Weg zum Logo läuft sonst
auseinander - das war schon einmal der Grund für den Bug vom
09.11.2026. Wer das Logo ändert, ändert es hier an EINER Stelle.

Aufruf:
    python tool/web/make_favicon.py
"""
from __future__ import annotations

import base64
import io
import pathlib
import sys

try:
    from PIL import Image
except ImportError:  # pragma: no cover - nur ein Werkzeug-Hinweis
    print(
        'FEHLER: Pillow fehlt. Die Favicons werden daraus erzeugt:\n'
        '    python -m pip install Pillow',
    )
    sys.exit(1)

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


WURZEL = _projektwurzel()

PUBLISH = WURZEL / "website"

#: Die Logo-Quelle (die einzige im Projekt).
QUELLE = WURZEL / "assets" / "images" / "thestia_icon_base.png"

#: ABGERUNDET, NICHT RUND (23.11.2026, Betreiber): "Das Icon sollte
#: außerdem nicht rund sein. Es soll so sein wie thestia_icon_base.png
#: aus assets/images." Die runde Fassung (tool/images/logo_round.py)
#: war die Entscheidung vom 09.11.2026 - sie ist damit überholt.
#: Die Quelle unten ist bereits das abgerundete Artwork mit
#: transparenten Ecken; es wird nur noch skaliert, nicht maskiert.

# ---------------------------------------------------------------------
# 1) Das abgerundete Icon in den benötigten Größen
# ---------------------------------------------------------------------
# 256 als Quelle für die ICO: das größte Format darin soll nicht
# hochskaliert werden. Die abgerundeten Ecken sind in der Quelle
# bereits transparent - es wird nur skaliert, nicht maskiert.
gross = Image.open(QUELLE).convert("RGBA")
if gross.size != (256, 256):
    gross = gross.resize((256, 256), Image.LANCZOS)
gross_pfad = PUBLISH / "favicon.png"
gross.resize((192, 192), Image.LANCZOS).save(gross_pfad, "PNG", optimize=True)
print("  favicon.png   192x192  %d Bytes" % gross_pfad.stat().st_size)

ico_pfad = PUBLISH / "favicon.ico"
gross.save(
    ico_pfad,
    "ICO",
    sizes=[(16, 16), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)],
)
print("  favicon.ico   16-256  %d Bytes" % ico_pfad.stat().st_size)

# ---------------------------------------------------------------------
# 2) Das SVG: das abgerundete Icon als eingebettetes PNG
# ---------------------------------------------------------------------
# WARUM EINGEBETTET UND NICHT ALS VEKTOR: Das Artwork (Verlauf, Herz,
# Kopf-Silhouetten, Funken, Schriftzug) ist eine Rastergrafik. Eine
# "vektorisierte" Marke wäre eine andere Marke - und genau das war der
# Fehler, den der Betreiber gemeldet hat ("nur ein Herz"). Das SVG
# enthält deshalb DASSELBE Bild wie die PNG, nur in einem Gefäss, das
# Browser als Icon akzeptieren.
puffer = io.BytesIO()
gross.resize((192, 192), Image.LANCZOS).save(puffer, "PNG", optimize=True)
daten = base64.b64encode(puffer.getvalue()).decode("ascii")

svg = (
    '<svg xmlns="http://www.w3.org/2000/svg" width="192" height="192" '
    'viewBox="0 0 192 192" role="img" aria-label="Thestia">\n'
    '  <!-- Das ThestiaIcon, abgerundet (eingebettetes PNG - das '
    'Artwork ist eine Rastergrafik). Erzeugt von tool/web/'
    'make_favicon.py. -->\n'
    '  <image href="data:image/png;base64,%s" x="0" y="0" '
    'width="192" height="192"/>\n'
    '</svg>\n'
) % daten
svg_pfad = PUBLISH / "favicon.svg"
svg_pfad.write_text(svg, encoding="utf-8", newline="\n")
print("  favicon.svg          %d Bytes (abgerundetes ThestiaIcon)"
      % svg_pfad.stat().st_size)

# ---------------------------------------------------------------------
# 3) Das Logo für die Seiten (das ABGERUNDETE ThestiaIcon)
# ---------------------------------------------------------------------
# WARUM (23.11.2026, Betreiber): "Bei allen Websites und auch auth.thestia
# soll statt diesem Herz Icon das richtige App logo da sein, also dieses
# abgerundete, aber nicht ganz runde." Auf den Seiten stand bisher eine
# Marke aus einem Herz-SVG - nicht das Logo der App. Die Seite zeigt
# jetzt DASSELBE Bild wie der Launcher.
#
# DIE GRÖSSE: 256 Pixel - die Karte zeigt es mit 96 Pixeln (auf einem
# Pixel-doppelten Gerät also 192), die Kopfzeile mit 30. Mehr wäre
# Dateigrösse ohne Nutzen, weniger wäre unscharf.
LOGO_GROESSE = 256

logo = Image.open(QUELLE).convert("RGBA")
if logo.size[0] != LOGO_GROESSE:
    logo = logo.resize((LOGO_GROESSE, LOGO_GROESSE), Image.LANCZOS)
logo_pfad = PUBLISH / "logo.png"
logo.save(logo_pfad, "PNG", optimize=True)
print("  logo.png       %dx%d  %d Bytes (abgerundetes ThestiaIcon)"
      % (LOGO_GROESSE, LOGO_GROESSE, logo_pfad.stat().st_size))

# ---------------------------------------------------------------------
# 4) Die Icons der Web-App (web/ - die Flutter-Web-Fassung)
# ---------------------------------------------------------------------
# BEFUND (19.12.2026): web/icons/ und web/favicon.png zeigten noch das
# ALTEN Vorlagen-Icon der Umbenennung - ein weisses "W" (WispDating) auf
# einem hellen, rosa-violetten Verlauf, dessen Farben zudem verdreht
# waren (oben links violett statt rot-pink). Wer die Web-App
# installiert, bekam genau dieses Icon - ein heller Verlaufs-Kreis ohne
# das Thestia-Motiv.
#
# JETZT: dieselbe Quelle wie alles andere (QUELLE). Für die maskable
# Varianten (die Launcher/Kacheln kreisförmig maskieren) liegt das Motiv
# in der Safe-Zone auf einem vollflächigen Verlauf - so wird es von
# keiner Maske angeschnitten.
WEB_ICONS = WURZEL / "web" / "icons"
WEB_ICONS.mkdir(parents=True, exist_ok=True)

for groesse in (192, 512):
    rund = Image.open(QUELLE).convert("RGBA").resize((groesse, groesse), Image.LANCZOS)
    pfad = WEB_ICONS / f"Icon-{groesse}.png"
    rund.save(pfad, "PNG", optimize=True)
    print("  web/icons/Icon-%d.png  %d Bytes" % (groesse, pfad.stat().st_size))

    # maskable: wie das adaptive App-Icon, aber als volles Quadrat -
    # REINER Verlauf als Grund (die Vordergrund-Ebene ist transparent),
    # darüber das Artwork in der Safe-Zone. Launcher und Kacheln
    # maskieren maskable-Icons kreisförmig - in der Safe-Zone bleibt das
    # Motiv unter jeder Maske vollständig sichtbar.
    #
    # Der Verlaufs-Grund kommt aus der runden Hintergrund-Ebene
    # (tool/images/generate_launcher_icon.py): so weit vergrößert, dass
    # der Kreis das ganze Quadrat füllt (Halbmesser >= halbe Diagonale).
    verlauf_kreis = Image.open(
        WURZEL / "assets" / "images" / "thestia_icon_background.png"
    ).convert("RGBA")
    seite = int(groesse * 1.45) + 2
    verlauf = Image.new("RGBA", (groesse, groesse), (0, 0, 0, 255))
    grosser_kreis = verlauf_kreis.resize((seite, seite), Image.LANCZOS)
    versatz = (groesse - seite) // 2
    verlauf.paste(grosser_kreis, (versatz, versatz), grosser_kreis)

    art = Image.open(
        WURZEL / "assets" / "images" / "thestia_icon_foreground.png"
    ).convert("RGBA").resize((groesse, groesse), Image.LANCZOS)
    verlauf.alpha_composite(art)
    pfad = WEB_ICONS / f"Icon-maskable-{groesse}.png"
    verlauf.save(pfad, "PNG", optimize=True)
    print("  web/icons/Icon-maskable-%d.png  %d Bytes"
          % (groesse, pfad.stat().st_size))

web_favicon = Image.open(QUELLE).convert("RGBA").resize((192, 192), Image.LANCZOS)
web_favicon_pfad = WURZEL / "web" / "favicon.png"
web_favicon.save(web_favicon_pfad, "PNG", optimize=True)
print("  web/favicon.png      192x192  %d Bytes"
      % web_favicon_pfad.stat().st_size)
