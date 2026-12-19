"""
tool/images/generate_launcher_icon.py
=============================
Erzeugt das Android-Launcher-Icon als echtes adaptives Icon aus dem
Thestia-Basis-Icon (`assets/images/thestia_icon_base.png`, EINZIGE Logo-Quelle).

Problem, das dieses Tool löst
------------------------------
Das Basis-Logo ist ein abgerundetes Quadrat, in dem der Schriftzug "Thestia"
über die volle Breite läuft. Adaptive Icons werden vom Launcher auf eine
KREISFLAECHE maskiert (72 dp von 108 dp Leinwand). Ein Quadrat, das die
Safe-Zone (66 dp) ausfällt, schiebt seine Ecken dabei weit über den
Sichtkreis hinaus - der Kreis schneidet die Enden des Schriftzugs ab
("Thestia" wurde zu "hestia").

Lösung
-------
Das Logo wird in seine Bestandteile zerlegt:

  * Hintergrund  = Markenverlauf, vollflächig 108 dp
  * Vordergrund  = Herz + Schriftzug, transparent, so skaliert, dass die
                   Diagonale in einen Kreis mit 66 dp Durchmesser passt

Damit liegt das komplette Artwork garantiert in der Safe-Zone: Kreis-,
Squircle- oder Rounded-Square-Maske schneiden NICHTS ab, und der Name
bleibt immer lesbar. Zusätzlich:

  * `monochrome`-Layer für Android 13+ (themed icons)
  * Legacy-`ic_launcher.png` als echtes RUNDES Icon für ältere Launcher
    (vor Android 8 kennt das System keine adaptive Icons)
  * `notification_large_icon.png` (alle Dichten) als rundes, farbiges
    Logo für die Benachrichtigung rechts neben dem Text

EINZIGE QUELLE ist `assets/images/thestia_icon_base.png` - das
Komplett-Logo (identisch mit `website/logo.png`). Farben und Inhalt
ALLER abgeleiteten Dateien müssen dem Original gleichen; gesichert wird
das durch `python tool/checks/check_logo_konsistenz.py` (Vergleich
gegen das Original). Wer das Logo ändert, ändert es hier an einer
Stelle und lässt alle Skripte in tool/ neu laufen.

Aufruf:
    python tool/images/generate_launcher_icon.py
"""

from __future__ import annotations

import math
import pathlib
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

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

SRC = ROOT / 'assets' / 'images' / 'thestia_icon_base.png'

# Das runde Logo (tool/images/logo_round.py) liegt neben diesem Skript.
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
sys.path.insert(
    0,
    str(pathlib.Path(__file__).resolve().parent.parent / 'helpers'),
)

# --- Adaptive-Icon-Geometrie (Android-Richtlinie) --------------------------
# 108 dp Leinwand, 72 dp Sichtkreis, 66 dp garantiert sichtbarer Bereich.
CANVAS_DP = 108.0
MASK_DP = 72.0
SAFE_DP = 66.0
CANVAS_PX = 1024

# Adaptive-Icons werden mit diesen Dpi-Werten ausgeliefert.
DENSITIES = {'mdpi': 108, 'hdpi': 162, 'xhdpi': 216, 'xxhdpi': 324,
             'xxxhdpi': 432}
# Legacy-Launcher (ohne adaptive Icons) erwarten die klassischen Icon-Größen.
LEGACY_SIZES = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144,
                'xxxhdpi': 192}

RES = ROOT / 'android' / 'app' / 'src' / 'main' / 'res'

