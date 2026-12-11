import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/providers/dating_hour/meet_intent_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/l10n/app_strings.dart';

/// Vorschlag-Karte für ein echtes Treffen im Chat.
///
/// Zustände:
/// - Match zu frisch (< 14 Tage): nichts.
/// - Beide wollen & nicht getroffen: Planungskarte.
/// - Ich will, Partner noch nicht: Warte-Hinweis.
/// - Partner will, ich noch nicht: Zustimmungs-Abfrage.
/// - Noch keiner: sanfter Vorschlag.
/// - Getroffen bestätigt: Erfolgsmeldung.
class MeetIntentCard extends ConsumerStatefulWidget {
  const MeetIntentCard({
    super.key,
    required this.matchId,
    required this.partnerName,
  });

  final String matchId;
  final String partnerName;

  @override
  ConsumerState<MeetIntentCard> createState() => _MeetIntentCardState();
}

class _MeetIntentCardState extends ConsumerState<MeetIntentCard> {
  // "Später" blendet die Karte nur für die aktuelle Sitzung aus.
  bool _dismissed = false;

  // Optionale Planungs-Notiz.
  final _noteCtrl = TextEditingController();

  /// Date-Ideen lokalisiert (meet.idea.1..5).
  List<String> _dateIdeas(BuildContext context) => [
    L10n.t(context, 'meet.idea.1'),
    L10n.t(context, 'meet.idea.2'),
    L10n.t(context, 'meet.idea.3'),
    L10n.t(context, 'meet.idea.4'),
    L10n.t(context, 'meet.idea.5'),
  ];

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Lokale Kontakte (QR) haben keine DB-Match-ID -> keine Treffen-Logik.
    if (int.tryParse(widget.matchId) == null) {
      return const SizedBox.shrink();
    }

    final intent = ref.watch(meetIntentProvider(widget.matchId));
    if (intent == null) return const SizedBox.shrink();

    if (intent.metConfirmed) {
      return _card(
        icon: Icons.celebration,
        color: Colors.green,
        title: L10n.t(context, 'meet.metTitle'),
        body: L10n.t(context, 'meet.metBody'),
        actions: <Widget>[_ruheAktion(context)],
      );
    }

    if (!intent.eligible) return const SizedBox.shrink();
    if (_dismissed) return const SizedBox.shrink();

    final notifier = ref.read(meetIntentProvider(widget.matchId).notifier);

    if (intent.bothWant) {
      return _planningCard(notifier);
    }

    if (intent.myWants && !intent.partnerWants) {
      return _card(
        icon: Icons.schedule,
        color: Theme.of(context).colorScheme.primary,
        title: L10n.t(context, 'meet.youWant'),
        body: L10n.tf(context, 'meet.waitBody', {'name': widget.partnerName}),
      );
    }

    if (!intent.myWants && intent.partnerWants) {
      return _card(
        icon: Icons.favorite,
        color: Theme.of(context).colorScheme.primary,
        title: L10n.tf(context, 'meet.theyWant', {'name': widget.partnerName}),
        body: L10n.t(context, 'meet.tryBody'),
        actions: [
          FilledButton(
            onPressed: () => notifier.setWants(true),
            child: Text(L10n.t(context, 'meet.yesGlad')),
          ),
          TextButton(
            onPressed: () => notifier.setWants(false),
            child: Text(L10n.t(context, 'meet.noThanks')),
          ),
        ],
      );
    }

    // Noch keiner will.
    return _card(
      icon: Icons.coffee,
      color: Theme.of(context).colorScheme.primary,
      title: L10n.t(context, 'meet.suggestTitle'),
      body: L10n.t(context, 'meet.suggestBody'),
      actions: [
        FilledButton(
          onPressed: () => notifier.setWants(true),
          child: Text(L10n.t(context, 'meet.yesWant')),
        ),
        TextButton(
          onPressed: () => setState(() => _dismissed = true),
          child: Text(L10n.t(context, 'meet.later')),
        ),
      ],
    );
  }

  /// Der Ruhemodus-Knopf (Plan 0.11.0, "Begegnung statt Bildschirm").
  ///
  /// DER WEG: "Nach einem Treffen, das BEIDE Personen bestätigt haben,
  /// erscheint der sanfte Vorschlag 'Genießt die Zeit - Thestia schweigt
  /// bis morgen': Benachrichtigungen stumm für den Abend, ruhiger
  /// Bildschirm. Die App feiert Abwesenheit statt Bindung zu erzeugen."
  ///
  /// Der Ruhemodus endet am nächsten Morgen (acht Uhr). Er sitzt nur auf
  /// diesem Gerät - er wird nicht auf den Server gespiegelt.
  Widget _ruheAktion(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final bis = settings.ruhemodusBis;
    final aktiv = bis != null && bis.isAfter(DateTime.now());
    final notifier = ref.read(settingsProvider.notifier);

    if (aktiv) {
      return OutlinedButton.icon(
        icon: const Icon(Icons.notifications_active_outlined),
        label: Text(L10n.t(context, 'meet.ruheEndBtn')),
        onPressed: () => notifier.setzeRuhemodus(null),
      );
    }

    return OutlinedButton.icon(
      icon: const Icon(Icons.nights_stay_outlined),
      label: Text(L10n.t(context, 'meet.ruheBtn')),
      onPressed: () {
        final bisNeu = _bisMorgenMorgen();
        notifier.setzeRuhemodus(bisNeu);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(L10n.t(context, 'meet.ruheBody'))),
        );
      },
    );
  }

  /// Der Ruhemodus endet am nächsten Morgen um acht Uhr.
  static DateTime _bisMorgenMorgen() {
    final jetzt = DateTime.now();
    return DateTime(jetzt.year, jetzt.month, jetzt.day + 1, 8);
  }

  Widget _planningCard(MeetIntentNotifier notifier) {
    return Card(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.handshake),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    L10n.t(context, 'meet.planningTitle'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                // WEGTIPPBAR (03.12.2026, Betreiber: "lässt sich nicht
                // einklappen oder schließen") - dieselbe Session-Logik
                // wie "Vielleicht später" bei der Vorschlagskarte:
                // weg ist weg, bis zum nächsten Öffnen des Chats. Die
                // Erfolgsmeldung (getroffen) bleibt unberührt - sie
                // steht VOR diesem Zweig.
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, size: 18),
                  tooltip: L10n.t(context, 'meet.later'),
                  onPressed: () => setState(() => _dismissed = true),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(L10n.t(context, 'meet.ideas')),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _dateIdeas(context)
                  .map((idea) => Chip(label: Text(idea)))
                  .toList(),
            ),
            const SizedBox(height: 12),
            TextField(
              enableIMEPersonalizedLearning: false,
              autocorrect: false,
              enableSuggestions: false,
              controller: _noteCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                hintText: L10n.t(context, 'meet.noteHint'),
                border: const OutlineInputBorder(),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.check_circle_outline),
                    label: Text(L10n.t(context, 'meet.metBtn')),
                    onPressed: () => notifier.confirmMet(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              L10n.t(context, 'meet.safetyTip'),
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card({
    required IconData icon,
    required Color color,
    required String title,
    required String body,
    List<Widget> actions = const [],
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(body),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                children: actions
                    .map((a) => [a, const SizedBox(width: 8)])
                    .expand((e) => e)
                    .toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
