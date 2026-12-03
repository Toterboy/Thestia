/// Audit M-21: Explizites EXIF-/Metadaten-Scrubbing vor Upload/Versand.
///
/// Bisher war das Strippen nur eine implizite Folge der Re-Encoding-
/// Parameter von image_picker/image_cropper. Ein Plugin-Update oder ein
/// neuer Codepfad hätte GPS-Koordinaten, Geräteinfos und Zeitstempel
/// aus den Original-Bildern an Matches/Bug-Reports durchgereicht.
///
/// Diese Funktion dekodiert das Bild und encodiert es NEU - dabei gehen
/// sämtliche Metadaten verloren. Rückgabe `null` = nicht dekodierbar
/// (fail-closed: Der Aufrufer sendet dann NICHTS statt der Originalbytes).
///
/// FREEZE-FIX (v0.8.1): Decode + Encode eines Vollbild-Fotos im pure-Dart
/// `image`-Package dauert auf dem Handy MEHRERE SEKUNDEN. Bisher lief das
/// synchron im UI-Thread (App "hängt sich auf", Android-ANR beim
/// Chat-Bild-Versand/Profilbild-Pick). Jetzt läuft die komplette
/// Verarbeitung in einem Hintergrund-Isolate.
///
/// SICHERHEIT (Audit 2026-09-26): Die Bytes stammen aus E2E-entschlüsselten
/// Chat-Bildern eines Gegenübers - also aus dem Internet. Vor dem Decode wird
/// deshalb ein Budget geprüft: eine winzige Datei mit riesiger Bildgröße
/// (Decompression-Bomb) würde sonst den kompletten Bitmap-Speicher des
/// Isolates belegen. `image` 4.10.x ist zudem deutlich robuster gegen
/// fehlerhafte EXIF-Sub-IFDs (RangeError → Isolate-Tod).
library;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:thestia/services/chat/signal_envelope.dart';
import 'package:thestia/utils/common/best_effort.dart';

/// Maximale Eingabegröße für das Scrubbing (24 MB).
///
/// Legt die Obergrenze für den dekodierten Speicher fest: RGBA braucht
/// 4 Byte/Pixel, ein 24-MB-JPEG kann auf ~150 MP entpacken (>600 MB).
const int kMaxScrubBytes = 24 * 1024 * 1024;

/// Maximale Kantenlänge des dekodierten Bildes.
const int kMaxScrubDimension = 8192;

/// Maximale Pixelzahl (Punktzahl) des dekodierten Bildes.
///
/// 24 MP reicht für jedes Profilfoto/Chat-Bild und begrenzt den Bitmap auf
/// ~96 MB RGBA. Bewusst großzügig, damit keine legitimen Fotos abgewiesen
/// werden.
const int kMaxScrubPixels = 24 * 1000 * 1000;

Future<Uint8List?> stripImageMetadata(Uint8List bytes, {int jpegQuality = 88}) {
  // Byte-Limit VOR allem anderen: der Aufrufer soll ein klares `null`
  // bekommen und nicht in einen OOM des Isolates laufen.
  if (bytes.isEmpty || bytes.length > kMaxScrubBytes) {
    return Future<Uint8List?>.value();
  }
  return compute(_stripSync, (bytes, jpegQuality));
}

