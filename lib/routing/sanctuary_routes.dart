/// Die Routen des Sanctuary (v0.11.0).
///
/// WARUM EINE EIGENE DATEI (28.11.2026): Der Router ist nach 224
/// Migrationen und vielen Routen an der Grenze von 1000 Zeilen
/// (`code_datei_groessen_test`). Die Sanctuary-Route ist die einzige
/// neue - sie passt nicht mehr in die große Datei.
///
/// DER WEG: Der Sanctuary läuft vollständig auf dem Gerät (kein Server,
/// kein Konto). Er ist trotzdem eine Route und kein Dialog - er hat zu
/// viel Inhalt (Banner, Reflexionsfeld, Modelle, Katalog).
library;

import 'package:go_router/go_router.dart';

import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/sanctuary/sanctuary_screen.dart';

/// Die Routen des Sanctuary (alle außerhalb der Reiterleiste).
List<RouteBase> sanctuaryRoutes() => <RouteBase>[
  GoRoute(
    path: AppRoutes.sanctuary,
    builder: (context, state) => const SanctuaryScreen(),
  ),
];
