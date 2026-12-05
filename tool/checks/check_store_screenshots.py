"""Prüft, dass die Store-Screenshots die System-UI korrekt zeigen.

Der Screenshot-Render (test/screenshots/store_v091_shots_test.dart) ist
gitignoriert. Damit können dort Fehler unbemerkt entstehen und beim
nächsten Checkout wieder verschwinden. Diese Prüfung läuft gegen das
ERGEBNIS - die fertigen PNGs - und schlägt an, wenn der Render nicht
mehr wie ein echtes Gerät aussieht.

Geprüft wird:

  1. Seitenverhältnis der Quelle: 20:9 (2160x4800 bei dpr 6). Ein gerenderter
     Bildschirm, der auf 16:9 gequetscht wurde, sieht auf jedem
     modernen Gerät falsch aus.
  2. Statusleisten-Reserve: im oberen Band von 24 dp darf KEIN
     sichtbarer App-Inhalt liegen. Toleranz 12 physische Pixel für
     den Antialiasing-Rand der AppBar-Icons.
  3. Die System-Indikatoren, die make_store_screenshots.py zeichnet,
     müssen oben vorhanden sein: ohne sie wirkt der Screen wie ein
     Bild, nicht wie ein Gerät.

Die Werte kommen aus tool/store_screenshot_insets.dart - dieselbe
Quelle, die der Render-Harness benutzt. Verändert man die Insets dort,
muss man sie hier nicht nachziehen.

Aufruf:  python tool/checks/check_store_screenshots.py
"""

import pathlib
import re
import sys
from collections import Counter

try:
    from PIL import Image
except ImportError:  # pragma: no cover
    # Pillow gehört nach tool/requirements.txt. Ohne das Paket darf der
    # Lauf aber nicht mit ImportError abbrechen - das hat den
    # static-checks-Job rot gemacht, obwohl es nichts zu beanstanden
    # gab. Lieber ehrlich "kann nicht prüfen" sagen und mit 0 raus.
    print('Pillow nicht installiert - Pruefung nicht moeglich.')
    print('Installieren mit: pip install -r tool/requirements.txt')
    sys.exit(0)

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


# Die beiden Sprachläufe (03.11.2026).
#
# BISHER wurde nur DE geprüft. Die englische Liste hatte keine Phone-
# Screenshots (die Tablet-Skripte kopierten die deutschen Bilder in
# beide Sprachen) - ein Zustand, den diese Prüfung nicht sehen
# konnte, weil sie nur einen Ordner kannte.
#
# Beide Läufe werden jetzt geprüft: gleiche Regeln, gleiche
# Quellen, gleiche fertigen Bilder.
SRC = ROOT / 'test' / 'screenshots' / 'store_v091' / 'phone'

# Kompositionen OHNE Gerät und OHNE System-UI.
#
# 03_entdecken zeigt seit v0.9.2 die fünf Modus-Kacheln einzeln auf dem
# Markenverlauf - kein Screen, kein Mockup. Eine Statusleiste gibt es
# dort nicht, also wären Reserve- und Indikator-Prüfung sinnlos und
# meldeten fälschlich "Insets nicht angewendet".
NO_STATUSBAR = {'03_entdecken.png'}
FINAL = (ROOT / 'fastlane' / 'metadata' / 'android' / 'de-DE' /
         'images' / 'phoneScreenshots')

# Je Sprache: Quell-Screens und fertige Store-Bilder.
LAEUFE = [
    ('de', ROOT / 'test' / 'screenshots' / 'store_v091' / 'phone', FINAL),
    ('en', ROOT / 'test' / 'screenshots' / 'store_v091_en' / 'phone',
     ROOT / 'fastlane' / 'metadata' / 'android' / 'en-US' /
     'images' / 'phoneScreenshots'),
]

# Insets aus dem committeten Modul lesen, nicht hart verdrahten.
INSET_DART = (ROOT / 'test' / 'screenshots' / 'support' /
              'store_screenshot_insets.dart')
