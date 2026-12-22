import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:thestia/providers/auth/auth_provider.dart';
import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/utils/security/validators.dart';
import 'package:thestia/widgets/common/buttons.dart';
import 'package:thestia/utils/common/best_effort.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Screen zum Setzen eines neuen Passworts nach der Passwort-Reset-Mail.
///
/// Erreichbar ausschließlich über den Recovery-Deep-Link
/// (`thestia://reset-password`), den der eingebaute Deep-Link-Observer
/// (app_links + detectSessionInUriPredicate in main.dart) verarbeitet und
/// als `passwordRecovery`-Event anmeldet ([passwordRecoveryPendingProvider]).
/// Das neue Passwort wird serverseitig per `updateUser` gesetzt – der
/// Client besitzt nie einen Admin-Schlüssel.
class ResetPasswordScreen extends ConsumerStatefulWidget {
  const ResetPasswordScreen({super.key});

  @override
  ConsumerState<ResetPasswordScreen> createState() =>
      _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends ConsumerState<ResetPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _passwordCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _obscure = true;
  bool _saving = false;
  bool _done = false;

  @override
  void dispose() {
    _passwordCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_done || _saving) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      // BEFUND (20.12.2026): Der Client-Zugriff war ungeschǬtzt. Ohne
      // Supabase (Demo-/Limit-Modus) wirft `Supabase.instance` - und
      // der Rohfehler landete in der Snackbar (dieselbe LǬcke wie
      // 17.11.2026 im E-Mail-Bestätigungs-Screen). Ohne Server gibt es
      // kein Passwort, das geändert werden könnte: klar melden.
      if (!SupabaseService.isInitialized) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(L10n.t(context, 'reset.noSession')),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }
      await SupabaseService.client.auth.updateUser(
        UserAttributes(password: _passwordCtrl.text),
      );
      // Audit M-13: Nach einem Passwortwechsel werden ALLE Sessions
      // (auch die dieses Geräts) global invalidiert - ein gestohlener
      // Refresh-Token überlebt den Passwortwechsel damit nicht. Der
      // Nutzer meldet sich einfach mit dem neuen Passwort neu an.
      // Fail-open beim lokalen SignOut: Das Passwort ist trotzdem
      // geändert; beim nächsten App-Start greift die Session-Validierung.
      await bestEffort('signOut.timeout', () async {
        await SupabaseService.client.auth
            .signOut(scope: SignOutScope.global)
            .timeout(const Duration(seconds: 5));
      });
      // Reset abgeschlossen: Recovery-Flag löschen, damit der Router wieder
      // die normale Flusslogik übernimmt (Login mit dem neuen Passwort).
      ref.read(passwordRecoveryPendingProvider.notifier).state = false;
      if (!mounted) return;
      setState(() => _done = true);
    } catch (e) {
      appLog('[ResetPassword] Zurücksetzen fehlgeschlagen: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(L10n.t(context, 'common.errorRetry')),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Bricht den Reset ab (z. B. Link versehentlich geöffnet): Recovery-Flag
  /// löschen und abmelden, damit keine halbe Reset-Session hängen bleibt.
  Future<void> _cancel() async {
    ref.read(passwordRecoveryPendingProvider.notifier).state = false;
    await ref.read(authProvider.notifier).logout();
    if (mounted && context.mounted) context.go(AppRoutes.login);
  }

  @override
  Widget build(BuildContext context) {
    // Ohne ausstehenden Reset (z. B. direkter URL-Aufruf) nichts anzeigen;
    // der Router leitet ohnehin um. Fail-safe: einfach den Login zeigen.
    //
    // BEFUND (18.11.2026, gefunden von einem Test): Nach dem erfolgreichen
    // Reset wird das Recovery-Flag gelöscht - der Bildschirm hat dann
    // `pending == false` und hat sich selbst zur Anmeldung umgeleitet. Die
    // Bestätigung "Passwort geändert" war dadurch nur EINEN Frame lang
    // sichtbar: der Nutzer landete auf der Anmeldeseite und wusste nicht,
    // ob sein Passwort wirklich geändert wurde.
    //
    // DER WEG: Solange die Bestätigung steht (also `_done`), bleibt der
    // Bildschirm stehen. Der Knopf "Zur Anmeldung" darunter fährt weiter.
    final pending = ref.watch(passwordRecoveryPendingProvider);
    if (!pending && !_done) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && context.mounted) context.go(AppRoutes.login);
      });
    }

    return Scaffold(
      appBar: AppBar(title: Text(L10n.t(context, 'reset.title'))),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: _done
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.check_circle,
                      size: 80,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(height: 24),
                    Text(
                      L10n.t(context, 'reset.doneTitle'),
                      style: Theme.of(context).textTheme.headlineSmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      L10n.t(context, 'reset.doneBody'),
                      style: Theme.of(context).textTheme.bodyLarge,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    PrimaryButton(
                      label: L10n.t(context, 'reset.toLogin'),
                      onPressed: () => context.go(AppRoutes.login),
                    ),
                  ],
                )
              : Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(
                        Icons.lock_reset,
                        size: 64,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        L10n.t(context, 'reset.heading'),
                        style: Theme.of(context).textTheme.headlineSmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        L10n.t(context, 'reset.body'),
                        style: Theme.of(context).textTheme.bodyMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      TextFormField(
                        enableIMEPersonalizedLearning: false,
                        controller: _passwordCtrl,
                        obscureText: _obscure,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: L10n.t(context, 'reset.newPassword'),
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscure
                                  ? Icons.visibility
                                  : Icons.visibility_off,
                            ),
                            onPressed: () =>
                                setState(() => _obscure = !_obscure),
                          ),
                        ),
                        validator: (v) => Validators.password(context, v),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        enableIMEPersonalizedLearning: false,
                        controller: _confirmCtrl,
                        obscureText: _obscure,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: L10n.t(context, 'reset.repeat'),
                          border: const OutlineInputBorder(),
                        ),
                        validator: (v) {
                          if (v == null || v.isEmpty) {
                            return L10n.t(context, 'reset.repeatMissing');
                          }
                          if (v != _passwordCtrl.text) {
                            return L10n.t(context, 'reset.mismatch');
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 24),
                      PrimaryButton(
                        label: L10n.t(context, 'reset.save'),
                        onPressed: _saving ? null : _submit,
                        loading: _saving,
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _saving ? null : _cancel,
                        child: Text(L10n.t(context, 'common.cancel')),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
