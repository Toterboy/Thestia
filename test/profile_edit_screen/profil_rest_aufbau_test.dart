// Die offenen Wege im Aufbau des Profil-Editors.
//
// ANLASS: Die Coverage-Messung zeigte für
// lib/screens/profile/parts/profileditaufbau.dart offene Zeilen - die
// Altersregeln für den Suchradius, die Filter-Auswahl, der
// Geburtstagsstil und die Karten am Formularende.
//
// DER WEG: Der Editor wird mit passenden Profilen aufgebaut (mündig
// oder minderjährig - davon hängen die Altersregeln ab) und mit
// gespeicherten Voreinstellungen, die der Regel widersprechen. Der
// Server ist der Fake-Server; die Bildschirme selbst werden über
// ihre sichtbaren Bedienelemente gesteuert.
//
// WAS HIER GEPRÜFT WIRD:
//   * "Ganz Deutschland" wird für Minderjährige auf "Entfernung"
//     zurückgedreht (inklusive Radius-Grenze),
//   * der Filter "Bundesland" zeigt ein Bundesland-Dropdown und
//     übernimmt die Auswahl,
//   * der Filter "Ganz Deutschland" zeigt den passenden Hinweis,
//   * der Radius-Regler wirkt (der Wert ändert sich),
//   * die Vorstellung meldet ihre Änderungen an den Bildschirm,
//   * der Dealbreaker-Schalter und die Gewohnheiten antworten,
//   * der Geburtstagsstil lässt sich wechseln,
//   * der Persönlichkeitstyp und der abgeschlossene Test stehen da,
//   * der Test-Knopf führt zum Persönlichkeitstest.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
// Das Plattform-Interface wird von permission_handler exportiert, aber
// nicht weitergereicht - der Test setzt die Attrappe darüber.
// ignore: depend_on_referenced_packages
import 'package:permission_handler_platform_interface/permission_handler_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/habitude_level.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/user_preferences_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/profile/profile_edit_screen.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/services/profile/location_check_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/widgets/settings/habitude_selector.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'hilfen.dart';