# --- Trennung Artwork / Verlauf -------------------------------------------
# Das Artwork (Herz, Kopf-Silhouetten, Funken, Schriftzug) ist weiß bis
# hellrosa, der Verlauf ist satt (min(r,g,b) <= ~60). `min(r,g,b)` trennt
# die beiden sauber: HIGH = volle Deckkraft, LOW = kein Artwork.
#
# BEFUND (09.11.2026, Betreiber): "Das Runde sollte dabei auch die Farben
# von dem Abgerundeten haben (Hier muss das Bild Rund sein)." - das runde
# Launcher-Icon war AUSGEWASCHEN, das adaptive auch.
#
# DER GRUND: HI war 168. Alles zwischen min=88 und min=168 bekam einen
# TEIL-ALPHA. Das betraf auch die magentafarbene Lippe des Herzens (sie
# liegt bei min=104-169) - sie wurde halbtransparent und damit blass:
# Über dem Verlauf eingeblendet sieht sie nach rosa Milchglas aus statt
# nach Magenta. Gemessen: 81 % der opaken Pixel lagen unterhalb 0,95
# Deckkraft.
#
# JETZT: HI = 104. Das Artwork (weiß und hellrosa, min >= 104) ist
# VOLL deckend; nur der Verlauf (min <= 88) fällt weg, und der schmale
# Übergang dazwischen (88-104) bleibt die Anti-Aliasing-Kante. Die
# weiche Kante der Herzkanten kommt ohnehin aus dem Alpha-Kanal des
# Quellbilds - die Farb-Schwelle muss sie nicht noch einmal weichzeichnen.
ARTWORK_LO = 88.0
ARTWORK_HI = 104.0

GRID = 32  # Auflösung der Hintergrund-Rekonstruktion


def split_logo(src: Image.Image) -> tuple[np.ndarray, np.ndarray]:
    """Trennt das Logo in (Artwork-RGB, Artwork-Alpha) mit Alpha in 0..255."""
    arr = np.asarray(src.convert('RGBA'), dtype=np.float64)
    rgb, alpha = arr[:, :, :3], arr[:, :, 3]
    lo, hi = ARTWORK_LO, ARTWORK_HI
    t = np.clip((rgb.min(axis=2) - lo) / (hi - lo), 0.0, 1.0)
    a = t * (alpha / 255.0) * 255.0
    a[alpha < 200] = 0.0
    return rgb, a


