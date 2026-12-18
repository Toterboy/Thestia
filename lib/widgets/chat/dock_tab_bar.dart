import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:thestia/l10n/app_strings.dart';

/// Ein Reiter des Docks.
class DockTab {
  const DockTab({
    required this.route,
    required this.icon,
    required this.labelKey,
  });

  /// Ziel-Route des Reiters.
  final String route;

  /// Symbol des Reiters.
  final IconData icon;

  /// L10n-KEY der Beschriftung (kein Text - der Text kommt aus
  /// [L10n.t]).
  final String labelKey;
}

/// Die Reiter-Leiste der App - ein schwebendes DOCK.
///
/// NUTZERWUNSCH (28.10.2026): "Die Reiterleiste unten sieht nicht
/// wirklich anders und mehr besonders oder einzigartig aus. Sie soll
/// vollständig überarbeitet werden. Die Icons können bleiben, aber
/// das Design generell von der Leiste nicht." Und: "Ich mächte die
/// Leiste einfach anders haben, da fast jede Android App sie so hat
/// und damit meine App sehr ähnlich wie die anderen aussieht. Sie
/// soll jedoch etwas besonderes sein, was immer noch sehr
/// benutzerfreundend ist."
///
/// NUTZERWUNSCH (30.10.2026): "Die Beschriftung soll immer unter dem
/// Icon stehen, bei allen vier Reitern." Vorher trugen nur der aktive
/// Reiter einen Text, die inaktiven zeigten ausschließlich ihr Symbol.
///
/// NUTZERWUNSCH (19.12.2026): "Wenn man zwischen den vier Reitern
/// swiped soll unten in der Reiterleiste es sich auch gleich
/// mitverschieben und nicht 'neu aufploppen'. Auch wenn man zwischen
/// zwei screens ist, soll das unten sichtbar sein. Es soll leicht
/// leuchten/heller hervorgehoben sein, wo man gerade ist."
///
/// WAS DIESES DOCK ANDERS MACHT:
///   * Jeder Reiter trägt sein Symbol UND seine Beschriftung - immer.
///   * Der aktive Reiter bekommt zusätzlich die gefüllte Pille um das
///     Symbol. Die Position der Symbole bleibt dabei unverändert, weil
///     die Pille in einem festen 40x32-Feld sitzt.
///   * DIE PILLE GLEITET: Über [lage] bekommt die Leiste eine
///     laufende Position in Reiter-Einheiten (0 = erster Reiter,
///     0.5 = halbwegs zwischen erstem und zweitem). Während eines
///     Wischens wandert die Pille dann MIT dem Finger - sie ploppt
///     nicht erst nach dem Einrasten an die neue Stelle (siehe
///     [MainNavigation] und _TabSwipe).
///   * Der aktive Reiter "leuchtet" sanft: die Pille trägt zwei weiche
///     Schatten um die Primärfarbe, die Beschriftung steht fett und
///     farbig darunter.
///   * Das Ganze sitzt als schmales Dock über dem Rand, nicht als
///     randabfallender Balken.
///
/// BEDIENBARKEIT (der Nutzerwunsch sagt ausdrücklich: "immer noch
/// sehr benutzerfreundend"):
///   * Jeder Reiter trägt seine Beschriftung - man ist nie ratlos.
///   * Jeder Reiter hat eine Trefferfläche von mindestens 44 dp Höhe.
///   * Die Semantik meldet den aktiven Zustand an Screenreader.
///   * Ein Haptik-Klick bestätigt den Wechsel.
class DockTabBar extends StatelessWidget {
  const DockTabBar({
    required this.index,
    required this.tabs,
    required this.onSelected,
    this.lage,
    super.key,
  });

  /// Index des aktiven Reiters.
  final int index;

  /// Die Reiter der Leiste.
  final List<DockTab> tabs;

  /// Wird beim Wechsel des Reiters aufgerufen.
  final ValueChanged<int> onSelected;

  /// DER ÜBERGANGSWERT (optional, NUTZERWUNSCH 19.12.2026): die
  /// laufende Position der Hervorhebung in Reiter-Einheiten
  /// (0.0 = erster Reiter, 0.5 = halbwegs zwischen erstem und
  /// zweitem, ...). Während eines Wischens gibt die Reiter-Leiste der
  /// App ([MainNavigation]) hier den Fingerstand mit - die Pille
  /// gleitet dann MIT, statt nach dem Einrasten umzuspringen. Ohne
  /// diesen Wert bleibt es beim einfachen Verhalten: die Pille steht
  /// auf [index] (alle anderen Nutzungen sind dadurch unverändert).
  final ValueListenable<double>? lage;

  /// Radius der Pille. 999 macht aus jedem Rechteck eine Pille
  /// unabhängig von der Höhe.
  static const double _pilleRadius = 999;

  /// Breite und Höhe der Pille (ein festes Feld um das Symbol).
  static const double _pilleBreite = 40;
  static const double _pilleHoehe = 32;

  @override
  Widget build(BuildContext context) {
    final lage = this.lage;
    if (lage == null) {
      return _DockAufbau(
        tabs: tabs,
        index: index,
        position: index.toDouble(),
        onSelected: onSelected,
      );
    }
    // Die Pille folgt dem Übergangswert - jeder Wischpixel bewegt sie.
    return ValueListenableBuilder<double>(
      valueListenable: lage,
      builder: (context, wert, _) {
        return _DockAufbau(
          tabs: tabs,
          index: index,
          position: wert,
          onSelected: onSelected,
        );
      },
    );
  }
}

