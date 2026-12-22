// Die Anzeige des Krisenhinweises im Sanctuary (Plan 0.11.0).
//
// DER WEG: Die Erkennung meldet eine Formulierung - die Anzeige hilft.
// Sie benennt die Formulierung NICHT (der Mensch wird nicht bewertet)
// und sie benennt auch keine Diagnose.
//
// DAS WEGTIPPEN: Der Hinweis darf weggetippt werden (niemand in einer
// Krise soll festgehalten werden) - der Knopf in der Kopfzeile des
// Sanctuary bleibt aber da, damit die Hilfe wieder erreichbar ist.
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/sanctuary/sanctuary_krise.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Der Krisenhinweis mit den Notfallkontakten.
class SanctuaryKriseBanner extends StatelessWidget {
  const SanctuaryKriseBanner({
    required this.krise,
    required this.aufGedrueckt,
    this.zeigeHinweis = true,
    super.key,
  });

  /// Was erkannt wurde (die Stufe bestimmt den Ton des Hinweises).
  final SanctuaryKrise krise;

  /// Der Hinweis wurde weggetippt.
  final VoidCallback aufGedrueckt;

  /// Soll der Satz zum Fund gezeigt werden?
  ///
  /// DER WEG: Nein, wenn der Nutzer die Hilfe selbst geöffnet hat
  /// (der Knopf in der Kopfzeile) - dann passt der Satz "Es klingt, als
  /// ginge es dir gerade sehr schlecht" nicht.
  final bool zeigeHinweis;

  /// Ruft die Nummer an (der Telefon-Wähler des Geräts).
  ///
  /// DER WEG: Der Knopf ruft nur den Wähler auf - die App wählt nicht
  /// selbst und speichert nichts. Wenn das Gerät den Anruf nicht
  /// erlaubt, wird die Nummer trotzdem angezeigt (man kann sie
  /// abtippen).
  Future<void> _anrufen(BuildContext context, String nummer) async {
    final bereinigt = nummer.replaceAll(RegExp(r'[^0-9+]'), '');
    if (bereinigt.isEmpty) return;
    final uri = Uri(scheme: 'tel', path: bereinigt);
    // FEHLERWEG (BEFUND 20.12.2026): Ohne Telefon-Wähler oder bei
    // einem Plattform-Fehler warf launchUrl - der Fehler landete
    // ungebunden im Widget-Bau. Genau dieser Notfall-Pfad darf aber
    // nicht abstürzen: dann wird die Nummer angezeigt, damit man sie
    // abtippen kann (dieselbe Reaktion wie bei "nicht eröffnet").
    var geoeffnet = false;
    try {
      geoeffnet = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      appLog('[SanctuaryKrise] Telefon-Waehler nicht moeglich: $e');
    }
    if (!geoeffnet && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(nummer)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    final hoch = krise.stufe == KriseStufe.hoch;
    return Card(
      color: thema.colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.favorite_outline,
                  color: thema.colorScheme.onErrorContainer,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    L10n.t(context, 'sanctuary.kriseTitel'),
                    style: thema.textTheme.titleMedium?.copyWith(
                      color: thema.colorScheme.onErrorContainer,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (zeigeHinweis)
              Text(
                SanctuaryKrise.hinweisText(context, krise.stufe),
                style: thema.textTheme.bodyMedium?.copyWith(
                  color: thema.colorScheme.onErrorContainer,
                ),
              ),
            const SizedBox(height: 16),
            Text(
              L10n.t(context, 'sanctuary.kriseKontakte'),
              style: thema.textTheme.titleSmall?.copyWith(
                color: thema.colorScheme.onErrorContainer,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            for (final kontakt in SanctuaryKrise.notfallkontakte)
              InkWell(
                onTap: () => _anrufen(context, kontakt.nummer),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.phone_outlined,
                        size: 18,
                        color: thema.colorScheme.onErrorContainer,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          L10n.t(context, kontakt.textKey),
                          style: thema.textTheme.bodyMedium?.copyWith(
                            color: thema.colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                      Text(
                        kontakt.nummer,
                        style: thema.textTheme.bodyMedium?.copyWith(
                          color: thema.colorScheme.onErrorContainer,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              L10n.t(context, 'sanctuary.notrufHinweis'),
              style: thema.textTheme.bodySmall?.copyWith(
                color: thema.colorScheme.onErrorContainer,
              ),
            ),
            const SizedBox(height: 12),
            // NUTZERWUNSCH (14.12.2026): "der Text nicht ganz richtig
            // dargestellt" - der lange Schutzhinweis wurde neben den
            // Knopf gequetscht (Flexible, rechtsbündig) und brach auf
            // schmalen Geräten unschön um. Jetzt: Hinweis in ganzer
            // Breite, darunter der Knopf mittig.
            Row(
              children: [
                Icon(
                  Icons.lock_outline,
                  size: 14,
                  color: thema.colorScheme.onErrorContainer,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    L10n.t(context, 'sanctuary.kriseSchutzHinweis'),
                    style: thema.textTheme.bodySmall?.copyWith(
                      color: thema.colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(
                  onPressed: aufGedrueckt,
                  child: Text(L10n.t(context, 'sanctuary.kriseWeg')),
                ),
              ],
            ),
            if (hoch) ...[
              const SizedBox(height: 4),
              Text(
                L10n.t(context, 'sanctuary.kriseHochZusatz'),
                style: thema.textTheme.bodySmall?.copyWith(
                  color: thema.colorScheme.onErrorContainer,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
