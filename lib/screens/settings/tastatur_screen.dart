// Das Untermenü der Tastatur-Einstellungen (02.12.2026).
//
// NUTZERWUNSCH (Betreiber): "Auch die Tastatureinstellungen sollen ein
// Untermenü haben." Vorher steckte der komplette Block (Belegung,
// Stil, Farb-Palette, Vorschau) zwischen Theme-Auswahl und Sprache im
// Erscheinungsbild-Abschnitt der Einstellungen - der Haupt-Screen war
// dadurch überladen.
//
// Der Inhalt ist unverändert: [TastaturEinstellungen] ist derselbe
// Widget wie vorher, nur in eigenem Screen mit eigenem AppBar-Rückweg.
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_routes.dart';
import 'package:thestia/widgets/settings/tastatur_einstellungen.dart';

class TastaturScreen extends StatelessWidget {
  const TastaturScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go(AppRoutes.home);
            }
          },
        ),
        title: Text(L10n.t(context, 'settings.keyboard')),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: const [TastaturEinstellungen()],
      ),
    );
  }
}