/// Reine (isolate-sichere) Arbeitsfunktion ohne Flutter-Bezug.
Uint8List? _stripSync((Uint8List, int) args) {
  final (bytes, jpegQuality) = args;
  try {
    if (bytes.isEmpty || bytes.length > kMaxScrubBytes) {
      return null;
    }

    final decoder = img.findDecoderForData(bytes);
    if (decoder == null) {
      return null; // Kein bekanntes Bildformat - verweigere Verarbeitung.
    }

    // Bounding-Box VOR dem vollständigen Decode lesen (der Decoder
    // allokiert bei `decode` sofort die Bitmap). Steht kein
    // `startDecode` zur Verfügung, greift der Größen-Check danach.
    final dimensions = _probeDimensions(decoder, bytes);
    if (!_withinBudget(dimensions)) {
      return null;
    }

    final image = decoder.decode(bytes);
    if (image == null) {
      return null; // Dekodierung fehlgeschlagen - verweigere Verarbeitung.
    }

    // Nach dem Decode nochmals prüfen: Manche Formate liefern erst hier
    // die echten Dimensionen.
    if (!_withinBudget((image.width, image.height))) {
      return null;
    }

    // Format beibehalten: JPEG bleibt JPEG (Fotos), alles andere PNG.
    final isJpegSource =
        bytes.length > 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF;

    final encoded = isJpegSource
        ? img.encodeJpg(image, quality: jpegQuality)
        : img.encodePng(image);

    return Uint8List.fromList(encoded);
  } catch (e) {
    // Ein Decoder-Absturz (RangeError bei kaputten EXIF-Sub-IFDs) darf den
    // Isolate nicht töten - fail-closed, es wird nichts Originales gesendet.
    return null;
  }
}

/// Liest (wenn der Decoder es anbietet) die Bildgröße, ohne die Bitmap zu
/// allokieren. Gibt `(0, 0)` zurück, wenn der Decoder das nicht kann.
(int, int) _probeDimensions(img.Decoder decoder, Uint8List bytes) {
  // Manche Formate werfen hier; dann greift der Check nach dem Decode.
  final start = bestEffortOrSync(
    'decoder.startDecode',
    () => decoder.startDecode(bytes),
    null,
  );
  if (start != null) {
    return (start.width, start.height);
  }
  return (0, 0);
}

bool _withinBudget((int, int) dims) {
  final (width, height) = dims;
  if (width <= 0 || height <= 0) {
    // Unbekannt: nach dem Decode wird nochmals geprüft.
    return true;
  }
  if (width > kMaxScrubDimension || height > kMaxScrubDimension) {
    return false;
  }
  return width * height <= kMaxScrubPixels;
}

// ===========================================================================
// PUNKT 4 der Betreiber-Liste (03.12.2026): "Bilder in Chats laden
// nicht richtig".
//
// DIE URSACHE: Die Gegenseite verwirft jede E2E-Hülle über
// [maxSignalEnvelopeBytes] (512 KB). Die Hülle enthält das Bild als
// base64 (Faktor 4/3) PLUS Verschlüsselungs-Überkopf PLUS JSON - ein
// 2048-px-Foto bei Qualität 70 liegt locker darüber. Der Empfänger
// verwirft dann still (Meldezeile in der Diagnose), der Absender sieht
// seine Vorschau trotzdem: für den Nutzer sieht es so aus, als würde
// das Bild beim Partner nicht laden.
//
// DESHALB: Beim Senden wird das Bild in das Budget GEZWUNGEN - erst
// die Qualität senken, dann verkleinern, bis die geschätzte Hülle
// sicher passt. Der Empfänger-Check bleibt unangetastet (er ist ein
// Schutz), nur der Absender hält sich jetzt daran.
// ===========================================================================

/// Geschätzte Größe der E2E-Hülle für [bildBytes] Rohdaten.
///
/// Rechnung: base64 = 4/3 der Bytes, das Signal-Paket legt rund 128 Byte
/// Überkopf (IV, HMAC, Header) drauf, die JSON-Hülle selbst rund
/// 256 Byte. Der Schätzwert liegt bewusst ein wenig ÜBER der Wahrheit -
/// lieber ein etwas zu kleines Bild als eine verworfene Nachricht.
int schatzeChatHuelleBytes(int bildBytes) {
  final cipher = bildBytes + 128;
  final base64 = 4 * ((cipher + 2) ~/ 3);
  return base64 + 256;
}

/// Passt das Rohbyte in die Hülle der Gegenseite?
bool passtInChatBudget(
  int bildBytes, {
  int maxEnvelopeBytes = maxSignalEnvelopeBytes,
}) => schatzeChatHuelleBytes(bildBytes) < maxEnvelopeBytes;

