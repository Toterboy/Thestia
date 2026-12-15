// Der Entsperren-Bildschirm (Nutzerwunsch 15.12.2026): "Beim Anmelden
// direkt Fingerabdruck möglich?"
//
// DER WEG: Startet die App MIT gespeicherter Session und ist der
// Schalter an, kommt zuerst dieser Bildschirm - mit dem System-Dialog
// des Geräts (Fingerabdruck, Face ID, Geräte-Code). Der Dialog kommt
// von selbst; dieser Bildschirm ist der Notnagel, falls man ihn
// wegtippt. Danach geht es ans eigentliche Ziel (auch Deep-Links
// überleben das Entsperren - siehe [appLockZielProvider]).
//
// DER AUSWEG: "Abmelden" führt zurück zum Login. Wer die App
// entsperren soll, aber nicht kann (z. B. geliehenes Handy), kommt
// so nie in eine Sackgasse.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/auth/app_lock_provider.dart';
import 'package:thestia/providers/auth/auth_provider.dart';
import 'package:thestia/routing/app_routes.dart';
import 'package:thestia/services/auth/biometrie.dart';

/// Die Sperre vor der App (Biometrie oder Geräte-Code).
class EntsperrenScreen extends ConsumerStatefulWidget {
  const EntsperrenScreen({super.key});

  @override
  ConsumerState<EntsperrenScreen> createState() => _EntsperrenScreenState();
}

class _EntsperrenScreenState extends ConsumerState<EntsperrenScreen> {
  /// Fragt gerade jemand nach? (Doppel-Tap-Schutz)
  bool _fragt = false;

  @override
  void initState() {
    super.initState();
    // Der System-Dialog kommt SOFORT - nicht erst nach einem Tipp.
    WidgetsBinding.instance.addPostFrameCallback((_) => _entsperren());
  }

  /// Zeigt den System-Dialog und entsperrt bei Erfolg.
  Future<void> _entsperren() async {
    if (_fragt) return;
    setState(() => _fragt = true);
    final ok = await Biometrie.entsperren(L10n.t(context, 'entsperren.grund'));
    if (!mounted) return;
    setState(() => _fragt = false);
    if (ok) _weiter();
  }

  /// Entsperren bestätigt: ans eigentliche Ziel weiterleiten.
  void _weiter() {
    ref.read(appEntsperrtProvider.notifier).state = true;
    final ziel = ref.read(appLockZielProvider);
    ref.read(appLockZielProvider.notifier).state = null;
    if (!mounted) return;
    context.go(ziel ?? AppRoutes.home);
  }

  /// Der Ausweg: abmelden (zurück zum Login).
  Future<void> _abmelden() async {
    await ref.read(authProvider.notifier).logout();
    if (!mounted) return;
    context.go(AppRoutes.login);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.lock_outline,
                  size: 64,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 24),
                Text(
                  L10n.t(context, 'entsperren.title'),
                  style: text.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(
                  L10n.t(context, 'entsperren.body'),
                  style: text.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 32),
                FilledButton.icon(
                  onPressed: _fragt ? null : _entsperren,
                  icon: const Icon(Icons.fingerprint),
                  label: Text(L10n.t(context, 'entsperren.knopf')),
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: _fragt ? null : _abmelden,
                  child: Text(L10n.t(context, 'entsperren.abmelden')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
