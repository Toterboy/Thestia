import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/personality_type.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/services/server/supabase_database_service.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/widgets/common/buttons.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Persönlichkeitstest als Teil des Registrierungs-Flows (MBTI-Stil).
///
/// Optional und überspringbar. Das Ergebnis (Typ + Bezeichnung) wird im
/// Profil gespeichert und fließt in den Matching-Algorithmus ein.
class PersonalityTestScreen extends ConsumerStatefulWidget {
  const PersonalityTestScreen({super.key});

  @override
  ConsumerState<PersonalityTestScreen> createState() =>
      _PersonalityTestScreenState();
}

class _PersonalityTestScreenState extends ConsumerState<PersonalityTestScreen> {
  /// Fragen mit je zwei gegensätzlichen Polen (A/B). Die Auswahl steuert
  /// die Dimensionen E/I, S/N, T/F, J/P. Lokalisiert (pt.q1..q10).
  List<(String, String, String)> _questions(BuildContext context) => [
    for (var i = 1; i <= 10; i++)
      (
        L10n.t(context, 'pt.q$i'),
        L10n.t(context, 'pt.q${i}a'),
        L10n.t(context, 'pt.q${i}b'),
      ),
  ];

  /// Anzahl der Fragen (s. [_questions]).
  static const int questionCount = MbtiAuswertung.fragenAnzahl;

  /// 0 = erstes Item (A), 1 = zweites Item (B).
  final List<int?> _answers = List.filled(questionCount, null);

  bool get _allAnswered => _answers.every((a) => a != null);

  /// Ermittelt den MBTI-Typ aus den Antworten.
  ///
  /// Die Logik (Fragen-Index → Dimension, Polung je Frage) liegt in
  /// [MbtiAuswertung.typAusAntworten] mit eigenen Tests - BEFUND
  /// 20.12.2026: die alte hiesige Auswertung war falsch verdrahtet
  /// (Frage 9 zählte nie mit, Frage 3 doppelt und falsch gepolt,
  /// Frage 10 invertiert).
  String _type() => MbtiAuswertung.typAusAntworten(_answers);

  /// Anzeigelabel zum Typ (pt.label.*, Fallback bei unbekanntem Typ).
  /// Wird auch gespeichert (Profil) und dort angezeigt.
  String _resultLabel(BuildContext context, String type) {
    final label = L10n.t(context, 'pt.label.$type');
    if (label == 'pt.label.$type') {
      return L10n.t(context, 'pt.label.fallback');
    }
    return label;
  }

