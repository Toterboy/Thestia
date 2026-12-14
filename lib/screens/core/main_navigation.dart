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
class MainNavigation extends ConsumerWidget {
  const MainNavigation({required this.child, this.nachbarBuilder, super.key});

  final Widget child;

  /// Baut die Seite eines Nachbar-Reiters für den Wisch-Übergang
  /// (beide Seiten liegen während des Ziehens gleichzeitig am Finger).
  /// Ohne diesen Builder gibt es beim Wischen nur einen weichen
  /// Widerstand ohne Nachbar-Vorschau.
  final Widget? Function(int tabIndex)? nachbarBuilder;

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

  int _index(String location) {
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
  Future<void> _goToTab(BuildContext context, WidgetRef ref, int i) async {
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final routerState = GoRouterState.of(context);
    final location = routerState.matchedLocation;
    // Letzte wiederherstellbare Route für Kaltstarts nach Prozesstod
    // sichern (v0.9.1) - nur bei Wechsel, kein Schreiben pro Build.
    final concretePath = routerState.uri.path;
    if (concretePath != _lastSavedRoute) {
      _lastSavedRoute = concretePath;
      if (isRestorableRoute(concretePath)) {
        unawaited(_saveLastRoute(ref, concretePath));
      }
    }
    final computedIndex = _index(location);
    // Zentralen State synchronisieren, damit er überall konsistent ist.
    final stateIndex = ref.watch(currentNavIndexProvider);
    final index = stateIndex == computedIndex ? stateIndex : computedIndex;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ref.read(currentNavIndexProvider) != computedIndex) {
        ref.read(currentNavIndexProvider.notifier).state = computedIndex;
      }
    });

    final hideNav = _hideForLocation(location, routerState.uri.path);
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
      tabs: _tabs,
      onSelected: (i) => _goToTab(context, ref, i),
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
        !hideNav && !useRail && _routes.contains(routerState.uri.path);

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
        value: _overlayStyle(context),
        child: useRail && !hideNav
            ? Row(
                children: [
                  NavigationRail(
                    selectedIndex: index,
                    onDestinationSelected: (i) => _goToTab(context, ref, i),
                    labelType: NavigationRailLabelType.all,
                    destinations: _tabs
                        .map(
                          (t) => NavigationRailDestination(
                            icon: Icon(t.icon),
                            label: Text(L10n.t(context, t.labelKey)),
                          ),
                        )
                        .toList(),
                  ),
                  const VerticalDivider(width: 1, thickness: 1),
                  Expanded(child: child),
                ],
              )
            : _TabSwipe(
                enabled: swipeAktiv,
                index: index,
                nachbarBuilder: nachbarBuilder,
                onSwipe: (richtung) {
                  final ziel = index + richtung;
                  if (ziel < 0 || ziel >= _tabs.length) return;
                  _goToTab(context, ref, ziel);
                },
                child: child,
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
/// liegt dann am Finger. Nach dem Einrasten liefert der Router die
/// Zielseite - es ist derselbe Widget-Typ, der Element-Baum bleibt
/// also erhalten und der Seitenzustand geht nicht verloren.
///
/// Er wird nur aktiv, wenn die Reiterleiste sichtbar ist - im Chat oder
/// im Quiz würde ein Wischen sonst unerwartet den Reiter wechseln.
class _TabSwipe extends StatefulWidget {
  const _TabSwipe({
    required this.child,
    required this.onSwipe,
    required this.enabled,
    required this.index,
    this.nachbarBuilder,
  });

  final Widget child;

  /// Richtung: -1 = zurück (nach rechts wischen), +1 = vor.
  final ValueChanged<int> onSwipe;

  final bool enabled;

  /// Aktueller Reiter.
  final int index;

  /// Baut die Seite eines Nachbar-Reiters für den Übergang. Rückgabe
  /// null heißt: in diese Richtung gibt es nichts (dann gibt es einen
  /// weichen Gummi-Widerstand am Rand).
  final Widget? Function(int tabIndex)? nachbarBuilder;

  @override
  State<_TabSwipe> createState() => _TabSwipeState();
}

class _TabSwipeState extends State<_TabSwipe>
    with SingleTickerProviderStateMixin {
  /// Der Inhalt des AKTUELLEN Reiters - immer eingebaut.
  late Widget _aktuell;

  /// Der zweite sichtbare Inhalt während eines Übergangs (Nachbar beim
  /// Wischen, alter Reiter beim Tippen). Null = kein Übergang.
  Widget? _zweit;

  /// Auf welcher Seite [_zweit] liegt: +1 rechts vom aktuellen, -1 links.
  int _zweitSeite = 1;

  /// Versatz des AKTUELLEN Inhalts in Pixeln: 0 = eingerastet,
  /// -_zweitSeite * Breite = der Zweite ist vollständig eingerastet.
  double _weg = 0;

  /// Der Reiter, zu dem nach dem Einrastet gewechselt wird (für [onSwipe]).
  int? _zweitIndex;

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

  @override
  void initState() {
    super.initState();
    _aktuell = widget.child;
    _lauf.addListener(() {
      final t = Curves.easeOutCubic.transform(_lauf.value.clamp(0.0, 1.0));
      setState(() => _weg = _laufStart + (_laufZiel - _laufStart) * t);
    });
    _lauf.addStatusListener(_beiLaufEnde);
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
        if (_zweit == null) return;
        _animiere(0);
      });
      return;
    }
    // Rückfederung oder Tipp-Gleiten zu Ende: der Zweite verschwindet.
    setState(() => _zweit = null);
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
  void _nachbarZeigen(int richtung) {
    final ziel = widget.index + richtung;
    final nachbar = widget.nachbarBuilder?.call(ziel);
    if (nachbar == null) {
      _ohneNachbar = true;
      return;
    }
    _zweit = nachbar;
    _zweitIndex = ziel;
    // Der Nachbar liegt auf der Seite, in die gewischt wird: beim
    // Wischen nach links (nächster Reiter) kommt er von rechts.
    _zweitSeite = richtung > 0 ? 1 : -1;
  }

  @override
  void didUpdateWidget(covariant _TabSwipe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != oldWidget.index) {
      if (_zweitIndex == widget.index) {
        // Der Abschluss eines Wisch-Einrastens: die Seite steht schon
        // genau da, wo sie hingehört - nur die Zuordnung wechselt.
        _aktuell = widget.child;
        _zweit = null;
        _zweitIndex = null;
        _wechsleNachLauf = false;
        _weg = 0;
        return;
      }
      // TIPP: der Wechsel ist schon entschieden, die Darstellung
      // gleitet aber wie beim Wischen herein - beide Seiten sichtbar.
      _zweit = _aktuell;
      _zweitSeite = widget.index > oldWidget.index ? -1 : 1;
      _aktuell = widget.child;
      _zweitIndex = null;
      _weg = -_zweitSeite * _breite;
      _animiere(0);
      return;
    }
    if (widget.child != oldWidget.child) {
      // Innerhalb desselben Reiters (Unterscreen): direkter Tausch.
      _aktuell = widget.child;
      _zweit = null;
      _zweitIndex = null;
      _weg = 0;
    }
  }

  @override
  void dispose() {
    _lauf.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    final breite = _breite;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) {
        _lauf.stop();
        _ohneNachbar = false;
      },
      onHorizontalDragUpdate: (details) {
        if (_zweit == null && !_ohneNachbar) {
          if (details.delta.dx.abs() < 0.5) return;
          _nachbarZeigen(details.delta.dx > 0 ? -1 : 1);
        }
        final faktor = _zweit == null ? _gummi : 1.0;
        setState(() {
          _weg = (_weg + details.delta.dx * faktor).clamp(-breite, breite);
        });
      },
      onHorizontalDragEnd: (details) {
        final tempo = details.primaryVelocity ?? 0;
        final schnellerWisch =
            tempo.abs() > _wischTempo &&
            (tempo < 0) == (_weg < 0) &&
            _weg.abs() >= breite * _flickAnteil;
        if (_zweit != null &&
            (_weg.abs() >= breite * _einrastAnteil || schnellerWisch)) {
          // EINRASTEN: die Seite fährt ganz rein, dann wechselt der
          // Reiter. Der Wechsel liegt bewusst am ENDE der Geste.
          HapticFeedback.selectionClick();
          _animiere(-_zweitSeite * breite, wechseln: true);
          return;
        }
        // Zurückfedern in die Ausgangslage.
        _animiere(0);
      },
      onHorizontalDragCancel: () => _animiere(0),
      child: AnimatedBuilder(
        animation: _lauf,
        builder: (context, _) {
          return Stack(
            children: [
              if (_zweit != null)
                Transform.translate(
                  offset: Offset(_weg + _zweitSeite * breite, 0),
                  child: _zweit,
                ),
              Transform.translate(offset: Offset(_weg, 0), child: _aktuell),
            ],
          );
        },
      ),
    );
  }
}
