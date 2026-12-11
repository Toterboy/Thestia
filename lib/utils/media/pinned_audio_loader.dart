import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
// ignore: depend_on_referenced_packages
import 'package:http/io_client.dart' show IOClient;
import 'package:path_provider/path_provider.dart';

import 'package:thestia/utils/security/cert_pinning.dart';

/// Lädt Audiodaten über den **gepinnten** Client und stellt sie dem
/// Player als lokale Datei zur Verfügung.
///
/// WARUM (Security-Audit Teil 2, 08.12.2026): `setUrl`/`setAudioSource`
/// spielen über ExoPlayer/AVPlayer - und die hängen am
/// System-Trust-Store. Das Zertifikat-Pinning der App gilt damit für
/// Audio-Streams NICHT: genau die im Pinning-Threat-Model benannte
/// nachinstallierte Fremd-CA (MDM, Stalkerware) kann den Stream
/// abhören oder manipulieren. Bilder laufen längst über
/// [PinnedNetworkImage], Audio bis hierher nicht.
///
/// Der Weg: die Bytes kommen über `CertPinning.pinnedHttpClient`
/// (eigener Trust mit den gepinnten Zertifikaten) und werden als
/// lokale Datei abgespielt - dasselbe Muster wie bei den
/// Sprachnachrichten. Die Datei bleibt im Temp-Verzeichnis des
/// Geräts; sie wird beim nächsten Laden derselben Kennung ersetzt.
class GepinnteAudio {
  GepinnteAudio._();

  /// Austauschbar für Tests: der echte Abruf braucht Netz und Pinning,
  /// im Widget-Test würde er ins Leere laufen.
  @visibleForTesting
  static Future<Uint8List> Function(String url)? testAbruf;

  /// Austauschbar für Tests: der Pfad-Aufruf (path_provider) braucht
  /// einen Platform-Channel - in Widget-Tests wartet er auf einen Pump,
  /// der während des Ladens nicht kommt. Ein fester Temp-Ordner umgeht
  /// das (und nur das - die Produktion nutzt weiter path_provider).
  @visibleForTesting
  static String? testOrdner;

  /// Holt die Bytes und schreibt sie in eine Temp-Datei.
  /// Liefert den Dateipfad für `setFilePath`.
  static Future<String> ladeDatei(
    String url, {
    String kennung = 'audio',
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final bytes = await hole(url, timeout: timeout);
    final basis = testOrdner ?? (await getTemporaryDirectory()).path;
    final datei = File('$basis${Platform.pathSeparator}pinned_$kennung.bin');
    // SYNCHRON: die Datei ist klein (wenige MB), und ein asynchroner
    // Schreibvorgang hängt in Widget-Tests in der FakeAsync-Zone -
    // dort käme der Abschluss nie an und das Laden bliebe stehen.
    datei.writeAsBytesSync(bytes, flush: true);
    return datei.path;
  }

  /// Die Bytes selbst (gepinnt oder über den Test-Ersatz).
  static Future<Uint8List> hole(
    String url, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final ersatz = testAbruf;
    if (ersatz != null) return ersatz(url);
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') {
      // Nur HTTPS - ohne ließe sich das Pinning gar nicht anwenden.
      throw StateError('Audio-URL ist nicht https');
    }
    final antwort = await IOClient(CertPinning.pinnedHttpClient(uri.host))
        .get(uri)
        .timeout(timeout);
    if (antwort.statusCode != 200) {
      throw StateError('Audio nicht lesbar (${antwort.statusCode})');
    }
    return antwort.bodyBytes;
  }
}
