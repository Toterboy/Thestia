import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/routing/route_restore.dart';
import 'package:thestia/screens/profile/profile_edit_screen.dart'
    show profileEditDirtyProvider, profileEditNavigateAfterSaveProvider;
import 'package:thestia/screens/swipe/transit_radar_screen.dart'
    show confirmTransitExit;
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/chat/dock_tab_bar.dart';
import 'package:thestia/utils/common/best_effort.dart';

/// Sichert die Route für die Wiederherstellung nach Prozesstod (v0.9.1).
Future<void> _saveLastRoute(WidgetRef ref, String path) async {
  await bestEffort('localStorageProvider.saveString', () async {
    await ref.read(localStorageProvider).saveString(lastRoutePrefsKey, path);
  });
}

/// Hält den aktuell aktiven Tab der Bottom-Navigation.
///
/// Wird zentral über Riverpod geführt, damit der visuell hervorgehobene
/// Tab IMMER exakt mit der angezeigten Seite übereinstimmt - unabhängig
/// davon, ob die Navigation über die Bottom-Navigation oder per go()/
/// push() erfolgt.
final currentNavIndexProvider = StateProvider<int>((ref) => 0);

/// Bottom-Navigation als Shell für die Hauptbereiche der App.
///
/// DER ZUSTAND (NUTZERWUNSCH 19.12.2026): diese Shell hält den
/// Übergangswert für die Reiterleiste - während eines Wischens soll
/// die Hervorhebung unten MITGLEITEN und nicht "neu aufploppen" (siehe
/// [DockTabBar.lage]). Ein ValueNotifier und kein Neuaufbau: nur die
/// Leiste zeichnet sich bei jedem Fingerpixel neu, der Seiten-Inhalt
/// bleibt unberührt.
class MainNavigation extends ConsumerStatefulWidget {
  const MainNavigation({required this.child, this.nachbarBuilder, super.key});

  final Widget child;

  /// Baut die Seite eines Nachbar-Reiters für den Wisch-Übergang
  /// (beide Seiten liegen während des Ziehens gleichzeitig am Finger).
  /// Ohne diesen Builder gibt es beim Wischen nur einen weichen
  /// Widerstand ohne Nachbar-Vorschau.
  final Widget? Function(int tabIndex)? nachbarBuilder;

  @override
  ConsumerState<MainNavigation> createState() => _MainNavigationState();

  static const _tabs = [
    DockTab(route: AppRoutes.home, icon: Icons.newspaper, labelKey: 'nav.home'),
    DockTab(
      route: AppRoutes.swipeModeSelection,
      icon: Icons.favorite,
      labelKey: 'nav.discover',
    ),
    DockTab(
      route: AppRoutes.interessen,
      icon: Icons.people,
      labelKey: 'nav.interests',
    ),
    DockTab(
      route: AppRoutes.profile,
      icon: Icons.person,
      labelKey: 'nav.profile',
    ),
  ];

  static const _routes = [
    AppRoutes.home,
    AppRoutes.swipeModeSelection,
    AppRoutes.interessen,
    AppRoutes.profile,
  ];

  /// Unterrouten, die (unabhängig davon, von welchem Tab aus man sie
  /// erreicht hat) einem bestimmten Haupt-Tab zugeordnet werden. So bleibt
  /// der hervorgehobene Tab stets zum angezeigten Screen passend.
  ///
  /// Reihenfolge: [prefix] -> Tab-Index (siehe [_routes]).
  static const _subRoutePrefixes = <String, int>{
    '/chat/': 2,
    '/quiz/': 2,
    '/random-chat': 1,
    '/find-your-match': 1,
    '/dating-hour': 1,
    '/qr/': 1,
    // Transit Spark (vom Modi-Screen gestartet): vorher Fallback 0 =
    // "Aktuelles" war hervorgehoben statt "Entdecken" (Nutzer-Feedback).
    '/transit/radar': 1,
    '/profile/edit': 3,
    '/profile/': 2,
  };

  /// Routen, auf denen die Bottom-Navigation ausgeblendet wird.
  ///
  /// Chat (v0.9.0-Feedback): Im Chat sollen die Reiter unten nicht mehr
  /// sichtbar sein - das Gespräch hat den vollen Bildschirm. v0.9.1: ALLE
  /// Fenster innerhalb des Chats (Quiz, Eisbrecher, Profil-Detail) ebenfalls
  /// ohne Reiter.
  static const _hideBottomNavRoutes = {
    AppRoutes.personalityTest,
    AppRoutes.emailVerification,
    AppRoutes.chatDetail,
    AppRoutes.randomChat,
    AppRoutes.quiz,
    AppRoutes.spiceQuestions,
    AppRoutes.profileDetail,
  };

