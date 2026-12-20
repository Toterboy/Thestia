// Der Inkognito-Knopf des Reflexions-Chats (NUTZERWUNSCH 20.12.2026).
//
// DER NUTZERWUNSCH: "INKOGNITO OBEN RECHTS: 'Dieses Gespräch auf dem
// Gerät behalten' wird zum INKOGNITO-SYMBOL oben rechts im Chat.
// Drücken schaltet in den 'nicht gespeichert'-Modus um - der Modus MUSS
// grafisch sichtbar sein (Icon-Zustand, z. B. gefüllt/umrandet + kurzer
// Hinweis im Kopfbereich, Screenreader: klarer Zustand 'Dieses Gespräch
// wird gespeichert / wird nicht gespeichert'). WICHTIG: VORGABE IST
// 'NICHT SPEICHERN' … der Nutzer schaltet aktiv auf 'behalten'."
//
// DIE LÖSUNG ZUR SYMBOLE-FRAGE: "Inkognito an = nicht speichern" als
// Standard ist NICHT komisch, sondern genau die Datenschutz-Vorgabe -
// Inkognito heißt hier: wie im privaten Browserfenster, nichts bleibt
// auf dem Gerät. Deshalb ist Inkognito am Anfang AN (gefülltes Symbol,
// Primärfarbe) und der kurze Hinweis im Kopf sagt "Wird nicht
// gespeichert". Wer drückt, schaltet Inkognito AUS (umrandetes Symbol)
// und damit bewusst auf "Wird gespeichert" - und zurück geht es
// genauso. Der Schalter ist damit zweizuständig mit klarem Text, wie
// im Nutzerwunsch vorgeschlagen.
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';

/// Der kurze Hinweis zum Speicher-Zustand (im Kopfbereich).
///
/// DER WEG: Die Frage "wird das Gespräch behalten?" wird immer in
/// ganzen Sätzen beantwortet - fürs Auge und für Screenreader.
String sanctuaryInkognitoText(BuildContext context, bool wirdBehalten) {
  return wirdBehalten
      ? L10n.t(context, 'sanctuary.inkognitoAus')
      : L10n.t(context, 'sanctuary.inkognitoAn');
}

/// Der Inkognito-Knopf oben rechts im Chat.
class SanctuaryInkognitoKnopf extends StatelessWidget {
  const SanctuaryInkognitoKnopf({
    required this.wirdBehalten,
    required this.onToggle,
    super.key,
  });

  /// Wird das Gespräch auf dem Gerät behalten?
  ///
  /// FALSCH ist die VORGABE (Datenschutz-Vorgabe vom 19.12.2026:
  /// nichts wird ohne ausdrückliche Zustimmung gespeichert) - dann ist
  /// Inkognito AN.
  final bool wirdBehalten;

  /// Schaltet zwischen "wird gespeichert" und "wird nicht gespeichert".
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    final inkognitoAn = !wirdBehalten;
    return Semantics(
      // EIGENER KNOTEN (container): der Zustand bleibt genau diesem
      // Knopf zugeordnet (für Screenreader klar benannt).
      container: true,
      button: true,
      toggled: inkognitoAn,
      label: sanctuaryInkognitoText(context, wirdBehalten),
      child: ExcludeSemantics(
        child: IconButton(
          // DER ZUSTAND IST GRAFISCH SICHTBAR: gefüllt (Inkognito an =
          // wird nicht gespeichert) oder umrandet (Inkognito aus =
          // wird gespeichert).
          icon: Icon(
            inkognitoAn ? Icons.visibility_off : Icons.visibility_off_outlined,
          ),
          color: inkognitoAn ? thema.colorScheme.primary : null,
          tooltip: sanctuaryInkognitoText(context, wirdBehalten),
          onPressed: onToggle,
        ),
      ),
    );
  }
}
