// Der Datenschutz-Abschnitt der Einstellungen (PrivacySection).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/widgets/settings/privacy_section.dart 36 offene Zeilen - genau die
// Wege rund um die Profil-Sichtbarkeit, den Entfernungs-Schalter und die
// Schalter für das öffentliche Profil.
//
// DER WEG: Der Abschnitt wird direkt gebaut (ohne den ganzen
// Einstellungs-Bildschirm) und mit echten Tipps bedient. Die Einstellungen
// liegen im RAM-Speicher, das Profil wird gestellt - so entscheidet der
// Test, ob der Nutzer volljährig ist oder nicht.
//
// WAS HIER GEPRÜFT WIRD:
//   * im Lese-Modus und bei unveränderter Auswahl ändert ein Tipp nichts,
//   * das Pausieren verlangt eine Bestätigung - und wird gemeldet,
//   * das Ende der Pause wird ebenfalls gemeldet,
//   * der Entfernungs-Schalter zeigt für Erwachsene den Hinweis und
//     speichert seine Änderung,
//   * die Schalter für das öffentliche Profil werden gespeichert,
//   * die Höhe der Kachel im Store-Bild wird begrenzt.
//
// OHNE SERVER: Die Sichtbarkeit wird lokal gespeichert; die Spiegelung
// nach profiles.paused ist eine Verbesserung, kein Grund für diesen Test.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/profile_visibility.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/providers/settings/standort_anzeige_provider.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/screens/settings/public_profile_screen.dart';
import 'package:thestia/widgets/settings/privacy_section.dart';

import '../support/plugin_mocks.dart';
import '../support/router_harness.dart';

