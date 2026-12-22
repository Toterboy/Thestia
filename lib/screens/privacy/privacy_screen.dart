import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/user_mood.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/screens/privacy/delete_account_action.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/profile/mood_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/providers/settings/user_preferences_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/server/datenexport_service.dart';
import 'package:thestia/services/server/device_session_service.dart';
import 'package:thestia/services/storage/backup_crypto.dart';
import 'package:thestia/services/storage/datei_speicher.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/settings/captcha_challenge.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show UserAttributes;
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/utils/common/best_effort.dart';
import 'package:thestia/utils/common/json_leser.dart';
import 'package:thestia/utils/common/zwischenablage.dart';
import 'package:thestia/utils/common/app_log.dart';

// Die Teile: Export/Speichern/Import und die E2E-Identität. Die
// Hauptdatei war sonst zu lang (> 1000 Zeilen) - siehe
// test/code_datei_groessen_test.dart.
part 'parts/datenexport.dart';
part 'parts/e2e_backup.dart';

/// DSGVO-relevanter Datenschutz- und Account-Screen.
///
/// - Zeigt die verarbeiteten Daten an (knappe Übersicht).
/// - Ermöglicht den Export der eigenen Daten (E-01: lokale Daten als JSON
///   inkl. Auftragsverarbeiter-Liste; Chat-Verläufe sind E2E-verschlüsselt
///   und bleiben auf dem Gerät).
/// - Ermöglicht das vollständige Löschen des Accounts inkl. aller Daten.
class PrivacyScreen extends ConsumerWidget {
  const PrivacyScreen({super.key});

  /// Re-Authentifizierung für die sensiblen Konto-Änderungen
  /// (E-Mail-Adresse, Passwort).
  ///
  /// WARUM HIER EIN CAPTCHA-TOKEN NOTWENDIG IST (04.11.2026):
  ///
  /// GoTrue prüft das CAPTCHA bei **jedem** Passwort-Grant - also auch
  /// bei diesem. Der normale Login übergibt den Token (siehe
  /// `SupabaseAuthService.login`), diese beiden Aufrufe taten es
  /// nicht. Der Server antwortete darauf mit "Invalid login
  /// credentials" - dieselbe Meldung wie bei einem falschen Passwort.
  ///
  /// Die Folge war: **"E-Mail-Adresse ändern" und "Passwort ändern"
  /// waren im Release-Build komplett kaputt.** Der Nutzer gab sein
  /// richtiges Passwort ein und bekam eine Fehlermeldung, die wie ein
  /// Tippfehler aussah. Es ist kein Fehlerbericht aufgefallen, weil
  /// die Meldung "falsche Zugangsdaten" lautet und nicht "CAPTCHA
  /// fehlt".
  ///
  /// Der Token kommt aus derselben Challenge, die auch Registrierung
  /// und Login nutzen ([showCaptchaChallenge]).
  ///
  /// Gibt `true` zurück, wenn die Re-Auth geklappt hat, `false`, wenn
  /// der Nutzer die Challenge abgebrochen hat (dann wird gar nichts
  /// versucht).
  Future<bool> _reauthenticate(
    BuildContext context, {
    required String email,
    required String password,
  }) async {
    String? captchaToken;
    if (AppConstants.captchaEnabled && !kIsWeb) {
      captchaToken = await showCaptchaChallenge(context);
      if (captchaToken == null) {
        // Der Nutzer hat die Challenge abgebrochen - keine Re-Auth.
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(L10n.t(context, 'privacy.changeFailed')),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return false;
      }
    }
    await SupabaseService.client.auth.signInWithPassword(
      email: email,
      password: password,
      captchaToken: captchaToken,
    );
    return true;
  }

