// Das Umbenennen eines Modells (NUTZERWUNSCH 21.12.2026).
//
// DER NUTZERWUNSCH: "MODELL UMBENENNEN: kleines STIFT-SYMBOL in der
// Modelauswahl (Kopfzeilen-Blatt 'Modell und Rolle' und/oder
// Modell-Liste), Tippen öffnen Eingabe-Dialog (L10n DE+EN) - der
// eigene Name ersetzt den Dateinamen in der Anzeige (und bleibt
// gespeichert, pro Modell/Datei). Der ursprüngliche Dateiname darf
// als kleine Zusatzzeile sichtbar bleiben (Hilfe beim
// Wiedererkennen)."
//
// DER WEG: Ein kleiner Dialog mit EINEM Feld - der eigene Name steht
// schon darin (wer nichts ändert, behält ihn). Darunter bleibt der
// Dateiname stehen (wer nicht mehr weiß, welches Modell es war, sieht
// es hier). "Speichern" übernimmt den Namen, "Abbrechen" lässt alles
// wie es war. Ein LEERER Name setzt zurück auf die gewöhnliche
// Anzeige (Katalog-Name oder gekürzter Dateiname). Gespeichert wird
// der Name pro Modell/Datei (siehe
// SanctuaryModelleNotifier.umbenennen).
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';

/// Zeigt den Eingabe-Dialog zum Umbenennen.
///
/// Liefert den neuen Namen zurück (leer = zurücksetzen), null =
/// abgebrochen.
Future<String?> zeigeUmbenennenDialog(
  BuildContext context,
  SanctuaryModell modell,
) {
  return showDialog<String>(
    context: context,
    builder: (context) => SanctuaryUmbenennenDialog(modell: modell),
  );
}

/// Der Eingabe-Dialog zum Umbenennen (eigenes Widget für die Tests).
class SanctuaryUmbenennenDialog extends StatefulWidget {
  const SanctuaryUmbenennenDialog({required this.modell, super.key});

  /// Das Modell, das einen eigenen Namen bekommt.
  final SanctuaryModell modell;

  @override
  State<SanctuaryUmbenennenDialog> createState() =>
      _SanctuaryUmbenennenDialogState();
}

class _SanctuaryUmbenennenDialogState extends State<SanctuaryUmbenennenDialog> {
  /// Der Eingabe-Text (beginnt mit dem eigenen Namen, falls vorhanden).
  late final TextEditingController _feld;

  @override
  void initState() {
    super.initState();
    _feld = TextEditingController(text: widget.modell.eigenerName ?? '');
  }

  @override
  void dispose() {
    _feld.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(L10n.t(context, 'sanctuary.umbenennenTitel')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _feld,
            autofocus: true,
            maxLength: 40,
            decoration: InputDecoration(
              hintText: L10n.t(context, 'sanctuary.umbenennenFeld'),
              counterText: '',
            ),
          ),
          const SizedBox(height: 8),
          // DER DATEINAME BLEIBT SICHTBAR (NUTZERWUNSCH 21.12.2026):
          // "Hilfe beim Wiedererkennen".
          Text(
            L10n.tf(context, 'sanctuary.dateinameZeile', {
              'datei': widget.modell.name,
            }),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(L10n.t(context, 'sanctuary.abbrechen')),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_feld.text.trim()),
          child: Text(L10n.t(context, 'sanctuary.umbenennenSpeichern')),
        ),
      ],
    );
  }
}