  /// Entscheidet anhand Muster UND konkretem Pfad, ob die Reiter
  /// ausgeblendet werden.
  ///
  /// Robust gegen beide GoRouter-Verhaltensweisen: [matchedLocation] liefert
  /// je nach Version das Muster ("/chat/:matchId") oder den konkreten Pfad
  /// ("/chat/123"). Der reine [contains]-Vergleich schlug deshalb auf
  /// manchen Versionen fehl und die Reiter blieben im Chat sichtbar.
  /// Der konkrete Pfad wird explizit geprüft - dabei bleibt "/profile/edit"
  /// (Profil BEARBEITEN, mit Reitern) ausgenommen.
  static bool _hideForLocation(String matchedLocation, String uriPath) {
    if (_hideBottomNavRoutes.contains(matchedLocation)) return true;
    if (uriPath.startsWith('/chat/')) return true;
    if (uriPath == AppRoutes.randomChat) return true;
    if (uriPath.startsWith('/dating-hour/chat/')) return true;
    if (uriPath.startsWith('/quiz/')) return true;
    if (uriPath.startsWith('/spice/')) return true;
    if (uriPath.startsWith('/profile/') && uriPath != AppRoutes.profileEdit) {
      return true;
    }
    return false;
  }

  static int _index(String location) {
    // 1) Exakte übereinstimmung mit einem Haupt-Tab hat Vorrang.
    for (var i = 0; i < _routes.length; i++) {
      if (location == _routes[i]) return i;
    }
    // 2) Bekannte Unterrouten-Prefixe dem passenden Haupt-Tab zuordnen.
    for (final entry in _subRoutePrefixes.entries) {
      if (location == entry.key || location.startsWith('${entry.key}/')) {
        return entry.value;
      }
    }
    // 3) Generischer Prefix-Fallback (z. B. /settings, /profile/edit).
    for (var i = 0; i < _routes.length; i++) {
      if (location.startsWith('${_routes[i]}/')) return i;
    }
    return 0;
  }

  /// Tab-Wechsel mit Schutz für ungespeicherte Profil-Änderungen
  /// (Nutzerwunsch): Wird "Profil bearbeiten" mit Änderungen verlassen,
  /// fragt die Navigation nach Speichern / Verwerfen / Abbrechen.
  ///
  /// Bewusst OHNE Router-URI-Prüfung: Der Dirty-Flag ist genau dann true,
  /// wenn der Profil-Editor offen ist und ungespeicherte Änderungen hat -
  /// der Screen setzt ihn beim Verlassen (dispose) zurück. Die frühere
  /// URI-Ermittlung über den Router-Delegate war fehleranfällig (der
  /// Kontext der Bottom-Nav sah die Unter-Route je nach Zeitpunkt nicht),
  /// wodurch die Nachfrage stil blieb.
  static Future<void> _goToTab(
    BuildContext context,
    WidgetRef ref,
    int i,
  ) async {
    final dirty = ref.read(profileEditDirtyProvider);
    if (dirty) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(L10n.t(ctx, 'nav.unsavedTitle')),
          content: Text(L10n.t(ctx, 'nav.unsavedBody')),
          // NUTZERWUNSCH (14.12.2026): Buttons mittig statt rechts.
          actionsAlignment: MainAxisAlignment.center,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('cancel'),
              child: Text(L10n.t(ctx, 'common.cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('discard'),
              child: Text(L10n.t(ctx, 'common.discard')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop('save'),
              child: Text(L10n.t(ctx, 'common.save')),
            ),
          ],
        ),
      );
      if (choice == null || choice == 'cancel') return;
      if (choice == 'discard') {
        ref.read(profileEditDirtyProvider.notifier).state = false;
      } else {
        // Speichern: Der Edit-Screen speichert und navigiert danach selbst
        // zur Ziel-Route (bei Validierungsfehlern bleibt er im Formular).
        ref.read(profileEditNavigateAfterSaveProvider.notifier).state =
            _tabs[i].route;
        return;
      }
    }
    if (!context.mounted) return;
    // Radar läuft und der Wechsel verlässt den Transit-Tab: gleiche
    // Rückfrage wie beim Screen-Pop. Ohne diesen Haken blieb der Scan
    // beim Tabsprung still im Hintergrund aktiv und adressierbar.
    if (GoRouterState.of(context).uri.path.startsWith('/transit')) {
      final mayLeave = await confirmTransitExit(context, ref);
      if (!mayLeave) return;
    }
    if (!context.mounted) return;
    ref.read(currentNavIndexProvider.notifier).state = i;
    if (!context.mounted) return;
    context.go(_tabs[i].route);
  }

  /// Zuletzt gesicherte Route (schreibt Prefs nur bei Wechsel, v0.9.1).
  static String? _lastSavedRoute;

  /// System-Overlay passend zur Helligkeit (Nutzerwunsch, 27.10.2026).
  ///
  /// Die Statusleiste wird nur dann richtig, wenn die Icon-Helligkeit
  /// zum Theme passt: dunkle Icons auf hellem Grund, helle auf dunklem.
  /// Ohne diese Angabe bleiben sie in Flutter weiß - im Light-Mode
  /// unlesbar.
  static SystemUiOverlayStyle _overlayStyle(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Theme.of(context).colorScheme.surface,
      systemNavigationBarIconBrightness: isDark
          ? Brightness.light
          : Brightness.dark,
    );
  }
}

