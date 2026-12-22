// Passkeys sind ein Supabase-Beta-Feature (@experimental) - die Nutzung
// ist bewusst; die Hinweise werden auf Dateiebene ignoriert.
// ignore_for_file: experimental_member_use

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Passkey;

import 'package:thestia/providers/auth/auth_provider.dart';
import 'package:thestia/providers/auth/app_lock_provider.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/models/settings/app_settings.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/privacy/delete_account_action.dart'
    show promptTotpCode;
import 'package:thestia/services/auth/auth_exception.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/auth/mfa_service.dart';
import 'package:thestia/services/auth/passkey_auth.dart';
import 'package:thestia/widgets/settings/captcha_challenge.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/services/server/unified_push_service.dart';
import 'package:thestia/utils/location/age_safety_rules.dart';
import 'package:thestia/models/verification/guardian_status.dart';
import 'package:thestia/providers/settings/guardian_provider.dart';
import 'package:thestia/widgets/settings/appearance_selector.dart';
import 'package:thestia/widgets/common/buttons.dart';
import 'package:thestia/widgets/chat/chat_background_picker.dart';
import 'package:thestia/widgets/settings/privacy_section.dart';
import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/widgets/settings/language_switch.dart';
import 'package:thestia/widgets/settings/theme_picker.dart';
import 'package:thestia/utils/common/best_effort.dart';
import 'package:thestia/utils/common/app_log.dart';

part 'parts/guardiansettingsentry.dart';
part 'parts/sectiontitle.dart';
part 'parts/passkeytile.dart';
part 'parts/passkeytilestate.dart';
part 'parts/passkeymanagercard.dart';
part 'parts/passkeymanagercardstate.dart';
part 'parts/unifiedpushtile.dart';
part 'parts/unifiedpushtilestate.dart';
part 'parts/chathistorytile.dart';
part 'parts/chathistorytilestate.dart';

/// Spiegelt den Rest der UI-Einstellungen nach profiles.ui_prefs (v0.8.0,
/// Migration 074) - damit überstehen Blind Mode, Sichtbarkeit, Dark Mode
/// und alle Benachrichtigungs-Schalter eine Neuinstallation. Entprellt,
/// best effort.
void _persistUiPrefs(WidgetRef ref) {
  scheduleUiPrefsServerSync(ref.read(settingsProvider));
}

/// Läuft der Ruhemodus noch (die App schweigt)?
///
/// DER RUHEMODUS (Plan 0.11.0, "Begegnung statt Bildschirm"): Nach einem
/// Treffen schaltet der Nutzer die App bis zum Morgen stumm. Hier sieht
/// er das und kann es beenden.
bool _ruhemodusAktiv(AppSettings settings) {
  final bis = settings.ruhemodusBis;
  return bis != null && bis.isAfter(DateTime.now());
}

