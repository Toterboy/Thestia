// Die dezente Zeile mit der eingebauten llama.cpp-Version.
//
// ANLASS (NUTZERWUNSCH 19.12.2026): "Baue bei der Sanctuary unauffällig
// die aktuelle Versionsnummer ein, also einfach nur die in dieser App
// version verwendete llama.cpp version." - eine kleine, graue,
// unauffällige Zeile, unten unter den Karten, nicht klickbar, nur
// Information.
//
// FÜR DEN SCREENREADER ist der vorgelesene Text länger als das, was zu
// sehen ist: gelesen wird "Verwendete Engine: llama.cpp b13501" -
// ohne diesen Zusatz wäre "llama.cpp b13501" allein unverständlich.

import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/utils/common/llama_version.dart';

/// Die Fußzeile des Sanctuary-Screens mit der eingebauten
/// Engine-Version.
class LlamaVersionFusszeile extends StatelessWidget {
  /// Erzeugt die Fußzeile. Sie ist reine Information: kein Knopf,
  /// keine Reaktion auf Berührung.
  const LlamaVersionFusszeile({super.key});

  @override
  Widget build(BuildContext context) {
    final farbe = Theme.of(context).colorScheme.onSurfaceVariant;
    return Semantics(
      container: true,
      label: L10n.tf(context, 'engine.versionSemantics', {'tag': llamaCppTag}),
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
          child: Text(
            L10n.tf(context, 'engine.versionZeile', {'tag': llamaCppTag}),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: farbe),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}