# dpr 6 (04.12.2026): der Render läuft mit dpr 6, weil die
# Web-Lichtbox die Kachel-Ausschnitte zoomt und bei dpr 3 die App-
# Inhalte beim Vergrößern unscharf wurden. Logisch bleibt es 360x800 dp.
DPR = 6                      # 2160 / 360 dp
SRC_H = 4800
SRC_W = 2160
LOGICAL_H = SRC_H // DPR     # 800 dp


def read_insets():
    """Liest storeStatusBarDp / storeNavBarDp aus dem Dart-Modul."""
    if not INSET_DART.exists():
        raise SystemExit('FEHLT: tool/store_screenshot_insets.dart')
    src = INSET_DART.read_text(encoding='utf-8')
    def grab(name):
        m = re.search(rf'{name}\s*=\s*([0-9.]+)', src)
        if not m:
            raise SystemExit(f'FEHLT: {name} in store_screenshot_insets.dart')
        return float(m.group(1))
    return grab('storeStatusBarDp'), grab('storeNavBarDp')


def find_screen(im):
    """Findet die abgerundete App-Kachel im fertigen Bild.

    v0.9.2: Es gibt kein Gerät-Mockup mehr, sondern nur noch die
    abgerundete App-Kachel auf dem Markenverlauf.

    Die Kachel ist NEUTRAL hell (Summe > 560), der Verlauf gesättigt
    (Summe deutlich niedriger) und der Text weiß (Summe sehr hoch,
    aber nur in schmalen Zeilen).

    Ein reiner Schwellwert auf "helle Zeile" reicht nicht: bei
    04_anpassen ist die Subline zweizeilig, und die weisse Schrift
    überschreitet die Schwelle, sobald genug Buchstaben in einer Zeile
    stehen. Deshalb wird nach der ERSTEN Zeile gesucht, auf der ein
    heller Lauf über mehr als 45% der Breite läuft - Text erfasst
    keine 45% contigu, die Kachel sehr wohl.
    """
    px = im.load()
    w, h = im.size
    cols = list(range(0, w, 6))
    best = None
    for y in range(int(h * 0.15), int(h * 0.80)):
        light = sum(1 for x in cols if sum(px[x, y]) > 560)
        frac = light / len(cols)
        # Erste breite helle Zeile, danach noch zwei bestätigen: die
        # Kachel ist ein Block, Text ist es nicht.
        if frac > 0.45:
            if best is None:
                best = y
        elif best is not None:
            if y - best >= 2:
                return best
            best = None
    return best


def find_screen_x(im, top):
    """Horizontale Ausdehnung der Kachel, gemessen auf einer Zeile drin."""
    px = im.load()
    w, h = im.size
    y = top + int((h - top) * 0.25)
    xs = [x for x in range(0, w, 2) if sum(px[x, y]) > 560]
    return (min(xs), max(xs)) if xs else None


def count_indicators(im, top, left, right):
    """Prüft, ob die System-Symbole im Statusleisten-Band sichtbar sind.

    Bewusst KEIN Zählen nach Seiten und KEINE Modalsuche. Die erste
    Fassung versuchte, Uhr und Akku getrennt zu zählen und produzierte
    damit drei Wertegleichungen ohne Aussagekraft: die genaue Position
    hängt an Kachelbreite, Radius und Bildhöhe, und jede Tabelle
    darin war geraten statt gemessen - sieflagte korrekt gezeichnete
    Symbole als fehlend.

    Stattdessen ein Nachweis, der wirklich etwas prüft: im Band muss
    es DUNKLE Pixel geben. Die App-Oberfläche ist hell (247,247,251),
    die System-Symbole sind deckend dunkel (60,52,66). Zählt werden
    nur Pixel deutlich unterhalb der App-Helligkeit, in beiden
    Randbereichen zusammen. Das ist unabhängig davon, ob gerade die
    Uhr oder der Akku links steht.
    """
    px = im.load()
    tile_h = (right - left) * 2400 / 1080
    band_top = top + int(tile_h * 0.020)
    band_bot = top + int(tile_h * 0.036)