def build_background(src: Image.Image, rgb: np.ndarray,
                     art_a: np.ndarray, size: int) -> Image.Image:
    """Baut den Hintergrund des adaptiven Icons aus dem ORIGINAL-Verlauf.

    BEFUND (19.12.2026, NUTZERWUNSCH): "das Applogo ist eher so ein
    helles Lila und nicht das gleiche wie das eigentliche". Gemessen an
    sechs Verlaufsstellen war die Rekonstruktion durchweg zu hell und zu
    blass - oben links liefert das Original ein kräftiges Rot-Pink
    (250, 77, 83), die Rekonstruktion ein blasses Rosa (242, 154, 179):
    der grüne Kanal war mehr als doppelt so hell. Über allem lag die
    weisse Artwork-Ebene mit kaum Kontrast - auf dem Gerät wirkte das
    Icon wie ein leerer, heller Verlaufs-Kreis ohne Inhalt.

    DER GRUND: der Verlauf wurde als GERADE Ebene gefittet (kleinste
    Quadrate über einen Aussenring). Der echte Verlauf ist aber nicht
    linear: kräftiges Rot-Pink oben links, Magenta oben rechts, Blau-
    Violett unten rechts. Eine Ebene kann das nicht abbilden - sie
    mittelt alles auf das blasse Flieder dazwischen.

    JETZT: der Verlauf wird NICHT gefittet, sondern aus dem Original
    REKONSTRUIERT. Alle Pixel, die kein Artwork sind, werden auf ein
    Gitter gemittelt - dort sind die Farben originalgetreu, auch wenn
    der Verlauf nicht linear läuft. Zellen ohne genug Stützpunkte
    werden aus den Nachbarzellen gefüllt.

    DIE SCHATTEN VON EINST: eine frühere Gitter-Fassung hatte dunkle
    Stellen genau dort, wo das Artwork liegt - eine Zelle mit nur
    wenigen Nicht-Artwork-Pixeln bekam einen verfälschten Mittelwert.
    Deshalb zählt eine Zelle jetzt nur, wenn sie von genug echten
    Verlaufspixeln getragen wird; alles andere wird gefüllt.
    """
    h, w = art_a.shape
    src_alpha = np.asarray(src.convert('RGBA'))[:, :, 3]

    # Echte Verlaufspixel: voll deckend und ohne Artwork-Anteil.
    verlauf = (src_alpha >= 250) & (art_a < 8)
    if verlauf.sum() < 100:
        raise SystemExit('Zu wenige Verlaufspixel - Schwellen prüfen.')

    # --- Gitter: je Zelle der Mittelwert der Verlaufspixel -------------
    zell_h = max(1, h // GRID)
    zell_flaeche = max(1, (h // GRID) * (w // GRID))
    min_stuetz = max(16, int(0.15 * zell_flaeche))
    gitter = np.full((GRID, GRID, 3), np.nan)
    for zy in range(GRID):
        for zx in range(GRID):
            zeilen = slice(zy * h // GRID, (zy + 1) * h // GRID)
            spalten = slice(zx * w // GRID, (zx + 1) * w // GRID)
            maske = verlauf[zeilen, spalten]
            anzahl = int(maske.sum())
            if anzahl >= min_stuetz:
                gitter[zy, zx] = rgb[zeilen, spalten][maske].mean(axis=0)

    # --- Fehlende Zellen aus den Nachbarn füllen (iterativ) ------------
    # Das ist der Bereich unter dem Artwork. Er liegt ohnehin hinter der
    # Vordergrund-Ebene - wichtig ist nur, dass die Farbe dort nahtlos
    # in den sichtbaren Verlauf übergeht und keine Kante entsteht.
    for _ in range(2 * GRID):
        fehlt = np.isnan(gitter[:, :, 0])
        if not fehlt.any():
            break
        for zy in range(GRID):
            for zx in range(GRID):
                if not fehlt[zy, zx]:
                    continue
                nachbarn = [
                    gitter[ny, nx]
                    for ny in range(max(0, zy - 1), min(GRID, zy + 2))
                    for nx in range(max(0, zx - 1), min(GRID, zx + 2))
                    if not np.isnan(gitter[ny, nx, 0])
                ]
                if nachbarn:
                    gitter[zy, zx] = np.mean(nachbarn, axis=0)
    if np.isnan(gitter[:, :, 0]).any():
        raise SystemExit('Verlaufs-Gitter nicht füllbar - Quelle prüfen.')

    # Glättung über ALLE Zellen: eine Zelle, die nur teilweise vom
    # Artwork verdeckt ist, mittelt ihre übrigen Pixel - deren Schwer-
    # punkt liegt aber neben der Zellmitte. Dadurch weichen Nachbarzellen
    # leicht voneinander ab, und das sieht man nach dem Hochskalieren
    # als weiche Flecken. Der Verlauf selbst läuft langsam gegenüber
    # einer Zelle - ein paar Glättungsrunden entfernen das Rauschen,
    # ohne die Form des Verlaufs anzutasten.
    for _ in range(6):
        alt = gitter.copy()
        for zy in range(GRID):
            for zx in range(GRID):
                nachbarn = [
                    alt[ny, nx]
                    for ny in range(max(0, zy - 1), min(GRID, zy + 2))
                    for nx in range(max(0, zx - 1), min(GRID, zx + 2))
                ]
                gitter[zy, zx] = 0.5 * alt[zy, zx] + 0.5 * np.mean(
                    nachbarn, axis=0)

    # --- Hochskalieren und die Zellgrenzen glätten ---------------------
    klein = Image.fromarray(np.clip(gitter, 0, 255).astype(np.uint8), 'RGB')
    bild = klein.resize((size, size), Image.BICUBIC)
    bild = bild.filter(ImageFilter.GaussianBlur(radius=max(1.0, size / 128.0)))
    return _rund(bild.convert('RGBA'), size)


def _rund(rgb: Image.Image, size: int, weich: float = 1.2) -> Image.Image:
    """Schneidet ein Quadrat zu einem Kreis mit weichem Rand.

    WARUM: `android:background` einer adaptiven Datei ist ein RECHTECK.
    Der Launcher legt seine eigene Form darüber - je nach Gerät ein
    Squircle, ein Kreis, ein abgerundetes Quadrat. Der Verlauf im
    Hintergrund füllt aber die ganze Leinwand, also zeigt das Icon
    IMMER in der Form des Launchers. Wer ein rundes Icon will, kann das
    dem Launcher nicht vorschreiben: der legt die Form fest.

    Der Weg, der unabhängig vom Launcher rund aussieht: der Hintergrund
    ist selbst schon ein Kreis und die Ecken sind transparent. Dann
    beschnitten die meisten Masken nichts Sichtbares - der sichtbare
    Teil ist der Kreis, gleichgültig ob die Maske rund oder
    squirclig ist.

    Der Rand ist weich, weil der Launcher die Maske bei den meisten
    Geräten noch zusätzlich antialiaset. Ein harter Alphaschnitt
    zeigte sich sonst als helle oder dunkle Linie am Kreis.

    Der Kreis sitzt zentriert und füllt die Leinwand zu 100 %. Das ist
    Absicht: kleiner ergäbe ringsum eine Lücke, in der die Form des
    Launchers wieder sichtbar würde - also genau das, was hier
    vermieden werden soll.
    """
    mask = Image.new('L', (size, size), 0)
    ImageDraw.Draw(mask).ellipse([0, 0, size - 1, size - 1], fill=255)
    if weich > 0:
        mask = mask.filter(ImageFilter.GaussianBlur(radius=weich))

    out = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    out.paste(rgb, (0, 0), mask)
    return out


def build_foreground(src: Image.Image, rgb: np.ndarray, art_a: np.ndarray,
                     bg: Image.Image, size: int) -> tuple[Image.Image, tuple]:
    """Artwork transparent, in den Safe-Zone-Kreis skaliert und zentriert."""
    h, w = art_a.shape
    ys, xs = np.mgrid[0:h, 0:w]
    ys, xs = np.nonzero(art_a > 2.0)
    if not len(ys):
        raise SystemExit('Kein Artwork erkannt - Schwellen pruefen.')
    y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
    bw, bh = x1 - x0, y1 - y0

    # Un-Mix: die halbtransparenten Randpixel des Originals enthalten noch
    # den dunklen Verlauf. Ohne Korrektur entsteht ein dunkler Halo um Herz
    # und Schrift. Aus "beobachtet = a*Artwork + (1-a)*Hintergrund" lösen
    # wir die echte Artwork-Farbe.
    alpha = np.clip(art_a[y0:y1, x0:x1] / 255.0, 0.0, 1.0)[..., None]
    bg_crop = np.asarray(
        bg.resize((w, h), Image.BICUBIC).convert('RGB'),
        dtype=np.float64)[y0:y1, x0:x1]
    obs = rgb[y0:y1, x0:x1]
    safe = np.maximum(alpha, 0.06)
    unmixed = np.where(alpha > 0.02, (obs - (1.0 - safe) * bg_crop) / safe, obs)
    art = Image.fromarray(
        np.clip(np.dstack([unmixed, art_a[y0:y1, x0:x1]]), 0, 255)
        .astype(np.uint8), 'RGBA')

    # Skalierung so, dass die Diagonale in den Safe-Zone-Kreis passt -
    # nur so bleibt der breite Schriftzug bei Kreis-Maske vollständig.
    safe_px = SAFE_DP / CANVAS_DP * size
    s = safe_px / math.hypot(bw, bh)
    nw, nh = max(1, round(bw * s)), max(1, round(bh * s))
    art = art.resize((nw, nh), Image.LANCZOS)

    fg = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    fg.alpha_composite(art, ((size - nw) // 2, (size - nh) // 2))
    info = (bw, bh, nw, nh)
    return fg, info


def build_monochrome(fg: Image.Image, size: int) -> Image.Image:
    """Weisse Silhouette für Android 13+ (themed icons)."""
    arr = np.asarray(fg, dtype=np.float64)
    a = arr[:, :, 3]
    # Alpha leicht betonen, damit auch die dünnen Striche der Schrift
    # in der monochrome-Darstellung nicht verschwinden.
    a = np.clip(a * 1.15, 0, 255)
    return Image.fromarray(
        np.dstack([np.full_like(a, 255.0), np.full_like(a, 255.0),
                   np.full_like(a, 255.0), a]).astype(np.uint8), 'RGBA')


def build_legacy(fg: Image.Image, bg: Image.Image, size: int) -> Image.Image:
    """Rundes Icon für Launcher ohne Adaptive-Icon-Support.

    BEFUND (09.11.2026, Betreiber): "Das Runde sollte dabei auch die
    Farben von dem Abgerundeten haben (Hier muss das Bild Rund sein)."

    DER GRUND DER BLASSEN FARBEN: Das Icon legte den Hintergrund-Kreis
    (Radius = halbe Leinwand) in eine kleinere Maske (Radius = 72/108
    der Leinwand). Sichtbar blieb damit nur die **Mitte** des
    Verlaufs - die satten Randbereiche (pink oben links, violett
    unten rechts) lagen außerhalb. Dazu kam das halbtransparente
    Herz (die Alpha-Schwelle, siehe ARTWORK_HI).

    JETZT: Das Icon ist das runde ThestiaIcon aus derselben Quelle
    (`tool/images/logo_round.py`): der vollständige Verlauf im Kreis und das
    deckende Artwork. Damit hat es genau die Farben des abgerundeten
    Originals.
    """
    from logo_round import rundes_logo  # noqa: PLC0415

    return rundes_logo(size)


def write_png(img: Image.Image, path: pathlib.Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path, optimize=True)
    print(f'  {path.relative_to(ROOT)}  {img.size[0]}x{img.size[1]}')


# Größen des Benachrichtigungs-Large-Icons (rechts in der Benachrichtigung).
# Android zeichnet es mit rund 48 dp - die höheren Dichten sorgen dafür,
# dass die Kante des runden Logos auf scharfen Displays sauber bleibt.
LARGE_ICON_SIZES = {'mdpi': 64, 'hdpi': 96, 'xhdpi': 128,
                    'xxhdpi': 192, 'xxxhdpi': 256}


ADAPTIVE_XML = '''<?xml version="1.0" encoding="utf-8"?>
<!-- Generiert von tool/images/generate_launcher_icon.py - nicht von Hand
     ändern. Hintergrund = Markenverlauf (vollflächig), Vordergrund = Herz +
     Schriftzug in der Safe-Zone, damit eine KREIS-Maske des Launchers
     nichts abschneidet. monochrome = Android 13+ Themed Icons. -->
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
  <background android:drawable="@drawable/ic_launcher_background"/>
  <foreground android:drawable="@drawable/ic_launcher_foreground"/>
  <monochrome android:drawable="@drawable/ic_launcher_monochrome"/>
</adaptive-icon>
'''


def main() -> None:
    if not SRC.exists():
        sys.exit(f'Quelle fehlt: {SRC}')
    src = Image.open(SRC)

    rgb, art_a = split_logo(src)
    bg = build_background(src, rgb, art_a, CANVAS_PX)
    fg, (bw, bh, nw, nh) = build_foreground(src, rgb, art_a, bg, CANVAS_PX)
    mono = build_monochrome(fg, CANVAS_PX)

    dp_w = nw / CANVAS_PX * CANVAS_DP
    print(f'Artwork {bw}x{bh}px -> {nw}x{nh}px = {dp_w:.1f}dp breit '
          f'(Sichtkreis {MASK_DP:.0f}dp, Safe-Zone {SAFE_DP:.0f}dp)')

    # Flutter-Assets (auch für Splash/Notifications verwendbar)
    write_png(fg, ROOT / 'assets' / 'images' / 'thestia_icon_foreground.png')
    write_png(bg, ROOT / 'assets' / 'images' / 'thestia_icon_background.png')

    for dpi, px in DENSITIES.items():
        write_png(fg.resize((px, px), Image.LANCZOS),
                  RES / f'drawable-{dpi}' / 'ic_launcher_foreground.png')
        write_png(bg.resize((px, px), Image.LANCZOS),
                  RES / f'drawable-{dpi}' / 'ic_launcher_background.png')
        write_png(mono.resize((px, px), Image.LANCZOS),
                  RES / f'drawable-{dpi}' / 'ic_launcher_monochrome.png')

    for dpi, px in LEGACY_SIZES.items():
        write_png(build_legacy(fg, bg, px),
                  RES / f'mipmap-{dpi}' / 'ic_launcher.png')

    # Das Large-Icon der Benachrichtigung: das RUNDE Logo in voller
    # Farbe (siehe tool/images/logo_round.py). Es sitzt rechts neben dem
    # Text und darf - anders als das Small-Icon - farbig sein.
    for dpi, px in LARGE_ICON_SIZES.items():
        write_png(build_legacy(fg, bg, px),
                  RES / f'drawable-{dpi}' / 'notification_large_icon.png')

    xml = RES / 'mipmap-anydpi-v26' / 'ic_launcher.xml'
    xml.parent.mkdir(parents=True, exist_ok=True)
    xml.write_text(ADAPTIVE_XML, encoding='utf-8')
    print(f'  {xml.relative_to(ROOT)}')

    print('Launcher-Icon erzeugt (round, Safe-Zone, monochrome).')


if __name__ == '__main__':
    main()
