/// Panik-/Pause-Knopf für den Transit-Radar (Punkt 1 der Härtung
/// "Transit-Schutz").
///
/// DER BEFUND: Wer sich unwohl fühlt (oder gerade bedrängt wird),
/// braucht KEINEN Dialog, keine Checkbox und keine Einstellungs-Suche:
/// EIN Tipp muss reichen, um unsichtbar zu werden und niemanden mehr
/// zu sehen. Bisher führte "Radar stoppen" nur über die kleine
/// Start/Stop-Taste - und die Profil-Sichtbarkeit war ein zweiter,
/// weit entfernter Schalter.
///
/// DER WEG: Der Knopf schaltet die BESTEHENDE Pausen-Logik
/// (Einstellungen/Privatsphäre: paused == hidden) One-Tap - kein
/// zweites System. Dazu stoppt das Radar (Radar/Scan/Beacon) sofort.
/// "Transit an" dreht beides genauso einfach zurück.
library;

import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';

/// Der große Panik-Knopf: "Transit aus" / "Transit an".
///
/// Bewusst GROSS und oben auf dem Radar-Bildschirm erreichbar: ein
/// Panik-Knopf, den man erst suchen muss, ist keiner. Die
/// Bildschirmlesung sagt "Transit pausieren" (bzw. den Gegensatz) -
/// sichtbar beschriftet ist der Knopf mit "Transit aus"/"Transit an".
class TransitPanicButton extends StatelessWidget {
  const TransitPanicButton({
    super.key,
    required this.aus,
    required this.onPressed,
  });

  /// Ist Transit gerade aus (Pausenmodus aktiv)?
  final bool aus;

  /// Der Ein-Tipp: aus- oder einschalten - OHNE Rückfrage.
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textStil =
        Theme.of(context).textTheme.titleMedium
            ?.copyWith(fontWeight: FontWeight.bold) ??
        const TextStyle(fontWeight: FontWeight.bold);
    return Semantics(
      button: true,
      // Screenreader: "Transit pausieren" (beim Ausschalten) bzw. der
      // Gegensatz - der sichtbare Text bleibt der kurze Knopf-Text.
      excludeSemantics: true,
      label: L10n.t(
        context,
        aus ? 'transit.panicSemOn' : 'transit.panicSemOff',
      ),
      child: SizedBox(
        height: 60,
        child: FilledButton.icon(
          key: const Key('transit_panic_button'),
          style: FilledButton.styleFrom(
            backgroundColor: aus ? scheme.primary : scheme.error,
            foregroundColor: aus ? scheme.onPrimary : scheme.onError,
            textStyle: textStil,
            minimumSize: const Size.fromHeight(60),
          ),
          onPressed: onPressed,
          icon: Icon(
            aus ? Icons.play_arrow : Icons.power_settings_new,
            size: 28,
          ),
          label: Text(
            L10n.t(context, aus ? 'transit.panicOn' : 'transit.panicOff'),
          ),
        ),
      ),
    );
  }
}

/// Der dauerhafte Hinweis, solange Transit aus ist.
///
/// "Transit ist aus - du wirst nicht gesehen und siehst niemanden."
/// Steht als Banner UNTER dem Knopf, damit nach dem Tipp sichtbar
/// bleibt, was gilt - nicht nur eine kurz verschwindende Meldung.
class TransitAusHinweis extends StatelessWidget {
  const TransitAusHinweis({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.visibility_off_outlined,
              size: 20,
              color: scheme.onErrorContainer,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                L10n.t(context, 'transit.panicOffHint'),
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: scheme.onErrorContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
