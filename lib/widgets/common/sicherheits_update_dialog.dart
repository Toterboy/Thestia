// Das Popup zum Sicherheits-Update (Nutzerwunsch 15.12.2026: "Wenn es
// eins gibt, soll der Nutzer ein Popup mit einem Hinweis bekommen. Ich
// würde es als Sicherheitsupdate bezeichnen").
//
// DER WEG: Gezeigt wird NUR, wenn eine geprüfte, neuere
// Sicherheits-Konfiguration vorliegt ("beim Appstart nach einem Update
// suchen (nicht angezeigt)" - der Nutzer bekommt nichts mit, solange
// es kein Update gibt). Der Nutzer entscheidet; erst seine Bestätigung
// ändert etwas. Braucht das Update einen Neustart, sagt das ein zweiter
// Hinweis - und die App startet dann selbst neu.
import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/security/sicherheits_config.dart';
import 'package:thestia/utils/common/app_restart.dart';

/// Zeigt das "Sicherheitsupdate"-Popup und wendet bei Bestätigung an.
///
/// [anwenden] führt das eigentliche Anwenden aus und gibt zurück, ob
/// ein Neustart nötig ist. Wirft es nichts, ist alles gut.
Future<void> zeigeSicherheitsUpdate({
  required BuildContext context,
  required SicherheitsConfig config,
  required Future<bool> Function() anwenden,
}) async {
  final ja = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(L10n.t(dialogContext, 'secupdate.title')),
      content: Text(
        L10n.tf(dialogContext, 'secupdate.body', {
          'version': '${config.version}',
        }),
      ),
      // NUTZERWUNSCH 14.12.2026: die Buttons in Dialogen mittig.
      actionsAlignment: MainAxisAlignment.center,
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(L10n.t(dialogContext, 'secupdate.spaeter')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(L10n.t(dialogContext, 'secupdate.jetzt')),
        ),
      ],
    ),
  );
  if (ja != true || !context.mounted) return;

  final brauchtNeustart = await anwenden();
  if (!context.mounted) return;
  if (!brauchtNeustart) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(L10n.t(context, 'secupdate.angewendet')),
        behavior: SnackBarBehavior.floating,
      ),
    );
    return;
  }

  // DER NEUSTART: erst sagen, dann machen - die App springt sonst
  // mitten im Bildschirm weg.
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      // NUTZERWUNSCH 14.12.2026: die Buttons in Dialogen mittig.
      actionsAlignment: MainAxisAlignment.center,
      content: Text(L10n.t(dialogContext, 'secupdate.neustart')),
      actions: <Widget>[
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(L10n.t(dialogContext, 'secupdate.ok')),
        ),
      ],
    ),
  );
  await AppRestart.neuStarten();
}
