// Der Bestätigungs-Dialog zum Knopf "Trotzdem versuchen".
//
// WARUM EINE EIGENE DATEI (20.12.2026, NUTZERBEFUND "Beim Laden, also
// ich gebe eine Nachricht ein, dann lädt ja das Modell"): Der Ausweg
// aus der Lade-Sperre steckt an ZWEI Stellen - im Chat
// (ki_chat_screen.dart), wo das Modell über das Senden geladen wird,
// und dort, wo ein gesperrtes Modell bewusst noch einmal geladen werden
// soll. Der Dialog muss an allen Stellen GLEICH klingen (derselbe
// Wortlaut, dieselbe Warnung) - eine geteilte Funktion ist da besser
// als zwei Abschriften.
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';

/// Fragt nach, bevor die Sperre einmalig umgangen wird.
///
/// DER WEG (20.12.2026): "Trotzdem versuchen" wagt einen Ladeversuch,
/// bei dem die App schon einmal abgestürzt ist - die Warnung sagt das
/// deshalb vorher klar. Zurück kommt `true` nur, wenn der Nutzer den
/// Knopf im Dialog selbst gedrückt hat (alles andere ist "Abbrechen").
Future<bool> zeigtTrotzdemBestaetigung(BuildContext context) async {
  final bestaetigt = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(
        Icons.warning_amber_rounded,
        color: Theme.of(ctx).colorScheme.error,
        size: 40,
      ),
      title: Text(L10n.t(ctx, 'sanctuary.trotzdemWarnungTitel')),
      content: Text(L10n.t(ctx, 'sanctuary.trotzdemWarnung')),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(L10n.t(ctx, 'common.cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(L10n.t(ctx, 'sanctuary.trotzdemVersuchen')),
        ),
      ],
    ),
  );
  return bestaetigt == true;
}
