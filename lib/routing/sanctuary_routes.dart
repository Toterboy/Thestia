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
///
/// DIE STELLUNG IM ROUTER (NUTZERWUNSCH 18.12.2026): Der
/// Reflexions-Chat ist ein eigener Bildschirm geworden ("Außerdem soll
/// der KI-Chat ein eigenes Fenster/Screen sein."), und die Einstellungen
/// (Rolle, Modell) sind es seit dem Wunsch "Der eigentliche Chat mit der
/// KI soll nicht auf dem selben Screen sein wie die Einstellungen mit
/// der Rolle." ebenfalls (ki_vorbereitung_screen.dart). ALLE Routen
/// liegen wie bisher AUSSERHALB der ShellRoute - der Sanctuary wird vom
/// Profil-Reiter gestapelt (`context.push`) und ist ein Vollbild ohne
/// Reiterleiste, seine Folgebildschirme sind es auch (wie chatDetail).
/// Ein Eintrag in `_subRoutePrefixes` oder `_hideBottomNavRoutes` der
/// `MainNavigation` wäre hier toter Code: diese Listen ordnen nur
/// Routen INNERHALB der Reiter-Shell zu, und eine solche ist der
/// Sanctuary nie gewesen.
library;

import 'package:go_router/go_router.dart';

import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/sanctuary/gespraeche_screen.dart';
import 'package:thestia/screens/sanctuary/ki_chat_screen.dart';
import 'package:thestia/screens/sanctuary/ki_vorbereitung_screen.dart';
import 'package:thestia/screens/sanctuary/sanctuary_screen.dart';

/// Die Routen des Sanctuary (alle außerhalb der Reiterleiste).
List<RouteBase> sanctuaryRoutes() => <RouteBase>[
  GoRoute(
    path: AppRoutes.sanctuary,
    builder: (context, state) => const SanctuaryScreen(),
  ),
  // Die Vorbereitung des Gesprächs (NUTZERWUNSCH 18.12.2026): "Der
  // eigentliche Chat mit der KI soll nicht auf dem selben Screen sein
  // wie die Einstellungen mit der Rolle." Der Weg geht deshalb zuerst
  // in die Vorbereitung (Rolle, Modell, Laden) und von dort in das
  // Gespräch.
  GoRoute(
    path: AppRoutes.kiVorbereitung,
    builder: (context, state) => const KiVorbereitungScreen(),
  ),
  // "Deine Gespräche" (NUTZERWUNSCH 19.12.2026): "wenn ich jetzt
  // mehrere hätte, dann würde damit ja der ganze Screen vollgemüllt
  // werden ... das nochmal unter einem extra Menü/Schrägstrich Screen
  // halt ist." Die Liste hat deshalb ihren eigenen Bildschirm - der
  // Sanctuary trägt nur noch den Knopf dorthin.
  GoRoute(
    path: AppRoutes.sanctuaryGespraeche,
    builder: (context, state) => const SanctuaryGespraecheScreen(),
  ),
  // Der KI-Reflexions-Chat (NUTZERWUNSCH 18.12.2026): eigener
  // Bildschirm, gestapelt über dem Sanctuary - der Zurück-Pfeil führt
  // zurück zur Modell-Verwaltung.
  //
  // NUTZERWUNSCH (19.12.2026): "Wo man dann unter 'Chats' die Chats
  // sehen kann." Ein gespeichertes Gespräch wird über seine Kennung
  // geöffnet ([KiChatScreen.gespraechId]) - dann zeigt der Chat seinen
  // Verlauf.
  GoRoute(
    path: AppRoutes.kiChat,
    builder: (context, state) =>
        KiChatScreen(gespraechId: state.uri.queryParameters['gespraech']),
  ),
];
