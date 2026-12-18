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

THESTIA-PATCH 3 + 4 (18.12.2026): KEINE Ganz-Datei-Allokation mehr.

NUTZERBEFUND: "Der Import ist fehlgeschlagen: java.lang.Exception:
Failed to read file: content://com.android.providers.downloads...
(java.lang.OutOfMemoryError: failed to allocate a 1099627824 byte
allocation ... Growth limit 268435456.)"

URSACHE: `FileSelectorApiImpl.toFileResponse` las die KOMPLETTE
gewaehlte Datei in einen byte-Puffer (`new byte[size]` +
`DataInputStream.readFully`), um sie in `FileResponse.bytes` an Dart
zu uebergeben. Die Allokation war EXAKT so gross wie die Datei
(1099627824 Bytes = die 1,1-GB-GGUF-Datei) - nicht der Speicher des
Telefons war das Problem, sondern der Java-Heap der App (Growth
Limit 256 MB). Zusaetzlich wurde der Puffer beim Senden durch den
Nachrichten-Kanal ein zweites Mal kopiert. Und: `cursor.getInt`
lieferte fuer Dateien ueber 2 GB eine ueberlaufene Groesse.

DER FIX:
  * toFileResponse allokiert keinen Datei-Puffer mehr. `bytes` bleibt
    leer - die Datei liegt zu diesem Zeitpunkt bereits als gestreamte
    Kopie im App-Cache (FileUtils.copy mit 4-KB-Puffer), das ist die
    einzige Datenquelle.
  * Die Dart-Seite baut das XFile deshalb dateibasiert
    (`XFile(file.path)` statt `XFile.fromData(file.bytes)`): gelesen
    wird von der Cache-Kopie, und zwar nur so viel, wie gerade
    gebraucht wird.
  * `size` wird per `getLong` gelesen (THESTIA-PATCH 4), damit
    GGUF-Modelle ueber 2 GB korrekt gemeldet werden.

WARUM HIER UND NICHT IM PUB-CACHE: Das Verhalten steckt im Plugin
(Auswahl/Kopie des Dokuments), das Paket ist bereits als Fork
gebunden - deshalb wird hier gepatcht.

THESTIA-PATCH 5 (18.12.2026): Der Ergebnis-Weg von openFile
(Hintergrund-Thread + Rueckmeldung auf dem Haupt-Thread, PATCH 1+2)
laeuft ueber die Fabrik (NativeObjectFactory.newExecutor /
.postToMain). Im reinen JUnit-Test gibt es keinen Android-Haupt-Loop
- "Handler(Looper.getMainLooper()).post" war dort ein Stub ohne
Wirkung, der Ergebnis-Callback kam nie an und die openFile-Tests
scheiterten grundsaetzlich. Im Test wird der Weg deshalb synchron
ausgefuehrt, in der App bleibt er unveraendert (Hintergrund +
Haupt-Thread). Gemessen: 8/8 Tests gruen.

Wenn upstream ein Update bringt: pruefen, ob `toFileResponse` dort
immer noch die ganze Datei einliest (`new byte[size]`) - dann bleibt
der Fork noetig.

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
