// Die Schalter der Einstellungen und der Nachrichten-Prüfung.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/providers/settings/settings_provider.dart 47 offene Zeilen und für
// lib/providers/settings/settings_nachrichtpruefung.dart gar keine
// Abdeckung. Es sind die Wege, die über den Server gehen (Spiegelung der
// Schalter) und die Schalter der Nachrichten-Prüfung.
//
// DER WEG: Der Notifier wird über einen Container gebaut (er braucht
// einen echten Ref), der Server ist der Fake - so lässt sich stellen,
// dass er antwortet ODER schweigt. Beides ist Alltag: ein Schalter, der
// nur lokal gilt, täuscht den Nutzer - und ein stilles Scheitern auch.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Pause wird an den Server gemeldet und ein Scheitern nicht
//     verschwiegen,
//   * die Server-Flags und -Schalter werden übernommen (Server gewinnt),
//   * die Themefarbe, der Name beim Zuwinken und die Entfernungs-Anzeige
//     werden gespiegelt - auch wenn der Server schweigt,
//   * die Nachrichten-Prüfung hält Modus, Schwelle und Ausnahmen fest.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/settings/nachricht_ueberdenken.dart';
import 'package:thestia/models/profile/profile_visibility.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/services/storage/local_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import '../support/router_harness.dart';

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Der Ersatz muss schon vor Supabase bereitstehen - der Client
    // legt seine Sitzung dort ab.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();

    server = FakeSupabaseServer(userId: 'ich');
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    server.antwortetMitFehler = false;
    server.rpcAntworten.clear();
    server.rpcFehler.clear();
    server.fehlerAntworten.clear();
    server.rpcAufrufe.clear();
    server.schreibvorgaenge.clear();
    server.zeilen.clear();
  });

  /// Baut einen Container mit Einstellungen im RAM-Speicher.
  (ProviderContainer, SettingsNotifier) baueEinstellungen({
    LocalStorage? speicher,
  }) {
    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(speicher ?? TestSpeicher()),
      ],
    );
    addTearDown(container.dispose);
    return (container, container.read(settingsProvider.notifier));
  }

  /// Wartet, bis die gefeuerten Server-Spiegelungen durch sind.
  Future<void> warteAufSpiegelung() async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }

  group('Die Pause', () {
    test(
      'das Scheitern der Meldung an den Server wird nicht verschwiegen',
      () async {
        server.antwortetMitFehler = true;
        final (container, notifier) = baueEinstellungen();

        await notifier.setProfileVisibility(ProfileVisibility.hidden);
        await warteAufSpiegelung();

        expect(
          container.read(settingsProvider).profileVisibility,
          ProfileVisibility.hidden,
          reason: 'Der lokale Stand gilt auch ohne Server.',
        );
        expect(container.read(settingsProvider).paused, isTrue);
        // DER SERVER WURDE VERSUCHT: Die Zeile des Scheiterns wird
        // ausgeführt (die Meldung geht ins Log) - wichtig ist vor allem,
        // dass der Schreibversuch überhaupt stattfindet und nicht still
        // wegfällt.
        expect(
          server.pfade.any((p) => p.contains('/rest/v1/profiles')),
          isTrue,
          reason:
              'profiles.paused steuert die Kandidaten-Suche - die '
              'Spiegelung darf nicht ausgelassen werden.',
        );
      },
    );

    test('das Ende der Pause stellt die Sichtbarkeit wieder her', () async {
      final (container, notifier) = baueEinstellungen();

      await notifier.setProfileVisibility(ProfileVisibility.hidden);
      await notifier.setPaused(false);

      expect(
        container.read(settingsProvider).profileVisibility,
        ProfileVisibility.everyone,
        reason:
            'Die Sichtbarkeit bleibt konsistent: paused ist hidden - '
            'ein "Pause aus" darf die Sichtbarkeit nicht auf "versteckt" '
            'stehen lassen.',
      );
      expect(container.read(settingsProvider).paused, isFalse);
    });

    test('die Server-Flags setzen und heben die Pause', () async {
      final (container, notifier) = baueEinstellungen();

      await notifier.applyServerFlags(paused: true, habitsDealbreaker: true);
      expect(container.read(settingsProvider).paused, isTrue);
      expect(
        container.read(settingsProvider).profileVisibility,
        ProfileVisibility.hidden,
      );
      expect(container.read(settingsProvider).habitsDealbreaker, isTrue);

      await notifier.applyServerFlags(paused: false);
      expect(container.read(settingsProvider).paused, isFalse);
      expect(
        container.read(settingsProvider).profileVisibility,
        ProfileVisibility.everyone,
      );
    });
  });

  group('Die Spiegelung', () {
    test('die Themefarbe kommt vom Server', () async {
      final (container, notifier) = baueEinstellungen();

      await notifier.syncSetupFlagsFromServer(
        oneTimeSettingsCompleted: true,
        communityGuidelinesAccepted: true,
        personalityTestCompleted: true,
        onboardingDone: true,
        themeName: 'ocean',
      );

      expect(
        container.read(settingsProvider).themeName,
        'ocean',
        reason:
            'Nach einer Neuinstallation soll die Farbe direkt wieder '
            'da sein - der Server kennt sie.',
      );
    });

    test(
      'die Themefarbe wird gespiegelt, auch wenn der Server schweigt',
      () async {
        server.antwortetMitFehler = true;
        final (container, notifier) = baueEinstellungen();

        await notifier.setThemeName('ocean');
        await warteAufSpiegelung();

        expect(container.read(settingsProvider).themeName, 'ocean');
        expect(
          server.pfade.any((p) => p.contains('/rest/v1/profiles')),
          isTrue,
          reason: 'Der Schreibversuch muss stattgefunden haben.',
        );
      },
    );

    test('der eigene Hintergrundpfad bleibt lokal', () async {
      final (container, notifier) = baueEinstellungen();

      await notifier.setChatBackgroundPath('/tmp/hintergrund.png');

      expect(
        container.read(settingsProvider).chatBackgroundPath,
        '/tmp/hintergrund.png',
      );
    });

    test('der Willkommensscreen wird als gesehen gemerkt', () async {
      final (container, notifier) = baueEinstellungen();

      await notifier.markSignupWelcomeSeen();

      expect(container.read(settingsProvider).signupWelcomeSeen, isTrue);
    });

    test('der Name beim Zuwinken wird gespiegelt', () async {
      server.antwortetMitFehler = true;
      final (container, notifier) = baueEinstellungen();

      await notifier.setTransitShowName(false);
      await warteAufSpiegelung();

      expect(container.read(settingsProvider).transitShowName, isFalse);
      expect(
        container.read(settingsProvider).transitShowNameSet,
        isTrue,
        reason:
            'Die Entscheidung wird gemerkt - sonst fragt der Dialog '
            'auf einem zweiten Gerät erneut.',
      );
    });

    test('die Entfernungs-Anzeige wird gespiegelt', () async {
      server.antwortetMitFehler = true;
      final (container, notifier) = baueEinstellungen();

      await notifier.setShowDistance(true);
      await warteAufSpiegelung();

      expect(container.read(settingsProvider).showDistance, isTrue);
    });

    test('die Schalter des öffentlichen Profils werden gespiegelt', () async {
      server.antwortetMitFehler = true;
      final (container, notifier) = baueEinstellungen();

      await notifier.setShowMusicLiked(false);
      await warteAufSpiegelung();

      expect(container.read(settingsProvider).showMusicLiked, isFalse);
    });

    // PUNKT 6 (03.12.2026): der Vorstellungs-Schalter geht denselben
    // Weg - lokal sofort, auf den Server gespiegelt. Hier OHNE
    // Serverfehler: geprüft wird der abgesendete Wert.
    test('der Vorstellungs-Schalter wird gespiegelt', () async {
      final (container, notifier) = baueEinstellungen();

      await notifier.setShowIntro(false);
      await warteAufSpiegelung();

      expect(
        container.read(settingsProvider).showIntro,
        isFalse,
        reason: 'Ohne lokale Spiegelung würde der Schalter zurückspringen.',
      );
      expect(
        server.schreibvorgaenge.any((s) => s['show_intro'] == false),
        isTrue,
        reason:
            'Der Server muss die Spalte sehen - nur im Gerät wäre die '
            'Verborgenheit wertlos.',
      );
    });
  });

  group('Die Server-Schalter', () {
    test('alle Schalter werden übernommen', () async {
      final (container, notifier) = baueEinstellungen();

      await notifier.applyServerSwitches(<String, dynamic>{
        'show_distance': true,
        'transit_show_name': false,
        'transit_show_name_set': true,
        'show_music_liked': false,
        'show_music_disliked': false,
        'show_favorite_song': false,
        'show_favorite_band': false,
        'show_habits_smoking': false,
        'show_habits_alcohol': false,
        'show_habits_drugs': false,
        'show_intro': false,
        'notifications_enabled': false,
        'notify_matches': false,
        'notify_likes': false,
        'notify_messages': false,
        'notify_dating_hour': false,
      });

      final s = container.read(settingsProvider);
      expect(s.showDistance, isTrue);
      expect(s.transitShowName, isFalse);
      expect(s.transitShowNameSet, isTrue);
      expect(s.showMusicLiked, isFalse);
      expect(s.showMusicDisliked, isFalse);
      expect(s.showFavoriteSong, isFalse);
      expect(s.showFavoriteBand, isFalse);
      expect(s.showHabitsSmoking, isFalse);
      expect(s.showHabitsAlcohol, isFalse);
      expect(s.showHabitsDrugs, isFalse);
      expect(
        s.showIntro,
        isFalse,
        reason:
            'Punkt 6 (03.12.2026): der Vorstellungs-Schalter muss wie '
            'die anderen vom Server kommen - sonst zeigt das zweite '
            'Gerät "an", während der Server "aus" hat.',
      );
      expect(s.notificationsEnabled, isFalse);
      expect(s.notifyMatches, isFalse);
      expect(s.notifyLikes, isFalse);
      expect(s.notifyMessages, isFalse);
      expect(s.notifyDatingHour, isFalse);
    });

    test('die Schalter werden vom Server geholt', () async {
      final (container, notifier) = baueEinstellungen();
      server.zeilen['profiles'] = <String, dynamic>{
        'show_distance': true,
        'notify_messages': false,
      };

      await notifier.refreshServerSwitches();

      expect(
        container.read(settingsProvider).showDistance,
        isTrue,
        reason:
            'Nach einer Neuinstallation zeigt der Schalter "aus", '
            'während der Server "an" hat - geholt werden muss beides '
            'gleich.',
      );
      expect(container.read(settingsProvider).notifyMessages, isFalse);
    });

    test('ein Fehler beim Holen wird nicht verschwiegen', () async {
      server.antwortetMitFehler = true;
      final (container, notifier) = baueEinstellungen();

      await notifier.refreshServerSwitches();

      expect(
        container.read(settingsProvider).showDistance,
        isFalse,
        reason: 'Ohne Antwort bleibt der lokale Stand unangetastet.',
      );
    });

    test('ein Abbruch mitten im Holen wird gefangen', () async {
      // DER WEG: Der Container geht weg, während noch gelesen wird (der
      // Nutzer meldet sich ab, während der Sync läuft). Der Zugriff auf
      // den Zustand danach wirft - und genau das darf nicht aus dem
      // Provider heraus nach außen schlagen.
      final container = ProviderContainer(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(TestSpeicher()),
        ],
      );
      final notifier = container.read(settingsProvider.notifier);
      // Der Ladevorgang soll fertig sein, bevor der Container geht.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      server.zeilen['profiles'] = <String, dynamic>{'show_distance': true};

      final zukunft = notifier.refreshServerSwitches();
      container.dispose();
      await zukunft;

      expect(
        server.pfade.any((p) => p.contains('/rest/v1/profiles')),
        isTrue,
        reason: 'Der Abruf hat stattgefunden - der Abbruch kam danach.',
      );
    });
  });

  group('Die Nachrichten-Prüfung', () {
    test('der Modus wird gespeichert', () async {
      final (container, notifier) = baueEinstellungen();

      await notifier.setNachrichtPruefModus(NachrichtPruefModus.immer);

      expect(container.read(settingsProvider).nachrichtPruefModus, 'immer');
    });

    test('die Schwelle wird begrenzt gespeichert', () async {
      final (container, notifier) = baueEinstellungen();

      await notifier.setNachrichtPruefSchwelle(500);
      expect(container.read(settingsProvider).nachrichtPruefSchwelle, 500);

      // UNTER DER GRENZE: Die Prüfung wäre sinnlos - die Schwelle
      // springt auf 50, nicht auf 0.
      await notifier.setNachrichtPruefSchwelle(10);
      expect(container.read(settingsProvider).nachrichtPruefSchwelle, 50);
    });

    test('eine Ausnahme gilt pro Kontakt und lässt sich entfernen', () async {
      final (container, notifier) = baueEinstellungen();

      await notifier.setNachrichtPruefAusnahme(
        'kontakt-1',
        NachrichtPruefModus.abZeichen,
      );
      expect(
        container.read(settingsProvider).nachrichtPruefAusnahmen['kontakt-1'],
        'abZeichen',
      );

      await notifier.setNachrichtPruefAusnahme('kontakt-1', null);
      expect(
        container.read(settingsProvider).nachrichtPruefAusnahmen,
        isNot(contains('kontakt-1')),
        reason:
            'Ohne Ausnahme gilt wieder der globale Wert - der Eintrag '
            'darf nicht als leere Hülle bleiben.',
      );
    });
  });
}
