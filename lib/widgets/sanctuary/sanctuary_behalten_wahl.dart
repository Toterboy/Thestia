// Die Wahl "Dieses Gespräch auf dem Gerät behalten" (NUTZERWUNSCH
// 19.12.2026).
//
// DER ORT: Die Wahl lebt seit dem Wunsch "...das soll bevor man auf
// 'Gespräch starten' drückt, einstellbar sein und dann halt auch
// individuell für den Chat" auf der VORBEREITUNG
// (ki_vorbereitung_screen.dart) - dort, wo gestartet wird. Vorher saß
// sie im leeren Gespräch über der Eingabe.
//
// WARUM EIN SCHALTER: Die zwei Möglichkeiten hängen als JA/NEIN an
// EINER Frage ("auf dem Gerät behalten") - ein Schalter zeigt diesen
// Zustand immer sichtbar an (und sagt ihn Screenreadern als
// "ein/aus"), zwei gleiche Knöpfe nebeneinander könnten dagegen wie
// zwei Aktionen gelesen werden. Die Erläuterung darunter nennt beide
// Folgen in ganzen Sätzen - nichts bleibt im Dunkeln.
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';

/// Die Wahl, ob das nächste Gespräch auf dem Gerät bleibt.
class SanctuaryBehaltenWahl extends StatelessWidget {
  const SanctuaryBehaltenWahl({
    required this.wert,
    required this.onGeaendert,
    super.key,
  });

  /// Ist "behalten" gewählt?
  final bool wert;

  /// Die neue Wahl.
  final ValueChanged<bool> onGeaendert;

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: SwitchListTile.adaptive(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        title: Text(
          L10n.t(context, 'sanctuary.gespraechBehaltenTitel'),
          style: thema.textTheme.bodyMedium,
        ),
        subtitle: Text(
          L10n.t(context, 'sanctuary.gespraechBehaltenSub'),
          style: thema.textTheme.bodySmall,
        ),
        value: wert,
        onChanged: onGeaendert,
      ),
    );
  }
}
