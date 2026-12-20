// Die Transparenz-Seite: Schutzmaßnahmen und Fristen - belegbar statt
// nur vorhanden.
//
// DSGVO-NACHRÜSTUNG (20.12.2026): "Eine Seite (im Datenschutz-Bereich,
// passend zum App-Design), die die VORHANDENEN Schutzmaßnahmen und
// Fristen sichtbar macht - belegbar statt nur vorhanden."
//
// JEDE AUSSAGE HIER IST AUS DEM CODE BELEGT (test/privacy/
// loeschfristen_belege_test.dart hält die Zahlen gegen die Quellen):
//   * Ende-zu-Ende-Verschlüsselung (Signal-Protokoll) und die
//     Post-Quanten-Ebene (ML-KEM-768) - siehe encryption_service.dart,
//     pq_schicht.dart, chatschutzchips.dart.
//   * BLE-Kurzzeit-Tokens mit Rotation - transit_ble_privacy.dart,
//     transit_encounter_service.dart, Migration 081/083/248.
//   * Lokale Begegnungshistorie mit kurzer Aufbewahrung -
//     transit_models.dart (retention 45 Minuten, softRetention
//     2 Stunden).
//   * Aufbewahrungsfristen - loeschfristen.dart, dort mit Quelle.
//   * Einspruchs- und Entsperr-Weg - request-unban, Nutzungsbedingungen,
//     Bild-Einspruch in der App.
//   * Gefährdungsmodell (öffentlich) und die DSGVO-Rechte.
//
// Was hier NICHT steht, ist auch nicht zugesagt - das Gefährdungsmodell
// nennt ausdrücklich die Punkte, die bewusst NICHT geschützt sind
// (Funk-Metadaten, Kommunikationsmuster).
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';

import 'package:go_router/go_router.dart';

/// Die öffentliche Adresse des Gefährdungsmodells (dieselbe, die die
/// Datenschutzerklärung in Abschnitt 10 nennt).
final Uri _gefaehrdungsModell = Uri.parse(
  'https://auth.thestia.de/threat-model.md',
);

