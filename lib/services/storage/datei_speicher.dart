import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Was beim Speichern einer Datei passiert ist.
enum DateiSpeicherArt {
  /// Die Datei liegt am gewählten Ort (der Name steht im Ergebnis).
  gespeichert,

  /// Der Nutzer hat den Speicherdialog abgebrochen. Das ist bewusst
  /// KEIN Fehler: Abbrechen ist eine erlaubte Entscheidung.
  abgebrochen,

  /// Dieses Gerät kann den direkten Weg nicht (z. B. iOS ohne
  /// Speicherdialog) - dort bleibt das Teilen-Menü der Weg.
  nichtMoeglich,

  /// Das Speichern ist fehlgeschlagen (Datei nicht beschreibbar, ...).
  fehlgeschlagen,
}

/// Das Ergebnis des Speicherns mit Namen der gespeicherten Datei.
class DateiSpeicherErgebnis {
  const DateiSpeicherErgebnis._(this.art, {this.name});

  /// Die Datei wurde gespeichert - [name] ist ihr Anzeigename.
  const DateiSpeicherErgebnis.gespeichert({required String name})
    : this._(DateiSpeicherArt.gespeichert, name: name);

  /// Der Nutzer hat abgebrochen (kein Fehler).
  const DateiSpeicherErgebnis.abgebrochen()
    : this._(DateiSpeicherArt.abgebrochen);

  /// Dieses Gerät bietet den direkten Weg nicht an.
  const DateiSpeicherErgebnis.nichtMoeglich()
    : this._(DateiSpeicherArt.nichtMoeglich);

  /// Das Speichern ist fehlgeschlagen.
  const DateiSpeicherErgebnis.fehlgeschlagen()
    : this._(DateiSpeicherArt.fehlgeschlagen);

  /// Was passiert ist.
  final DateiSpeicherArt art;

  /// Der Anzeigename der Datei (nur bei [DateiSpeicherArt.gespeichert]).
  final String? name;
}

/// Legt eine Datei direkt in den Dateien des Nutzers ab.
///
/// DER WEG (19.12.2026, NUTZERBEFUND): "Wenn ich die json haben will,
/// kann ich sie nur teilen und sehe keine Option sie in meinen Dateien
/// zu speichern. Zumindest nicht auf direktem Weg." Dieser Dienst ist
/// der direkte Weg - ohne Teilen-Menü.
///
/// SO FUNKTIONIERT ES JE GERÄT:
///   * Android: ein eigener Plattform-Kanal
///     ("thestia/datei_speicher", siehe MainActivity.kt) öffnet den
///     Datei-Speicherdialog des Systems (ACTION_CREATE_DOCUMENT) und
///     schreibt den Inhalt an den gewählten Ort. WARUM EIGEN UND NICHT
///     file_selector: Der Fork third_party/file_selector_android
///     implementiert getSaveLocation NICHT - eine Erweiterung dort wäre
///     Pigeon-Arbeit an generiertem Code. Der eigene Kanal ist klein
///     und bleibt in unserer Hand.
///   * Windows, Linux, macOS: der Speicherdialog des offiziellen
///     file_selector (getSaveLocation), danach schreibt die App die
///     Datei selbst.
///   * iOS: file_selector_ios kann keinen Speicherdialog - dort sagt
///     die Oberfläche, dass der Weg über das Teilen-Menü geht (dort
///     gibt es "In Dateien sichern").
///   * Web: kein direkter Weg - die Oberfläche zeigt den Inhalt an.
///
/// ABBRECHEN IST KEIN FEHLER: Der Nutzer darf den Speicherdialog
/// jederzeit schließen - das Ergebnis ist dann [DateiSpeicherArt.
/// abgebrochen] und die Oberfläche meldet weder Fehler noch Erfolg.
class DateiSpeicher {
  DateiSpeicher([MethodChannel? kanal])
    : _kanal = kanal ?? const MethodChannel('thestia/datei_speicher');

  /// Der Plattform-Kanal zu MainActivity.kt (nur Android).
  final MethodChannel _kanal;

