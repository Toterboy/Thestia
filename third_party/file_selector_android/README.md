# file_selector_android (Thestia-Fork)

Geforkt am 18.12.2026 von pub.dev `file_selector_android 0.5.2+11`
(= aktuellste Version, der Upstream hat das Problem nicht behoben).

WARUM: Das Plugin kopiert die vom Nutzer gewaehlte Datei in den App-
Cache (FileUtils.copy) - und zwar im Ergebnis-Callback des Pickers,
also auf dem HAUPT-THREAD. Bei grossen Dateien (mehrere GB, z. B.
GGUF-KI-Modelle) friert die App ein und Android killt sie (ANR). Der
Patch in `FileSelectorApiImpl.java` (siehe THESTIA-PATCH) verlagert
die Kopie in einen Hintergrund-Thread und liefert das Ergebnis wieder
auf dem Haupt-Thread.

Wenn upstream ein Update bringt: pruefen, ob die Kopie dort schon im
Hintergrund laeuft - dann kann der Fork zurueck auf pub.dev.

---

# file\_selector\_android

The Android implementation of [`file_selector`][1].

## Usage

This package is [endorsed][2], which means you can simply use `file_selector`
normally. This package will be automatically included in your app when you do,
so you do not need to add it to your `pubspec.yaml`.

However, if you `import` this package to use any of its APIs directly, you
should add it to your `pubspec.yaml` as usual.

[1]: https://pub.dev/packages/file_selector
[2]: https://flutter.dev/to/endorsed-federated-plugin
