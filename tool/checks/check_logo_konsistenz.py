"""Prüft, dass alle Icon-Dateien den Farben und Inhalt des Originals haben.

Begründung
----------
NUTZERWUNSCH 19.12.2026: "das Applogo ist eher so ein helles Lila und
nicht das gleiche wie das eigentliche". Der Befund war messbar: der
Verlauf des adaptiven Hintergrunds war eine geglättete Ausgleichsebene
statt der Originalfarben - oben links liefert das Original ein kräftiges
Rot-Pink (250, 77, 83), die Rekonstruktion ein blasses Rosa (242, 154,
179). Über allem lag die helle Motiv-Ebene mit kaum Kontrast: auf dem
Gerät wirkte die runde Variante wie ein leerer, heller Verlaufs-Kreis
ohne Inhalt. Zusätzlich zeigten web/icons noch das alte Vorlagen-"W"
(WispDating) und die Splash-Bilder lagen mit SCHWARZEM statt
transparentem Rand im Repo.

Damit das nicht wieder passiert, prüft dieses Skript JEDE abgeleitete
Icon-Datei gegen das Original:

  * Komplett-Logos (Launcher-Fallback, Store, Web, iOS): mittlere
    Farbe, Sättigung und Motiv-Anteil wie das Original,
  * die Verlaufs-Ebene des adaptiven Icons: SATTE Farben wie der
    Original-Verlauf und KEIN Motiv,
  * die Vordergrund-Ebene: das Motiv in den Originalfarben,
  * die runden Badges (Benachrichtigungs-Large-Icon, Splash): Inhalt
    und Originalfarben,
  * die Splash-Bilder: transparenter Rand,
  * die monochrome Ebene: reines Weiß.

DIE EINZIGE QUELLE aller Dateien ist `assets/images/thestia_icon_base.png`
(identisch mit `website/logo.png`). Erzeugt werden sie von:

  python tool/images/generate_launcher_icon.py   (Adaptive-Ebenen,
      Legacy-Launcher, monochrome, notification_large_icon)
  python tool/images/make_splash_icon.py         (Splash-Kreise)
  dart run tool/images/generate_splash_images.dart  (Splash-Quellen)
  python tool/images/logo_round.py               (rundes Logo)
  python tool/web/make_favicon.py                (Website + Web-Icons)
  dart run tool/images/generate_notification_icon.dart  (Small-Icon)

Aufruf:  python tool/checks/check_logo_konsistenz.py
Exit 0 = alles in Ordnung, Exit 1 = mindestens ein Befund.
"""

from __future__ import annotations

import pathlib
import sys

try:
    from PIL import Image
except ImportError:  # pragma: no cover - nur ein Werkzeug-Hinweis
    print('FEHLER: Pillow fehlt.  python -m pip install Pillow')
    sys.exit(1)

import numpy as np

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

#: Die Wahrheit über Farben und Inhalt.
QUELLE = ROOT / 'website' / 'logo.png'

problems: list[str] = []


class Werte:
    """Die Kennzahlen einer Bilddatei."""

    def __init__(self, pfad: pathlib.Path):
        bild = np.asarray(Image.open(pfad).convert('RGBA'), dtype=np.float64)
        rgb, alpha = bild[:, :, :3], bild[:, :, 3]
        opak = alpha > 200
        self.opak_anteil = float(opak.mean())
        if not opak.any():
            self.mittel = self.mittel_dunkel = self.mittel_hell = (0.0, 0.0, 0.0)
            self.saettigung = self.hell_anteil = 0.0
            return
        pixel = rgb[opak]
        self.mittel = tuple(pixel.mean(axis=0))
        hell = (pixel.min(axis=1) > 104).mean()
        dunkel = pixel[pixel.min(axis=1) < 88]
        hell_px = pixel[pixel.min(axis=1) > 104]
        self.mittel_dunkel = (
            tuple(dunkel.mean(axis=0)) if len(dunkel) else (0.0, 0.0, 0.0))
        self.mittel_hell = (
            tuple(hell_px.mean(axis=0)) if len(hell_px) else (0.0, 0.0, 0.0))
        self.hell_anteil = float(hell)
        mx = pixel.max(axis=1)
        mn = pixel.min(axis=1)
        self.saettigung = float(
            np.where(mx > 0, (mx - mn) / np.maximum(mx, 1), 0).mean())

    def abstand(self, anderes) -> float:
        return max(abs(a - b) for a, b in zip(self.mittel, anderes))


