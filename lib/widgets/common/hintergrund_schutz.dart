import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:thestia/widgets/common/app_logo.dart';

/// Der Schutzschild für den App-Switcher (nur iOS).
///
/// WARUM ES DAS GIBT (Sicherheits-Check): iOS legt beim Verlassen der
/// App ein Bild des letzten Bildschirms in den App-Switcher - dort sind
/// Chats, Namen und Fotos sichtbar, auch für alle, die das Gerät nur in
/// die Hand nehmen und nach oben wischen. Dieses Widget legt beim
/// Verlassen der App einen neutralen Schild über den Inhalt und nimmt
/// ihn beim Zurückkommen wieder weg. Das Bild im App-Switcher zeigt
/// dann nur noch den Schild.
///
/// ANDERE PLATTFORMEN BLEIBEN UNVERÄNDERT: Android erlaubt ohnehin ein
/// eigenes Fenster-Flag (FLAG_SECURE) und wurde bewusst nicht
/// umgestellt; der Schutz gilt deshalb nur dort, wo das Problem
/// besteht ([_standardmaessigAktiv]).
///
/// TESTBARKEIT: [aktiv] erzwingt den Schutz unabhängig von der
/// Plattform - so lässt sich das Verhalten ohne iOS-Gerät prüfen
/// (siehe test/widgets/hintergrund_schutz_test.dart).
class HintergrundSchutz extends StatefulWidget {
  const HintergrundSchutz({super.key, required this.child, this.aktiv});

  /// Der geschützte Inhalt (die App).
  final Widget child;

  /// Erzwingt den Schutz (`true`) oder sperrt ihn (`false`).
  ///
  /// Ohne Angabe gilt die Plattformregel: Schutz nur auf iOS.
  final bool? aktiv;

  /// Die Plattformregel: iOS (nicht Web) - anderswo bleibt alles wie es
  /// ist.
  static bool standardmaessigAktiv() =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  State<HintergrundSchutz> createState() => _HintergrundSchutzState();
}

class _HintergrundSchutzState extends State<HintergrundSchutz>
    with WidgetsBindingObserver {
  /// Der Schild liegt gerade über dem Inhalt.
  bool _verdeckt = false;

  bool get _schutzAktiv =>
      widget.aktiv ?? HintergrundSchutz.standardmaessigAktiv();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState zustand) {
    if (!_schutzAktiv || !mounted) return;
    // Der Wechsel in den App-Switcher beginnt mit "inactive" - der
    // Schild liegt ab dann (und bis "resumed") über dem Inhalt.
    if (zustand == AppLifecycleState.resumed) {
      if (_verdeckt) setState(() => _verdeckt = false);
    } else if (zustand == AppLifecycleState.inactive ||
        zustand == AppLifecycleState.paused ||
        zustand == AppLifecycleState.hidden) {
      if (!_verdeckt) setState(() => _verdeckt = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      // Bewusst ohne Richtungsbezug: der Schild liegt über allem, und
      // auch ohne Directionality-Übergeordneten muss der Baum bauen.
      alignment: Alignment.topLeft,
      children: [
        widget.child,
        if (_verdeckt)
          // Bewusst völlig undurchsichtig und ohne jeden Inhalt - ein
          // neutraler Schild, der nichts verrät.
          const Positioned.fill(
            key: ValueKey('hintergrund_schutz'),
            child: ColoredBox(
              color: Color(0xFF101010),
              child: Center(child: AppLogo(size: 96)),
            ),
          ),
      ],
    );
  }
}
