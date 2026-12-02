import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/widgets/common/pinned_network_image.dart';

/// Geburtstags-Stile (Nutzerwunsch: schick, nicht kitschig): 5 wählbare
/// Designs für das Profil am Geburtstag. Der Stil wirkt NUR am Geburtstag
/// (Tag/Monat des Geburtsdatums) - sonst ist das Profil unverändert.
///
/// Slugs (serverseitig per CHECK erzwungen, Migration 115):
/// classic, midnight, sage, rose, mono.
class BirthdayStyle {
  const BirthdayStyle._();

  static const List<String> values = [
    'classic',
    'midnight',
    'sage',
    'rose',
    'mono',
  ];

  static String labelKey(String style) => 'birthday.style.$style';

  static bool isKnown(String style) => values.contains(style);

  static String orDefault(String? style) =>
      (style != null && isKnown(style)) ? style : values.first;

  /// Der Hintergrund des Geburtstagsthemes (der Verlauf des Stils).
  ///
  /// NUTZERWUNSCH (22.11.2026): "Die Geburtstagsvorschau ist noch immer
  /// komplett falsch, da der Hintergrund nicht der des
  /// Geburtstagsthemes ist." Der Hintergrund lag vorher PRIVAT in der
  /// Vorschaukarte - die Profilfläche ([BirthdayStyleSurface]) hatte
  /// deshalb eine eigene, schwache Tönung und zeigte nie den Verlauf,
  /// den der Nutzer gewählt hat (und den er in der Auswahl sieht).
  ///
  /// Es ist derselbe Verlauf für Auswahl, Profil und Vorschau - so
  /// kann die Vorschau nicht vom echten Profil abweichen.
  static LinearGradient gradientFor(String style, BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final surface = scheme.surfaceContainerHighest;
    switch (style) {
      case 'midnight':
        return const LinearGradient(
          colors: [Color(0xFF1A2340), Color(0xFF2E3E6E)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        );
      case 'sage':
        return LinearGradient(
          colors: [const Color(0xFF9CAF88), surface],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        );
      case 'rose':
        return LinearGradient(
          colors: [const Color(0xFFE8B4B8), surface],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        );
      case 'mono':
        return const LinearGradient(
          colors: [Color(0xFF2B2B2B), Color(0xFF5A5A5A)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        );
      case 'classic':
      default:
        return LinearGradient(
          colors: [const Color(0xFFC9A227).withValues(alpha: 0.55), surface],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        );
    }
  }

  /// Die Textfarbe, die auf dem Hintergrund des Stils lesbar ist.
  ///
  /// Bei den dunklen Stilen (midnight, mono) muss der Text hell sein -
  /// sonst steht schwarzer Text auf dunkelblaüm Grund.
  static Color foregroundFor(String style, BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    switch (style) {
      case 'midnight':
      case 'mono':
        return Colors.white;
      default:
        return scheme.onSurface;
    }
  }
}

/// Vorschaukarte für einen Geburtstags-Stil: MINI-PROFIL-SCREEN-VORSCHAU
/// (NUTZERWUNSCH: "ein richtiger Profilscreen" + "Themes besonders") -
/// dezent, kein Kitsch: Avatar-Kreis, Namenszeile, Interessen-Chips und
/// ein stil-eigener EFFEKTRAND (metallic Schein bei Midnight/Mono,
/// sanftes Schimmern bei Rose/Sage/Gold). Der Effekt lebt IM Stil und
/// ist nie nur eine Farbänderung.
/// Vorschaukarte für einen Geburtstags-Stil.
///
/// v0.10.0: War eine Mini-Kachel (128 px) mit gestauchten Profilbalken.
/// Nutzerfeedback: "zeigt kein Vollbild, nur das kleine Bild". Jetzt
/// eine echte Profil-Vorschau in Phone-Breite, mit frei wählbarer
/// Größe ([large]) und optional echtem Profilbild ([avatarPath]) statt
/// eines Platzhalter-Symbols.
///
/// Zwei Betriebsarten, beide mit demselben Aufbau:
///  * [large] = false - Kachel im Auswahl-Wrap (WhatsNew, Profil-Edit).
///  * [large] = true - eine Zeile, die zur Laufzeit des Stils die
///    tatsächliche Breite einnimmt. Für die Einrichtung, wo es eine
///    Entscheidung ist und nicht nur eine Nebenheit.
class BirthdayStylePreview extends StatelessWidget {
  const BirthdayStylePreview({
    required this.style,
    required this.selected,
    required this.onTap,
    super.key,
    this.large = false,
    this.avatarPath,
  });

  final String style;
  final bool selected;
  final VoidCallback onTap;

  /// Vollbreite statt 128-px-Kachel.
  final bool large;

  /// Pfad des Profilbilds. `null` = Platzhalter-Symbol.
  ///
  /// Bewusst ein Pfad und kein Bild-Provider: die Auflösung gehört in
  /// den Aufrufer, der die Signierlogik kennt. So hält dieses Widget
  /// keine Abhängigkeit vom Storage.
  final String? avatarPath;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = _foregroundFor(style, context);

    final avatarSize = large ? 64.0 : 30.0;
    final radius = large ? 24.0 : 16.0;

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: large ? null : 128,
        padding: large
            ? const EdgeInsets.fromLTRB(16, 16, 16, 18)
            : EdgeInsets.zero,
        decoration: BoxDecoration(
          gradient: _gradientFor(style, context),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: selected
                ? scheme.primary
                : scheme.outline.withValues(alpha: 0.4),
            width: selected ? 2.5 : 1,
          ),
          boxShadow: _glowFor(style, context),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Mini-Profil-Kopf (wie ein Profil-Screen gestaucht).
            Container(
              padding: large
                  ? const EdgeInsets.all(14)
                  : const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              decoration: BoxDecoration(
                gradient: _headerWashFor(style, context),
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(radius - 1),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: avatarSize,
                    height: avatarSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: fg.withValues(alpha: 0.25),
                      border: Border.all(
                        color: fg.withValues(alpha: 0.6),
                        width: large ? 2 : 1,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: _avatarChild(fg),
                  ),
                  SizedBox(width: large ? 14 : 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Name-Zeile (weicher Balken).
                        Container(
                          width: large ? 120 : 52,
                          height: large ? 10 : 5,
                          decoration: BoxDecoration(
                            color: fg.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        SizedBox(height: large ? 7 : 4),
                        Container(
                          width: large ? 88 : 38,
                          height: large ? 7 : 3,
                          decoration: BoxDecoration(
                            color: fg.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.cake_outlined,
                    size: large ? 26 : 15,
                    color: fg.withValues(alpha: 0.9),
                  ),
                ],
              ),
            ),
            Padding(
              padding: large
                  ? const EdgeInsets.fromLTRB(16, 14, 16, 0)
                  : const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Interessen-Zeile (zwei Chips andeuten).
                  Row(
                    children: [
                      _miniChip(fg, large),
                      SizedBox(width: large ? 8 : 4),
                      _miniChip(fg, large),
                    ],
                  ),
                  SizedBox(height: large ? 12 : 5),
                  _line(fg, large ? 200 : 64, 0.35, large),
                  SizedBox(height: large ? 8 : 4),
                  _line(fg, large ? 150 : 46, 0.25, large),
                  SizedBox(height: large ? 14 : 8),
                  Text(
                    L10n.t(context, BirthdayStyle.labelKey(style)),
                    style:
                        (large
                                ? Theme.of(context).textTheme.titleMedium
                                : Theme.of(context).textTheme.labelSmall)
                            ?.copyWith(
                              fontWeight: selected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              color: fg,
                            ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Echtes Profilbild, wenn einer da ist, sonst das Person-Symbol.
  Widget _avatarChild(Color fg) {
    final path = avatarPath;
    if (path == null || path.isEmpty) {
      return _placeholder(fg);
    }
    // Ein Klartext-Signed-Storage-Pfad (drei Teile durch '|') kann
    // hier nicht aufgelöst werden - das Auflösen gehört in den
    // Aufrufer mit Storage-Zugriff. Dann bleibt das Symbol, statt ein
    // kaputtes Bild zu zeigen.
    if (path.contains('|')) {
      return _placeholder(fg);
    }
    // SICHERHEIT (Audit 16.11.2026): Das Bild lädt über den gepinnten
    // Client - `Image.network` hängt am System-Trust-Store und würde
    // eine nachinstallierte Fremd-CA durchlassen.
    return PinnedNetworkImage(
      url: path,
      fit: BoxFit.cover,
      // Das Bild ist hier Andeutung, nicht Inhalt: wenige Pixel reichen
      // und der Decode kostet auf schwachen Geräten nichts.
      cacheWidth: (large ? 64 : 30) * 3,
      errorBuilder: (_, _, _) => _placeholder(fg),
    );
  }

  Widget _placeholder(Color fg) =>
      Icon(Icons.person, size: large ? 34 : 17, color: fg);

  /// Kleine Interessen-Chip-Andeutung in der Vorschau.
  Widget _miniChip(Color fg, bool large) => Container(
    width: large ? 68 : 30,
    height: large ? 26 : 12,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(large ? 13 : 6),
      color: fg.withValues(alpha: 0.22),
      border: Border.all(color: fg.withValues(alpha: 0.4)),
    ),
  );

  /// Feiner Balken (Platzhalter für Textzeilen).
  Widget _line(Color fg, double w, double alpha, bool large) => Container(
    width: w,
    height: large ? 8 : 3,
    decoration: BoxDecoration(
      color: fg.withValues(alpha: alpha),
      borderRadius: BorderRadius.circular(2),
    ),
  );

  /// Dezente Verläufe je Stil (Light/Dark-tauglich über Scheme-Farben
  /// gemischt mit Stil-Akzent).
  ///
  /// DER HINTERGRUND DES THEMAS (20.11.2026) - er liegt jetzt in
  /// [BirthdayStyle.gradientFor], damit Profil, Vorschau und Auswahl
  /// denselben Hintergrund benutzen. Vorher war er nur hier (privat),
  /// und die Profilfläche malte eine eigene, schwache Tönung.
  static LinearGradient _gradientFor(String style, BuildContext context) =>
      BirthdayStyle.gradientFor(style, context);

  /// Kopf-Waschung (leichter Schein im Profil-Kopfbereich, je Stil
  /// anders - Midnight/Mono dunkler Schein, Rose/Sage/Gold warm).
  static LinearGradient _headerWashFor(String style, BuildContext context) {
    switch (style) {
      case 'midnight':
        return const LinearGradient(
          colors: [Color(0x33B39DDB), Color(0x111A2340)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        );
      case 'mono':
        return const LinearGradient(
          colors: [Color(0x33FFFFFF), Color(0x112B2B2B)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        );
      case 'rose':
        return const LinearGradient(
          colors: [Color(0x44FFD9E0), Color(0x22E8B4B8)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        );
      case 'sage':
        return const LinearGradient(
          colors: [Color(0x44D7E4C7), Color(0x119CAF88)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        );
      case 'classic':
      default:
        return const LinearGradient(
          colors: [Color(0x44F3DFA2), Color(0x11C9A227)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        );
    }
  }

  /// Stil-eigener Effektrand (NUTZERWUNSCH "Themes besonders, mit
  /// Effekten"): Midnight/Mono erhalten einen metallischen Doppelschein,
  /// Rose einen warmen Rosé-Glow, Sage einen erdigen Schimmer, Gold
  /// (classic) einen zarten goldenen Schein. Subtil - nie kitschig.
  static List<BoxShadow> _glowFor(String style, BuildContext context) {
    switch (style) {
      case 'midnight':
        return [
          BoxShadow(
            color: const Color(0xFF6C7BFF).withValues(alpha: 0.28),
            blurRadius: 10,
            spreadRadius: 1,
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 14,
          ),
        ];
      case 'mono':
        return [
          BoxShadow(
            color: Colors.white.withValues(alpha: 0.18),
            blurRadius: 8,
            spreadRadius: 1,
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 12,
          ),
        ];
      case 'rose':
        return [
          BoxShadow(
            color: const Color(0xFFE8B4B8).withValues(alpha: 0.45),
            blurRadius: 10,
            spreadRadius: 1,
          ),
        ];
      case 'sage':
        return [
          BoxShadow(
            color: const Color(0xFF9CAF88).withValues(alpha: 0.35),
            blurRadius: 10,
            spreadRadius: 1,
          ),
        ];
      case 'classic':
      default:
        return [
          BoxShadow(
            color: const Color(0xFFC9A227).withValues(alpha: 0.35),
            blurRadius: 10,
            spreadRadius: 1,
          ),
        ];
    }
  }

  static Color _foregroundFor(String style, BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    switch (style) {
      case 'midnight':
      case 'mono':
        return Colors.white;
      default:
        return scheme.onSurface;
    }
  }
}

/// Auswahl für die 5 Geburtstags-Stile.
///
/// Zwei Betriebsarten:
///
///  * [large] = false (Standard) - fünf 128-px-Kacheln im Wrap.
///    für Nebenschauplätze (Profil bearbeiten, Was ist neu).
///  * [large] = true - EINE Vorschau in voller Breite mit den Styles
///    als Segment-Reihe darunter. für die Einrichtung: dort ist der
///    Stil eine Entscheidung, und 128 px waren die Ursache der
///    Rückmeldung "das ist nur ein kleines Bild".
class BirthdayStylePicker extends StatelessWidget {
  const BirthdayStylePicker({
    required this.selected,
    required this.onSelected,
    super.key,
    this.large = false,
    this.avatarPath,
  });

  final String selected;
  final ValueChanged<String> onSelected;

  /// Volle Breite statt Kachel-Wrap.
  final bool large;

  /// Pfad des Profilbilds für die Vorschau (nur bei [large] genutzt).
  final String? avatarPath;

  @override
  Widget build(BuildContext context) {
    final current = BirthdayStyle.orDefault(selected);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          L10n.t(context, 'birthday.styleTitle'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(
          L10n.t(context, 'birthday.pickHint'),
          style: const TextStyle(fontSize: 12, color: Colors.grey),
        ),
        const SizedBox(height: 12),
        if (!large) ...[
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final style in BirthdayStyle.values)
                BirthdayStylePreview(
                  style: style,
                  selected: current == style,
                  onTap: () => onSelected(style),
                ),
            ],
          ),
        ] else ...[
          // Eine breite Vorschau des AKTUELLEN Stils. Wechseln tut die
          // Segment-Reihe darunter - nicht durch Antippen der Vorschau.
          // Bei 5 Stilen nebeneinander würde die Vorschau sonst selbst
          // zur Kachelreihe schrumpfen.
          BirthdayStylePreview(
            style: current,
            selected: true,
            large: true,
            avatarPath: avatarPath,
            onTap: () {},
          ),
          const SizedBox(height: 14),
          // Segment-Reihe: Wrap statt Row, weil die deutschen Stilnamen
          // bei 1,5-facher Schrift sonst überlaufen würden.
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final style in BirthdayStyle.values)
                _LargeStyleChip(
                  label: L10n.t(context, BirthdayStyle.labelKey(style)),
                  selected: current == style,
                  onTap: () => onSelected(style),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Stil-Chip für die große Vorschau. Radius 24 wie die Kacheln der App.
class _LargeStyleChip extends StatelessWidget {
  const _LargeStyleChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.primaryContainer
          : scheme.surfaceContainerHighest.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: selected ? scheme.onPrimaryContainer : scheme.onSurface,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

/// Dezenter Geburtstags-Chip ("Alles Gute zum Geburtstag!", kein Kitsch:
/// kleine Torte + Text in einer Pill).
///
/// FARBLEHRE (02.12.2026, Betreiber: "Das Alles Gute zum Geburtstag ist
/// außerdem in der falschen Farbe"): Der Chip liegt AUF dem Stil-Verlauf
/// (Eigenes Profil, Profilvorschau, fremdes Profil) und verwendete vorher
/// `scheme.tertiaryContainer` - eine Material-3-Standardfarbe, die zum
/// gewählten Stil nichts sagte (bei midnight stand ein grünlicher Pill
/// auf dem dunklen Verlauf von diesem Stil). Jetzt dieselbe lesbare Farbe wie in der
/// Auswahl-Vorschau: [BirthdayStyle.foregroundFor] des Stils, nur
/// transparent hinterlegt - hell auf midnight/mono, dunkel auf
/// classic/sage/rose, in jedem Theme.
class BirthdayChip extends StatelessWidget {
  const BirthdayChip({this.style, super.key});

  /// Der Stil, der gerade aktiv ist. Null = Klassisch (derselbe
  /// Fallback wie überall sonst in der App).
  final String? style;

  @override
  Widget build(BuildContext context) {
    final stil = BirthdayStyle.orDefault(style);
    final fg = BirthdayStyle.foregroundFor(stil, context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: fg.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.cake_outlined,
            size: 14,
            color: fg,
          ),
          const SizedBox(width: 6),
          // Flexible: der Text darf umbrechen. Ohne das wäre der Chip
          // bei großer Schrift (bis 3,2x) breiter als der Bildschirm -
          // er lief dann seitlich aus dem Rand (RenderFlex-Overflow).
          Flexible(
            child: Text(
              L10n.t(context, 'birthday.todayTitle'),
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: fg,
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}

/// Flächige Geburtstags-Tönung für einen ganzen Profilbereich.
///
/// NUTZERWUNSCH (30.10.2026): "Die Geburtstags-Vorschau soll die ganze
/// Fläche einfärben, nicht nur den Rand vom Bild." Der vorhandene
/// [BirthdayStyleFrame] bleibt als Akzent um das Bild; diese Fläche legt
/// den Stil zusätzlich hinter den gesamten Inhalt.
///
/// NUTZERWUNSCH (22.11.2026): "Die Geburtstagsvorschau ist noch immer
/// komplett falsch, da der Hintergrund nicht der des Geburtstagsthemes
/// ist." Deshalb malt die Fläche jetzt [BirthdayStyle.gradientFor] - den
/// Hintergrund, den der Nutzer in der Auswahl sieht. Vorher war es eine
/// eigene, schwache Tönung (22 % Akzent auf der weißen Fläche) - bei
/// midnight und mono war die Fläche damit praktisch weiß.
///
/// Der Text auf der Fläche bekommt die passende Farbe
/// ([BirthdayStyle.foregroundFor]) - bei den dunklen Stilen (midnight,
/// mono) muss er hell sein, sonst steht schwarzer Text auf dunklem
/// Grund.
class BirthdayStyleSurface extends StatelessWidget {
  const BirthdayStyleSurface({
    required this.style,
    required this.active,
    required this.child,
    super.key,
    this.borderRadius = BorderRadius.zero,
    this.duration = const Duration(milliseconds: 250),
  });

  final String style;
  final bool active;
  final Widget child;
  final BorderRadius borderRadius;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    if (!active) return child;
    return AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        gradient: BirthdayStyle.gradientFor(style, context),
        borderRadius: borderRadius,
      ),
      // Die runden Ecken dürfen das Kind nicht überragen.
      clipBehavior: Clip.antiAlias,
      child: DefaultTextStyle.merge(
        // NUR die Farbe - Größe und Schriftart kommen aus dem Theme.
        style: TextStyle(color: BirthdayStyle.foregroundFor(style, context)),
        child: child,
      ),
    );
  }
}

/// Dezenter Stil-Rahmen fürs Profilbild am Geburtstag: 3 px Verlauf als
/// Border um das Kind-Widget (kein Konfetti, kein Kitsch).
class BirthdayStyleFrame extends StatelessWidget {
  const BirthdayStyleFrame({
    required this.style,
    required this.active,
    required this.child,
    required this.borderRadius,
    super.key,
  });

  final String style;
  final bool active;
  final Widget child;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    if (!active) return child;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        gradient: BirthdayStylePreview._gradientFor(
          BirthdayStyle.orDefault(style),
          context,
        ),
        borderRadius: BorderRadius.circular(borderRadius + 3),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: child,
      ),
    );
  }
}