/// Das größte Rohbyte, das sicher in die Hülle passt (mit Rand).
///
/// Umkehrung von [schatzeChatHuelleBytes] -16 Byte Sicherheitsrand,
/// damit die Schätzung mit den echten Überkopf-Zahlen niemals knapp
/// danebenliegt.
int maxRohbytesFuerChatHuelle(int maxEnvelopeBytes) {
  final cipher = ((maxEnvelopeBytes - 256) * 3) ~/ 4 - 2;
  return cipher - 128 - 16;
}

/// Erzwingt das Versand-Budget für ein Chat-Bild.
///
/// Der NORMALFALL ist der schnelle Weg ohne jede Rechenarbeit: passt das
/// Bild ohnehin, kommen die Bytes unverändert zurück. Nur ein zu
/// großes Bild wird in einem Hintergrund-Isolate umgearbeitet - erst
/// die JPEG-Qualität senken, dann verkleinern, bis die geschätzte Hülle
/// sicher unter [maxEnvelopeBytes] bleibt.
///
/// Rückgabe `null` = nicht darstellbar (nicht dekodierbar oder auch in
/// acht Stufen zu groß) - der Aufrufer meldet das dem Nutzer, statt ein
/// Bild zu senden, das die Gegenseite verwirft.
Future<Uint8List?> passeBildInChatBudget(
  Uint8List bytes, {
  int maxEnvelopeBytes = maxSignalEnvelopeBytes,
  int jpegQuality = 70,
}) {
  if (bytes.isEmpty || bytes.length > kMaxScrubBytes) {
    return Future<Uint8List?>.value();
  }
  if (passtInChatBudget(bytes.length, maxEnvelopeBytes: maxEnvelopeBytes)) {
    // Der Normalfall: unverändert weiterreichen (kein zweites
    // Re-Encodieren, kein Isolat-Sprung).
    return Future<Uint8List?>.value(bytes);
  }
  return compute(_passeChatBudgetSync, (bytes, maxEnvelopeBytes, jpegQuality));
}

/// Reine (isolate-sichere) Arbeitsfunktion ohne Flutter-Bezug.
Uint8List? _passeChatBudgetSync((Uint8List, int, int) args) {
  final (bytes, grenze, startQualitaet) = args;
  try {
    if (bytes.isEmpty || bytes.length > kMaxScrubBytes) return null;

    final decoder = img.findDecoderForData(bytes);
    if (decoder == null) return null;
    final dimensions = _probeDimensions(decoder, bytes);
    if (!_withinBudget(dimensions)) return null;

    final bild = decoder.decode(bytes);
    if (bild == null) return null;
    if (!_withinBudget((bild.width, bild.height))) return null;

    var qualitaet = startQualitaet;
    var faktor = 1.0;
    for (var versuch = 0; versuch < 8; versuch++) {
      final arbeit = faktor > 0.999
          ? bild
          : img.copyResize(
              bild,
              width: _sicher((bild.width * faktor).round()),
              interpolation: img.Interpolation.average,
            );
      final raus = img.encodeJpg(arbeit, quality: qualitaet);
      if (passtInChatBudget(raus.length, maxEnvelopeBytes: grenze)) {
        return Uint8List.fromList(raus);
      }
      // Erst Qualität senken (kaum sichtbar), dann verkleinern
      // (sichtbar, aber besser als eine nie ankommende Nachricht).
      if (qualitaet > 40) {
        qualitaet -= 12;
      } else {
        faktor *= 0.7;
      }
    }
    return null;
  } catch (_) {
    // Ein Decoder-Absturz darf das Isolat nicht töten - fail-closed:
    // nichts Senden ist besser als ein Bild, das die Gegenseite verwirft.
    return null;
  }
}

/// Hält einen positiven Wert minimal bei 1 (copyResize mag 0 nicht).
int _sicher(int wert) => wert < 1 ? 1 : wert;