void main() {
  /// Der Router des laufenden Tests (um die Navigation zu prüfen).
  late GoRouter router;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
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
        detectSessionInUri: false,
      ),
    );
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    server.antwortetMitFehler = false;
    server.rpcAntworten.clear();
    server.zeilen.clear();
    server.schreibvorgaenge.clear();
    PermissionHandlerPlatform.instance = ProfileEditScreenBerechtigungen();
  });

  /// Baut den Editor.
  ///
  /// [praeferenzJson] setzt die gespeicherten Filter-Einstellungen
  /// (z. B. "Ganz Deutschland" bei einem Minderjährigen),
  /// [einstellungenJson] die App-Einstellungen (z. B. der
  /// abgeschlossene Persönlichkeitstest).
  Future<ProviderContainer> zeigeEditor(
    WidgetTester tester, {
    required UserProfile profil,
    Map<String, dynamic>? praeferenzJson,
    Map<String, dynamic>? einstellungenJson,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    const recordChannel = MethodChannel('com.llfbandit.record/messages');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      recordChannel,
      (call) async => null,
    );
    final storage = FakeLocalStorage();
    if (einstellungenJson != null) {
      await storage.saveString('app_settings', jsonEncode(einstellungenJson));
    }
    final secure = FakeSecureProfileStore();
    // DIE FILTER-EINSTELLUNGEN liegen im sicheren Speicher (nicht im
    // Klartext-Speicher) - dort liest sie der Präferenz-Notifier.
    final sicherePrefs = FakeSecurePrefs();
    if (praeferenzJson != null) {
      await sicherePrefs.saveString(
        'user_preferences',
        jsonEncode(praeferenzJson),
      );
    }
    final container = ProviderContainer(
      overrides: [
        localStorageProvider.overrideWithValue(storage),
        secureProfileStoreProvider.overrideWithValue(secure),
        securePrefsProvider.overrideWithValue(sicherePrefs),
        sharedPrefsProvider.overrideWithValue(prefs),
        locationCheckServiceProvider.overrideWith(
          (ref) => FakeStandortPruefung(SupabaseService.client),
        ),
        profileProvider.overrideWith((ref) {
          final notifier = ProfileNotifier(storage, secure);
          notifier.setProfile(profil);
          return notifier;
        }),
      ],
    );
    addTearDown(container.dispose);

    router = profileEditScreenRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await pumpFrames(tester);
    return container;
  }

  /// Ein Profil mit dem angegebenen Alter.
  UserProfile profilMitAlter(
    int alter, {
    String? personalityResult,
    String? state,
  }) => UserProfile(
    id: 'ich',
    name: 'Lena',
    bio: 'Hallo aus Hamburg',
    state: state,
    birthDate: DateTime.now().subtract(Duration(days: (alter + 1) * 365)),
    personalityResult: personalityResult,
  );

  /// Wählt im Dropdown mit der Beschriftung [beschriftung] den Wert
  /// [wert] (die Beschriftung des Eintrags).
  ///
  /// Es gilt das LETZTE passende Feld: beim Filter "Bundesland"
  /// existieren zwei Dropdowns mit derselben Beschriftung (das
  /// Bundesland des Profils und das des Filters).
  ///
  /// TIPP: Die Dropdowns tragen verschiedene Werte-Typen (Land,
  /// Bundesland, Filter-Modus) - gesucht wird deshalb ohne Typ-
  /// feste. Ein `is DropdownButtonFormField` passt auf alle.
  Future<void> waehleImDropdown(
    WidgetTester tester,
    String beschriftung,
    String wert,
  ) async {
    final feld = find
        .byWidgetPredicate(
          (w) =>
              w is DropdownButtonFormField &&
              w.decoration.labelText == beschriftung,
        )
        .last;
    await tester.ensureVisible(feld);
    await tester.pump();
    await tester.tap(feld);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // DIE MENÜ-EINTRÄGE haben je Dropdown einen anderen Werte-Typ -
    // gesucht wird deshalb über den Typ-Test (der alle Varianten
    // trifft) und nicht über `find.byType`.
    final eintrag = find.descendant(
      of: find.byWidgetPredicate((w) => w is DropdownMenuItem),
      matching: find.text(wert),
    );
    expect(eintrag, findsWidgets, reason: 'Der Wert $wert fehlt im Menü.');
    await tester.tap(eintrag.last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Tippt den Chip einer Gewohnheit (z. B. "Gelegentlich" beim
  /// Alkohol).
  Future<void> tippeGewohnheit(
    WidgetTester tester,
    HabitudeTopic thema,
    HabitudeLevel stufe,
  ) async {
    final wahl = find.byWidgetPredicate(
      (w) => w is HabitudeSelector && w.topic == thema,
    );
    expect(wahl, findsOneWidget, reason: 'Die Auswahl fehlt.');
    final chip = find.descendant(
      of: wahl,
      matching: find.widgetWithText(ChoiceChip, stufe.label),
    );
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  group('Die Altersregeln für den Suchradius', () {
    testWidgets('Ganz Deutschland wird für Minderjährige korrigiert', (
      tester,
    ) async {
      // Minderjährig - und VORHANDEN ist "Ganz Deutschland" mit
      // 200 km. Beides verstößt gegen die Regel. Die Werte werden
      // über den Notifier gesetzt (der Speicher wird beim Aufbau
      // vom Bildschirm überschrieben - siehe _persist).
      final container = await zeigeEditor(tester, profil: profilMitAlter(16));
      await container
          .read(userPreferencesProvider.notifier)
          .setDistanceFilterMode(DistanceFilterMode.germany);
      await container
          .read(userPreferencesProvider.notifier)
          .setMaxDistanceKm(200);

      // DIE VORBEDINGUNG: die Werte müssen WIRKLICH da sein - sonst
      // wäre der Test ohne Aussage (er würde still bestehen, obwohl
      // die Korrektur nie lief).
      expect(
        container.read(userPreferencesProvider).distanceFilterMode,
        DistanceFilterMode.germany,
        reason:
            'Vorbedingung: die Einstellung "Ganz Deutschland" '
            'muss gesetzt sein.',
      );

      // Ein Tipp ins Namensfeld lässt den Bildschirm ein weiteres Mal
      // aufbauen (die Änderung wird als "dirty" gemeldet) - und dabei
      // greift die Korrektur.
      await tester.enterText(
        find
            .byWidgetPredicate(
              (w) => w is TextField && w.decoration?.labelText != null,
            )
            .first,
        'Lena Neu',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final praeferenzen = container.read(userPreferencesProvider);
      expect(
        praeferenzen.distanceFilterMode,
        DistanceFilterMode.distanceKm,
        reason:
            'Für Minderjährige ist "Ganz Deutschland" gesperrt - '
            'die gespeicherte Einstellung wird korrigiert.',
      );
      expect(
        praeferenzen.maxDistanceKm,
        lessThanOrEqualTo(25),
        reason:
            'Der Suchradius ist für Minderjährige auf 25 km '
            'begrenzt.',
      );
      await aufraeumen(tester);
    });
  });

  group('Die Filter-Auswahl', () {
    testWidgets('der Filter Bundesland zeigt ein Dropdown', (tester) async {
      // MIT Bundesland - damit das Filter-Dropdown beim Aufbau einen
      // Anfangswert bekommt (und nicht nur die leere Auswahl).
      final container = await zeigeEditor(
        tester,
        profil: profilMitAlter(30, state: 'Bayern'),
      );

      await waehleImDropdown(
        tester,
        L10n.tWithoutContext('profile.edit.radiusMode'),
        L10n.tWithoutContext('profile.edit.state'),
      );

      // Das neue Dropdown bietet die Bundesländer an - belegt ist es
      // mit dem Bundesland des Profils.
      expect(
        find.text('Bayern'),
        findsWidgets,
        reason:
            'Das Filter-Dropdown startet mit dem Bundesland des '
            'Profils.',
      );
      await waehleImDropdown(
        tester,
        L10n.tWithoutContext('profile.edit.state'),
        'Hamburg',
      );

      expect(
        find.text('Hamburg'),
        findsOneWidget,
        reason:
            'Die Auswahl im Filter-Dropdown muss übernommen '
            'werden - der Radiusfilter läuft über genau diesen Wert.',
      );
      expect(
        container.read(profileEditDirtyProvider),
        isTrue,
        reason: 'Die Filter-Änderung zählt als Änderung am Profil.',
      );
      await aufraeumen(tester);
    });

    testWidgets('Ganz Deutschland zeigt den Hinweis', (tester) async {
      await zeigeEditor(tester, profil: profilMitAlter(30));

      await waehleImDropdown(
        tester,
        L10n.tWithoutContext('profile.edit.radiusMode'),
        L10n.tWithoutContext('profile.edit.modeGermany'),
      );

      expect(
        find.text(L10n.tWithoutContext('profile.edit.noGeoLimit')),
        findsOneWidget,
        reason:
            'Bei "Ganz Deutschland" sagt der Bildschirm, dass '
            'keine geografische Grenze gilt - sonst sucht man einen '
            'Regler, den es nicht gibt.',
      );
      await aufraeumen(tester);
    });

    testWidgets('der Radius-Regler wirkt', (tester) async {
      final container = await zeigeEditor(
        tester,
        profil: profilMitAlter(30),
        praeferenzJson: <String, dynamic>{
          'genderPreferences': <String>['male', 'female'],
          'distanceFilterMode': 'distanceKm',
          'maxDistanceKm': 50,
        },
      );
      await pumpFrames(tester);

      // Der ERSTE Regler ist der Suchradius (danach folgen die beiden
      // der Altersspanne).
      final regler = find.byType(Slider).first;
      expect(regler, findsOneWidget, reason: 'Der Regler ist da.');
      await tester.ensureVisible(regler);
      await tester.pump();
      await tester.drag(regler, const Offset(120, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        container.read(userPreferencesProvider).maxDistanceKm,
        greaterThan(50),
        reason:
            'Der Regler muss den Suchradius wirklich ändern - '
            'sonst sucht der Nutzer mit einem Radius, den er nicht '
            'gewählt hat.',
      );
      await aufraeumen(tester);
    });
  });

  group('Die Karten am Formular', () {
    testWidgets('die Vorstellung meldet ihre Änderungen', (tester) async {
      final container = await zeigeEditor(tester, profil: profilMitAlter(30));

      final feld = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText != null,
      );
      await tester.ensureVisible(feld.first);
      await tester.pump();
      await tester.enterText(feld.first, 'Ich wandere gern.');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        container.read(profileEditDirtyProvider),
        isTrue,
        reason:
            'Der Bildschirm muss wissen, dass sich die '
            'Vorstellung geändert hat - sonst speichert er sie '
            'nicht mit.',
      );
      await aufraeumen(tester);
    });

    testWidgets('der Dealbreaker-Schalter schaltet', (tester) async {
      await zeigeEditor(tester, profil: profilMitAlter(30));

      final schalter = find.byType(SwitchListTile);
      expect(schalter, findsOneWidget);
      await tester.ensureVisible(schalter);
      await tester.pump();
      await tester.tap(schalter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        tester.widget<SwitchListTile>(schalter).value,
        isTrue,
        reason:
            'Der Schalter muss umschalten - er entscheidet, ob '
            'höherer Konsum hart aussortiert wird.',
      );
      await aufraeumen(tester);
    });

    testWidgets('Alkohol und Drogen antworten', (tester) async {
      final container = await zeigeEditor(tester, profil: profilMitAlter(30));

      await tippeGewohnheit(
        tester,
        HabitudeTopic.alcohol,
        HabitudeLevel.occasionally,
      );
      await tippeGewohnheit(tester, HabitudeTopic.drugs, HabitudeLevel.never);

      expect(
        container.read(profileEditDirtyProvider),
        isTrue,
        reason:
            'Die Gewohnheiten sind Teil des Profils - ihre '
            'Änderung zählt.',
      );
      await aufraeumen(tester);
    });

    testWidgets('der Geburtstagsstil lässt sich wechseln', (tester) async {
      final container = await zeigeEditor(tester, profil: profilMitAlter(30));

      final stil = find.text(L10n.tWithoutContext('birthday.style.midnight'));
      expect(stil, findsWidgets, reason: 'Die Stile werden angeboten.');
      await tester.ensureVisible(stil.last);
      await tester.pump();
      await tester.tap(stil.last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        container.read(profileEditDirtyProvider),
        isTrue,
        reason:
            'Die Auswahl des Stils zählt als Änderung - sonst '
            'wäre sie nach dem Speichern weg.',
      );
      await aufraeumen(tester);
    });

    testWidgets('der Persönlichkeitstyp steht im Formular', (tester) async {
      await zeigeEditor(
        tester,
        profil: profilMitAlter(30, personalityResult: 'INFP-Typ'),
      );

      expect(
        find.textContaining('INFP-Typ'),
        findsOneWidget,
        reason:
            'Das Ergebnis des Tests gehört ins Profil - hier '
            'sieht man, was andere sehen.',
      );
      await aufraeumen(tester);
    });

    testWidgets('ein abgeschlossener Test zeigt "wiederholen"', (tester) async {
      await zeigeEditor(
        tester,
        profil: profilMitAlter(30),
        einstellungenJson: <String, dynamic>{'personalityTestCompleted': true},
      );

      expect(
        find.text(L10n.tWithoutContext('profile.edit.personalityDone')),
        findsOneWidget,
        reason: 'Nach dem Test steht da, dass er erledigt ist.',
      );
      expect(
        find.text(L10n.tWithoutContext('profile.edit.personalityRetake')),
        findsOneWidget,
        reason:
            'Der Knopf bietet das Wiederholen an - nicht das '
            'erste Mal.',
      );
      await aufraeumen(tester);
    });

    testWidgets('der Test-Knopf führt zum Persönlichkeitstest', (tester) async {
      await zeigeEditor(tester, profil: profilMitAlter(30));

      final knopf = find.text(
        L10n.tWithoutContext('profile.edit.personalityStart'),
      );
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        router.state.uri.path,
        AppRoutes.personalityTest,
        reason:
            'Der Knopf muss den Test auch öffnen - sonst kommt '
            'niemand zu seinem Ergebnis.',
      );
    });
  });
}
