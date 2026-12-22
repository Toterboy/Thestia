import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/profile_visibility.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/providers/settings/standort_anzeige_provider.dart';
import 'package:thestia/routing/app_routes.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/services/profile/location_verification_service.dart';
import 'package:thestia/services/server/supabase_database_service.dart';
import 'package:thestia/utils/location/age_safety_rules.dart';
import 'package:thestia/widgets/common/selectable_tile.dart';
import 'package:thestia/widgets/settings/location_disclosure.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Schwarzfläche für den Entfernungs-Schalter.
///
/// Fast schwarz statt #000: reines Schwarz neben dem warmen
/// Markenlila wirkt wie ein Loch im Bild. Der Wert liegt auch im
/// Theme-nahen Bereich des Dunkelmodus, damit der Kasten in beiden
/// Erscheinungsbildern nicht aufällt.
const Color _abgesetzterKasten = Color(0xFF17141C);

class PrivacySectionCard extends ConsumerStatefulWidget {
  const PrivacySectionCard({super.key, this.readOnly = false, this.maxHeight});

  final bool readOnly;

  /// Begrenzt die Höhe. Im Store-Bild soll der Abschnitt als kompakte
  /// Kachel erscheinen und nicht als halber Bildschirm. `null` = wie in
  /// der App (unbegrenzt).
  final double? maxHeight;

  @override
  ConsumerState<PrivacySectionCard> createState() => _PrivacySectionCardState();
}

/// Der Zustand des Abschnitts: er braucht die Standort-Prüfung und das
/// Nachholen für den Entfernungs-Schalter (Punkt 5 der Betreiber-Liste).
class _PrivacySectionCardState extends ConsumerState<PrivacySectionCard> {
  /// Ob der Server eine eigene Koordinatenzeile hat - und ob gerade
  /// danach gesucht wird. Der Wert kommt aus [standortAufServerProvider].
  bool _standortSpeichert = false;

  /// Fehlermeldung der letzten Standort-Speicher-Aktion (null = keiner).
  String? _standortFehler;