/// Einstellungen: Blind Mode, Foto-Freigabe, Sichtbarkeit, Theme, Logout.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final profile = ref.watch(profileProvider);

    // Altersbasierte Sicherheits-Regeln anwenden
    final userAge = profile.age;
    if (kDebugMode) {
      // Geburtsdatum ist PII – nur im Debug-Modus loggen (Audit H4).
      appLog(
        '[SETTINGS] profile.age=${profile.age}, birthDate=${profile.birthDate}, userAge=$userAge',
      );
    }
    // Falls kein Alter bekannt (kein birthDate), Mindestalter 16 als Fallback für UI
    final effectiveAge = userAge ?? 16;
    final ageGroup = AgeSafetyRules.ageGroup(effectiveAge);
    final (allowedAgeMin, allowedAgeMax) = AgeSafetyRules.clampFilterAge(
      viewerAge: effectiveAge,
      filterMin: settings.ageRangeMin,
      filterMax: settings.ageRangeMax,
    );
    if (kDebugMode) {
      appLog(
        '[SETTINGS] ageGroup=$ageGroup, allowedAgeMin=$allowedAgeMin, allowedAgeMax=$allowedAgeMax',
      );
    }

    // Falls die aktuellen Werte außerhalb des erlaubten Bereichs liegen, korrigieren
    // NUR MIT BEKANNTEM ALTER (BEFUND 20.12.2026): Ohne Geburtsdatum
    // (Profil noch nicht geladen) griff die Korrektur frǬher mit dem
    // Ersatz-Alter 16 an und SCHRIEB sie persistent - der gespeicherte
    // Filter eines Erwachsenen (z. B. 25-40) wurde dabei dauerhaft auf
    // den Minderjährigen-Bereich geklemmt und war weg. Ohne Alter ist
    // nichts zu korrigieren.
    if (userAge != null &&
        (settings.ageRangeMin != allowedAgeMin ||
            settings.ageRangeMax != allowedAgeMax)) {
      // Async-Korrektur (nicht im build)
      WidgetsBinding.instance.addPostFrameCallback((_) {
        notifier.setAgeRange(allowedAgeMin, allowedAgeMax);
      });
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t(context, 'settings.title')),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: L10n.t(context, 'common.back'),
          // P: Zurück zum aufrufenden Screen (Profil/Aktuelles). Falls die
          // Einstellungen direkt (z. B. Deep-Link) geöffnet wurden, fallback
          // auf "Aktuelles".
          onPressed: () {
            if (Navigator.of(context).canPop()) {
              context.pop();
            } else {
              context.go(AppRoutes.home);
            }
          },
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SizedBox(height: 16),
          // v0.10.0: Der Datenschutz-Abschnitt ist als eigenes Widget
          // ausgelagert, damit der Store-Screenshot dasselbe rendert
          // wie die App. Ein im Screenshot-Test nachgebautes Layout
          // zeigt sonst etwas, das es in der App nicht gibt.
          const PrivacySection(),
          const SizedBox(height: 16),
          // Kinderschutz & Elternzugriff (v0.10.0). Sichtbar für alle:
          // wer mit 18 geworden ist, hat die Freigabe aus der Zeit mit
          // 16/17 noch und entscheidet hier über ihr Ende.
          //
          // Die Einstellungen selbst liegen in einem EIGENEN Screen
          // (04.11.2026): hier stand der komplette Bereich mit
          // PIN-Dialog, Rhythmus und Nutzungszeit als große Karte
          // zwischen Datenschutz und Community-Regeln - der
          // Einstellungs-Screen war zugeballert und der Bereich schwer
          // auffindbar. Hier steht der Eintrag mit dem aktuellen
          // Status, der Weg fährt in den Elternbereich.
          const _GuardianSettingsEntry(),
          // EINRICHTUNG FORTSETZEN (UX-Befund 08.12.2026): Wer die
          // Einrichtung "später" verlassen hat, findet hier den Weg
          // zurück - sonst wäre der Ausstieg einseitig.
          if (ref.watch(settingsProvider).setupSpaeter &&
              !ref.watch(settingsProvider).oneTimeSettingsCompleted) ...[
            _SectionTitle(L10n.t(context, 'settings.resumeSetup')),
            Card(
              child: ListTile(
                leading: const Icon(Icons.playlist_add_check),
                title: Text(L10n.t(context, 'settings.resumeSetup')),
                subtitle: Text(L10n.t(context, 'settings.resumeSetupSub')),
                trailing: const Icon(Icons.chevron_right),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                onTap: () async {
                  await ref.read(settingsProvider.notifier).resumeSetup();
                  if (context.mounted) {
                    context.go(AppRoutes.settingsPrivacyOnce);
                  }
                },
              ),
            ),
          ],
          _SectionTitle(L10n.t(context, 'settings.communitySafety')),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ListTile(
                    leading: const Icon(Icons.gavel),
                    title: Text(L10n.t(context, 'settings.communityRules')),
                    subtitle: Text(
                      L10n.t(context, 'settings.communityRulesSub'),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    contentPadding: EdgeInsets.zero,
                    onTap: () => context.push(AppRoutes.communityGuidelines),
                  ),
                  if (SupabaseService.isInitialized) ...[
                    const Divider(),
                    // Eigene Stateful-Kachel: Doppel-Tap-Schutz. Zwei
                    // parallel laufende Passkey-Registrierungen brechen
                    // sich gegenseitig ab ("Anfrage abgebrochen von Thestia"
                    // / "credential verification failed").
                    const _PasskeyTile(),
                    const _PasskeyManagerCard(),
                    const Divider(),
                    // App-Entsperren (Nutzerwunsch 15.12.2026): "Beim
                    // Anmelden direkt Fingerabdruck möglich?" - hier
                    // an/aus. Gilt beim nächsten Öffnen der App.
                    SwitchListTile(
                      secondary: const Icon(Icons.lock_open_outlined),
                      title: Text(L10n.t(context, 'settings.appLock')),
                      subtitle: Text(L10n.t(context, 'settings.appLockSub')),
                      value: ref.watch(appLockEinstellungProvider),
                      contentPadding: EdgeInsets.zero,
                      onChanged: (an) async {
                        await ref
                            .read(appLockEinstellungProvider.notifier)
                            .setze(an);
                        // Nicht mitten in der Sitzung aussperren: der
                        // Schutz gilt ab dem nächsten App-Start.
                        ref.read(appEntsperrtProvider.notifier).state = true;
                      },
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.shield_outlined),
                      title: Text(L10n.t(context, 'settings.twoFactor')),
                      subtitle: Text(
                        ref.watch(mfaStatusProvider).hasVerifiedFactors
                            ? L10n.t(context, 'settings.twoFactorActive')
                            : L10n.t(context, 'settings.twoFactorSetup'),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      contentPadding: EdgeInsets.zero,
                      onTap: () async {
                        // MFA-Status FRISCH laden (nicht den gecachten
                        // Provider vertrauen): Sonst zeigt die Kachel nach
                        // dem Einrichten fälschlich "nicht aktiv" und der
                        // Passkey-Precheck unten greift nicht.
                        if (SupabaseService.isInitialized) {
                          // Best-Effort: alter Stand bleibt.
                          await bestEffort('MfaService.loadStatus', () async {
                            final fresh = await MfaService(
                              SupabaseService.client,
                            ).loadStatus();
                            ref.read(mfaStatusProvider.notifier).state = fresh;
                          });
                        }
                        if (context.mounted) {
                          context.push(AppRoutes.mfaSetup);
                        }
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          _SectionTitle(L10n.t(context, 'settings.notifications')),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    L10n.t(context, 'settings.push'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(L10n.t(context, 'settings.pushEnable')),
                    subtitle: Text(L10n.t(context, 'settings.pushEnableSub')),
                    value: settings.notificationsEnabled,
                    onChanged: (v) {
                      notifier.setNotificationsEnabled(v);
                      _persistUiPrefs(ref);
                    },
                  ),
                  const Divider(),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(L10n.t(context, 'settings.notifyFunken')),
                    subtitle: Text(L10n.t(context, 'settings.notifyFunkenSub')),
                    value: settings.notifyMatches,
                    onChanged: settings.notificationsEnabled
                        ? (v) {
                            notifier.setNotifyMatches(v);
                            _persistUiPrefs(ref);
                          }
                        : null,
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(L10n.t(context, 'settings.notifyLikes')),
                    subtitle: Text(L10n.t(context, 'settings.notifyLikesSub')),
                    value: settings.notifyLikes,
                    onChanged: settings.notificationsEnabled
                        ? (v) {
                            notifier.setNotifyLikes(v);
                            _persistUiPrefs(ref);
                          }
                        : null,
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(L10n.t(context, 'settings.notifyMessages')),
                    subtitle: Text(
                      L10n.t(context, 'settings.notifyMessagesSub'),
                    ),
                    value: settings.notifyMessages,
                    onChanged: settings.notificationsEnabled
                        ? (v) {
                            notifier.setNotifyMessages(v);
                            _persistUiPrefs(ref);
                          }
                        : null,
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(L10n.t(context, 'settings.notifyDatingHour')),
                    subtitle: Text(
                      L10n.t(context, 'settings.notifyDatingHourSub'),
                    ),
                    value: settings.notifyDatingHour,
                    onChanged: settings.notificationsEnabled
                        ? (v) {
                            notifier.setNotifyDatingHour(v);
                            _persistUiPrefs(ref);
                          }
                        : null,
                  ),
                  const Divider(),
                  const _UnifiedPushTile(),
                  // DER RUHEMODUS (Plan 0.11.0, "Begegnung statt
                  // Bildschirm"): Der Knopf im Chat schaltet die App nach
                  // einem Treffen stumm. Hier sieht der Nutzer, dass sie
                  // stumm ist, und kann sie wieder laut machen.
                  if (_ruhemodusAktiv(settings)) ...[
                    const Divider(),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.notifications_off_outlined),
                      title: Text(L10n.t(context, 'meet.ruheTitle')),
                      subtitle: Text(
                        L10n.tf(context, 'meet.ruheAktiv', {
                          'zeit':
                              '${settings.ruhemodusBis!.day}.'
                              '${settings.ruhemodusBis!.month}. '
                              '${settings.ruhemodusBis!.hour.toString().padLeft(2, '0')}:'
                              '${settings.ruhemodusBis!.minute.toString().padLeft(2, '0')}',
                        }),
                      ),
                      trailing: TextButton(
                        onPressed: () => notifier.setzeRuhemodus(null),
                        child: Text(L10n.t(context, 'meet.ruheEndBtn')),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          _SectionTitle(L10n.t(context, 'settings.appearance')),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    L10n.t(context, 'settings.appearance'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  // v0.9.2: drei SelectableTile-Radiozeilen wurden zu
                  // einem AppearanceSelector. Siehe dort, warum.
                  // String-Keys statt bool? bleibt: Radio mit
                  // null-Value verschluckt Taps.
                  AppearanceSelector(
                    value: settings.useDarkMode == null
                        ? 'system'
                        : (settings.useDarkMode! ? 'dark' : 'light'),
                    onChanged: (mode) {
                      switch (mode) {
                        case 'light':
                          notifier.setDarkMode(false);
                        case 'dark':
                          notifier.setDarkMode(true);
                        default:
                          notifier.setDarkMode(null);
                      }
                      _persistUiPrefs(ref);
                    },
                  ),
                  const SizedBox(height: 12),
                  Text(
                    L10n.t(context, 'settings.colors'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  ThemePicker(
                    selectedName: settings.themeName,
                    // Der Server-Sync sitzt im Provider (setThemeName) -
                    // sonst wurde die Farbe nur im Einstellungs-Screen
                    // gespiegelt und nicht im Onboarding.
                    onChanged: (t) {
                      ref.read(settingsProvider.notifier).setThemeName(t.name);
                    },
                  ),
                  const SizedBox(height: 16),
                  // TASTATUR-EINSTELLUNGEN (0.11.0, im Untermenü seit
                  // 02.12.2026 - "Auch die Tastatureinstellungen sollen
                  // ein Untermenü haben"): Belegung, Stil und Vorschau
                  // stehen im eigenen Screen, hier bleibt der Weg.
                  ListTile(
                    leading: const Icon(Icons.keyboard_outlined),
                    title: Text(L10n.t(context, 'settings.keyboard')),
                    subtitle: Text(
                      L10n.t(context, 'settings.keyboardSub'),
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    contentPadding: EdgeInsets.zero,
                    onTap: () => context.push(AppRoutes.keyboardSettings),
                  ),
                  const SizedBox(height: 16),
                  const LanguageSwitch(),
                  const SizedBox(height: 12),
                  Text(
                    L10n.t(context, 'settings.chatBg'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    L10n.t(context, 'settings.chatBgSub'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const ChatBackgroundPicker(),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          _SectionTitle(L10n.t(context, 'settings.chatSafety')),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _ChatHistoryTile(),
                  SwitchListTile.adaptive(
                    title: Text(L10n.t(context, 'settings.blur')),
                    subtitle: Text(L10n.t(context, 'settings.blurSub')),
                    value: settings.blurChatImages,
                    onChanged: (v) {
                      ref.read(settingsProvider.notifier).setBlurChatImages(v);
                      _persistUiPrefs(ref);
                    },
                    contentPadding: EdgeInsets.zero,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          // DIE KI (0.11.0): nur die Zusatzfunktionen sind ein Regler -
          // die Sicherheitsprüfungen (Video-Verifikation, Bild-
          // Vorprüfung) laufen immer und sind hier bewusst NICHT
          // abschaltbar.
          _SectionTitle(L10n.t(context, 'settings.kiSection')),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SwitchListTile.adaptive(
                title: Text(L10n.t(context, 'settings.kiExtras')),
                subtitle: Text(L10n.t(context, 'settings.kiExtrasSub')),
                value: settings.kiExtrasEnabled,
                onChanged: (v) {
                  ref.read(settingsProvider.notifier).setKiExtrasEnabled(v);
                  _persistUiPrefs(ref);
                },
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          const SizedBox(height: 16),
          _SectionTitle(L10n.t(context, 'settings.privacyAccount')),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Das Safety Center wohnt jetzt bei "Mein Profil" in
                  // der Gruppe mit dem Sanctuary (07.12.2026).
                  ListTile(
                    leading: const Icon(Icons.devices),
                    title: Text(L10n.t(context, 'settings.devices')),
                    subtitle: Text(L10n.t(context, 'settings.devicesSub')),
                    trailing: const Icon(Icons.chevron_right),
                    contentPadding: EdgeInsets.zero,
                    onTap: () => context.push(AppRoutes.devices),
                  ),
                  ListTile(
                    leading: const Icon(Icons.privacy_tip),
                    title: Text(L10n.t(context, 'settings.privacyAccount')),
                    subtitle: Text(
                      L10n.t(context, 'settings.privacyAccountSub'),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    contentPadding: EdgeInsets.zero,
                    onTap: () => context.push(AppRoutes.privacy),
                  ),
                  // DER SANCTUARY (v0.11.0): aus den Einstellungen
                  // entfernt (02.12.2026, Betreiber: "Der Sanctuary
                  // Screen soll auf dem Mein Profil Screen sein statt in
                  // den Einstellungen versteckt") - der Eintrag steht
                  // jetzt im Profil-Menü.
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          SecondaryButton(
            label: L10n.t(context, 'settings.logout'),
            onPressed: () async {
              await ref.read(authProvider.notifier).logout();
              if (context.mounted) context.go(AppRoutes.login);
            },
          ),
          // DIE GEFARENZONE IST UMGEZOGEN (NUTZERWUNSCH 19.12.2026):
          // "Die Gefahrenzone aus den normalen Einstellungen raus -
          // 'Abmelden' ist der letzte Button, darunter nur noch die
          // Version. Die Gefahrenzone kommt unter Datenschutz ->
          // Account." Sie steht deshalb genau EINMAL in der App:
          // unter "Datenschutz & Account" in
          // lib/screens/privacy/privacy_screen.dart.
          const SizedBox(height: 24),
          FutureBuilder<PackageInfo>(
            // Einmalig für die App-Lebenszeit. Im build() erzeugt,
            // feuert jeder Schalter-Toggle einen neuen
            // Platform-Channel-Aufruf.
            future: _packageInfo,
            builder: (context, snapshot) {
              final version = snapshot.data;
              if (version == null) return const SizedBox.shrink();
              return Text(
                'Version ${version.version} (Build ${version.buildNumber})',
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.center,
              );
            },
          ),
        ],
      ),
    );
  }

  /// Einmalig: die Version ändert sich während der Sitzung nicht.
  static final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();
}

/// Stellt sicher, dass die Session AAL2 erfüllt, wenn 2FA aktiv ist
/// (GoTrue verlangt das für Passkey-Verwaltung). Status wird FRISCH
/// geladen - der gecachte Provider kann veraltet bzw. nie geladen sein.
///
/// Rückgabe: false = Step-up fehlgeschlagen/abgebrochen (Aufrufer abbrechen).
Future<bool> _ensurePasskeyAal2(BuildContext context, WidgetRef ref) async {
  var mfa = ref.read(mfaStatusProvider);
  if (!SupabaseService.isInitialized) return true;
  // Fail-closed: Mit dem alten Stand weiter.
  await bestEffort('MfaService.loadStatus', () async {
    mfa = await MfaService(SupabaseService.client).loadStatus();
    ref.read(mfaStatusProvider.notifier).state = mfa;
  });
  if (!mfa.hasVerifiedFactors || mfa.currentAal == 'aal2') return true;
  if (!context.mounted) return false;
  final code = await promptTotpCode(context);
  if (code == null || !context.mounted) return false;
  try {
    await MfaService(SupabaseService.client).verifyChallenge(code: code);
    return true;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'settings.codeInvalid')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    return false;
  }
}

/// Tile für den verschlüsselten lokalen Chat-Verlauf (v0.8.0):
/// Standard AN (kompletter Verlauf). Der Verlauf wird AES-256-verschlüsselt
/// in der SecureHive abgelegt (Key im Keystore) und verlässt das Gerät
/// nicht; ausgeschaltet wird nichts gespeichert.
///
/// BEFUND (13.11.2026): Dieser Kommentar behauptete "Standard AUS" - der
/// Code stellte aber auf "an" um (`?? true`). Der Kommentar wurde an den
/// Code angepasst, nicht umgekehrt: die Datenschutzerklärung sagt
/// ebenfalls "Kompletter Verlauf (Standard)".
enum _HistoryMode { off, cap200, all }
