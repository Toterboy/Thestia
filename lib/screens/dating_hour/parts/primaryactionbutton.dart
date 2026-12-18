// Der Teil '_PrimaryActionButton'.
//
// DER WEG: Die Datei war zu lang (> 1000 Zeilen). Der Teil
// ist über `part` mit der Hauptdatei verbunden - so bleiben
// die privaten Namen (und der Zugriff auf die privaten Felder)
// unverändert.
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.

part of '../dating_hour_event_screen.dart';

/// Primärer Aktions-Button.
class _PrimaryActionButton extends StatelessWidget {
  const _PrimaryActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    required this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final aktiv = onPressed != null;
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        icon: Icon(icon),
        label: Text(label),
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          // BEFUND (07.11.2026, Betreiber): "Dating-Hour-Wartebereich
          // mit Theme-Farbe." Der Wartezustand war fest grau - in einem
          // App-Bild, in dem die Farbe das Thema trägt, sah das
          // abgeschnitten aus. Jetzt kommt die Wartefarbe aus dem
          // Theme (primaryContainer), der Text aus dem Theme
          // (onPrimaryContainer) - und die Farbe folgt dem gewählten
          // Theme mit.
          backgroundColor: aktiv ? color : scheme.primaryContainer,
          // KONTRAST (18.12.2026, Betreiber): "Bei Dating Hour kann
          // man die Schrift bei dem Button 'Ich bin dabei' schlecht
          // lesen." Die Schriftfarbe wurde bisher aus der Helligkeit
          // der Fläche geraten und fiel dabei auf "onSurface" aus -
          // im Dark-Theme eine helle Farbe auf dem hellen Theme-Primary.
          // Jetzt gewinnt die Schriftfarbe mit dem BESTEN Kontrast
          // (siehe lib/utils/common/kontrast.dart) - das funktioniert
          // in Light UND Dark mit jeder Knopf-Farbe (grün, rot, grau).
          foregroundColor: aktiv
              ? kontrastTextFarbe(color)
              : scheme.onPrimaryContainer,
          padding: const EdgeInsets.symmetric(vertical: 16),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
