// Die Methoden '_EinrichtungAbschluss'.
//
// DER WEG: Die Klasse war zu lang (> 1000 Zeilen). Die Methoden
// liegen in einer EXTENSION auf dieselbe Klasse - so haben sie
// weiterhin Zugriff auf die privaten Felder, und der Aufrufer
// bleibt unverändert (`_methode(...)` ist derselbe Name).
//
// Der Test `code_datei_groessen_test` verhindert, dass die
// Hauptdatei wieder zu lang wird.

part of '../settings_privacy_once_screen.dart';

extension _EinrichtungAbschluss on _SettingsPrivacyOnceScreenState {
  void _acceptAndFinish() async {
    // Zuerst Community-Richtlinien akzeptieren, dann Setup abschließen –
    // mit dringender Sicherheitsempfehlung (Passkey/2FA), falls fehlend.
    await ref.read(settingsProvider.notifier).acceptCommunityGuidelines();
    await _finishWithSecurityNudge();
  }

  Widget _buildCommunityGuidelines(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          L10n.t(context, 'setupp.guidelinesIntroTitle'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 12),
        Text(L10n.t(context, 'setupp.guidelinesIntroBody')),
        const SizedBox(height: 16),
        _RuleItem('1', L10n.t(context, 'cg.1.titleShort')),
        _RuleItem('2', L10n.t(context, 'cg.2.titleShort')),
        _RuleItem('3', L10n.t(context, 'cg.3.titleShort')),
        _RuleItem('4', L10n.t(context, 'cg.4.titleShort')),
        _RuleItem('5', L10n.t(context, 'cg.5.titleShort')),
        _RuleItem('6', L10n.t(context, 'setupp.guidelinesBan')),
        const SizedBox(height: 12),
        Text(
          L10n.t(context, 'setupp.guidelinesWarn'),
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.error),
        ),
      ],
    );
  }

  Future<void> _detectLocation() async {
    // Doppelaufruf verhindern: setState wirkt erst nächsten Frame,
    // daher ist _isDetectingLocation hier noch false.
    if (_isDetectingLocation) return;
    _setzeState(() {
      _isDetectingLocation = true;
      _locationError = null;
    });

    try {
      // Die prominente Standort-Offenlegung (Google Play verlangt sie
      // vor der Anfrage einer empfindlichen Berechtigung).
      if (!await ensureLocationDisclosure(context, ref) || !mounted) return;

      final locationService = ref.read(locationVerificationServiceProvider);
      final position = await locationService.getCurrentLocation();
      if (!mounted) return;

      if (position == null) {
        _setzeState(() {
          _isDetectingLocation = false;
          _locationError = L10n.t(context, 'setup.locationDetectFail');
        });
        return;
      }

      // Plausibilitäts-Check gegen die BISHERIGEN Standorte dieses
      // Geräts (lokal). Ein serverseitiger Abgleich mit fremden Accounts
      // existiert bewusst nicht - der Server prüft separat eigene
      // Positions-Sprünge (>15 km / >300 km/h) via process-location-check.
      // isLocationSuspicious liest den Secure Storage (async) - in dieser
      // Zeit kann der Screen verlassen worden sein.
      final suspicious = await locationService.isLocationSuspicious(position);
      if (!mounted) return;
      if (suspicious) {
        _setzeState(() {
          _isDetectingLocation = false;
          _locationError = L10n.t(context, 'setup.locationSuspicious');
        });
        return;
      }

      // v0.10.0: Nur noch das Bundesland als Anzeige. Früher stand hier
      // der ORTSNAME (via der Geocoder-Hilfe in geo_names.dart) und wurde
      // nach profiles.city geschrieben - damit war der Aufenthaltsort
      // bis auf ~11 km genau öffentlich, auch direkt per PostgREST
      // (Migration 135).
      //
      // Die Koordinaten werden auf 5-km-Raster gerundet, BEVOR sie
      // gespeichert werden. Der Server rundet ebenfalls; identisch zu
      // sein ist wichtig, sonst springt die Entfernungsanzeige.
      final snapped = LocationPrivacy.snapToGrid(
        position.latitude,
        position.longitude,
      );
      // Bundesland für die Anzeige. Ohne Treffer wird NICHT geraten -
      // der Nutzer wählt es dann von Hand aus der Liste.
      final detectedState = await describeStateFor(snapped.lat, snapped.lng);
      if (!mounted) return;

      // Koordinaten lokal UND serverseitig persistieren - sonst können
      // Entfernungen zu anderen Nutzern nicht berechnet werden.
      await ref
          .read(profileProvider.notifier)
          .update(
            stateStr: detectedState,
            locationLat: snapped.lat,
            locationLng: snapped.lng,
          );
      if (SupabaseService.isInitialized) {
        // Best-Effort: Standort-Sync darf den Flow nicht blockieren.
        await bestEffort(
          'supabaseDatabaseServiceProvider.saveOwnLocation',
          () async {
            final userId = SupabaseService.client.auth.currentUser?.id;
            if (userId != null) {
              unawaited(
                ref
                    .read(locationCheckServiceProvider)
                    .processLocationCheck(
                      userId: userId,
                      newLatitude: snapped.lat,
                      newLongitude: snapped.lng,
                    ),
              );
              // Bundesland serverseitig sichern, damit ein späterer
              // Profil-Sync (fetchOwnProfile) den Wert nicht mit leer
              // überschreibt. Kein city: den gibt es nicht mehr.
              unawaited(
                ref.read(supabaseDatabaseServiceProvider).updateOwnProfile({
                  'state': detectedState,
                }),
              );

              // v0.10.0: Die Koordinaten gehören nach profile_locations -
              // die einzige Tabelle, in der die exakten Werte liegen und
              // die nur der Eigentümer lesen kann. Ohne diesen Schritt
              // bleibt die Tabelle leer und die Entfernungsanzeige
              // entfällt (Migration 135 hatte sie nur befällt für
              // Bestandsprofile, nicht für neue Accounts).
              await ref
                  .read(supabaseDatabaseServiceProvider)
                  .saveOwnLocation(snapped.lat, snapped.lng);
            }
          },
        );
      }

      // Der Nutzer kann den Schritt inzwischen verlassen haben - dann
      // wäre das setState ein Absturz.
      if (!mounted) return;
      _setzeState(() {
        _isDetectingLocation = false;
        _locationError = null;
        // Das erkannte Bundesland in die Auswahl übernehmen, damit der
        // Nutzer es bestätigen oder korrigieren kann. Ohne Treffer
        // bleibt die bisherige Wahl stehen.
        if (detectedState != null) _selectedState = detectedState;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              detectedState == null
                  ? L10n.t(context, 'setup.locationStateUnknown')
                  : L10n.t(context, 'setup.locationDone'),
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      // SECURITY-AUDIT 08.12.2026 (L-22): Rohfehler nicht in die
      // Nutzeroberfläche - die Ursache bleibt im Log.
      debugPrint('[Einrichtung] Standort fehlgeschlagen: $e');
      _setzeState(() {
        _isDetectingLocation = false;
        _locationError = L10n.t(context, 'setup.locationError');
      });
    }
  }

  Future<void> _finish() async {
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final accepted = ref.read(settingsProvider).communityGuidelinesAccepted;
    if (!accepted) {
      await settingsNotifier.acceptCommunityGuidelines();
    }
    final prefsNotifier = ref.read(userPreferencesProvider.notifier);
    // KURZ-SETUP (11.12.2026): Die Profil-Seiten der Einrichtung sind
    // entfallen (Bio, Interessen, Vorstellung, Musik, Gewohnheiten,
    // Geburtstags-Stil) - sie werden im Profil-Edit gepflegt. Hier wird
    // deshalb nichts mehr "nachgespeichert"; das Bundesland kommt über
    // die Filter-Seite (_detectLocation).
    await settingsNotifier.completeOneTimeSettings();
    // Jetzt ist die ganze Einrichtung erledigt - früher setzte erst der
    // Persönlichkeitstest das Flag, der aber kein Pflichtschritt mehr ist.
    await settingsNotifier.markOnboardingDone();
    // UI-Einstellungen (Blind Mode, Sichtbarkeit, Dark Mode, ...) einmalig
    // serverseitig spiegeln (v0.8.0, ui_prefs) - best effort.
    scheduleUiPrefsServerSync(ref.read(settingsProvider));
    // Setup-Stand serverseitig sichern, damit die Einrichtung nach
    // Neuinstallation/neuem Login nicht erneut erscheint. Fehlschlag wird
    // ANGEZEIGT (bisher: stiller debugPrint, weshalb die Einrichtung
    // bei der nächsten Anmeldung wieder kam, obwohl sie "fertig" war).
    final flagsSaved = await _persistSetupFlagsToServer();
    // Präferenzen (Entfernung, "Ich suche", Bundesland, Altersspanne)
    // zusätzlich serverseitig sichern ("Nichts geht verloren"-Garantie,
    // Migration 066). Kein city mehr - die Spalte ist mit Migration 138
    // entfernt.
    if (SupabaseService.isInitialized) {
      // Best-Effort: Blockiert den Abschluss nicht.
      await bestEffort('prefsNotifier.savePreferencesToServer', () async {
        final s = ref.read(settingsProvider);
        final profileState = ref.read(profileProvider).state;
        await prefsNotifier.savePreferencesToServer(
          ageRangeMin: s.ageRangeMin,
          ageRangeMax: s.ageRangeMax,
          stateStr: profileState,
        );
      });
    }
    if (mounted && !flagsSaved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'setup.flagsWarn')),
          duration: const Duration(seconds: 6),
        ),
      );
    }
    if (mounted) context.go(AppRoutes.home);
  }

  /// Dringende Empfehlung: Wenn weder Passkey noch 2FA eingerichtet sind,
  /// vor dem Abschluss ein deutlicher Hinweis mit Direkt-Sprüngen.
  Future<void> _finishWithSecurityNudge() async {
    final mfaActive =
        ref.read(mfaStatusProvider).hasVerifiedFactors ||
        ref.read(mfaStatusProvider).hasAnyFactor;
    if (_passkeyCreated || mfaActive) {
      await _finish();
      return;
    }
    // UX-BEFUND (08.12.2026): Wer den Nudge bewusst wegdrückt, soll
    // ihn nicht beim nächsten Mal wieder vorgesetzt bekommen.
    if (ref.read(settingsProvider).setupNudgeDismissed) {
      await _finish();
      return;
    }

    var nichtErneutFragen = false;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          icon: Icon(
            Icons.shield_outlined,
            color: Theme.of(ctx).colorScheme.primary,
            size: 40,
          ),
          title: Text(L10n.t(ctx, 'setup.nudgeTitle')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(L10n.t(ctx, 'setup.nudgeBody')),
              CheckboxListTile(
                value: nichtErneutFragen,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(L10n.t(ctx, 'setup.nudgeDontAsk')),
                onChanged: (v) =>
                    setDialogState(() => nichtErneutFragen = v ?? false),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('skip'),
              child: Text(L10n.t(ctx, 'setup.nudgeSkip')),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('mfa'),
              child: Text(L10n.t(ctx, 'setup.nudgeMfa')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop('passkey'),
              child: Text(L10n.t(ctx, 'setup.nudgePasskey')),
            ),
          ],
        ),
      ),
    );

    if (!mounted) return;
    if (choice == 'skip' && nichtErneutFragen) {
      await ref.read(settingsProvider.notifier).setSetupNudgeDismissed();
    }
    switch (choice) {
      case 'passkey':
        // KURZ-SETUP (11.12.2026): Passkey und Zwei-Faktor stehen
        // gemeinsam auf der Sicherheits-Seite (Seite 2 von 3).
        _pageController.jumpToPage(1); // Sicherheits-Seite
      case 'mfa':
        _pageController.jumpToPage(1); // Sicherheits-Seite
      default:
        await _finish();
    }
  }

  /// Schreibt die Setup-Flags in die profiles-Tabelle und verifiziert das
  /// Ergebnis per Zurücklesen (stille 0-Zeilen-Updates und transiente
  /// Netzfehler werden dadurch erkennbar und retries).
  /// Rückgabe: true bei Erfolg (false = fehlgeschlagen, Aufrufer zeigt
  /// einen Hinweis).
  Future<bool> _persistSetupFlagsToServer() async {
    if (!SupabaseService.isInitialized) return true;
    try {
      final settings = ref.read(settingsProvider);
      // onboarding_done wird MITGESCHICKT: die Einrichtung ist jetzt die
      // ganze Onboarding-Kette (der Persönlichkeitstest ist kein
      // Pflichtschritt mehr) und _finish hat das Flag gerade gesetzt.
      return await SupabaseDatabaseService(
        SupabaseService.client,
      ).updateSetupFlagsAndVerify({
        'one_time_settings_completed': settings.oneTimeSettingsCompleted,
        'community_guidelines_accepted': settings.communityGuidelinesAccepted,
        'onboarding_done': settings.onboardingDone,
      });
    } catch (e) {
      debugPrint('[SettingsPrivacyOnce] Server-Flags fehlgeschlagen: $e');
      return false;
    }
  }
}
