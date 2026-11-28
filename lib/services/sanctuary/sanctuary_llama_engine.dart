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
  SanctuaryLlamaEngine({LlamaController? controller})
    : _controller = controller ?? LlamaController();

  /// Die Brücke zum nativen Teil.
  final LlamaController _controller;

  /// Läuft die Engine gerade? (dann darf kein zweites Modell laden)
  bool _laeuft = false;

  @override
  bool get verfuegbar {
    if (kIsWeb) return false;
    // DER WEG: Der Fork baut nur für arm64. Auf allen anderen
    // Plattformen gibt es die Bibliothek nicht - das muss die App
    // wissen, bevor sie es versucht.
    if (Platform.isAndroid) return true;
    return false;
  }

  @override
  Future<void> laden(
    String pfad, {
    required int threads,
    required int kontext,
  }) async {
    if (!verfuegbar) throw SanctuaryEngineFehler.keineBibliothek;
    if (_laeuft) return;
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
    } on Exception {
      throw SanctuaryEngineFehler.ladenFehlgeschlagen;
    }
  }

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