def pruefe(pfad: str, erwartung: str, **bedingungen) -> None:
    """Prüft eine Datei gegen die übergebenen Schwellen."""
    ziel = ROOT / pfad
    if not ziel.exists():
        problems.append(f'{pfad}: FEHLT - erzeugt aus {QUELLE.name} '
                        f'({erwartung})')
        return
    w = Werte(ziel)

    def grenze(name: str, wert: float, soll: float, vergleich: str) -> None:
        ok = (wert <= soll) if vergleich == '<=' else (wert >= soll)
        if not ok:
            problems.append(
                f'{pfad}: {name} = {wert:.2f}, erwartet {vergleich} '
                f'{soll:.2f} ({erwartung})')

    def abstand(name: str, wert: float, soll: float) -> None:
        if wert > soll:
            problems.append(
                f'{pfad}: {name} weicht um {wert:.0f} vom Original ab '
                f'(erlaubt {soll:.0f}) - Mittel '
                f'{tuple(round(v) for v in w.mittel)} '
                f'({erwartung})')

    if 'max_abstand' in bedingungen:
        abstand('Mittelfarbe', w.abstand(QUELLE_WERTE.mittel),
                bedingungen['max_abstand'])
    if 'max_abstand_verlauf' in bedingungen:
        abstand('Verlaufsfarbe', w.abstand(QUELLE_WERTE.mittel_dunkel),
                bedingungen['max_abstand_verlauf'])
    if 'max_abstand_motiv' in bedingungen:
        abstand('Motivfarbe', w.abstand(QUELLE_WERTE.mittel_hell),
                bedingungen['max_abstand_motiv'])
    if 'min_saettigung' in bedingungen:
        grenze('Sättigung', w.saettigung, bedingungen['min_saettigung'], '>=')
    if 'min_hell' in bedingungen:
        grenze('Motiv-Anteil', w.hell_anteil, bedingungen['min_hell'], '>=')
    if 'max_hell' in bedingungen:
        grenze('Motiv-Anteil', w.hell_anteil, bedingungen['max_hell'], '<=')
    if 'max_opak' in bedingungen:
        grenze('Deckkraft', w.opak_anteil, bedingungen['max_opak'], '<=')
    if 'min_opak' in bedingungen:
        grenze('Deckkraft', w.opak_anteil, bedingungen['min_opak'], '>=')
    if 'transparente_ecke' in bedingungen:
        ecke = np.asarray(Image.open(ziel).convert('RGBA'))[0, 0, 3]
        if ecke >= 10:
            problems.append(
                f'{pfad}: Ecke ist nicht transparent (alpha={ecke}) - '
                f'war der "schwarze Kasten" um das Logo ({erwartung})')
    if 'reines_weiss' in bedingungen:
        bild = np.asarray(Image.open(ziel).convert('RGBA'), dtype=np.float64)
        opak = bild[:, :, 3] > 200
        if opak.any() and bild[:, :, :3][opak].min() < 250:
            problems.append(
                f'{pfad}: nicht reines Weiß - die monochrome Ebene wird '
                f'von Android eingefärbt ({erwartung})')


print('=' * 70)
print('LOGO-KONSISTENZ (Farben und Inhalt gegen das Original)')
print('=' * 70)

QUELLE_WERTE = Werte(QUELLE)
print(f'Referenz: {QUELLE.relative_to(ROOT).as_posix()}  '
      f'Mittel {tuple(round(v) for v in QUELLE_WERTE.mittel)}  '
      f'Sättigung {QUELLE_WERTE.saettigung:.2f}  '
      f'Motiv {QUELLE_WERTE.hell_anteil:.0%}')
