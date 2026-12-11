// Die Lichtbox, der Ausblick auf v0.12 und die Enthüll-Animation der
// Website thestia.de (02.12.2026).
//
// ANLASS: Eigene Testgruppe für die drei neuen Website-Features des
// Betreibers ("Screenshots groß machen", "vielleicht Animationen",
// "bald kommt mit v0.12 die Webapp") - und eigene DATEI, weil die
// Gruppe web_pages_test.dart über die Grenze von 1000 Zeilen gedrückt
// hätte (test/technical/code_datei_groessen_test.dart meldete 1009
// Zeilen). Die übrigen Web-Tests bleiben dort.
//
// WAS HIER GEPRÜFT WIRD: die Statisch-Reste der Features (echtes
// JS-Verhalten bräuchte einen Browsertest, den es nicht gibt) - der
// ausführliche Stand steht im Gruppenkommentar unten.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Publish-Verzeichnis für thestia.de.
final Directory assets = Directory('${Directory.current.path}/passkey-assets');

/// Die Seite MIT ihren ausgelagerten Skripten.
///
/// SECURITY-AUDIT TEIL 3: Die CSP erlaubt kein 'unsafe-inline' mehr -
/// was früher im <script>-Block der HTML-Datei stand, liegt jetzt in
/// head-schalter.js und seiten-funktionen.js (Reihenfolge: erst der
/// Kopf-Schalter, dann die Seiten-Funktionen).
String seiteMitSkripten(String name) {
  final html = File('${assets.path}/$name').readAsStringSync();
  final ordner = name.contains('/') ? '${name.split('/').first}/' : '';
  final puffer = StringBuffer(html);
  for (final js in ['head-schalter.js', 'seiten-funktionen.js']) {
    puffer.write('\n');
    puffer.write(File('${assets.path}/$ordner$js').readAsStringSync());
  }
  return puffer.toString();
}

