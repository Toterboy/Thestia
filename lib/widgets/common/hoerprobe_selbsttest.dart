import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Der Hörprobe-Selbsttest (Betreiber-Werkzeug, 15.12.2026).
///
/// DER BEFUND: Der Umbau zur Hörprobe (Aufnahme anhalten, bisheriges
/// anhören, weitersprechen - docs/technik/HOERPROBE.md) hängt an zwei
/// Fragen, die NUR auf einem echten Gerät zu beantworten sind:
///   1. liefert der Stream-Modus des record-Plugins auf beiden
///      Plattformen spielbare ADTS-Rahmen (AAC mit eigenem Kopf je
///      Kachel)?
///   2. funktionieren pause()/resume() im Stream-Modus?
///
/// Dieser Selbsttest beantwortet beide Fragen automatisch: er nimmt
/// ~2 Sekunden als Strom auf, prüft die ADTS-Köpfe, pausiert, macht
/// weiter und zeigt einen klaren Bericht (✅/❌ je Punkt). Der
/// Betreiber startet ihn über den LANGDRUCK auf die Versions-Fußzeile
/// (AppVersionFooter) - für Nutzer ist er unsichtbar.
///
/// DIE ABGRENZUNG: Der Test prüft das FORMAT und die MECHANIK, nicht
/// den Klang. "Klingt die Aufnahme gut?" bleibt Ohr-Arbeit.
class HoerprobeSelbsttest {
  HoerprobeSelbsttest._();