  /// E-Mail-Adresse ändern (v0.8.0): Re-Auth per aktuellem Passwort,
  /// danach updateUser - Supabase sendet Bestätigungs-Links an beide
  /// Adressen; die Änderung wird erst nach Bestätigung aktiv.
  Future<void> _changeEmail(BuildContext context, WidgetRef ref) async {
    final currentEmail = SupabaseService.currentUser?.email ?? '';
    final emailCtrl = TextEditingController();
    final passwordCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L10n.t(context, 'privacy.changeEmail')),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(L10n.t(context, 'privacy.changeEmailInfo')),
              const SizedBox(height: 12),
              TextFormField(
                enableIMEPersonalizedLearning: false,
                controller: emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: L10n.t(context, 'auth.email'),
                  hintText: currentEmail,
                ),
                validator: (v) => v != null && v.contains('@')
                    ? null
                    : L10n.t(ctx, 'privacy.validator.invalidEmail'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                enableIMEPersonalizedLearning: false,
                controller: passwordCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: L10n.t(ctx, 'auth.password'),
                ),
                validator: (v) => v != null && v.length >= 8
                    ? null
                    : L10n.t(ctx, 'privacy.validator.tooShort'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(L10n.t(context, 'common.cancel')),
          ),
          FilledButton(
            // DER GRUND (19.11.2026, gefunden von einem Test): Mit
            // `pop(validate())` schloss sich der Dialog auch bei
            // ungültiger Eingabe - die Fehlermeldung war einen
            // Augenblick da und dann weg. Der Nutzer sah NICHTS und
            // wusste nicht, warum es nicht ging. Jetzt bleibt der
            // Dialog offen, bis die Eingabe stimmt.
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.of(ctx).pop(true);
              }
            },
            child: Text(L10n.t(context, 'common.save')),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;

    try {
      // Re-Auth: aktuelles Passwort verifizieren (mit CAPTCHA-Token -
      // siehe [_reauthenticate]).
      final okAuth = await _reauthenticate(
        context,
        email: currentEmail,
        password: passwordCtrl.text,
      );
      if (!okAuth) return;
      await SupabaseService.client.auth.updateUser(
        UserAttributes(email: emailCtrl.text.trim()),
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'privacy.changeEmailSent')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (kDebugMode) appLog('[Privacy] Änderung fehlgeschlagen: $e');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'privacy.changeFailed')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  /// Passwort ändern (v0.8.0): Re-Auth per aktuellem Passwort, danach
  /// updateUser - session bleibt bestehen.
  Future<void> _changePassword(BuildContext context, WidgetRef ref) async {
    final currentEmail = SupabaseService.currentUser?.email ?? '';
    final currentCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L10n.t(context, 'privacy.changePassword')),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                enableIMEPersonalizedLearning: false,
                controller: currentCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: L10n.t(ctx, 'auth.passwordCurrent'),
                ),
                validator: (v) => v != null && v.length >= 8
                    ? null
                    : L10n.t(ctx, 'privacy.validator.tooShort'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                enableIMEPersonalizedLearning: false,
                controller: newCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: L10n.t(ctx, 'auth.passwordNew'),
                ),
                validator: (v) => v != null && v.length >= 8
                    ? null
                    : L10n.t(ctx, 'privacy.validator.tooShort'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                enableIMEPersonalizedLearning: false,
                controller: confirmCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: L10n.t(ctx, 'auth.passwordConfirm'),
                ),
                validator: (v) => v == newCtrl.text
                    ? null
                    : L10n.t(ctx, 'privacy.validator.mismatch'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(L10n.t(context, 'common.cancel')),
          ),
          FilledButton(
            // DER GRUND (19.11.2026, gefunden von einem Test): Mit
            // `pop(validate())` schloss sich der Dialog auch bei
            // ungültiger Eingabe - die Fehlermeldung war einen
            // Augenblick da und dann weg. Der Nutzer sah NICHTS und
            // wusste nicht, warum es nicht ging. Jetzt bleibt der
            // Dialog offen, bis die Eingabe stimmt.
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.of(ctx).pop(true);
              }
            },
            child: Text(L10n.t(context, 'common.save')),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;

    try {
      // Re-Auth: aktuelles Passwort verifizieren (mit CAPTCHA-Token -
      // siehe [_reauthenticate]).
      final okAuth = await _reauthenticate(
        context,
        email: currentEmail,
        password: currentCtrl.text,
      );
      if (!okAuth) return;
      await SupabaseService.client.auth.updateUser(
        UserAttributes(password: newCtrl.text),
      );
      // SECURITY-AUDIT 08.12.2026 (M-2): Nach dem Wechsel werden alle
      // ANDEREN Sitzungen widerrufen - ein gestohlener Refresh-Token
      // darf den Passwortwechsel nicht überleben. Genau das war im
      // Recovery-Pfad als M-13 festgelegt, hier fehlte es. Das eigene
      // Gerät bleibt angemeldet (anders als im Recovery-Pfad, wo sich
      // der Nutzer ohnehin neu anmeldet).
      await bestEffort('passwordChange.logoutOthers', () async {
        await ref
            .read(deviceSessionServiceProvider)
            .logoutEverywhereExceptCurrent()
            .timeout(const Duration(seconds: 8));
      });
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'privacy.changePasswordDone')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (kDebugMode) {
        appLog('[Privacy] Passwortwechsel fehlgeschlagen: $e');
      }
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'privacy.changeFailed')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  /// Der Konto-Lösch-Ablauf - jetzt als gemeinsame Funktion, damit ihn
  /// auch die Einstellungen nutzen (06.11.2026).
  Future<void> _deleteAccount(BuildContext context, WidgetRef ref) =>
      deleteAccountWithConfirmation(context, ref);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t(context, 'privacy.title')),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // RUNDE KARTEN STATT GERADER TRENNLINIEN (NUTZERWUNSCH
          // 19.12.2026): "Datenschutz und Account im Design anpassen:
          // runde Kästen statt gerader Trennlinien, wie die anderen
          // Einstellungen auch." Jeder Abschnitt ist deshalb
          // Überschrift + Karte (wie in settings_screen.dart).
          _SectionTitle(L10n.t(context, 'privacy.yourData')),
          _AbschnittKarte(
            children: [
              _InfoText(text: L10n.t(context, 'privacy.dataInfo')),
              const SizedBox(height: 8),
              // DIE ERKLÄRUNG DER BEIDEN WEGE (NUTZERWUNSCH 19.12.2026):
              // "Informiere bitte in der App bei beiden Wegen einfacher,
              // was genau macht." Der Text sagt, was in der Datei steckt,
              // was NICHT mitkommt und dass die Chatschlüssel etwas
              // anderes sind (der eigene Bereich unter Account).
              _InfoText(text: L10n.t(context, 'privacy.dataWaysInfo')),
              // OHNE GERADE TRENNLINIE (NUTZERWUNSCH 19.12.2026): "Diese
              // geraden Striche bei Datenschutz und Account sollen nicht
              // mehr da sein. Die sehen nicht so gut aus." Zwischen
              // Erklärung und Wegen trennt jetzt Abstand - die Wege
              // selbst sind ruhige Einträge in derselben runden Karte.
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(Icons.download),
                title: Text(L10n.t(context, 'privacy.export')),
                subtitle: Text(L10n.t(context, 'privacy.exportSub')),
                contentPadding: EdgeInsets.zero,
                onTap: () => _datenExportStarten(context, ref),
              ),
              // DER DIREKTE WEG (NUTZERWUNSCH 19.12.2026): "Wenn ich die
              // json haben will, kann ich sie nur teilen und sehe keine
              // Option sie in meinen Dateien zu speichern." Dieselbe
              // Datei - aber ohne Teilen-Menü direkt in die Dateien.
              ListTile(
                leading: const Icon(Icons.save_alt),
                title: Text(L10n.t(context, 'privacy.exportSave')),
                subtitle: Text(L10n.t(context, 'privacy.exportSaveSub')),
                contentPadding: EdgeInsets.zero,
                onTap: () => _datenInDateienSichern(context, ref),
              ),
              ListTile(
                leading: const Icon(Icons.upload),
                title: Text(L10n.t(context, 'privacy.import')),
                subtitle: Text(L10n.t(context, 'privacy.importSub')),
                contentPadding: EdgeInsets.zero,
                onTap: () => _datenImportStarten(context, ref),
              ),
            ],
          ),
          const SizedBox(height: 24),
          // DER ACCOUNT-ABSCHNITT (NUTZERWUNSCH 19.12.2026): die
          // beiden Lösch-Wege standen hier - sie sind mit der
          // Gefahrenzone an das ENDE der Seite umgezogen ("Die
          // Gefahrenzone soll auf der Seite ganz unten sein"). Geblieben
          // sind die Konto-Wege (E-Mail, Passwort) und die
          // E2E-Identität. Beide Lösch-Wege stehen genau EINMAL in der
          // App: die zweite Gefahrenzone in den Einstellungen ist raus
          // ("'Abmelden' ist der letzte Button, darunter nur noch die
          // Version").
          _SectionTitle(L10n.t(context, 'privacy.accountSection')),
          // DIE E2E-IDENTITÄT (UMZUG 19.12.2026, NUTZERWUNSCH):
          // "Vielleicht sollte das mit E2E Identität auch zu Datenschutz
          // und Account unter/oberhalb von Deine Daten irgendwie da."
          // Die Karte steht deshalb hier - direkt unter "Deine Daten",
          // als EIGENE Karte mit eigener Überschrift. Sie sichert die
          // Schlüssel der Chats (für dasselbe Konto) - das ist etwas
          // anderes als der Datenexport oben (Profil und Einstellungen,
          // mitnehmbar in ein anderes Konto).
          _AbschnittKarte(
            children: [
              Text(
                L10n.t(context, 'privacy.e2eSection'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              _InfoText(text: L10n.t(context, 'privacy.e2eInfo')),
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(Icons.download_outlined),
                title: Text(L10n.t(context, 'privacy.backupCreate')),
                subtitle: Text(L10n.t(context, 'privacy.backupCreateSub')),
                contentPadding: EdgeInsets.zero,
                onTap: SupabaseService.isInitialized
                    ? () => _e2eBackupErstellen(context, ref)
                    : null,
              ),
              ListTile(
                leading: const Icon(Icons.restore),
                title: Text(L10n.t(context, 'privacy.backupRestore')),
                subtitle: Text(L10n.t(context, 'privacy.backupRestoreSub')),
                contentPadding: EdgeInsets.zero,
                onTap: SupabaseService.isInitialized
                    ? () => _e2eBackupWiederherstellen(context, ref)
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 16),
          _AbschnittKarte(
            children: [
              _InfoText(text: L10n.t(context, 'privacy.accountInfo')),
              // OHNE GERADE TRENNLINIE (NUTZERWUNSCH 19.12.2026): "Diese
              // geraden Striche bei Datenschutz und Account sollen nicht
              // mehr da sein." - nur noch Abstand zwischen Erklärung und
              // Wegen.
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(Icons.alternate_email),
                title: Text(L10n.t(context, 'privacy.changeEmail')),
                contentPadding: EdgeInsets.zero,
                onTap: () => _changeEmail(context, ref),
              ),
              ListTile(
                leading: const Icon(Icons.password),
                title: Text(L10n.t(context, 'privacy.changePassword')),
                contentPadding: EdgeInsets.zero,
                onTap: () => _changePassword(context, ref),
              ),
              // DIE GEFAHRENZONE IST UMGEZOGEN (NUTZERWUNSCH
              // 19.12.2026): "Die Gefahrenzone soll auf der Seite ganz
              // unten sein." Sie steht deshalb als LETZTER Abschnitt
              // ganz unten - nicht mehr hier im Account-Teil.
            ],
          ),
          const SizedBox(height: 24),
          // Google Play verlangt die Datenschutzerklärung als Text
          // INNERHALB der App, nicht nur als Link im Store. Deshalb
          // steht hier ein eigener Eintrag und nicht nur ein Hinweis
          // auf das Impressum.
          _SectionTitle(L10n.t(context, 'privacy.legalSection')),
          _AbschnittKarte(
            children: [
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(L10n.t(context, 'privacy.policyTitle')),
                subtitle: Text(L10n.t(context, 'privacy.policySub')),
                trailing: const Icon(Icons.chevron_right),
                contentPadding: EdgeInsets.zero,
                onTap: () => context.push(AppRoutes.privacyPolicy),
              ),
              // Das Impressum ist Pflicht, nicht Kür: die App ist selbst
              // ein digitaler Dienst im Sinne des Par. 5 DDG. Ohne diesen
              // Eintrag kann die App die Anbieterkennzeichnung nicht
              // liefern (Recherche 05.11.2026).
              //
              // BEFUND (20.11.2026, Betreiber): "Das Impressum in der App
              // funktioniert nicht." Vorher stand hier ein Link auf
              // thestia.de/impressum. Diese Domain ist ein VERIFIZIERTER
              // APP-LINK (assetlinks.json + android:autoVerify) - Android
              // öffnete den Link in der App selbst, nicht im Browser. Die
              // App bekam ihren eigenen Link und zeigte nichts.
              //
              // Der Text steht jetzt IN der App (wie Datenschutz und
              // Nutzungsbedingungen) - eine URL kann falsch, verschoben
              // oder nicht erreichbar sein; der Text nicht.
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: Text(L10n.t(context, 'privacy.imprintTitle')),
                subtitle: Text(L10n.t(context, 'privacy.imprintSub')),
                trailing: const Icon(Icons.chevron_right),
                contentPadding: EdgeInsets.zero,
                onTap: () => context.push(AppRoutes.imprint),
              ),
              // Die Nutzungsbedingungen gehören ebenfalls in die App:
              // Google Play verlangt für jede App eine erreichbare Adresse
              // der Nutzungsbedingungen, und in der App selbst gehören die
              // Bedingungen neben der Datenschutzerklärung und dem
              // Impressum zu finden.
              //
              // BEFUND (14.11.2026, Betreiber): "Die Nutzungsbedingungen
              // funktionieren in der App nicht." Sie waren nur ein Link auf
              // die Webseite - das braucht einen installierten Browser und
              // eine erreichbare Seite. Der Text steht jetzt IN der App
              // (wie die Datenschutzerklärung).
              ListTile(
                leading: const Icon(Icons.description),
                title: Text(L10n.t(context, 'privacy.termsTitle')),
                subtitle: Text(L10n.t(context, 'privacy.termsSub')),
                trailing: const Icon(Icons.chevron_right),
                contentPadding: EdgeInsets.zero,
                onTap: () => context.push(AppRoutes.privacyTerms),
              ),
            ],
          ),
          const SizedBox(height: 24),
          // TRANSPARENZ & SCHUTZ (DSGVO-Nachrüstung 20.12.2026):
          // "belegbar statt nur vorhanden" - eine eigene Seite zeigt
          // die Schutzmaßnahmen (E2E, Post-Quantum, BLE-Kurzzeit-
          // Tokens) und die Aufbewahrungsfristen mit ihren Zahlen.
          //
          // WARUM EIGENER ABSCHNITT UND NICHT UNTER "RECHTLICHES"
          // (20.12.2026): "Rechtliches" ist bewusst die Liste der
          // STATISCHEN Rechtstexte (Datenschutzerklärung, Impressum,
          // Nutzungsbedingungen) - ein Eintrag dort würde diese Liste
          // verwässern. Die Transparenz-Seite ist etwas anderes: eine
          // laufend gepflegte Übersicht über das, was der Code WIRKLICH
          // tut. Sie steht deshalb als eigener Abschnitt direkt nach
          // den Rechtstexten (wer die Rechte liest, findet die
          // Schutzmaßnahmen) und vor den Auftragsverarbeitern (wer
          // sieht, WER verarbeitet, sieht auch, WIE geschützt wird).
          // Die Gefahrenzone bleibt der letzte Abschnitt.
          _SectionTitle(L10n.t(context, 'privacy.transparencySection')),
          _AbschnittKarte(
            children: [
              ListTile(
                leading: const Icon(Icons.visibility_outlined),
                title: Text(L10n.t(context, 'privacy.transparencyTitle')),
                subtitle: Text(L10n.t(context, 'privacy.transparencySub')),
                trailing: const Icon(Icons.chevron_right),
                contentPadding: EdgeInsets.zero,
                onTap: () => context.push(AppRoutes.transparenz),
              ),
            ],
          ),
          const SizedBox(height: 24),
          _SectionTitle(L10n.t(context, 'privacy.processors')),
          _AbschnittKarte(
            children: [
              _InfoText(text: L10n.t(context, 'privacy.processorsInfo')),
              // OHNE GERADE TRENNLINIE (NUTZERWUNSCH 19.12.2026): die
              // Auftragsverarbeiter stehen als Einträge unter ihrer
              // Erklärung - getrennt wird durch Abstand, nicht durch
              // eine Linie.
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(Icons.cloud_outlined),
                title: const Text('Supabase Inc.'),
                subtitle: Text(L10n.t(context, 'privacy.processorSupabase')),
                contentPadding: EdgeInsets.zero,
              ),
              ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: const Text('Google LLC (Firebase)'),
                subtitle: Text(L10n.t(context, 'privacy.processorGoogle')),
                contentPadding: EdgeInsets.zero,
              ),
              ListTile(
                leading: const Icon(Icons.mail_outline),
                title: const Text('Brevo'),
                subtitle: Text(L10n.t(context, 'privacy.processorBrevo')),
                contentPadding: EdgeInsets.zero,
              ),
              ListTile(
                leading: const Icon(Icons.security_outlined),
                title: const Text('Cloudflare Inc.'),
                subtitle: Text(L10n.t(context, 'privacy.processorCloudflare')),
                contentPadding: EdgeInsets.zero,
              ),
              ListTile(
                leading: const Icon(Icons.language_outlined),
                title: const Text('Infomaniak'),
                subtitle: Text(L10n.t(context, 'privacy.processorInfomaniak')),
                contentPadding: EdgeInsets.zero,
              ),
              // BEFUND (16.11.2026, Audit): Hier stand kein STUN-Dienst -
              // obwohl vier öffentliche STUN-Server beim Direktverbindungs-
              // Aufbau die öffentliche IP-Adresse des Nutzers sehen. Das
              // ist eine Verarbeitung im Auftrag (Art. 28 DSGVO) und
              // gehört in die Liste.
              ListTile(
                leading: const Icon(Icons.router_outlined),
                title: Text(L10n.t(context, 'privacy.processorStunNames')),
                subtitle: Text(L10n.t(context, 'privacy.processorStun')),
                contentPadding: EdgeInsets.zero,
              ),
              // Der Hinweis auf den fehlenden TURN-Relay: Die Direkt-
              // verbindung kommt ohne fremden Relay-Server aus. Kommt sie
              // nicht zustande, läuft der Chat über den Server des
              // Betreibers - der sieht dann, wer mit wem schreibt (nicht
              // den Inhalt).
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(L10n.t(context, 'privacy.noTurnTitle')),
                subtitle: Text(L10n.t(context, 'privacy.noTurnSub')),
                contentPadding: EdgeInsets.zero,
              ),
              // BEFUND (14.11.2026, Betreiber): "apple bei auftragsverarbeiter
              // ist aktuell falsch, da ich es dort nicht anbiete aktuell."
              // Es gibt keine App-Store-Verteilung - also steht Apple hier
              // nicht mehr. Wer die App im Play Store lädt, hat mit Google
              // (Firebase) den Push-Dienst genannt; die F-Droid-Fassung
              // nutzt UnifiedPush.
            ],
          ),
          const SizedBox(height: 24),
          _SectionTitle(L10n.t(context, 'privacy.consent')),
          _AbschnittKarte(
            children: [
              // Standortfreigabe: Direkter Sprung in die System-Standort-
              // Einstellungen (Einwilligung OS-seitig widerrufbar).
              ListTile(
                leading: const Icon(Icons.location_on),
                title: Text(L10n.t(context, 'privacy.location')),
                subtitle: Text(L10n.t(context, 'privacy.locationSub')),
                trailing: const Icon(Icons.chevron_right),
                contentPadding: EdgeInsets.zero,
                onTap: () => Geolocator.openLocationSettings(),
              ),
              // Push: Öffnet die App-Einstellungen des Betriebssystems
              // (Android: Benachrichtigungen sind dort ein Tap entfernt).
              ListTile(
                leading: const Icon(Icons.notifications),
                title: Text(L10n.t(context, 'privacy.push')),
                subtitle: Text(L10n.t(context, 'privacy.pushSub')),
                trailing: const Icon(Icons.chevron_right),
                contentPadding: EdgeInsets.zero,
                onTap: () => openAppSettings(),
              ),
            ],
          ),
          const SizedBox(height: 24),
          // DIE GEFAHRENZONE - GANZ UNTEN (NUTZERWUNSCH 19.12.2026):
          // "Die Gefahrenzone soll auf der Seite ganz unten sein."
          //
          // Vorher saß sie mitten im Account-Teil (bei E-Mail und
          // Passwort) - jetzt ist sie der LETZTE Abschnitt der ganzen
          // Seite, nach Rechtliches, Auftragsverarbeiter und
          // Einwilligungen. Was hier steht, lässt sich nicht
          // zurückholen: deshalb am Ende, wo niemand hinkommt, ohne es
          // zu wollen, und in der Warnfarbe.
          _SectionTitle(
            L10n.t(context, 'privacy.dangerZone'),
            farbe: Theme.of(context).colorScheme.error,
          ),
          _AbschnittKarte(
            children: [
              // BEIDE Lösch-Wege stehen hier zusammen (06.11.2026,
              // Betreiber): "Daten löschen" (ohne das Konto aufzugeben)
              // und "Konto löschen" (mit).
              ListTile(
                leading: const Icon(
                  Icons.cleaning_services_outlined,
                  color: Colors.red,
                ),
                title: Text(
                  L10n.t(context, 'settings.deleteData'),
                  style: const TextStyle(color: Colors.red),
                ),
                subtitle: Text(L10n.t(context, 'settings.deleteDataSub')),
                contentPadding: EdgeInsets.zero,
                onTap: () => context.push(AppRoutes.deleteData),
              ),
              ListTile(
                leading: const Icon(Icons.delete_forever, color: Colors.red),
                title: Text(
                  L10n.t(context, 'privacy.deleteAccount'),
                  style: const TextStyle(color: Colors.red),
                ),
                subtitle: Text(L10n.t(context, 'privacy.deleteAccountSub')),
                contentPadding: EdgeInsets.zero,
                onTap: () => _deleteAccount(context, ref),
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

/// Die Überschrift eines Abschnitts (klein, fett, in der Primärfarbe).
///
/// NUTZERWUNSCH (19.12.2026): "im Design anpassen ... wie die anderen
/// Einstellungen auch" - deshalb dieselbe Überschrift wie in
/// settings_screen.dart. Die Gefahrenzone färbt ihre Überschrift in der
/// Warnfarbe (Parameter [farbe]) - sie bleibt sichtbar anders.
class _SectionTitle extends StatelessWidget {
  final String text;

  /// Die Farbe der Überschrift (Standard: die Primärfarbe).
  final Color? farbe;
  const _SectionTitle(this.text, {this.farbe});

  @override
  Widget build(BuildContext context) {
    final thema = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: thema.textTheme.titleSmall?.copyWith(
          color: farbe ?? thema.colorScheme.primary,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

/// Die Karte eines Abschnitts (rund, wie in den Einstellungen).
class _AbschnittKarte extends StatelessWidget {
  const _AbschnittKarte({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

/// Ein ruhiger Hinweistext am Kopf einer Abschnitts-Karte.
class _InfoText extends StatelessWidget {
  final String text;
  const _InfoText({required this.text});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    );
  }
}
