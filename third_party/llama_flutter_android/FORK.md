# Der lokale Fork: llama_flutter_android

Basis: **0.2.6** von pub.dev (`llama_flutter_android`), Lizenz **MIT**
(die Datei `LICENSE` liegt unverändert bei). Der Fork ändert den Code,
nicht die Lizenz.

## Wofür der Fork da ist

Die App soll ein GGUF-Modell **auf dem Gerät** laufen lassen (der
Sanctuary). Dafür braucht es llama.cpp als native Bibliothek. Das
Paket bringt beides mit - aber die llama.cpp-Version steckt als
25-Megabyte-Quellbaum im Paket.

## Die vier Änderungen

1. **Die llama.cpp-Version steht in einer Zeile.**
   In `android/CMakeLists.txt`:

   ```cmake
   set(LLAMA_CPP_TAG b10068)
   ```

   Der Wert ist der Release-Tag von llama.cpp. Ein Update von
   llama.cpp heißt: hier eine andere Zahl eintragen, neu bauen, fertig.
   Das Original holt llama.cpp als fest eingebauten Quellbaum - ein
   Update wäre ein Diff über 1600 Dateien.

2. **Der Build passt zum AGP 9 der App.** Das Original wendet das
   Kotlin-Plugin selbst an (`id("kotlin-android")`) und steht auf
   `compileSdk 35`. Der Flutter-Plugin-Loader wendet das Kotlin-Plugin
   aber selbst an, und das Nachjustieren des compileSdk nach der
   Auswertung scheitert mit *"It is too late to set compileSdk"*.

3. **Java und Kotlin auf 17**, wie die App (und die Kotlin-Plugin-
   Version auf die der App: 2.3.20).

4. **Nur Android.** Das Original nennt iOS mit, liefert aber eine
   Swift-Umsetzung mit, die einen eigenen llama.cpp-Bau braucht. Die
   App liefert den Android-Release.

## Was der Fork NICHT ändert

- Die JNI-Bridge (`android/src/main/cpp/jni_wrapper.cpp`) ist
  unverändert - sie ist gegen llama.cpp b10068 geschrieben, und der
  Fork holt genau diese Version.
- Die Dart-API (`lib/`) ist unverändert.

## Der Download beim Bauen

Der Fork lädt llama.cpp beim Bauen aus dem Netz
(`FetchContent`, flach: nur der Tag, kein vollständiger Verlauf). Für
den Bau wird also Internet gebraucht - wie beim Bauen jedes Pakets
aus pub.dev.

## Die Geräte

Der Fork baut nur für **arm64-v8a** (wie das Original). Auf einem
32-Bit-Gerät (armeabi-v7a) lässt sich kein Modell laden - die App sagt
das dann im Klartext.