  Future<void> _finish() async {
    final type = _type();
    final result = _resultLabel(context, type);
    await ref
        .read(profileProvider.notifier)
        .update(personalityType: type, personalityResult: result);
    await ref.read(settingsProvider.notifier).completePersonalityTest();
    // Setup-Stand zusätzlich serverseitig sichern (Einrichtung erscheint
    // nach Neuinstallation/neuem Login nicht erneut). onboarding_done ist
    // das "Niemals-Einrichtung"-Flag (Migration 065) - ab jetzt erzwingt
    // der Router die Einrichtung/Test nie wieder. AWARTEN statt
    // fire-and-forget: Schlägt das still fehl, erscheint der Test nach der
    // nächsten Neuinstallation erneut - deshalb bei Misserfolg derselbe
    // sichtbare Hinweis wie im Einstellungs-Screen.
    final flagsSaved = await _persistSetupFlagsToServer(personalityType: type);
    if (mounted && !flagsSaved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'pt.saveFailed')),
          duration: const Duration(seconds: 6),
        ),
      );
    }
    if (mounted) {
      // Ergebnis anzeigen
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: Text(L10n.t(context, 'pt.doneTitle')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                L10n.tf(context, 'pt.youAre', {'t': type}),
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Text(
                result,
                style: Theme.of(context).textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Text(
                _typeDescription(context, type),
                style: Theme.of(context).textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                context.go(AppRoutes.home);
              },
              child: Text(L10n.t(context, 'common.continue')),
            ),
          ],
        ),
      );
    }
  }

  /// Schreibt den Test-Flag verifiziert in die profiles-Tabelle
  /// (siehe [SupabaseDatabaseService.updateSetupFlagsAndVerify]).
  /// Sichert die Setup-Flags und - falls vorhanden - den Persönlichkeitstyp.
  ///
  /// Der TYP wird mitgeschrieben (v0.10.0, Security-Audit).
  ///
  /// BUG: `profiles.personality_type` wurde NIE auf den Server
  /// geschrieben - der Test speicherte den Typ nur lokal. Die Spalte
  /// behielt damit dauerhaft den Default 'INTJ'. Das ist schlimmer als
  /// es aussieht: `profile_to_jsonb` und `get_match_partner_profile`
  /// liefern `personality_type` an ALLE anderen weiter. Der letzte
  /// Schritt der Einrichtung war damit für niemanden sichtbar, und das
  /// Matching lief gegen den Default.
  ///
  /// Ohne Typ (Überspringen) wird nichts geschrieben - es gibt dann
  /// keinen, und 'INTJ' als Platzhalter zu erfinden wäre eine
  /// erfundene Tatsache.
  Future<bool> _persistSetupFlagsToServer({String? personalityType}) async {
    if (!SupabaseService.isInitialized) return true;
    try {
      return await SupabaseDatabaseService(SupabaseService.client)
          .updateSetupFlagsAndVerify({
            'personality_test_completed': true,
            'onboarding_done': true,
            if (personalityType != null && personalityType.isNotEmpty)
              'personality_type': personalityType,
          });
    } catch (e) {
      appLog('[PersonalityTest] Server-Flag fehlgeschlagen: $e');
      return false;
    }
  }

  /// Beschreibung zum Typ (pt.desc.*, Fallback bei unbekanntem Typ).
  String _typeDescription(BuildContext context, String type) {
    final desc = L10n.t(context, 'pt.desc.$type');
    if (desc == 'pt.desc.$type') {
      return L10n.t(context, 'pt.desc.fallback');
    }
    return desc;
  }

  @override
  Widget build(BuildContext context) {
    final questions = _questions(context);
    return Scaffold(
      appBar: AppBar(title: Text(L10n.t(context, 'pt.title'))),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    L10n.t(context, 'pt.heading'),
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    L10n.t(context, 'pt.sub'),
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: _allAnswered
                        ? 1
                        : _answers.whereType<int>().length / questions.length,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ],
              ),
            ),
            // NUTZERWUNSCH (01.11.2026): "Der scrollstrich in der
            // Einrichtung kann etwas weiter an den Rand." - der
            // Scrollstrich stand 24 px vom Rand weg, weil das Padding
            // um ihn herum lag. Jetzt sitzt er am Rand, nur der Inhalt
            // hat seinen Abstand.
            Expanded(
              child: Scrollbar(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
                  itemCount: questions.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 20),
                  itemBuilder: (context, i) {
                    final q = questions[i];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${i + 1}. ${q.$1}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        RadioGroup<int>(
                          groupValue: _answers[i],
                          onChanged: (v) {
                            if (v != null) setState(() => _answers[i] = v);
                          },
                          child: Column(
                            children: [0, 1].map((j) {
                              final text = j == 0 ? q.$2 : q.$3;
                              return RadioListTile<int>(
                                title: Text(text),
                                value: j,
                                activeColor: Theme.of(context)
                                    .colorScheme
                                    .primary,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(24),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  PrimaryButton(
                    label: L10n.t(context, 'pt.finish'),
                    onPressed: _allAnswered ? _finish : null,
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: () async {
                      final router = GoRouter.of(context);
                      // Texte und Messenger VOR dem ersten await holen:
                      // danach kann der Context weg sein, und der
                      // Analyzer moniert zu Recht, ihn dann noch zu
                      // benutzen.
                      final messenger = ScaffoldMessenger.maybeOf(context);
                      final failText = L10n.t(context, 'pt.saveFailed');
                      await ref
                          .read(settingsProvider.notifier)
                          .completePersonalityTest();
                      // Flags auch beim Überspringen serverseitig sichern
                      // (v0.10.0, Security-Audit).
                      //
                      // BUG: der Skip-Pfad speicherte nur lokal. Nach
                      // Neuinstallation oder Login auf einem zweiten
                      // Gerät lieferte der Server
                      // personality_test_completed=false, und der
                      // Router zeigte den Test erneut - obwohl die
                      // Kommentare das als behoben beschrieben.
                      //
                      // Der Typ wird hier bewusst NICHT geschrieben:
                      // beim Überspringen gibt es keinen.
                      final flagsSaved = await _persistSetupFlagsToServer();
                      if (!flagsSaved) {
                        messenger?.showSnackBar(
                          SnackBar(
                            content: Text(failText),
                            duration: const Duration(seconds: 6),
                          ),
                        );
                      }
                      if (mounted) router.go(AppRoutes.home);
                    },
                    child: Text(L10n.t(context, 'common.skip')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
