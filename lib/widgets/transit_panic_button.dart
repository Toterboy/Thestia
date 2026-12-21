/// Panik-/Pause-Knopf für den Transit-Radar (Punkt 1 der Härtung
/// "Transit-Schutz").
///
/// DER BEFUND: Wer sich unwohl fühlt (oder gerade bedrängt wird),
/// braucht KEINEN Dialog, keine Checkbox und keine Einstellungs-Suche:
/// EIN Tipp muss reichen, um Radar/Scan/Beacon auszuschalten. Bisher
/// führte "Radar stoppen" nur über die kleine Start/Stop-Taste.
///
/// NUTZERRUECKMELDUNG 21.12.2026: "Wenn ich 'Transit aus' drücke, wird
/// mein Profil automatisch unsichtbar/pausiert - das ist ein Bug, das
/// sollte nicht so sein."
///
/// DER WEG: Der Knopf schaltet AUSSCHLIESSLICH Transit (Radar/Scan/
/// Beacon). Die PROFIL-SICHTBARKEIT bleibt unangetastet - die
/// Sichtbarkeits-Pause bleibt eine Sache der Einstellungen/
/// Privatsphäre (die bestehende Ruhe-Logik dort ist unverändert).
///
/// ZUSTANDS-KLARHEIT (dieselbe Rückmeldung, "Zustands-Wirrwarr"):
/// der Knopf ist der EINE Aktionsknopf des Bildschirms. Sein Zustand
/// folgt dem Transit-Zustand (nicht der Profil-Pause), sein Text sagt,
/// was beim Tippen passiert: "Transit aus" (läuft) oder "Transit an"
/// (ist aus). Darüber steht der klare Zustand, darunter ein kurzer
/// Hinweis - kein zweites Knopfpaar mehr.
library;

import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';

/// Der große Panik-Knopf: "Transit aus" / "Transit an".
///
/// Bewusst GROSS und oben auf dem Radar-Bildschirm erreichbar: ein
/// Panik-Knopf, den man erst suchen muss, ist keiner. Die
/// Bildschirmlesung sagt "Transit stoppen" (bzw. "Transit starten") -
/// sichtbar beschriftet ist der Knopf mit "Transit aus"/"Transit an".
class TransitPanicButton extends StatelessWidget {
  const TransitPanicButton({
    super.key,
    required this.aus,
    required this.onPressed,
  });

  /// Ist Transit gerade aus? (NICHT: ist das Profil pausiert - der
  /// Knopf folgt dem Transit-Zustand, siehe Datei-Doku.)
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
      // Screenreader: "Transit stoppen" (beim Ausschalten) bzw.
      // "Transit starten" - die Aktion, nicht das sichtbare Label.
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

/// Der kurze Status-Hinweis, solange Transit aus ist.
///
/// "Du wirst bei Transit nicht gefunden und findest niemanden."
/// Steht als Banner UNTER dem Knopf, damit nach dem Tipp sichtbar
/// bleibt, was gilt - nicht nur eine kurz verschwindende Meldung.
///
/// NUTZERRUECKMELDUNG 21.12.2026 ("doppelt/unverständlich"): der
/// Hinweis wiederholt NICHT mehr den Zustand darüber ("Transit ist
/// aus."), sondern sagt nur noch, was daraus folgt. Genau EIN Hinweis,
/// keine zweite Meldung mehr daneben.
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