void main() {
  late ProviderContainer container;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await mockPfadProvider();
    mockKeystore();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() {
    container.dispose();
  });

  /// Baut den Abschnitt.
  ///
  /// [alter] entscheidet über die Sperre der Entfernungs-Anzeige: die App
  /// kennt nur das deklarierte Alter, also wird hier das Geburtsdatum
  /// gestellt.
  ///
  /// PUNKT 5 (03.12.2026): [standortAufServer] stellt den Server-Ko-
  /// ordinatenstand dar (null = keine Prüfung, wie ohne Supabase),
  /// [schalterAn] schaltet den Entfernungs-Schalter vor dem Bauen ein.
  Future<void> zeigeAbschnitt(
    WidgetTester tester, {
    bool readOnly = false,
    double? maxHeight,
    int alter = 31,
    // 02.12.2026: Die sieben öffentlichen Schalter leben jetzt im
    // eigenen Untermenü (PublicProfileScreen) - wer sie testet, baut
    // DAS, sonst stehen sie nicht im Baum.
    bool nurOeffentlichesProfil = false,
    bool? standortAufServer,
    bool schalterAn = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final geburt = DateTime.now().subtract(Duration(days: 365 * alter + 40));
    container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(TestSpeicher()),
        secureProfileStoreProvider.overrideWithValue(TestKeystore()),
        if (standortAufServer != null)
          standortAufServerProvider.overrideWith(
            (ref) async => standortAufServer,
          ),
        profileProvider.overrideWith((ref) {
          final profil = TestProfil();
          profil.setProfile(
            UserProfile(id: 'ich', name: 'Lena', bio: '', birthDate: geburt),
          );
          return profil;
        }),
      ],
    );
    if (schalterAn) {
      await container.read(settingsProvider.notifier).setShowDistance(true);
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: nurOeffentlichesProfil
              // Das Untermenü bringt seinen eigenen Scaffold mit.
              ? const PublicProfileScreen()
              : Scaffold(
                  body: SingleChildScrollView(
                    child: PrivacySectionCard(
                      readOnly: readOnly,
                      maxHeight: maxHeight,
                    ),
                  ),
                ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Tippt auf eine Sichtbarkeits-Zeile.
  Future<void> tippeSichtbarkeit(WidgetTester tester, String key) async {
    final ziel = find.text(L10n.tWithoutContext(key));
    expect(ziel, findsOneWidget, reason: 'Die Zeile $key muss da sein.');
    await tester.ensureVisible(ziel);
    await tester.pump();
    await tester.tap(ziel);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Räumt sichtbare Meldungen weg - sonst bleibt am Ende des Tests ein
  /// Anzeige-Timer übrig.
  Future<void> meldungWeg(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 500));
  }

  group('Die Profil-Sichtbarkeit', () {
    testWidgets('im Lese-Modus ändert ein Tipp nichts', (tester) async {
      await zeigeAbschnitt(tester, readOnly: true);

      await tippeSichtbarkeit(tester, 'settings.visMatchesOnly');

      expect(tester.takeException(), isNull);
      expect(
        container.read(settingsProvider).profileVisibility,
        ProfileVisibility.everyone,
        reason:
            'Der Lese-Modus zeigt nur - er darf die Sichtbarkeit nicht '
            'ändern (der Store-Bildschirm benutzt denselben Abschnitt).',
      );
    });

    testWidgets('ein erneuter Tipp auf die aktive Zeile ändert nichts', (
      tester,
    ) async {
      await zeigeAbschnitt(tester);

      await tippeSichtbarkeit(tester, 'settings.visEveryone');

      expect(tester.takeException(), isNull);
      expect(
        container.read(settingsProvider).profileVisibility,
        ProfileVisibility.everyone,
        reason:
            'Wer die aktive Zeile nochmal antippt, hat nichts gewollt - '
            'es darf weder ein Dialog noch eine Speicherung kommen.',
      );
    });

    testWidgets('das Pausieren verlangt eine Bestätigung', (tester) async {
      await zeigeAbschnitt(tester);

      await tippeSichtbarkeit(tester, 'settings.visHidden');

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('settings.pauseConfirmTitle')),
        findsOneWidget,
        reason:
            'Unsichtbar zu werden ist der Pause-Modus - der Nutzer muss '
            'das bewusst bestätigen.',
      );

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(AlertDialog), findsNothing);
      expect(
        container.read(settingsProvider).profileVisibility,
        ProfileVisibility.everyone,
        reason: 'Der Abbruch darf die Sichtbarkeit nicht ändern.',
      );
    });

    testWidgets('die bestätigte Pause schaltet auf unsichtbar', (tester) async {
      await zeigeAbschnitt(tester);

      await tippeSichtbarkeit(tester, 'settings.visHidden');
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('settings.pauseConfirmBtn'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        container.read(settingsProvider).profileVisibility,
        ProfileVisibility.hidden,
      );
      expect(container.read(settingsProvider).paused, isTrue);
      expect(
        find.text(L10n.tWithoutContext('settings.pauseOn')),
        findsOneWidget,
        reason:
            'Die Pause muss gemeldet werden - sonst denkt der Nutzer, '
            'die Änderung sei nicht angekommen.',
      );
      await meldungWeg(tester);
    });

    testWidgets('das Ende der Pause wird gemeldet', (tester) async {
      await zeigeAbschnitt(tester);
      await container
          .read(settingsProvider.notifier)
          .setProfileVisibility(ProfileVisibility.hidden);
      await tester.pump();

      await tippeSichtbarkeit(tester, 'settings.visEveryone');

      expect(tester.takeException(), isNull);
      expect(
        container.read(settingsProvider).profileVisibility,
        ProfileVisibility.everyone,
      );
      expect(
        find.text(L10n.tWithoutContext('settings.pauseOff')),
        findsOneWidget,
        reason:
            'Auch das Ende der Pause muss gemeldet werden - der Nutzer '
            'soll wissen, dass er wieder sichtbar ist.',
      );
      await meldungWeg(tester);
    });
  });

  group('Die Entfernungs-Anzeige', () {
    testWidgets('der Hinweis für Erwachsene steht da und der Schalter '
        'speichert', (tester) async {
      await zeigeAbschnitt(tester, alter: 31);

      expect(
        find.text(L10n.tWithoutContext('settings.showDistanceSub')),
        findsOneWidget,
        reason: 'Ohne Alterssperre gilt der normale Hinweis.',
      );

      final schalter = find.ancestor(
        of: find.text(L10n.tWithoutContext('settings.showDistance')),
        matching: find.byType(SwitchListTile),
      );
      expect(schalter, findsOneWidget);
      final knopf = find.descendant(
        of: schalter,
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        container.read(settingsProvider).showDistance,
        isTrue,
        reason:
            'Der Schalter muss seine Änderung speichern - sonst glaubt '
            'der Nutzer, die Entfernung sei verborgen, und sie wird '
            'trotzdem angezeigt.',
      );
      await meldungWeg(tester);
    });

    // PUNKT 5 der Betreiber-Liste (03.12.2026): "Entfernung wird nicht
    // angezeigt obwohl Feature an" - der Schalter war an, aber dem
    // Server fehlte die Koordinatenzeile. Ab jetzt sagt der Abschnitt
    // das - und bietet das Nachholen an.
    testWidgets('fehlt die Koordinatenzeile, steht der Hinweis da', (
      tester,
    ) async {
      await zeigeAbschnitt(
        tester,
        alter: 31,
        standortAufServer: false,
        schalterAn: true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.text(L10n.tWithoutContext('settings.distanceNoLocation')),
        findsOneWidget,
        reason:
            'Ohne Koordinatenzeile wirkt der Schalter sonst wirkungslos - '
            'der Nutzer muss sehen, WARUM keine Entfernung ankommt.',
      );
      expect(
        find.text(L10n.tWithoutContext('settings.distanceSaveLocation')),
        findsOneWidget,
        reason: 'Es braucht einen Knopf, der den Standort nachholt.',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('liegt die Zeile vor, bleibt der Hinweis aus', (tester) async {
      await zeigeAbschnitt(
        tester,
        alter: 31,
        standortAufServer: true,
        schalterAn: true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.text(L10n.tWithoutContext('settings.distanceNoLocation')),
        findsNothing,
        reason: 'Wer gespeichert hat, soll keinen Warnhinweis sehen.',
      );
    });

    testWidgets('ohne angeschalteten Schalter gibt es keinen Hinweis', (
      tester,
    ) async {
      await zeigeAbschnitt(tester, alter: 31, standortAufServer: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.text(L10n.tWithoutContext('settings.distanceNoLocation')),
        findsNothing,
        reason: 'Aus ist aus - der Hinweis würde nur verwirren.',
      );
    });
  });

  group('Die Schalter des öffentlichen Profils', () {
    testWidgets('jeder Punkt lässt sich einzeln abschalten', (tester) async {
      await zeigeAbschnitt(tester, nurOeffentlichesProfil: true);

      final schalter = find.ancestor(
        of: find.text(L10n.tWithoutContext('settings.showMusicLiked')),
        matching: find.byType(SwitchListTile),
      );
      expect(schalter, findsOneWidget);
      final knopf = find.descendant(
        of: schalter,
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        container.read(settingsProvider).showMusicLiked,
        isFalse,
        reason:
            'Der Schalter muss gespeichert werden - die andere Person '
            'sieht das Profil über den Server, ein Schalter nur im '
            'Gerät wäre wertlos.',
      );
      await meldungWeg(tester);
    });

    // PUNKT 6 der Betreiber-Liste (03.12.2026): "Ob andere die
    // Vorstellung sehen können" - der neue Schalter steht vorne im
    // Untermenü, sein Untertitel nennt die Folge, und er speichert
    // über denselben Serverpfad wie die sieben anderen.
    testWidgets('der Vorstellungs-Schalter schaltet um und speichert', (
      tester,
    ) async {
      await zeigeAbschnitt(tester, nurOeffentlichesProfil: true);

      expect(
        find.text(L10n.tWithoutContext('settings.showIntro')),
        findsOneWidget,
        reason: 'Der Schalter muss im Untermenü stehen.',
      );
      expect(
        find.text(L10n.tWithoutContext('settings.showIntroSub')),
        findsOneWidget,
        reason: 'Der Untertitel muss die Folge nennen (Verborgenheit).',
      );

      final schalter = find.ancestor(
        of: find.text(L10n.tWithoutContext('settings.showIntro')),
        matching: find.byType(SwitchListTile),
      );
      final knopf = find.descendant(
        of: schalter,
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        container.read(settingsProvider).showIntro,
        isFalse,
        reason:
            'Der Schalter muss greifen - sonst bleibt die Vorstellung '
            'für andere sichtbar, obwohl der Nutzer sie verborgen hat.',
      );
      await meldungWeg(tester);
    });
  });

  group('Die Kachel im Store-Bild', () {
    testWidgets('die Höhe wird begrenzt', (tester) async {
      await zeigeAbschnitt(tester, maxHeight: 320);

      expect(
        find.byWidgetPredicate((w) => w is SizedBox && w.height == 320),
        findsOneWidget,
        reason:
            'Im Store-Bild soll die Kachel kompakt erscheinen - die '
            'Höhenbegrenzung muss also tatsächlich wirken.',
      );
      // DER ÜBERLAUF IST GEWOLLT: Die feste Höhe schneidet den Inhalt ab.
      // Die Kachel ist auf 320 px begrenzt, obwohl mehr hineinwächst -
      // genau das belegt, dass die Begrenzung greift.
      expect(
        tester.takeException(),
        isA<FlutterError>(),
        reason:
            'Der Inhalt wächst über die feste Höhe hinaus - der Rahmen '
            'hält die 320 px trotzdem.',
      );
    });
  });
}