  /// Wechselt die Sichtbarkeit - inklusive Rückfrage vor dem Pausieren.
  ///
  /// Eigene Methode statt eines async-Closures im `onChanged`: der
  /// Parameter dort ist ein `ValueChanged`, also `void Function(T?)`.
  /// Ein `async`-Literal passt nur über Kontextableitung, und die geht
  /// durch `widget.readOnly ? null : ...` verloren. Außerdem gehört in
  /// einen Callback kein `await` - der Aufrufer kann nicht darauf warten.
  Future<void> _handleVisibility(
    BuildContext context,
    ProfileVisibility? val,
  ) async {
    if (widget.readOnly) return;

    final settings = ref.read(settingsProvider);
    if (val == null || val == settings.profileVisibility) return;

    if (val == ProfileVisibility.hidden) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: Icon(
            Icons.pause_circle,
            color: Theme.of(ctx).colorScheme.primary,
            size: 40,
          ),
          title: Text(L10n.t(ctx, 'settings.pauseConfirmTitle')),
          content: Text(L10n.t(ctx, 'settings.pauseConfirmBody')),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(L10n.t(ctx, 'common.cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(L10n.t(ctx, 'settings.pauseConfirmBtn')),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    await ref.read(settingsProvider.notifier).setProfileVisibility(val);

    if (!context.mounted) return;
    // Meldung nur bei echten Pause-Übergängen - der Wechsel
    // Jeder <-> Nur Funken hat mit der Pause nichts zu tun.
    final warPause = settings.profileVisibility == ProfileVisibility.hidden;
    final istPause = val == ProfileVisibility.hidden;
    if (istPause != warPause) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            istPause
                ? L10n.t(context, 'settings.pauseOn')
                : L10n.t(context, 'settings.pauseOff'),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  /// Speichert den Standort auf dem Server, damit die Entfernungs-Anzeige
  /// WIRKT (Punkt 5 der Betreiber-Liste: "Entfernung wird nicht
  /// angezeigt obwohl Feature an" - ohne Koordinatenzeile liefert
  /// `profile_distance_km` dauerhaft null).
  ///
  /// Reihenfolge wie im Profil-Editor: Offenlegung (Google Play),
  /// Berechtigung, Position auf dem 5-km-Raster, Speichern. Jeder
  /// Schritt, der nichts liefert, endet mit einer verständlichen
  /// Meldung statt mit einem stillen Nichts.
  Future<void> _standortSpeichern() async {
    setState(() {
      _standortSpeichert = true;
      _standortFehler = null;
    });

    try {
      if (!await ensureLocationDisclosure(context, ref)) {
        if (mounted) {
          setState(() => _standortSpeichert = false);
        }
        return;
      }
      final dienst = ref.read(locationVerificationServiceProvider);
      final position = await dienst.getCurrentLocation();
      if (!mounted) return;
      if (position == null) {
        setState(() {
          _standortSpeichert = false;
          _standortFehler = L10n.t(context, 'settings.distanceLocationFailed');
        });
        return;
      }
      if (await dienst.isLocationSuspicious(position)) {
        setState(() {
          _standortSpeichert = false;
          _standortFehler = L10n.t(context, 'settings.distanceLocationFailed');
        });
        return;
      }

      await SupabaseDatabaseService(SupabaseService.client)
          .saveOwnLocation(position.latitude, position.longitude);
      if (!mounted) return;
      setState(() => _standortSpeichert = false);
      // Frisch prüfen: der Hinweis verschwindet, sobald die Zeile da ist.
      ref.invalidate(standortAufServerProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'settings.distanceLocationSaved')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      appLog('[PrivacySection] Standort speichern fehlgeschlagen: $e');
      if (!mounted) return;
      setState(() {
        _standortSpeichert = false;
        _standortFehler = L10n.t(context, 'settings.distanceLocationFailed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final scheme = Theme.of(context).colorScheme;

    // PUNKT 5 (03.12.2026): Ist der Server-Koordinatenstand bekannt
    // und fehlt die Zeile, sieht man das im Hinweis unter dem
    // Entfernungs-Schalter.
    final standort = ref.watch(standortAufServerProvider);
    final standortFehlt = standort.value == false;

    // MINDERJÄHRIGE (16-17): die grobe Entfernung dürfen sie nicht
    // anzeigen (Betreiber-Entscheidung 02.11.2026).
    //
    // Die App kennt nur das deklarierte Alter - das verifizierte steht
    // nicht im eigenen Profil. Für die Anzeige reicht das: die
    // Datenbank entscheidet ohnehin nach dem verifizierten Alter
    // (`profile_distance_km`, Migration 163).
    //
    // Fehlt das Alter ganz (kein Geburtsdatum im Profil), gilt der
    // strengste Fall: gesperrt.
    final profil = ref.watch(profileProvider);
    final alter = profil.age ?? 0;
    final entfernungGesperrt = AgeSafetyRules.isRoughDistanceForced(alter);

    final karte = Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              L10n.t(context, 'settings.whoCanSee'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (final v in ProfileVisibility.values)
              SelectableTile<ProfileVisibility>(
                value: v,
                groupValue: settings.profileVisibility,
                title: L10n.t(context, v.labelKey),
                subtitle: switch (v) {
                  ProfileVisibility.everyone => L10n.t(
                    context,
                    'settings.visEveryoneSub',
                  ),
                  ProfileVisibility.matchesOnly => L10n.t(
                    context,
                    'settings.visMatchesSub',
                  ),
                  ProfileVisibility.hidden => L10n.t(
                    context,
                    'settings.visHiddenSub',
                  ),
                },
                onChanged: (val) => unawaited(_handleVisibility(context, val)),
              ),
            const SizedBox(height: 8),

            // v0.10.0: Entfernungs-Anzeige als schwarze Kachel.
            // ...
            //
            // Die Schalterfarben kommen aus dem Theme (`scheme.primary`,
            // `scheme.onPrimary`, `scheme.outline`, `scheme.outlineVariant`)
            // und nicht aus eigenen Werten. Der erste Entwurf hatte die
            // Markenmagenta direkt als Konstante verdrahtet - der
            // Schalter bekam damit eine Farbe, die es sonst nirgends in
            // der App gibt, und bei einem anderen Farbschema fug er
            // heraus. Jetzt wechselt er mit denselben Farben wie jeder
            // andere Schalter der App.
            //
            // Outline statt surfaceVariant für den ausgeschalteten
            // Zustand: die Kachel ist immer dunkel, auch im hellen
            // Erscheinungsbild. `surfaceVariant` wäre dort fast
            // unsichtbar.
            SwitchListTile.adaptive(
              tileColor: _abgesetzterKasten,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              contentPadding: const EdgeInsets.fromLTRB(14, 2, 10, 2),
              activeThumbColor: scheme.onPrimary,
              activeTrackColor: scheme.primary,
              thumbColor: WidgetStateProperty.resolveWith(
                (zustaende) => zustaende.contains(WidgetState.selected)
                    ? scheme.onPrimary
                    : scheme.outline,
              ),
              trackColor: WidgetStateProperty.resolveWith(
                (zustaende) => zustaende.contains(WidgetState.selected)
                    ? scheme.primary
                    : scheme.outlineVariant,
              ),
              // Auf schwarzem Grund muss der Text hell sein - die
              // Theme-Farben sind für den hellen Modus gesetzt.
              title: Text(
                L10n.t(context, 'settings.showDistance'),
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                entfernungGesperrt
                    ? L10n.t(context, 'settings.showDistanceSubMinor')
                    : L10n.t(context, 'settings.showDistanceSub'),
                style: const TextStyle(color: Color(0xFFC9C4D2), height: 1.35),
              ),
              // Bei Minderjährigen ist der Schalter gesperrt und der
              // Wert bleibt aus - auch wenn er im Server (etwa aus
              // einer älteren Version) noch auf true steht. Sonst
              // wäre die Anzeige aktiv, es käme aber keine
              // Entfernung an: das sieht wie ein Fehler aus.
              value: entfernungGesperrt ? false : settings.showDistance,
              onChanged: entfernungGesperrt
                  ? null
                  : (v) {
                      unawaited(notifier.setShowDistance(v));
                      // Frisch prüfen: Beim Einschalten kann der Server
                      // die Koordinatenzeile (noch) nicht haben - der
                      // Hinweis darunter sagt es sofort.
                      if (v) ref.invalidate(standortAufServerProvider);
                      if (!v) {
                        setState(() => _standortFehler = null);
                      }
                    },
            ),
            // PUNKT 5 der Betreiber-Liste (03.12.2026): "Entfernung
            // wird nicht angezeigt obwohl Feature an" - der Schalter
            // war an, aber dem Server fehlte die Koordinatenzeile in
            // profile_locations (geschrieben wird sie nur am Ende der
            // Einrichtung und beim Speichern des Profil-Editors). Ohne
            // die Zeile liefert profile_distance_km dauerhaft null.
            // Der Hinweis macht das sichtbar, der Knopf heilt es.
            if (settings.showDistance && standortFehlt && !widget.readOnly)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.location_off_outlined,
                          size: 18,
                          color: scheme.onErrorContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            L10n.t(context, 'settings.distanceNoLocation'),
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.35,
                              color: scheme.onErrorContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_standortFehler != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _standortFehler!,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onErrorContainer,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed: _standortSpeichert
                            ? null
                            : () => unawaited(_standortSpeichern()),
                        icon: _standortSpeichert
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: scheme.onPrimaryContainer,
                                ),
                              )
                            : Icon(
                                Icons.my_location,
                                size: 18,
                                color: scheme.onPrimaryContainer,
                              ),
                        label: Text(
                          L10n.t(context, 'settings.distanceSaveLocation'),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 16),
            // NUTZERWUNSCH (22.11.2026): "Man soll diese Punkte und die
            // Gewohnheiten einzeln fürs öffentliche Profil an und aus
            // machen können." + (02.12.2026): "Was andere über mich
            // sehen soll in einem Untermenü sein, mit den ganzen
            // Buttons, da es sonst so überladen aussieht."
            //
            // Die sieben Schalter stehen jetzt im eigenen Screen
            // (AppRoutes.publicProfile) - der Server entscheidet wie
            // vorher (Migration 222), hier bleibt allein der Weg.
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(Icons.tune, color: scheme.primary),
              title: Text(
                L10n.t(context, 'settings.publicProfileFields'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                L10n.t(context, 'settings.publicProfileFieldsSub'),
                style: const TextStyle(fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: widget.readOnly
                  ? null
                  : () => context.push(AppRoutes.publicProfile),
            ),
            const SizedBox(height: 8),
            Text(
              L10n.t(context, 'settings.localDataNote'),
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
      ),
    );

    if (widget.maxHeight == null) return karte;
    return SizedBox(height: widget.maxHeight, child: karte);
  }
}

/// Überschrift des Abschnitts.
///
/// Von `_SectionTitle` in `settings_screen.dart` dupliziert statt
/// exportiert: der Screen hat rund ein Dutzend solcher Titel, und ein
/// `part`-Verhältnis wäre für ein Screenshot-Widget die schlechtere
/// Lösung. Der Doppelpflege-Bereich ist eine Zeile Farbe.
class PrivacySectionTitle extends StatelessWidget {
  const PrivacySectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

/// Titel + Karte, so wie es im Einstellungs-Screen steht.
class PrivacySection extends StatelessWidget {
  const PrivacySection({super.key, this.readOnly = false, this.maxHeight});

  final bool readOnly;
  final double? maxHeight;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        PrivacySectionTitle(L10n.t(context, 'settings.privacySection')),
        PrivacySectionCard(readOnly: readOnly, maxHeight: maxHeight),
      ],
    );
  }
}