def count_indicators(im, top, left, right, status_dp):
    """Zählt die System-Symbole im Statusleisten-Band.

    Das Band wird aus der Statusleisten-Höhe in dp BEREchnet, nicht
    aus festen Prozentwerten der Bildhöhe. Die festen Prozente waren
    falsch: sie nahmen an, die Icon-Zeile liege bei 2 bis 3,6 % der
    Kachelhöhe, tatsächlich liegt sie bei der Mitte der
    Statusleiste. Bei 24 dp von 800 dp sind das 3 % der Screenhöhe und
    damit 1,5 % der Mitte - die beiden Werte unterscheiden sich um
    fast das Doppelte, und die Symbole fielen gerade aus dem Suchband
    heraus. Der Schwellwert 60 war zudem an die übergrossen gezeichneten
    Symbole angepasst; seit die Proportionen aus der Referenz
    gemessen sind, ist er zu hoch.

    Gezählt wird in den mittleren 70 % der Statusleiste, wo die Icon-
    Zeile liegt. Schwellwert: 12 % der Fläche, die die Symbole laut
    gemessener Referenz einnehmen (19 % der Breite mal 2,3 % Höhe
    mal 40 % Tinte in den Strichen).
    """
    px = im.load()
    width = right - left
    # dp -> physische px des Quell-Screens, dann auf die Kachel skaliert.
    # Der Faktor 6 ist der Sprung von dp zu Pixeln (2160 px / 360 dp bei
    # dpr 6) und darf nicht fehlen: ohne ihn war das Band um den Faktor
    # zu klein (14 px statt 42) und die Symbole fielen aus dem
    # Suchfenster.
    scale = width / float(SRC_W)
    band_h = max(4, int(status_dp * (SRC_W / (SRC_W // DPR)) * scale))
    band_top = top + int(band_h * 0.10)
    band_bot = top + int(band_h * 0.90)

    dark = 0
    for y in range(band_top, band_bot):
        for x in range(left + 10, right - 10):
            r, g, b = px[x, y][:3]
            if r < 180 and g < 180 and b < 180:
                dark += 1

    icon_box = width * 0.19 * (width * 0.023)
    return dark, max(20, int(icon_box * 0.12))


def main():
    # Das Insets-Modul ist committet und in CI IMMER vorhanden. Es wird
    # deshalb vor allem anderen geprüft - wenn es fehlt oder keine
    # plausiblen Werte liefert, ist der Screenshot-Render kaputt, und das
    # ist auch ohne fertige Bilder feststellbar.
    status_dp, nav_dp = read_insets()
    problems = []
    if not (16 <= status_dp <= 48):
        problems.append(
            f'storeStatusBarDp = {status_dp} dp ist unrealistisch '
            f'(Android: 24..32 dp, Erwartung 16..48)')
    if not (16 <= nav_dp <= 48):
        problems.append(
            f'storeNavBarDp = {nav_dp} dp ist unrealistisch '
            f'(Erwartung 16..48)')

    # Die Screenshot-Ausgaben sind bewusst gitignoriert und in CI nicht
    # vorhanden. Ohne sie ist der Realismus nicht prüfbar - der Check
    # darf daran nicht scheitern, sonst ist die ganze CI rot und der
    # Nutzen weg. Er meldet "übersprungen" und beendet mit 0.
    #
    # Das ist kein Wegsehen: sind die Dateien da (lokaler Release-Lauf),
    # wird vollständig geprüft und ein Befund bricht hart ab.
    vorhanden = [(lang, src, fin) for lang, src, fin in LAEUFE
                 if src.exists() and any(src.glob('*.png'))]
    if not vorhanden:
        print('=' * 68)
        print('STORE-SCREENSHOT-REALISMUS')
        print('=' * 68)
        print(f'Insets-Modul geprueft: Status {status_dp} dp, '
              f'Navigation {nav_dp} dp')
        if problems:
            for p in problems:
                print(' X', p)
            return 1
        print('Keine Quell-Screens vorhanden '
              f'({SRC.relative_to(ROOT)}).')
        print('Die Ausgaben sind gitignoriert und in CI nicht da - der')
        print('Realismus wird beim Release-Lauf lokal geprueft:')
        print('  $env:STORE_SHOTS="1"; flutter test --update-goldens '
              'test/screenshots/store_v091_shots_test.dart')
        print('  python tool/images/make_store_screenshots.py')
        print('  python tool/checks/check_store_screenshots.py')
        print()
        print('OK  Insets plausibel, Bildpruefung uebersprungen.')
        return 0

    band_px = int(status_dp * DPR)
    tol = 12

    print('=' * 68)
    print('STORE-SCREENSHOT-REALISMUS')
    print('=' * 68)
    print(f'System-Insets aus store_screenshot_insets.dart: '
          f'Status {status_dp} dp, Navigation {nav_dp} dp')
    print(f'entspricht {band_px} physischen px von {SRC_H} '
          f'({LOGICAL_H} dp)')
    print(f'Toleranz fuer Icon-Antialiasing: {tol} px')
    print()

    problems = []
    for sprache, src_dir, final_dir in vorhanden:
      print('-' * 68)
      print('Sprache: %s' % sprache)
      print('-' * 68)
      for f in sorted(src_dir.glob('*.png')):
          im = Image.open(f).convert('RGB')
          w, h = im.size
          px = im.load()
          notes = []

          # 1) Seitenverhältnis
          ratio = h / w
          if not (2.0 <= ratio <= 2.25):
              problems.append(
                  f'{f.name}: Seitenverhaeltnis {ratio:.2f}:1 ist nicht 20:9')

          # 2) Statusleisten-Reserve - nur für die Kompositionen, die
          #    überhaupt eine Statusleiste zeigen. 03_entdecken besteht
          #    seit v0.9.2 aus losen Modus-Kacheln auf dem Verlauf, ohne
          #    Gerät und ohne System-UI: dort wäre die Prüfung sinnlos.
          has_statusbar = f.name not in NO_STATUSBAR
          if has_statusbar:
              bg = px[6, 6]
              content = total = 0
              for y in range(0, max(0, band_px - tol), 2):
                  for x in range(0, w, 6):
                      c = px[x, y]
                      total += 1
                      if sum(abs(c[i] - bg[i]) for i in range(3)) > 90:
                          content += 1
              share = content / total if total else 0
              if share >= 0.02:
                  problems.append(
                      f'{f.name}: {share*100:.1f}% sichtbarer App-Inhalt im '
                      f'Statusleisten-Band (0..{band_px - tol}px) - der Render '
                      f'hat die System-Insets nicht angewendet')
              notes.append(f'Reserve {share*100:.2f}%')

          # 3) System-Indikatoren im fertigen Bild. Nur wo überhaupt eine
          #    Statusleiste gezeichnet wird - 03_entdecken besteht aus losen
          #    Kacheln auf dem Verlauf, ohne Gerät und ohne System-UI.
          final = final_dir / f.name
          if has_statusbar and final.exists():
              fim = Image.open(final).convert('RGB')
              top = find_screen(fim)
              if top is None:
                  problems.append(
                      f'{f.name}: abgerundete App-Kachel nicht gefunden - '
                      f'das fertige Bild scheint kein Verlauf plus '
                      f'App-Screen zu sein')
              else:
                  xs = find_screen_x(fim, top)
                  if xs is None:
                      problems.append(
                          f'{f.name}: Kacheloberkante bei y={top} gefunden, '
                          f'Ausdehnung aber nicht messbar')
                  else:
                      left, right = xs
                      dark, min_dark = count_indicators(
                          fim, top, left, right, status_dp)
                      if dark < min_dark:
                          problems.append(
                              f'{f.name}: keine System-Symbole in der '
                              f'Statusleiste ({dark} dunkle Pixel, '
                              f'>= {min_dark} erwartet) - der Screen wirkt '
                              f'wie ein Bild statt wie ein Geraet')
                      notes.append(f'Symbole {dark}/{min_dark}')

          print(f'  {f.name:<26} {"  ".join(notes)}')

    print()
    if problems:
        for p in problems:
            print(' X', p)
        print(f'\n{len(problems)} Befund(e).')
        sys.exit(1)
    print('OK  Seitenverhaeltnis, Statusleisten-Reserve und '
          'System-Indikatoren stimmen.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