/// Der Aufbau des Docks: die gleitende Pille UNTER den Reitern.
class _DockAufbau extends StatelessWidget {
  const _DockAufbau({
    required this.tabs,
    required this.index,
    required this.position,
    required this.onSelected,
  });

  final List<DockTab> tabs;
  final int index;

  /// Die laufende Position der Hervorhebung (0 = erster Reiter, 0.5 =
  /// halbwegs zwischen erstem und zweitem, ...).
  final double position;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        // FESTE SLOTS: Jeder Reiter bekommt genau ein Viertel der
        // Breite. Dadurch stehen die Symbole IMMER an derselben
        // Stelle - beim Wechsel rutscht nichts (siehe
        // DockTabBar).
        final slotBreite = constraints.maxWidth / tabs.length;
        return Stack(
          children: [
            // DIE PILLE: EIN Objekt, das zwischen den Reitern hin- und
            // hergleitet (NUTZERWUNSCH 19.12.2026: "es soll unten in
            // der Reiterleiste es sich auch gleich mitverschieben").
            // Sie liegt UNTER den Symbolen und wandert über die
            // laufende Position - beim Wischen also sichtbar am Finger,
            // beim Einrasten sanft am Ziel.
            Positioned(
              left:
                  slotBreite * position +
                  (slotBreite - DockTabBar._pilleBreite) / 2,
              top: 6,
              width: DockTabBar._pilleBreite,
              height: DockTabBar._pilleHoehe,
              child: DecoratedBox(
                key: const ValueKey<String>('dock-pille'),
                decoration: BoxDecoration(
                  color: scheme.primary,
                  borderRadius: BorderRadius.circular(DockTabBar._pilleRadius),
                  // EIN LEICHTES LEUCHTEN (NUTZERWUNSCH 19.12.2026:
                  // "Es soll leicht leuchten/heller hervorgehoben sein,
                  // wo man gerade ist."): ein enger Schatten trägt die
                  // Pille, ein weiterer weicher gibt ihr den Schein -
                  // ohne aufzutragen.
                  boxShadow: [
                    BoxShadow(
                      color: scheme.primary.withValues(alpha: 0.35),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                    BoxShadow(
                      color: scheme.primary.withValues(alpha: 0.22),
                      blurRadius: 22,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
              ),
            ),
            Row(
              children: [
                for (var i = 0; i < tabs.length; i++)
                  // FESTE SLOTS (siehe oben): jeder Reiter ein Viertel.
                  Expanded(
                    child: _DockTabItem(
                      tab: tabs[i],
                      selected: i == index,
                      // WIE SEHR liegt die Pille gerade unter diesem
                      // Reiter? 1 = ganz, 0 = gar nicht - dazwischen
                      // gleitet sie. Die Farben interpolieren damit
                      // genauso wie die Pille selbst.
                      hebung: (1 - (position - i).abs()).clamp(0.0, 1.0),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        onSelected(i);
                      },
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _DockTabItem extends StatelessWidget {
  const _DockTabItem({
    required this.tab,
    required this.selected,
    required this.hebung,
    required this.onTap,
  });

  final DockTab tab;

  /// Ist das der aktive Reiter (für die Semantik)?
  final bool selected;

  /// Wie sehr die Pille gerade unter diesem Reiter liegt (0 bis 1).
  ///
  /// NUTZERWUNSCH (19.12.2026): die Hervorhebung soll beim Wischen
  /// MITGLEITEN - Symbol und Beschriftung weichen deshalb stufenlos
  /// zwischen "aktiv" und "ruhend" aus, statt umzuspringen.
  final double hebung;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final symbolFarbe = Color.lerp(
      scheme.onSurfaceVariant,
      scheme.onPrimary,
      hebung,
    );
    final beschriftung = L10n.t(context, tab.labelKey);

    return Semantics(
      selected: selected,
      button: true,
      label: beschriftung,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(DockTabBar._pilleRadius),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Das Symbol sitzt IMMER mittig in einem festen
                // 40x32-Feld - dasselbe Feld, in dem die Pille liegt.
                // Dadurch bleibt das Symbol beim Wechsel exakt an
                // derselben Stelle stehen.
                SizedBox(
                  width: DockTabBar._pilleBreite,
                  height: DockTabBar._pilleHoehe,
                  child: Icon(tab.icon, size: 21, color: symbolFarbe),
                ),
                const SizedBox(height: 3),
                // Das Label: IMMER sichtbar (NUTZERWUNSCH 30.10.2026).
                // Der aktive Reiter trägt es in der Primärfarbe und
                // fett, die übrigen gedämpft - beim Wischen geht der
                // Wechsel stufenlos (genau wie bei der Pille).
                //
                // Die Höhe ist eine Mindesthöhe: Bei großer Schrift
                // (bis 3,2x) wäre der Text in einer festen 16-Pixel-
                // Box abgeschnitten - der Label wäre dann unlesbar.
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 16),
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    style:
                        theme.textTheme.labelSmall?.copyWith(
                          color: Color.lerp(
                            scheme.onSurfaceVariant,
                            scheme.primary,
                            hebung,
                          ),
                          fontWeight: FontWeight.lerp(
                            FontWeight.w500,
                            FontWeight.w700,
                            hebung,
                          ),
                          height: 1.1,
                        ) ??
                        const TextStyle(fontSize: 11, height: 1.1),
                    child: Text(
                      beschriftung,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.clip,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