  /// Speichert [inhalt] als Datei [dateiname] in den Dateien des
  /// Nutzers. [dialogName] beschriftet den Typ-Filter des
  /// Speicherdialogs (sichtbar für Screenreader, deshalb aus L10n).
  Future<DateiSpeicherErgebnis> sichern({
    required String dateiname,
    required String inhalt,
    required String dialogName,
    String mimeType = 'application/json',
  }) async {
    if (kIsWeb) return const DateiSpeicherErgebnis.nichtMoeglich();
    if (defaultTargetPlatform == TargetPlatform.android) {
      return _sichernUeberKanal(
        dateiname: dateiname,
        inhalt: inhalt,
        mimeType: mimeType,
      );
    }
    return _sichernUeberSpeicherDialog(
      dateiname: dateiname,
      inhalt: inhalt,
      dialogName: dialogName,
    );
  }

  /// Android: der eigene Kanal öffnet den System-Speicherdialog.
  ///
  /// Der Kanal antwortet mit dem Anzeigename der gespeicherten Datei,
  /// mit null bei Abbruch und mit einem Fehler, wenn das Schreiben
  /// nicht geklappt hat.
  Future<DateiSpeicherErgebnis> _sichernUeberKanal({
    required String dateiname,
    required String inhalt,
    required String mimeType,
  }) async {
    try {
      final name = await _kanal.invokeMethod<String>('sichern', {
        'name': dateiname,
        'inhalt': inhalt,
        'mimeType': mimeType,
      });
      if (name == null) return const DateiSpeicherErgebnis.abgebrochen();
      return DateiSpeicherErgebnis.gespeichert(name: name);
    } on MissingPluginException catch (e) {
      // Ohne Plattform-Code (z. B. im Test) gibt es den Weg nicht.
      if (kDebugMode) appLog('[DateiSpeicher] Kein Plattform-Code: $e');
      return const DateiSpeicherErgebnis.nichtMoeglich();
    } on PlatformException catch (e) {
      // SECURITY-AUDIT 08.12.2026 (L-22): Rohfehler nicht in die
      // Nutzeroberfläche - die Ursache bleibt im Log.
      if (kDebugMode) appLog('[DateiSpeicher] Speichern fehl: $e');
      return const DateiSpeicherErgebnis.fehlgeschlagen();
    }
  }

  /// Desktop: Speicherdialog über file_selector, danach selbst
  /// schreiben.
  Future<DateiSpeicherErgebnis> _sichernUeberSpeicherDialog({
    required String dateiname,
    required String inhalt,
    required String dialogName,
  }) async {
    FileSaveLocation? ziel;
    try {
      ziel = await getSaveLocation(
        suggestedName: dateiname,
        acceptedTypeGroups: [
          XTypeGroup(label: dialogName, extensions: const <String>['json']),
        ],
      );
    } on UnimplementedError catch (e) {
      // Dieses Gerät hat keinen Speicherdialog (z. B. iOS).
      if (kDebugMode) appLog('[DateiSpeicher] Kein Speicherdialog: $e');
      return const DateiSpeicherErgebnis.nichtMoeglich();
    } catch (e) {
      if (kDebugMode) {
        appLog('[DateiSpeicher] Speicherdialog fehlgeschlagen: $e');
      }
      return const DateiSpeicherErgebnis.fehlgeschlagen();
    }
    if (ziel == null) return const DateiSpeicherErgebnis.abgebrochen();
    try {
      final datei = File(ziel.path);
      await datei.writeAsString(inhalt, flush: true);
      return DateiSpeicherErgebnis.gespeichert(name: _dateiname(ziel.path));
    } catch (e) {
      if (kDebugMode) appLog('[DateiSpeicher] Schreiben fehl: $e');
      return const DateiSpeicherErgebnis.fehlgeschlagen();
    }
  }

  /// Der reine Dateiname eines Pfads (ohne Ordner) - für die Meldung
  /// "Datei gespeichert: {name}".
  static String _dateiname(String pfad) {
    final teile = pfad.split(RegExp(r'[\\/]'));
    return teile.isEmpty ? pfad : teile.last;
  }
}

/// Der Dienst zum Speichern von Dateien (im Test austauschbar).
final dateiSpeicherProvider = Provider<DateiSpeicher>((ref) {
  return DateiSpeicher();
});