/// Transparenz & Schutz: Karten und Listen wie in den Einstellungen.
class TransparenzScreen extends StatelessWidget {
  const TransparenzScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(L10n.t(context, 'trans.title'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _InfoText(text: L10n.t(context, 'trans.intro')),
          const SizedBox(height: 16),
          _Abschnitt(L10n.t(context, 'trans.e2eSection'), [
            _Punkt(
              titel: L10n.t(context, 'trans.e2eTitle'),
              text: L10n.t(context, 'trans.e2eText'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.e2ePqTitle'),
              text: L10n.t(context, 'trans.e2ePqText'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.e2eSafetyTitle'),
              text: L10n.t(context, 'trans.e2eSafetyText'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.e2eKeysTitle'),
              text: L10n.t(context, 'trans.e2eKeysText'),
            ),
          ]),
          const SizedBox(height: 24),
          _Abschnitt(L10n.t(context, 'trans.bleSection'), [
            _Punkt(
              titel: L10n.t(context, 'trans.bleTokenTitle'),
              text: L10n.t(context, 'trans.bleTokenText'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.bleNaeheTitle'),
              text: L10n.t(context, 'trans.bleNaeheText'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.bleHistorieTitle'),
              text: L10n.t(context, 'trans.bleHistorieText'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.bleServerTitle'),
              text: L10n.t(context, 'trans.bleServerText'),
            ),
          ]),
          const SizedBox(height: 24),
          _Abschnitt(L10n.t(context, 'trans.fristenSection'), [
            _InfoText(text: L10n.t(context, 'trans.fristenIntro')),
            const SizedBox(height: 8),
            _Punkt(
              titel: L10n.t(context, 'trans.frist.standortTitle'),
              text: L10n.t(context, 'trans.frist.standort'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.frist.videoTitle'),
              text: L10n.t(context, 'trans.frist.video'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.frist.meldungenTitle'),
              text: L10n.t(context, 'trans.frist.meldungen'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.frist.elternTitle'),
              text: L10n.t(context, 'trans.frist.eltern'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.frist.ausweisTitle'),
              text: L10n.t(context, 'trans.frist.ausweis'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.frist.relayTitle'),
              text: L10n.t(context, 'trans.frist.relay'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.frist.hinweisTitle'),
              text: L10n.t(context, 'trans.frist.hinweis'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.frist.bilderTitle'),
              text: L10n.t(context, 'trans.frist.bilder'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.frist.sperrlisteTitle'),
              text: L10n.t(context, 'trans.frist.sperrliste'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.frist.securityTitle'),
              text: L10n.t(context, 'trans.frist.security'),
            ),
            _Punkt(
              titel: L10n.t(context, 'trans.frist.rateLimitTitle'),
              text: L10n.t(context, 'trans.frist.rateLimit'),
            ),
          ]),
          const SizedBox(height: 24),
          _Abschnitt(L10n.t(context, 'trans.einspruchSection'), [
            _InfoText(text: L10n.t(context, 'trans.einspruchText')),
            const SizedBox(height: 8),
            _InfoText(text: L10n.t(context, 'trans.unbanText')),
            const SizedBox(height: 8),
            _InfoText(text: L10n.t(context, 'trans.appealText')),
          ]),
          const SizedBox(height: 24),
          _Abschnitt(L10n.t(context, 'trans.threatSection'), [
            _InfoText(text: L10n.t(context, 'trans.threatText')),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.open_in_new),
              title: Text(L10n.t(context, 'trans.threatLink')),
              subtitle: Text(L10n.t(context, 'trans.threatLinkSub')),
              contentPadding: EdgeInsets.zero,
              // Die Datei ist öffentlich - dieselbe, die die
              // Datenschutzerklärung in Abschnitt 10 nennt.
              onTap: () => launchUrl(
                _gefaehrdungsModell,
                mode: LaunchMode.externalApplication,
              ),
            ),
          ]),
          const SizedBox(height: 24),
          _Abschnitt(L10n.t(context, 'trans.rechteSection'), [
            _Zeile(
              icon: Icons.download,
              text: L10n.t(context, 'trans.rechteExport'),
              onTap: () => context.push(AppRoutes.privacy),
            ),
            _Zeile(
              icon: Icons.cleaning_services_outlined,
              text: L10n.t(context, 'trans.rechteLoeschung'),
              onTap: () => context.push(AppRoutes.privacy),
            ),
            _Zeile(
              icon: Icons.block,
              text: L10n.t(context, 'trans.rechteWiderruf'),
            ),
            _Zeile(
              icon: Icons.edit_outlined,
              text: L10n.t(context, 'trans.rechteBerichtigung'),
            ),
            _Zeile(
              icon: Icons.gavel_outlined,
              text: L10n.t(context, 'trans.rechteBeschwerde'),
            ),
          ]),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

/// Ein Abschnitt: Überschrift über einer runden Karte (wie in den
/// Einstellungen und in "Datenschutz & Account").
class _Abschnitt extends StatelessWidget {
  const _Abschnitt(this.kopf, this.kinder);

  final String kopf;
  final List<Widget> kinder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            kopf,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: kinder,
            ),
          ),
        ),
      ],
    );
  }
}

/// Ein Punkt mit Titel und ruhigem Text.
class _Punkt extends StatelessWidget {
  const _Punkt({required this.titel, required this.text});

  final String titel;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            titel,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

/// Ein ruhiger Hinweistext (klein, gedämpft).
class _InfoText extends StatelessWidget {
  const _InfoText({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        height: 1.4,
      ),
    );
  }
}

/// Eine Zeile mit Symbol (Rechte-Liste) - optional mit Weg.
class _Zeile extends StatelessWidget {
  const _Zeile({required this.icon, required this.text, this.onTap});

  final IconData icon;
  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon),
      title: Text(text),
      contentPadding: EdgeInsets.zero,
      onTap: onTap,
    );
  }
}