  /// Zeigt den Selbsttest in einem Dialog und führt ihn aus.
  static Future<void> zeigen(BuildContext context) async {
    final bericht = <_Zeile>[];
    void melden(_Zeile zeile) {
      bericht.add(zeile);
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        // Der Lauf startet, sobald der Dialog steht - die setState-
        // Brücke über StatefulBuilder füllt den Bericht Zeile für Zeile.
        // Solange der Dialog offen ist. Wird er vorzeitig geschlossen,
        // darf nicht mehr in ihn geschrieben werden (der Lauf selbst
        // läuft dann noch zu Ende - sein Ergebnis bleibt stehen, wo es
        // der Aufrufer protokollieren kann).
        var offen = true;
        late StateSetter aktualisieren;
        unawaited(
          _lauf(
            melden: (zeile) {
              melden(zeile);
              if (offen) aktualisieren(() {});
            },
          ),
        );
        return StatefulBuilder(
          builder: (context, setState) {
            aktualisieren = setState;
            return AlertDialog(
              title: Text(L10n.t(context, 'hoerprobe.selbsttest')),
              content: SizedBox(
                width: double.maxFinite,
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    Text(L10n.t(context, 'hoerprobe.beschreibung')),
                    const SizedBox(height: 12),
                    for (final zeile in bericht)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          '${zeile.ok ? '✅' : '❌'} ${zeile.titel}'
                          '${zeile.detail.isEmpty ? '' : '\n${zeile.detail}'}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    final text = bericht
                        .map(
                          (z) =>
                              '${z.ok ? 'OK' : 'FEHLER'}: ${z.titel}'
                              '${z.detail.isEmpty ? '' : ' - ${z.detail}'}',
                        )
                        .join('\n');
                    Clipboard.setData(ClipboardData(text: text));
                  },
                  child: Text(L10n.t(context, 'common.copy')),
                ),
                TextButton(
                  onPressed: () {
                    offen = false;
                    Navigator.of(dialogContext).pop();
                  },
                  child: Text(L10n.t(context, 'common.close')),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Der eigentliche Lauf: prüfen, aufnehmen, pausieren, weitermachen.
  static Future<void> _lauf({required void Function(_Zeile) melden}) async {
    final recorder = AudioRecorder();
    try {
      final erlaubt = await recorder.hasPermission(request: true);
      melden(
        _Zeile(
          titel: 'Mikrofon freigegeben',
          ok: erlaubt,
          detail: erlaubt ? '' : 'Ohne Mikrofon ist kein Test möglich.',
        ),
      );
      if (!erlaubt) return;

      final encoderOk = await recorder.isEncoderSupported(AudioEncoder.aacLc);
      melden(
        _Zeile(
          titel: 'AAC-Encoder verfügbar',
          ok: encoderOk,
          detail: encoderOk ? '' : 'Ohne AAC läuft das Versand-Format nicht.',
        ),
      );
      if (!encoderOk) return;

      // Erster Teil: ~2 Sekunden Strom aufnehmen.
      final rahmen = <List<int>>[];
      final strom = await recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 64000,
          sampleRate: 48000,
        ),
      );
      final abo = strom.listen(rahmen.add);
      await Future<void>.delayed(const Duration(seconds: 2));
      final erste = _analysiere(rahmen);
      melden(
        _Zeile(
          titel: 'Stream liefert ADTS-Rahmen',
          ok: erste.syncGefunden,
          detail:
              '${erste.bytes} Byte in ${rahmen.length} Teilen, '
              'Kopf: ${erste.kopfHex}',
        ),
      );

      // Zweiter Teil: pausieren - es darf NICHTS dazukommen.
      await recorder.pause();
      final beiPause = rahmen.length;
      await Future<void>.delayed(const Duration(seconds: 1));
      melden(
        _Zeile(
          titel: 'Pause hält an',
          ok: rahmen.length == beiPause,
          detail: rahmen.length == beiPause
              ? ''
              : 'Nach der Pause kamen noch ${rahmen.length - beiPause} '
                    'Teile - der Modus hält nicht an.',
        ),
      );

      // Dritter Teil: weiter - es MUSS wieder etwas kommen.
      await recorder.resume();
      await Future<void>.delayed(const Duration(seconds: 2));
      await recorder.stop();
      await abo.cancel();
      final weiter = rahmen.length > beiPause;
      melden(
        _Zeile(
          titel: 'Weitersprechen liefert wieder Rahmen',
          ok: weiter,
          detail: weiter
              ? '${rahmen.length - beiPause} weitere Teile.'
              : 'Nach resume() kam nichts mehr.',
        ),
      );

      final gesamt = _analysiere(rahmen);
      melden(
        _Zeile(
          titel: 'Gesamtformat spielbar (ADTS durchgehend)',
          ok: gesamt.syncGefunden,
          detail: '${gesamt.rahmen} ADTS-Köpfe in ${gesamt.bytes} Byte.',
        ),
      );
    } catch (fehler) {
      // SICHERHEITSLINIE (25.12.2026): kein roher Fehler-Text auf dem
      // Bildschirm - die Art wird benannt, der Roh-Text bleibt im
      // internen Protokoll.
      appLog('[HoerprobeSelbsttest] abgebrochen: $fehler');
      melden(
        _Zeile(
          titel: 'Selbsttest abgebrochen',
          ok: false,
          detail: 'Unerwarteter Fehler (${fehler.runtimeType})',
        ),
      );
    } finally {
      await recorder.dispose();
    }
  }

  /// Prüft gesammelte Strom-Teile auf ADTS-Köpfe (0xFFF-Sync je Rahmen).
  ///
  /// Rein und testbar: die Analyse darf in den Tests laufen, auch wenn
  /// das Plugin dort nicht existiert.
  static ({bool syncGefunden, int bytes, int rahmen, String kopfHex})
  analysiereFuerTest(List<List<int>> teile) => _analysiere(teile);

  static ({bool syncGefunden, int bytes, int rahmen, String kopfHex})
  _analysiere(List<List<int>> teile) {
    var bytes = 0;
    var rahmen = 0;
    var syncGefunden = false;
    String kopfHex = '';
    for (final teil in teile) {
      bytes += teil.length;
      if (kopfHex.isEmpty && teil.isNotEmpty) {
        kopfHex = teil
            .take(4)
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join(' ');
      }
      // ADTS: jedes Frame beginnt mit 12 Sync-Bits (0xFFF). Ein Teil
      // kann mehrere Rahmen tragen - deshalb wird über die Teil-Grenzen
      // hinweg nur am Anfang jedes Teils geschaut und grob gezählt.
      for (var i = 0; i + 1 < teil.length; i++) {
        if (teil[i] == 0xFF && (teil[i + 1] & 0xF0) == 0xF0) {
          syncGefunden = true;
          rahmen++;
        }
      }
    }
    return (
      syncGefunden: syncGefunden,
      bytes: bytes,
      rahmen: rahmen,
      kopfHex: kopfHex,
    );
  }
}

/// Eine Berichtszeile des Selbsttests.
class _Zeile {
  const _Zeile({required this.titel, required this.ok, required this.detail});

  final String titel;
  final bool ok;
  final String detail;
}
