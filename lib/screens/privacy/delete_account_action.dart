import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/auth/auth_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/privacy/loeschprotokoll.dart';
import 'package:thestia/services/auth/mfa_service.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/widgets/settings/captcha_challenge.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Der Konto-Lösch-Ablauf - von zwei Stellen aus erreichbar.
///
/// WARUM (06.11.2026, Betreiber): "Konto löschen" und "Daten löschen"
/// sollen die untersten Punkte sein - in den Einstellungen UND im
/// Datenschutz-Bereich. Der Ablauf stand vorher nur im Datenschutz-
/// Screen; als eigene Funktion ist er jetzt von beiden Stellen nutzbar,
/// ohne den Code zu verdoppeln.
///
/// Der Ablauf ist unverändert:
///  1) MFA-Step-up (ASVS 7.5.3): bei aktivem 2FA wird vor der Löschung
///     eine zusätzliche TOTP-Verifikation verlangt.
///  2) Bestätigungsdialog
///  3) Löschung über den Auth-Provider, danach zur Startseite.
Future<void> deleteAccountWithConfirmation(
  BuildContext context,
  WidgetRef ref,
) async {
  // Step-up (ASVS 7.5.3): Bei aktivem MFA ist vor der Konto-Löschung
  // eine zusätzliche TOTP-Verifikation nötig - eine reine Passwort-
  // Session (AAL1) reicht nicht (die Edge Function erzwingt AAL2
  // serverseitig; der Pre-Check hier liefert die verständliche
  // Fehlermeldung statt eines kryptischen Server-Fehlers).
  final mfa = ref.read(mfaStatusProvider);
  if (mfa.hasVerifiedFactors && mfa.currentAal != 'aal2') {
    final code = await promptTotpCode(context);
    if (code == null || !context.mounted) return; // abgebrochen
    try {
      await MfaService(SupabaseService.client).verifyChallenge(code: code);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(L10n.t(context, 'privacy.totpInvalid')),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }
  }
  if (!context.mounted) return;

  // SECURITY-AUDIT 08.12.2026 (M-6): Ohne zweiten Faktor verlangt die
  // Löschung jetzt das Passwort. Es wird nicht nur geprüft, sondern
  // GENUTZT: die frische Anmeldung ist der Beweis, den die Serverseite
  // akzeptiert (frische Sitzung oder AAL2). Vorher genügten zwei Taps
  // für eine irreversible Löschung - und ein gestohlener Access-Token
  // konnte das Konto aus der Ferne löschen.
  final brauchtPasswort = ref.read(mfaStatusProvider).currentAal != 'aal2';
  final passwortCtrl = TextEditingController();

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(L10n.t(context, 'privacy.deleteTitle')),
      content: ConstrainedBox(
        // Der Dialog bleibt IN JEDEM FALL kleiner als der Bildschirm:
        // Protokoll (scrollt intern) plus Eingabefelder werden sonst
        // auf kleinen Geräten zu hoch (RenderFlex-Überlauf).
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // DAS LÖSCHPROTOKOLL (DSGVO-Nachrüstung 20.12.2026): vor der
              // unwiderruflichen Löschung der Überblick in drei Gruppen -
              // was sofort verschwindet, was bei der Gegenseite bleibt und
              // was als Nachweis befristet liegen bleibt (mit Fristen aus
              // den Migrations, siehe loeschfristen.dart).
              LoeschProtokollDialog(
                gruppen: protokollKontoLoeschung(),
                vorspann: 'prot.konto.vorspann',
              ),
              const SizedBox(height: 12),
              Text(L10n.t(context, 'privacy.deleteBody')),
              if (brauchtPasswort) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: passwortCtrl,
                  obscureText: true,
                  enableIMEPersonalizedLearning: false,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: L10n.t(context, 'privacy.deletePasswordLabel'),
                    helperText: L10n.t(context, 'privacy.deletePasswordHint'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(L10n.t(context, 'common.cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          style: TextButton.styleFrom(foregroundColor: Colors.red),
          child: Text(L10n.t(context, 'privacy.deleteConfirm')),
        ),
      ],
    ),
  );

  final passwort = passwortCtrl.text;
  passwortCtrl.dispose();
  if (confirmed != true || !context.mounted) return;

  // Re-Auth: die frische Sitzung ist der serverseitige Beweis (M-6).
  // Das CAPTCHA-Token geht mit wie überall beim Anmelden (die
  // Sicherheits-Invariante verlangt das).
  if (brauchtPasswort) {
    final email = SupabaseService.currentUser?.email;
    if (email == null || passwort.trim().isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(L10n.t(context, 'privacy.deletePasswordWrong')),
          ),
        );
      }
      return;
    }
    String? captchaToken;
    if (AppConstants.captchaEnabled && !kIsWeb) {
      captchaToken = await showCaptchaChallenge(context);
      if (captchaToken == null) return; // abgebrochen
    }
    if (!context.mounted) return;
    try {
      await SupabaseService.client.auth.signInWithPassword(
        email: email,
        password: passwort,
        captchaToken: captchaToken,
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(L10n.t(context, 'privacy.deletePasswordWrong')),
          ),
        );
      }
      return;
    }
  }
  if (!context.mounted) return;

  try {
    await ref.read(authProvider.notifier).deleteAccount();
    if (context.mounted) {
      context.go(AppRoutes.welcome);
    }
  } catch (e) {
    if (kDebugMode) {
      appLog('[deleteAccount] fehlgeschlagen: $e');
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(L10n.t(context, 'privacy.deleteFailed'))),
      );
    }
  }
}

/// Fragt den 6-stelligen TOTP-Code für das Step-up vor einer sensiblen
/// Aktion (Konto-Löschung, Passkey-Erstellung) ab.
/// Liefert `null`, wenn der Nutzer abgebrochen hat.
Future<String?> promptTotpCode(BuildContext context) {
  final controller = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(L10n.t(ctx, 'privacy.totpTitle')),
      content: TextField(
        enableIMEPersonalizedLearning: false,
        controller: controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        maxLength: 6,
        decoration: InputDecoration(
          labelText: L10n.t(ctx, 'privacy.totpLabel'),
          counterText: '',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(L10n.t(ctx, 'common.cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
          child: Text(L10n.t(ctx, 'privacy.totpConfirm')),
        ),
      ],
    ),
  );
}
