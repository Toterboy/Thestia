// Die Engine auf llama.cpp (Plan 0.11.0).
//
// DER WEG: Die Engine spricht mit dem lokalen Fork
// (third_party/llama_flutter_android) - der baut llama.cpp beim Bauen
// der App und legt die Version an EINER Stelle fest (der Release-Tag
// in der CMakeLists des Forks). Ein Update von llama.cpp ist damit
// eine Zeile und ein Neubau.
//
// DIE GRENZEN (ehrlich benannt):
//   * Die Bibliothek gibt es nur für arm64 (die 64-Bit-Geräte). Auf
//     einem 32-Bit-Gerät meldet die Engine "nicht verfügbar".
//   * Der Chat-Format-Vorlage folgt der Engine dem Dateinamen des
//     Modells ("gemma-3-4b-it..." -> die Gemma-Vorlage). Ein umbenanntes
//     Modell bekommt die Standardvorlage.
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:llama_flutter_android/llama_flutter_android.dart';

import 'package:thestia/services/sanctuary/sanctuary_engine.dart';

/// Die Engine auf llama.cpp.
class SanctuaryLlamaEngine implements SanctuaryEngine {
  SanctuaryLlamaEngine({LlamaController? controller, bool? verfuegbar})
    : _controller = controller ?? LlamaController(),
      // ignore: prefer_initializing_formals
      _verfuegbar = verfuegbar;

  /// Die Brücke zum nativen Teil.
  final LlamaController _controller;

  /// Die Antwort auf "läuft das hier?" (null = die Plattform prüfen).
  ///
  /// DER WEG: Der Test kann die Frage beantworten - auf dem Testrechner
  /// gibt es keine llama.cpp-Bibliothek, und ohne diese Möglichkeit
  /// wären die Fehlerwege (Speicher, fehlende Bibliothek) nicht prüfbar.
  final bool? _verfuegbar;

  /// Läuft die Engine gerade? (dann darf kein zweites Modell laden)
  bool _laeuft = false;

  @override
  bool get verfuegbar {
    // DER WEG: Der Fork baut nur für arm64. Auf allen anderen
    // Plattformen gibt es die Bibliothek nicht - das muss die App
    // wissen, bevor sie es versucht.
    if (_verfuegbar != null) return _verfuegbar;
    if (kIsWeb) return false;
    return Platform.isAndroid;
  }

  @override
  Future<void> laden(
    String pfad, {
    required int threads,
    required int kontext,
    int? groesseBytes,
  }) async {
    if (!verfuegbar) throw SanctuaryEngineFehler.keineBibliothek;
    if (_laeuft) return;
    // DER ARBEITSSPEICHER (28.11.2026): Bevor das Modell geladen wird,
    // prüft die Engine den freien RAM. Ein Modell passt nicht in einen
    // RAM, der schon voll ist - der Fehler käme sonst erst mitten im
    // Laden und ohne klare Ursache.
    final ram = await _freierRam();
    if (groesseBytes != null &&
        ram > 0 &&
        groesseBytes > (ram * 0.75).round()) {
      throw SanctuaryEngineFehler(
        'kein_arbeitsspeicher',
        'Der freie Arbeitsspeicher reicht für dieses Modell nicht '
            '(das Modell braucht rund ${_inMb(groesseBytes)} MB, frei sind '
            'rund ${_inMb(ram)} MB). Schließe andere Apps und versuche es '
            'noch einmal.',
      );
    }
    try {
      await _controller.loadModel(
        modelPath: pfad,
        threads: threads,
        contextSize: kontext,
      );
      _laeuft = true;
    } on MissingPluginException {
      // DER FALL: Die Bibliothek fehlt (ein 32-Bit-Gerät oder ein
      // Build ohne den nativen Teil).
      throw SanctuaryEngineFehler.keineBibliothek;
    } catch (fehler) {
      // DER WEG: "catch (Object)" und nicht "catch (Exception)" - auf
      // einem 32-Bit-Gerät fehlt die .so, und das wirft einen Error
      // (UnsatisfiedLinkError), keine Exception. Der Error wäre sonst
      // ungehandelt durchgerutscht.
      if (fehler is MissingPluginException) {
        throw SanctuaryEngineFehler.keineBibliothek;
      }
      throw SanctuaryEngineFehler.ladenFehlgeschlagen;
    }
  }

  /// Der freie Arbeitsspeicher in Bytes (0, wenn er sich nicht lesen
  /// lässt).
  ///
  /// DER WEG: Der native Teil liest ihn aus dem Android-System
  /// (ActivityManager). Schlägt das fehl, ist das kein Grund für einen
  /// Abbruch - dann lädt das Modell eben und meldet seinen Fehler.
  Future<int> _freierRam() async {
    try {
      final info = await _controller.detectGpu();
      return info.freeRamBytes > 0 ? info.freeRamBytes : 0;
    } catch (_) {
      return 0;
    }
  }

  /// Die Bytes als MB (für die Meldung).
  static String _inMb(int bytes) => '${(bytes / (1024 * 1024)).round()}';

  @override
  Stream<String> erzeuge(
    String systemPrompt,
    String nutzertext, {
    int maxTokens = 384,
    double temperatur = 0.7,
  }) {
    if (!_laeuft) {
      throw SanctuaryEngineFehler.ladenFehlgeschlagen;
    }
    return _controller.generateChat(
      messages: <ChatMessage>[
        ChatMessage(role: 'system', content: systemPrompt),
        ChatMessage(role: 'user', content: nutzertext),
      ],
      maxTokens: maxTokens,
      temperature: temperatur,
    );
  }

  @override
  Future<void> aufraeumen() async {
    if (!_laeuft) return;
    _laeuft = false;
    try {
      await _controller.dispose();
    } on Exception {
      // DER WEG: Das Aufräumen darf nie einen Fehler werfen - der
      // Speicher wird beim Beenden des Bildschirms ohnehin freigegeben.
    }
  }
}