void main() {
  // ==== Lichtbox, Ausblick und Animation (02.12.2026) ==================
  //
  // NUTZERWUNSCH (Betreiber): "Auf der Website soll man die Screenshots
  // groß machen können", "vielleicht ... Animationen", "bald kommt mit
  // v0.12 die Webapp".
  //
  // WAS HIER GEPRÜFT WIRD - statisch, denn echtes JS-Verhalten
  // bräuchte einen Browsertest, den es in diesem Projekt nicht gibt:
  //   * die Lichtbox ist in beiden Sprachen vollständig eingebaut,
  //   * jede Kachel zeigt auf eine vorhandene Bilddatei - Galerie-
  //     Kacheln unter 200 KB, Großansichten unter 450 KB (Grenze
  //     MAX_DATEI_GROSS in tool/checks/check_web_payload.py),
  //   * das Dialog-Bild trägt ALT und KEIN statisches src (sonst
  //     wandert es in die Reihenfolge-Prüfung und auf der englischen
  //     Seite stünden deutsche Bilder),
  //   * der Ausblick nennt Version 0.12 und sagt ausdrücklich KEINE
  //     Termine zu,
  //   * die Enthüll-Animation versteckt nur unter "js-anim" - ohne
  //     JavaScript oder mit abgeschalteter Bewegung ist alles sofort
  //     da - und ihr Skript läuft VOR sendToApp.
  group('Lichtbox, Ausblick und Animation (02.12.2026)', () {
    const beideSeiten = ['index.html', 'en/index.html'];

    test('die Lichtbox ist in beiden Sprachen eingebaut', () {
      for (final name in beideSeiten) {
        final html = seiteMitSkripten(name);

        expect(
          html,
          contains('<dialog class="lichtbox" id="lichtbox"'),
          reason: '$name: die Lichtbox fehlt.',
        );
        // ZWEI BUGS VOM 02.12.2026, die dieser Wächter nie wieder
        // zulässt:
        // 1. Der Rahmen-Wrapper fehlte im Markup (CSS-Regel da, Element
        //    nicht) - die Figur stand links, die Pfeile griffen ins
        //    Leere, das Bild war nicht mittig.
        expect(
          html,
          contains('<div class="lichtbox-rahmen">'),
          reason:
              '$name: der Rahmen-Wrapper fehlt - ohne ihn steht das Bild '
              'nicht mittig und die Pfeile neben dem Bild.',
        );
        // 2. Die Bildunterschrift wurde roh verkettet
        //    ("SubstanzPersönlichkeit") - der Trenner entsteht im
        //    Skript aus dem <strong>-Titel.
        expect(
          html,
          contains('DER TRENNER (02.12.2026'),
          reason: '$name: die Bildunterschrift braucht ihren Trenner.',
        );
        for (final id in const [
          'lichtbox-zu',
          'lichtbox-zurueck',
          'lichtbox-vor',
          'lichtbox-bild',
          'lichtbox-text',
        ]) {
          expect(
            html,
            contains('id="$id"'),
            reason: '$name: das Element $id fehlt.',
          );
        }

        // Die acht Galerie-Kacheln sind Buttons mit Großansichts-Ziel.
        expect(
          RegExp('class="bild-knopf"').allMatches(html).length,
          8,
          reason: '$name: acht Kachel-Buttons erwartet.',
        );
        expect(
          RegExp('data-gross="([^"]+)"').allMatches(html).length,
          8,
          reason: '$name: acht Großziele erwartet.',
        );

        // Das Dialog-Bild hat ALT, aber KEIN statisches src.
        expect(
          RegExp('<img id="lichtbox-bild"[^>]*src=').hasMatch(html),
          isFalse,
          reason:
              '$name: ein src im Dialog würde in die Reihenfolge-Prüfung '
              'der Kacheln wandern - den Pfad setzt das Skript beim '
              'Öffnen.',
        );
        expect(
          RegExp('<img id="lichtbox-bild" alt="[^"]+"').hasMatch(html),
          isTrue,
          reason: '$name: das Dialog-Bild braucht einen Alt-Text.',
        );

        // Alle drei Steuer-Knöpfe tragen aria-label (ihr Inhalt ist
        // nur ein SVG - für Screenreader ohne Text stumm).
        for (final id in const [
          'lichtbox-zu',
          'lichtbox-zurueck',
          'lichtbox-vor',
        ]) {
          expect(
            RegExp('<button[^>]*id="$id"[^>]*aria-label="[^"]+"')
                .hasMatch(html),
            isTrue,
            reason: '$name: der Knopf $id braucht ein aria-label.',
          );
        }
      }
    });

    test('jede Kachel und jede Großansicht zeigt auf eine vorhandene '
        'Bilddatei unter ihrer Grenze', () {
      for (final name in beideSeiten) {
        // Die Pfade sind RELATIV zur Seite (auf /en/ die englischen
        // Bilder) - dieselbe Regel wie bei den Kacheln selbst.
        final basis = name.startsWith('en/') ? 'en/' : '';
        final html = seiteMitSkripten(name);
        final kacheln = RegExp('src="(screenshots/[^"]+)"')
            .allMatches(html)
            .map((m) => m.group(1)!)
            .toList();
        final gross = RegExp('data-gross="([^"]+)"')
            .allMatches(html)
            .map((m) => m.group(1)!)
            .toList();
        expect(
          kacheln.length + gross.length,
          16,
          reason: '$name: acht Kacheln plus acht Großansichten.',
        );
        // GALERIE-KACHELN: werden mit der Seite geladen (loading=lazy),
        // bleiben deshalb unter der Publish-Grenze von 200 KB
        // (tool/checks/check_web_payload.py MAX_DATEI).
        for (final ziel in kacheln) {
          final bild = File('${assets.path}/$basis$ziel');
          expect(bild.existsSync(), isTrue, reason: 'Bild fehlt: $ziel');
          final kb = bild.lengthSync() / 1024;
          expect(
            kb,
            lessThan(200),
            reason: '$ziel wiegt $kb KB - ueber der Publish-Grenze.',
          );
        }
        // `GROSSANSICHTEN`: erst per Klick geladen (`data-gross`), deshalb
        // eigene, höhere Grenze - 450 KB, weil die Quelle seit dem
        // dpr-6-Render 2160 px breit ist und der Zoom auf Retina ohne
        // die Pixel unscharf bleibt (05.12.2026). Gleicher Wert wie
        // MAX_DATEI_GROSS im Payload-Prüfer.
        for (final ziel in gross) {
          final bild = File('${assets.path}/$basis$ziel');
          expect(bild.existsSync(), isTrue, reason: 'Bild fehlt: $ziel');
          final kb = bild.lengthSync() / 1024;
          expect(
            kb,
            lessThan(450),
            reason:
                '$ziel wiegt $kb KB - ueber der Grenze fuer '
                'Großansichten (450 KB).',
          );
        }
      }
    });

    test('der Ausblick nennt Version 0.12 und keine Termine', () {
      final de = File('${assets.path}/index.html').readAsStringSync();
      final en = File('${assets.path}/en/index.html').readAsStringSync();

      expect(de, contains('Version 0.12'));
      expect(
        de,
        contains('keine Terminzusagen'),
        reason: 'Die Karte darf keine Termine zusagen.',
      );
      expect(en, contains('version 0.12'));
      expect(
        en,
        contains('no promises about dates'),
        reason: 'The English card must not promise dates either.',
      );
      for (final html in [de, en]) {
        expect(html, contains('class="ausblick"'));
        expect(
          html,
          contains('Toterboy/Thestia/blob/main/ROADMAP.md'),
          reason:
              'Der Verweis gehört zur echten Roadmap - nicht zu einer '
              'erfundenen Demo oder einem Starttermin.',
        );
      }
    });

    test('die Animation startet nur mit Zustimmung und ohne JS-Verstecken', () {
      for (final name in beideSeiten) {
        final html = seiteMitSkripten(name);

        // Die versteckende Regel ist an js-anim gebunden ...
        expect(html, contains('.js-anim .anim { opacity: 0'));
        // ... und es gibt KEINE freistehende Versteck-Regel für .anim
        // (sonst bliebe der Inhalt ohne JavaScript unsichtbar).
        final ohneScope = html.replaceAll('.js-anim .anim', '');
        expect(
          RegExp(r'\.anim\s*\{[^}]*opacity:\s*0').hasMatch(ohneScope),
          isFalse,
          reason:
              'Ohne js-anim darf die Seite nichts verstecken - sonst ist '
              'bei deaktiviertem JavaScript gar nichts zu sehen.',
        );

        // js-anim wird NUR bei IntersectionObserver UND ungehinderter
        // Bewegung gesetzt.
        expect(html, contains('prefers-reduced-motion: reduce'));
        expect(html, contains("IntersectionObserver' in window"));

        // Das Enthüll-Skript steht VOR sendToApp - ein späterer Fehler
        // im Skriptblock könnte sonst alles versteckt lassen.
        final iAnim = html.indexOf("querySelectorAll('.anim')");
        final iSend = html.indexOf('function sendToApp');
        expect(
          iAnim,
          greaterThan(0),
          reason: '$name: das Enthüll-Skript fehlt.',
        );
        expect(iSend, greaterThan(0));
        expect(
          iAnim,
          lessThan(iSend),
          reason:
              'Die Enthüll-Animation muss VOR den übrigen Skripten '
              'stehen (Failsafe).',
        );
      }
    });
  });
}