print()

# Die Arbeitsquelle muss dem veröffentlichten Logo gleichen.
pruefe('assets/images/thestia_icon_base.png', 'EINZIGE Logo-Quelle',
       max_abstand=6)

# Verlaufs-Ebene des adaptiven Icons: satt, ohne Motiv.
for dichte in ('mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi'):
    pruefe(f'android/app/src/main/res/drawable-{dichte}/ic_launcher_background.png',
           'adaptive Verlaufs-Ebene',
           min_saettigung=0.75, max_abstand_verlauf=30, max_hell=0.01)
pruefe('assets/images/thestia_icon_background.png', 'adaptive Verlaufs-Ebene',
       min_saettigung=0.75, max_abstand_verlauf=30, max_hell=0.01)

# Vordergrund-Ebene: das Motiv in Originalfarben, transparent.
pruefe('assets/images/thestia_icon_foreground.png', 'adaptive Motiv-Ebene',
       min_hell=0.4, max_abstand_motiv=25, max_opak=0.2)
pruefe('android/app/src/main/res/drawable-xxxhdpi/ic_launcher_foreground.png',
       'adaptive Motiv-Ebene',
       min_hell=0.4, max_abstand_motiv=25, max_opak=0.2)

# monochrome Ebene (Android 13+ Themed Icons).
for dichte in ('mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi'):
    pruefe(f'android/app/src/main/res/drawable-{dichte}/ic_launcher_monochrome.png',
           'monochrome Ebene', reines_weiss=True)

# Komplett-Logos.
KOMPLETT = [
    *[f'android/app/src/main/res/mipmap-{d}/ic_launcher.png'
      for d in ('mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi')],
    'fastlane/metadata/android/de-DE/images/icon.png',
    'fastlane/metadata/android/en-US/images/icon.png',
    'web/icons/Icon-192.png',
    'web/icons/Icon-512.png',
    'web/favicon.png',
    'website/favicon.png',
    'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png',
]
for pfad in KOMPLETT:
    pruefe(pfad, 'Komplett-Logo',
           max_abstand=30, min_saettigung=0.6, min_hell=0.05)

# Runde Badges: Benachrichtigungs-Large-Icon + Splash-Kreise.
for dichte in ('mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi'):
    pruefe(f'android/app/src/main/res/drawable-{dichte}/notification_large_icon.png',
           'Large-Icon der Benachrichtigung',
           max_abstand=45, min_saettigung=0.65, min_hell=0.03)
for dichte in ('mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi'):
    pruefe(f'android/app/src/main/res/drawable-{dichte}/android12splash.png',
           'Android-12-Splash', max_abstand=45, min_saettigung=0.65,
           min_hell=0.03)
    pruefe(f'android/app/src/main/res/drawable-{dichte}/splash.png',
           'Legacy-Splash', max_abstand=45, min_saettigung=0.65,
           min_hell=0.03)

# maskable Web-Icons: Motiv auf sattem Verlauf.
pruefe('web/icons/Icon-maskable-192.png', 'maskable Web-Icon',
       min_saettigung=0.75, min_hell=0.02, min_opak=0.9)
pruefe('web/icons/Icon-maskable-512.png', 'maskable Web-Icon',
       min_saettigung=0.75, min_hell=0.02, min_opak=0.9)

# Splash-Quellen: transparenter Rand (kein schwarzer Kasten).
pruefe('assets/images/thestia_splash.png', 'Splash-Quelle',
       max_abstand=25, min_hell=0.05, transparente_ecke=True)
pruefe('assets/images/thestia_splash_android12.png', 'Splash-Quelle',
       max_abstand=25, min_hell=0.05, transparente_ecke=True)

print()
if problems:
    for p in problems:
        print(' X', p)
    print()
    print(f'{len(problems)} Befund(e).')
    sys.exit(1)

print('OK  alle Icon-Dateien haben Farben und Inhalt des Originals.')
sys.exit(0)