/// Der Zustand der Reiter-Shell (siehe [MainNavigation]).
class _MainNavigationState extends ConsumerState<MainNavigation> {
  /// DIE LAUFENDE POSITION der Reiter-Hervorhebung in Reiter-Einheiten
  /// (0 = erster Reiter, 0.5 = halbwegs zwischen erstem und zweitem).
  ///
  /// NUTZERWUNSCH (19.12.2026): "Wenn man zwischen den vier Reitern
  /// swiped soll unten in der Reiterleiste es sich auch gleich
  /// mitverschieben und nicht 'neu aufploppen'." Der Wisch-Übergang
  /// ([_TabSwipe]) schreibt hierher, die Reiter-Leiste ([DockTabBar])
  /// liest und interpoliert die Pille.
  ValueNotifier<double>? _reiterLage;

  @override
  void dispose() {
    _reiterLage?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final routerState = GoRouterState.of(context);
    final location = routerState.matchedLocation;
    // Letzte wiederherstellbare Route für Kaltstarts nach Prozesstod
    // sichern (v0.9.1) - nur bei Wechsel, kein Schreiben pro Build.
    final concretePath = routerState.uri.path;
    if (concretePath != MainNavigation._lastSavedRoute) {
      MainNavigation._lastSavedRoute = concretePath;
      if (isRestorableRoute(concretePath)) {
        unawaited(_saveLastRoute(ref, concretePath));
      }
    }
    final computedIndex = MainNavigation._index(location);
    // DER ÜBERGANGSWERT: einmalig mit dem Start-Reiter angelegt (die
    // erste Anzeige hat damit sofort die richtige Pille - kein
    // Aufblitzen). Danach hält der Wisch-Übergang [_TabSwipe] ihn auf
    // dem Laufenden.
    final lage = _reiterLage ??= ValueNotifier<double>(
      computedIndex.toDouble(),
    );
    // Zentralen State synchronisieren, damit er überall konsistent ist.
    final stateIndex = ref.watch(currentNavIndexProvider);
    final index = stateIndex == computedIndex ? stateIndex : computedIndex;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ref.read(currentNavIndexProvider) != computedIndex) {
        ref.read(currentNavIndexProvider.notifier).state = computedIndex;
      }
    });

    final hideNav = MainNavigation._hideForLocation(
      location,
      routerState.uri.path,
    );
    // Desktop/Web: ab 1000 px logischer Breite NavigationRail statt
    // Bottom-Bar (Touch-Targets bleiben, Maus-Nutzung wird natürlicher).
    final useRail = MediaQuery.sizeOf(context).width >= 1000;

    // Eigene Reiter-Leiste statt Material-NavigationBar.
    //
    // NUTZERWUNSCH (27.10.2026): "der aktuell ausgewählte Reiter soll
    // besser aussehen, als nur das Logo farblich wie aktuell
    // hervorzuheben. Das soll ein besseres und ikonisches Design
    // haben."
    //
    // Die Material-NavigationBar hebt den aktiven Reiter nur farblich
    // hervor - auf dem schwebenden, fast durchsichtigen Container der
    // App geht das unter: man sieht nicht, wo man ist.
    //
    // Die eigene Leiste gibt dem aktiven Reiter eine GEFÜLLTE PILLE
    // um das Symbol, plus die Label-Farbe und eine fette Schrift. Das ist
    // dieselbe Sprache wie die Pillen-Leiste im Admin-Screen und im
    // Interessen-Screen - eine Form, ein Material.
    final navBar = DockTabBar(
      index: index,
      tabs: MainNavigation._tabs,
      // DER ÜBERGANGSWERT (NUTZERWUNSCH 19.12.2026): die Pille der
      // Leiste gleitet während des Wischens mit - siehe [lage] und
      // _TabSwipe.
      lage: lage,
      onSelected: (i) => MainNavigation._goToTab(context, ref, i),
    );

    // Wischen zwischen den HAUPT-Reitern (NUTZERWUNSCH 28.10.2026).
    // Nur wenn die Leiste sichtbar ist - im Chat würde ein Wischen
    // sonst unerwartet den Reiter wechseln.
    //
    // BEFUND (09.11.2026, Betreiber): "Das Swipen zwischen den Reitern
    // soll bei Entdecken aber nicht in den Unterscreens davon
    // funktionieren (selbes gilt auch für die anderen Reiter)."
    //
    // Das Wischen ist damit ein REITER-Wechsel und kein Screen-Wechsel:
    // In jedem Unterscreen (Find your Spark, Profil bearbeiten,
    // Einstellungen, die Kategorie-Sicht, ...) würde es den Reiter
    // wechseln, während man gerade in etwas anderem ist - und der
    // Bildschirm, aus dem man wegwischt, käme nicht zurück.
    //
    // Deshalb: das Wischen gibt es NUR auf den vier Haupt-Reitern
    // (_routes). In allen Unterscreens ist es aus.
    final swipeAktiv =
        !hideNav &&
        !useRail &&
        MainNavigation._routes.contains(routerState.uri.path);

    return Scaffold(
      // STATUSLEISTE (Nutzerwunsch, 27.10.2026).
      //
      // Die AppBar setzt die Icon-Helligkeit über das Theme - aber
      // nicht jeder Screen hat eine AppBar (Startseite, Profil). Ohne
      // diese Angabe bleiben die System-Icons dann weiß, auch im
      // Light-Mode, und Akkustand, Uhrzeit und Empfangsanzeige sind
      // auf hellem Grund unlesbar.
      //
      // AnnotatedRegion schlägt die AppBar-Angabe für die Bildschirm-
      // Fläche, in der sie sitzt - deshalb steht sie HIER, einmal für
      // die ganze App, statt in jedem Screen einzeln.
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: MainNavigation._overlayStyle(context),
        child: useRail && !hideNav
            ? Row(
                children: [
                  NavigationRail(
                    selectedIndex: index,
                    onDestinationSelected: (i) =>
                        MainNavigation._goToTab(context, ref, i),
                    labelType: NavigationRailLabelType.all,
                    destinations: MainNavigation._tabs
                        .map(
                          (t) => NavigationRailDestination(
                            icon: Icon(t.icon),
                            label: Text(L10n.t(context, t.labelKey)),
                          ),
                        )
                        .toList(),
                  ),
                  const VerticalDivider(width: 1, thickness: 1),
                  Expanded(child: widget.child),
                ],
              )
            : _TabSwipe(
                enabled: swipeAktiv,
                index: index,
                lage: lage,
                hauptReiter: MainNavigation._routes.contains(
                  routerState.uri.path,
                ),
                nachbarBuilder: widget.nachbarBuilder,
                onSwipe: (richtung) {
                  final ziel = index + richtung;
                  if (ziel < 0 || ziel >= MainNavigation._tabs.length) return;
                  MainNavigation._goToTab(context, ref, ziel);
                },
                child: widget.child,
              ),
      ),
      bottomNavigationBar: (hideNav || useRail)
          ? null
          // Schwebende Reiter-Leiste (Nutzerwunsch): abgerundeter
          // Container mit Schatten statt kantiger Vollbreite - passt zu
          // Cards (24) und Dialogen im Rest der App.
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                // Der Schatten ist ausdrücklich ein BoxShadow und NICHT
                // die Elevation des Material: die Material-Elevation
                // zeichnet ihren Schatten je nach Gerät unterschiedlich
                // (manchmal als harter Ring). Ein BoxShadow sieht
                // überall gleich aus - und das Dock soll auf jedem
                // Gerät dasselbe schwebende Objekt sein.
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(32),
                    // Eine feine Lichtkante: sie hebt das Dock vom
                    // Hintergrund ab, ohne die Kanten zu überzeichnen.
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant
                          .withValues(alpha: 0.5),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Theme.of(context).colorScheme.shadow
                            .withValues(alpha: 0.20),
                        blurRadius: 26,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(32),
                    // MaterialType.transparency: nur für die
                    // Farb-Pinsel des InkWell - der Schatten kommt von
                    // außen.
                    child: Material(
                      type: MaterialType.transparency,
                      child: navBar,
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

/// Wischen zwischen den Haupt-Reitern der App - der Übergang.
///
/// NUTZERWUNSCH (14.12.2026): "Der Übergang soll beide Screens
/// gleichzeitig zeigen können, bis halt losgelassen wird und einer
/// sozusagen einrastet. So smooth halt."
///
/// DER BEFUND VORHER: Der Übergang war ein Ein-Seiten-Schieber mit
/// hartem Reiterwechsel an einer Schwelle (64 Pixel) - MITTEN im
/// Ziehen tauschte der Router die Seite. Genau in diesem Moment wirkte
/// der Screen "verschoben und nicht komplett sichtbar": die eine Seite
/// fuhr gerade raus, die andere war noch nicht da, und der Hintergrund
/// blieb sichtbar. Drei Nachbesserungen (01.11., 03.11., 07.12.) hatten
/// das nicht geheilt, weil die Form falsch war.
///
/// JETZT ist es ein echter Zwei-Seiten-Übergang wie ein Karussell:
///
///   * BEIM ZIEHEN liegen BEIDE Seiten gleichzeitig am Finger und
///     bewegen sich 1:1 mit ihm. Nichts wechselt mitten in der Geste.
///   * BEIM LOSLASSEN rastet ein: weit genug gezogen (30 % der Breite)
///     oder schneller Wisch (700 px/s), und die Seite rastet ein.
///     Sonst federt alles in die Ausgangslage zurück.
///   * Auch ein TIPP auf den Reiter gleitet als derselbe Zwei-Seiten-
///     Übergang herein - beide Seiten sichtbar bis zum Einrasten.
///
/// Der Nachbar ([nachbarBuilder]) wird beim Ziehen einmalig gebaut und
/// liegt dann am Finger. Jede Reiter-Seite lebt in einem FESTEN Platz
/// im Stack (Offstage, solange nicht sichtbar): der Element-Baum
/// überlebt jeden Reiterwechsel, und was schon einmal angezeigt wurde,
/// lädt beim Ankommen NICHT neu (Nutzerbefund 16.12.2026 - vorher
/// tauschte der Router die Seite in einem Platz mit fremdem Typ, der
/// Zustand starb jedes Mal mit).
///
/// Er wird nur aktiv, wenn die Reiterleiste sichtbar ist - im Chat oder
/// im Quiz würde ein Wischen sonst unerwartet den Reiter wechseln.
class _TabSwipe extends StatefulWidget {
  const _TabSwipe({
    required this.child,
    required this.onSwipe,
    required this.enabled,
    required this.index,
    required this.lage,
    required this.hauptReiter,
    this.nachbarBuilder,
  });

  final Widget child;

  /// Richtung: -1 = zurück (nach rechts wischen), +1 = vor.
  final ValueChanged<int> onSwipe;

  final bool enabled;

  /// Aktueller Reiter.
  final int index;

  /// DER ÜBERGANGSWERT für die Reiter-Leiste (NUTZERWUNSCH 19.12.2026:
  /// "es soll unten in der Reiterleiste es sich auch gleich
  /// mitverschieben und nicht 'neu aufploppen'").
  ///
  /// Während des Übergangs schreibt dieser Zustand die laufende
  /// Position der Hervorhebung hinein (0 = erster Reiter, 0.5 =
  /// halbwegs zwischen erstem und zweitem) - die DockTabBar liest den
  /// Wert und lässt die Pille gleiten.
  final ValueNotifier<double> lage;

  /// Zeigt [child] gerade einen der vier HAUPT-Reiter (und keinen
  /// Unterscreen)? Nur dann gehört die Seite in einen Reiter-Slot -
  /// Unterscreen-Seiten leben in ihrem eigenen Slot und werden beim
  /// Verlassen entsorgt.
  final bool hauptReiter;

  /// Baut die Seite eines Nachbar-Reiters für den Übergang. Rückgabe
  /// null heißt: in diese Richtung gibt es nichts (dann gibt es einen
  /// weichen Gummi-Widerstand am Rand).
  final Widget? Function(int tabIndex)? nachbarBuilder;

  @override
  State<_TabSwipe> createState() => _TabSwipeState();
}

class _TabSwipeState extends State<_TabSwipe>
    with SingleTickerProviderStateMixin {
  /// DIE REITER-SEITEN in festen Plätzen (Schlüssel = Reiter-Index).
  ///
  /// NUTZERBEFUND (16.12.2026): "wenn ich dann auf einer neuen Seite
  /// angekommen bin, läd er die Seite nochmal, obwohl sie ja schon
  /// angezeigt wurde." URSACHE: beim Einrasten tauschte der Router die
  /// Seite in einem Platz mit FREMDEM Widget-Typ - der Element-Baum
  /// starb, der Seitenzustand ging verloren, und die Seite lud neu,
  /// obwohl die Vorschau beim Ziehen längst geladen war.
  ///
  /// JETZT hat jede Reiter-Seite ihren FESTEN Platz im Stack: der
  /// Typ pro Platz wechselt nie, der Element-Baum überlebt also jeden
  /// Reiterwechsel - initState läuft nur beim ERSTEN Besuch. Was
  /// nicht sichtbar ist, hängt als [Offstage] weiter im Baum
  /// (lebendig, ohne Bild, ohne Eingaben).
  final Map<int, Widget> _seiten = <int, Widget>{};

  /// Der Unterscreen (Chat, Editor, Kategorie, ...): eigener Platz.
  /// Er wird beim Verlassen entsorgt - Unterscreen-Seiten sollen
  /// nicht ewig weiterleben.
  Widget? _unterseite;

  /// Der Platz des Unterscreens in den Rollen-Listen.
  static const int _unterseiteSlot = -1;

  /// Der eingeschobene Nachbar beim ZIEHEN (null = kein Übergang).
  int? _zweitIndex;

  /// Auf welcher Seite [_zweitIndex] liegt: +1 rechts, -1 links.
  int _zweitSeite = 1;

  /// Die herausgleitende Seite beim TIPP (-1 = Unterscreen).
  int? _ausgehend;
  int _ausgehendSeite = 1;

  /// Versatz des AKTUELLEN Inhalts in Pixeln: 0 = eingerastet,
  /// -_zweitSeite * Breite = der Zweite ist vollständig eingerastet.
  double _weg = 0;

  /// Wird nach der Animation der Reiter gewechselt? Beim Tippen ist der
  /// Wechsel schon passiert - dort gleitet nur noch die Darstellung.
  bool _wechsleNachLauf = false;

  /// Diese Geste fand in einer Richtung ohne Nachbarn statt
  /// (Rubber-Band am Rand) - dann wird nicht bei jedem Fingerpixel
  /// erneut der Nachbar angefragt.
  bool _ohneNachbar = false;

  late final AnimationController _lauf = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );
  double _laufStart = 0;
  double _laufZiel = 0;

  /// Anteil der Bildschirmbreite, ab dem einrastet wird.
  static const double _einrastAnteil = 0.3;

  /// Wischgeschwindigkeit (px/s), ab der auch eine kurze Strecke
  /// einrastet - ein Flick soll ein Flick sein.
  static const double _wischTempo = 700;

  /// Mindeststrecke, ab der ein schnelles Wischen einrastet. Ohne sie
  /// würde schon der kleinste Wisch bei hoher Tempo-Aufzeichnung
  /// wechseln (die Geste-Tests zeichnen hohe Tempi auf).
  static const double _flickAnteil = 0.15;

  /// Wie weit der Gummiband-Effekt am Rand zulässt (Anteil je Fingerweg).
  static const double _gummi = 0.25;

  double get _breite => MediaQuery.sizeOf(context).width;

  /// Welcher Platz ist der AKTUELLE (sichtbare) Inhalt?
  int get _sichtbarAktuell =>
      widget.hauptReiter ? widget.index : _unterseiteSlot;

  @override
  void initState() {
    super.initState();
    _seiteEinordnen();
    _lauf.addListener(() {
      final t = Curves.easeOutCubic.transform(_lauf.value.clamp(0.0, 1.0));
      setState(() => _weg = _laufStart + (_laufZiel - _laufStart) * t);
      // Die Pille der Reiter-Leiste gleitet mit (NUTZERWUNSCH
      // 19.12.2026) - jeder Animationspixel wandert dorthin.
      //
      // ERST NACH DEM FRAME: der Lauf startet manchmal MITTEN im
      // Bauen (didUpdateWidget) - ein direktes Melden würde die
      // Leiste während des Aufbaus neu bauen lassen
      // ("markNeedsBuild during build", live in den Tests gesehen).
      // Ein Frame Verzögerung fällt nicht auf; beim WISCHEN meldet
      // die Geste selbst und sofort (dort sind wir nicht im Bauen).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _lageMelden();
      });
    });
    _lauf.addStatusListener(_beiLaufEnde);
    // DER ERSTE STAND: die Leiste soll schon beim ersten Bild auf der
    // richtigen Stelle stehen (kein Aufblitzen eines falschen Reiters).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _lageMelden();
    });
  }

  /// Die laufende Position der Reiter-Hervorhebung (0 = erster Reiter,
  /// 0.5 = halbwegs zwischen erstem und zweitem, ...).
  ///
  /// NUTZERWUNSCH (19.12.2026): "Auch wenn man zwischen zwei screens
  /// ist, soll das unten sichtbar sein." Während eines Übergangs liegt
  /// die Hervorhebung deshalb ZWISCHEN den Reitern - beim Ziehen am
  /// Finger, beim Einrasten sanft am Ziel.
  double _position() {
    if (_zweitIndex != null) {
      // ZIEHEN: der Nachbar liegt am Finger. Bei _weg = 0 ist noch
      // nichts passiert, bei -_zweitSeite * breite ist er ganz da.
      final fortschritt = _weg / (-_zweitSeite * _breite);
      return widget.index + (_zweitIndex! - widget.index) * fortschritt;
    }
    if (_ausgehend != null && _ausgehend != _unterseiteSlot) {
      // TIPP: die alte Seite gleitet heraus, die neue ist schon die
      // aktuelle - die Hervorhebung gleitet von dort nach hier.
      final fortschritt = _weg / (-_ausgehendSeite * _breite);
      return widget.index + (_ausgehend! - widget.index) * fortschritt;
    }
    return widget.index.toDouble();
  }

  /// Meldet die Position an die Reiter-Leiste (siehe [widget.lage]).
  void _lageMelden() {
    widget.lage.value = _position();
  }

  /// Ordnet die Router-Seite dem richtigen Platz zu: Haupt-Reiter
  /// kommen in ihren festen Platz (bleiben dort lebendig), alles
  /// andere in den Unterscreen-Platz.
  ///
  /// HAUPT-REITER kommen aus dem Seiten-Baukasten des Routers
  /// ([nachbarBuilder] = _tabSeite): dieselbe Seite wie die Route,
  /// aber als eigenständiges Widget. Der Router-Inhalt selbst (in der
  /// Produktion der eingebettete Navigator) wird auf Haupt-Reitern
  /// NICHT eingebaut - sonst entstünden zwei Ausgaben derselben
  /// Seite, und der Navigator-Doppelgänger bräche mit
  /// "Duplicate GlobalKey" (live in den Tests gesehen).
  void _seiteEinordnen() {
    if (widget.hauptReiter) {
      _seiten[widget.index] ??=
          widget.nachbarBuilder?.call(widget.index) ?? widget.child;
    } else {
      _unterseite = widget.child;
    }
  }

  void _beiLaufEnde(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    if (_wechsleNachLauf) {
      _wechsleNachLauf = false;
      final ziel = _zweitIndex;
      if (ziel != null) {
        widget.onSwipe(ziel - widget.index);
      }
      // Der Router liefert die Zielseite, die dann aufgeräumt wird.
      // Rückfrage-Bremse: hat der Router NICHT mitgezogen (z. B. wegen
      // der Nachfrage zu ungespeicherten Änderungen), darf die Ansicht
      // nicht am falschen Ende stehen bleiben - dann zurückfedern.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_zweitIndex == null) return;
        _animiere(0);
      });
      return;
    }
    // Übergang zu Ende: die Rollen fallen weg. Ein Unterscreen, der
    // beim Tipp herausgeglitten ist, hat ausgedient und wird entsorgt.
    setState(() {
      final unterscreenRaeumtAuf = _ausgehend == _unterseiteSlot;
      _zweitIndex = null;
      _ausgehend = null;
      if (unterscreenRaeumtAuf) _unterseite = null;
    });
    _lageMelden();
  }

  /// Fährt [_weg] animiert auf [ziel] und räumt am Ende auf.
  void _animiere(double ziel, {bool wechseln = false}) {
    _laufStart = _weg;
    _laufZiel = ziel;
    _wechsleNachLauf = wechseln;
    _lauf.duration = Duration(
      milliseconds: (140 + (_laufZiel - _laufStart).abs() / _breite * 180)
          .round(),
    );
    _lauf.forward(from: 0);
  }

  /// Zeigt den Nachbar-Reiter für den Übergang (oder Gummiband am Rand).
  ///
  /// Der Nachbar kommt beim ersten Mal aus dem Builder und lebt ab
  /// dann in seinem festen Platz weiter - ein späterer Besuch lädt
  /// die Seite also NICHT neu (genau der Nutzerbefund).
  void _nachbarZeigen(int richtung) {
    final ziel = widget.index + richtung;
    if (ziel < 0) {
      _ohneNachbar = true;
      return;
    }
    if (!_seiten.containsKey(ziel)) {
      final nachbar = widget.nachbarBuilder?.call(ziel);
      if (nachbar == null) {
        _ohneNachbar = true;
        return;
      }
      _seiten[ziel] = nachbar;
    }
    _zweitIndex = ziel;
    // Der Nachbar liegt auf der Seite, in die gewischt wird: beim
    // Wischen nach links (nächster Reiter) kommt er von rechts.
    _zweitSeite = richtung > 0 ? 1 : -1;
  }

  @override
  void didUpdateWidget(covariant _TabSwipe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index == oldWidget.index &&
        widget.hauptReiter == oldWidget.hauptReiter &&
        identical(widget.child, oldWidget.child)) {
      return; // Nichts Neues - kein Aufbau, keine Bewegung.
    }

    if (widget.index != oldWidget.index && _zweitIndex == widget.index) {
      // Der Abschluss eines Wisch-Einrastens: der Nachbar-Platz IST
      // jetzt der aktuelle - dieselben Widgets, nur die Rollen
      // wechseln. KEIN Neuaufbau (genau das war der Lade-Befund).
      _seiteEinordnen();
      setState(() {
        _zweitIndex = null;
        _wechsleNachLauf = false;
        _weg = 0;
      });
      // ERST NACH DEM FRAME: wir sind mitten im Bauen (der Wert geht
      // zur Reiter-Leiste, deren Elemente gerade aufgebaut werden).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _lageMelden();
      });
      return;
    }

    if (widget.hauptReiter && widget.index != oldWidget.index) {
      // TIPP auf einen Reiter: die alte Seite gleitet heraus, die
      // neue herein - beide sichtbar bis zum Einrasten.
      _seiteEinordnen();
      setState(() {
        _ausgehend = oldWidget.hauptReiter ? oldWidget.index : _unterseiteSlot;
        _ausgehendSeite = widget.index > oldWidget.index ? -1 : 1;
        _zweitIndex = null;
        _weg = -_ausgehendSeite * _breite;
      });
      _animiere(0);
      return;
    }

    // Direkter Tausch: Unterscreen zu Unterscreen, oder dieselbe
    // Route neu aufgebaut. Keine Bewegung, kein Neuladen der Reiter.
    setState(() {
      _seiteEinordnen();
      _zweitIndex = null;
      _ausgehend = null;
      _weg = 0;
    });
    // ERST NACH DEM FRAME (wir sind mitten im Bauen): die Hervorhebung
    // folgt dem Reiter, ohne dass die Leiste mitten im Aufbau
    // benachrichtigt wird.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _lageMelden();
    });
  }

  @override
  void dispose() {
    _lauf.dispose();
    super.dispose();
  }

  /// Welche Plätze sind gerade sichtbar?
  bool _sichtbar(int platz) =>
      platz == _sichtbarAktuell || platz == _zweitIndex || platz == _ausgehend;

  /// Wo liegt der Platz [platz] gerade (Versatz in Pixeln)?
  double _offsetFuer(int platz, double breite) {
    if (platz == _sichtbarAktuell) return _weg;
    if (platz == _zweitIndex) return _weg + _zweitSeite * breite;
    if (platz == _ausgehend) return _weg + _ausgehendSeite * breite;
    return 0;
  }

  /// Ein Platz im Stack: [Offstage] hält nicht Sichtbare lebendig,
  /// der Versatz bewegt sie wie am Finger.
  Widget _platz(int platz, Widget inhalt, double breite) {
    return Offstage(
      offstage: !_sichtbar(platz),
      child: Transform.translate(
        offset: Offset(_offsetFuer(platz, breite), 0),
        child: inhalt,
      ),
    );
  }

  /// Der Seiten-Aufbau: alle lebenden Plätze, bewegt über den Lauf.
  Widget _aufbau(double breite) {
    return AnimatedBuilder(
      animation: _lauf,
      builder: (context, _) {
        return Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            for (final eintrag in _seiten.entries)
              _platz(eintrag.key, eintrag.value, breite),
            if (_unterseite != null)
              _platz(_unterseiteSlot, _unterseite!, breite),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final breite = _breite;
    // WICHTIG (16.12.2026, live in den Tests gesehen): der Baum hat
    // IMMER dieselbe Form - auch wenn die Gesten aus sind (Chat,
    // Unterscreens). Ein Formwechsel (mit/ohne GestureDetector) würde
    // die KINDER neu aufbauen: die Seiten würden mitwieder neu laden.
    // Ohne Callbacks fasst der GestureDetector nichts an.
    final gestenAktiv = widget.enabled;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: !gestenAktiv
          ? null
          : (_) {
              _lauf.stop();
              _ohneNachbar = false;
            },
      onHorizontalDragUpdate: !gestenAktiv
          ? null
          : (details) {
              if (_zweitIndex == null && !_ohneNachbar) {
                if (details.delta.dx.abs() < 0.5) return;
                _nachbarZeigen(details.delta.dx > 0 ? -1 : 1);
              }
              final faktor = _zweitIndex == null ? _gummi : 1.0;
              setState(() {
                _weg = (_weg + details.delta.dx * faktor).clamp(
                  -breite,
                  breite,
                );
              });
              // Die Pille der Reiter-Leiste liegt am Finger (siehe
              // _position) - jeder Pixel wandert dorthin.
              _lageMelden();
            },
      onHorizontalDragEnd: !gestenAktiv
          ? null
          : (details) {
              final tempo = details.primaryVelocity ?? 0;
              final schnellerWisch =
                  tempo.abs() > _wischTempo &&
                  (tempo < 0) == (_weg < 0) &&
                  _weg.abs() >= breite * _flickAnteil;
              if (_zweitIndex != null &&
                  (_weg.abs() >= breite * _einrastAnteil || schnellerWisch)) {
                // EINRASTEN: die Seite fährt ganz rein, dann wechselt
                // der Reiter. Der Wechsel liegt bewusst am ENDE der
                // Geste.
                HapticFeedback.selectionClick();
                _animiere(-_zweitSeite * breite, wechseln: true);
                return;
              }
              // Zurückfedern in die Ausgangslage.
              _animiere(0);
            },
      onHorizontalDragCancel: !gestenAktiv ? null : () => _animiere(0),
      child: _aufbau(breite),
    );
  }
}
