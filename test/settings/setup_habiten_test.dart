// Die zweite Hälfte der Ersteinrichtung: Gewohnheiten, Geburtstags-Stil,
// Profilbild und die Formular-Zweige.
//
// ANLASS (24.11.2026): Die Coverage-Messung zeigte für
// lib/screens/onboarding/parts/einrichtungspeichern.dart 66 offene Zeilen
// und für lib/screens/onboarding/parts/einrichtungsaufbau.dart 73 offene
// Zeilen - der Weg vom Formular zum Server war ungetestet.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Gewohnheiten (Rauchen, Alkohol, Drogen) und der Dealbreaker
//     landen beim Server - nicht nur lokal (sonst wären sie nach der
//     Ersteinrichtung wieder weg),
//   * der Geburtstags-Stil landet beim Server,
//   * das Profilbild: ohne Bild-Picker bekommt der Nutzer eine Meldung
//     (sonst passiert gar nichts und der Nutzer wundert sich),
//   * das Land und das Bundesland werden mitgespeichert,
//   * die Altersregeln greifen bei Minderjährigen (Altersspanne und
//     Suchradius werden geklemmt, "Ganz Deutschland" ist gesperrt).
//
// DER SERVER: Der Client zeigt auf den Ersatz-Server aus
// test/support/fake_supabase_server.dart.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/gender.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/providers/settings/user_preferences_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/onboarding/settings_privacy_once_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/utils/common/constants.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Speicher im RAM.
class _FakeLocalStorage implements LocalStorage {
  final Map<String, String> _daten = {};

  @override
  Future<void> saveString(String key, String value) async =>
      _daten[key] = value;

  @override
  Future<String?> getString(String key) async => _daten[key];

  @override
  Future<void> saveBool(String key, bool value) async =>
      _daten[key] = value.toString();

  @override
  Future<bool?> getBool(String key) async =>
      _daten[key] == null ? null : _daten[key] == 'true';

  @override
  Future<void> remove(String key) async => _daten.remove(key);

  @override
  Future<void> saveInt(String key, int value) async =>
      _daten[key] = value.toString();

  @override
  Future<int?> getInt(String key) async =>
      _daten[key] == null ? null : int.tryParse(_daten[key]!);
}

/// Der Keystore ohne Plugin.
class _FakeSecureProfileStore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

void main() {
  late FakeSupabaseServer server;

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
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );

    // HIVE: die verschlüsselten Schlüssel (Signal-Protokoll) liegen in
    // Hive-Boxen - ohne initialisierten Hive schlägt der Aufbau fehl.
    final tempDir = await Directory.systemTemp.createTemp('thesia_habiten');
    Hive.init(tempDir.path);

    // ANGEMELDET: Ohne Sitzung gibt der Server-Dienst nichts frei
    // ("Nicht eingeloggt") - es würde nichts gespeichert.
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  tearDownAll(() async {
    await Hive.close();
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    mockKeystore();
    // DIE AUFNAHME: die Vorstellung kann mit Stimme aufgenommen werden -
    // ohne den Ersatz wartet der Aufruf endlos.
    mockAufnahme();
    server.schreibvorgaenge.clear();
    server.zeilen.clear();
  });

  /// Baut die Ersteinrichtung und liefert den Container der Provider.
  ///
  /// [geburtsdatum] decides, ob die Altersregeln greifen (ein
  /// Minderjähriger bekommt eine engere Altersspanne und einen kleineren
  /// Suchradius).
  ///
  /// [breite] ist die Breite des Bildschirms. Manche Zeilen brauchen mehr
  /// Platz (das Feld "Bundesland" misst das längste Bundesland).
  Future<ProviderContainer> zeigeEinrichtung(
    WidgetTester tester, {
    DateTime? geburtsdatum,
    double breite = 390,
  }) async {
    await tester.binding.setSurfaceSize(Size(breite, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/einrichtung',
      routes: [
        GoRoute(
          path: '/einrichtung',
          builder: (context, state) => const SettingsPrivacyOnceScreen(),
        ),
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Startseite'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    final storage = _FakeLocalStorage();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(storage),
          secureProfileStoreProvider.overrideWithValue(
            _FakeSecureProfileStore(),
          ),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(
              ref.watch(localStorageProvider),
              ref.watch(secureProfileStoreProvider),
            );
            notifier.setProfile(
              UserProfile(
                id: 'ich',
                name: 'Lena',
                bio: '',
                birthDate: geburtsdatum,
              ),
            );
            return notifier;
          }),
        ],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    return ProviderScope.containerOf(
      tester.element(find.byType(SettingsPrivacyOnceScreen)),
    );
  }

  /// Das Auswahlfeld (Dropdown) mit dem angegebenen Label.
  Finder dropdownMitLabel(String label) => find.byWidgetPredicate(
    (w) =>
        w is DropdownButtonFormField<String> && w.decoration.labelText == label,
  );

  /// Wählt im Dropdown den gewünschten Wert.
  Future<void> waehleImDropdown<T>(
    WidgetTester tester,
    Finder feld,
    String wert,
  ) async {
    await tester.ensureVisible(feld);
    await tester.pump();
    await tester.tap(feld);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final eintrag = find.widgetWithText(DropdownMenuItem<T>, wert);
    expect(eintrag, findsWidgets, reason: 'Der Wert $wert fehlt im Menue.');
    await tester.tap(eintrag.last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Lässt die Entprell-Timer (1,5 s) der Präferenz-Synchronisation
  /// ablaufen - sonst steht am Testende ein offener Timer.
  Future<void> lassTimerLaufen(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump();
  }

  // KURZ-SETUP (11.12.2026): Gewohnheiten, Dealbreaker,
  // Geburtstags-Stil, Profilbild, Land, Interessen und Vorstellung
  // werden in der Einrichtung nicht mehr abgefragt - sie leben im
  // Profil-Edit. Die Server-Schreibwege sind dort geprüft
  // (profil_rest_speichern_test: "Bundesland, Vorstellung und Musik
  // gehen an den Server", profil_rest_uploads_test: Bild-Uploads).

  group('Die Altersregeln in der Ersteinrichtung', () {
    testWidgets('bei Minderjaehrigen werden Spanne und Radius geklemmt', (
      tester,
    ) async {
      // EIN MINDERJÄHRIGER: 16 Jahre alt.
      final container = await zeigeEinrichtung(
        tester,
        geburtsdatum: DateTime(DateTime.now().year - 16, 5, 4),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // DIE ALTERSSPANNE: 18-65 passt nicht zu einem 16-Jährigen - der
      // Server liefert für Minderjährige nur 16 und 17. Der gespeicherte
      // Stand wird deshalb auf den erlaubten Bereich geklemmt.
      final settings = container.read(settingsProvider);
      expect(settings.ageRangeMin, 17);
      expect(settings.ageRangeMax, 17);

      // DER SUCHRADIUS: höchstens 25 km.
      expect(
        container.read(userPreferencesProvider).maxDistanceKm,
        25,
        reason:
            'Ein Minderjaehriger darf nicht weiter als 25 km suchen - der '
            'Server wuerde den Filter ohnehin kippen.',
      );

      // DER HINWEIS: der Nutzer soll wissen, warum der Radius so klein ist.
      expect(
        find.text(L10n.tWithoutContext('setupp.radiusMinorHint')),
        findsOneWidget,
      );

      await lassTimerLaufen(tester);
    });

    testWidgets('bei Minderjaehrigen ist "Ganz Deutschland" gesperrt', (
      tester,
    ) async {
      await zeigeEinrichtung(
        tester,
        geburtsdatum: DateTime(DateTime.now().year - 16, 5, 4),
      );

      // DAS MENÜ: der Modus "Ganz Deutschland" ist ausgegraut.
      final auswahl = find.byType(DropdownButtonFormField<DistanceFilterMode>);
      await tester.ensureVisible(auswahl.first);
      await tester.pump();
      await tester.tap(auswahl.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final eintrag = find.widgetWithText(
        DropdownMenuItem<DistanceFilterMode>,
        DistanceFilterMode.germany.label,
      );
      expect(eintrag, findsWidgets, reason: 'Der Modus fehlt im Menue.');
      final element = tester.widget<DropdownMenuItem<DistanceFilterMode>>(
        eintrag.last,
      );
      expect(
        element.enabled,
        isFalse,
        reason:
            'Ein Minderjaehriger darf nicht "Ganz Deutschland" waehlen - der '
            'Server wuerde den Filter ohnehin auf 25 km setzen.',
      );

      await lassTimerLaufen(tester);
    });

    testWidgets('der Modus "Ganz Deutschland" wird zurueckgesetzt', (
      tester,
    ) async {
      final container = await zeigeEinrichtung(
        tester,
        geburtsdatum: DateTime(DateTime.now().year - 16, 5, 4),
      );

      // DER VORGESTELLTE STAND: ein gepatchter Client hat "Ganz
      // Deutschland" gesetzt - der Bildschirm muss das zurücknehmen.
      await container
          .read(userPreferencesProvider.notifier)
          .setDistanceFilterMode(DistanceFilterMode.germany);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        container.read(userPreferencesProvider).distanceFilterMode,
        DistanceFilterMode.distanceKm,
        reason:
            'Der Modus "Ganz Deutschland" muss bei Minderjaehrigen auf die '
            'Entfernung zurueckfallen.',
      );

      await lassTimerLaufen(tester);
    });
  });

  group('Die weiteren Schritte der Ersteinrichtung', () {
    // KURZ-SETUP (11.12.2026): Vorstellungstext und Musik-Geschmack
    // werden im Profil-Edit gepflegt und beim Speichern mitgeschrieben
    // (profil_rest_speichern_test).

    testWidgets('die Beziehungsform wird gespeichert', (tester) async {
      final container = await zeigeEinrichtung(tester);

      await waehleImDropdown<RelationshipType>(
        tester,
        find.byType(DropdownButtonFormField<RelationshipType>).first,
        L10n.tWithoutContext('profile.edit.rel.dating'),
      );

      expect(
        container.read(userPreferencesProvider).relationshipType,
        RelationshipType.dating,
        reason: 'Die Beziehungsform gehoert zum Profil des Nutzers.',
      );

      await lassTimerLaufen(tester);
    });

    testWidgets('das Filter "Bundesland" fragt das Bundesland ab', (
      tester,
    ) async {
      // DER BREITER BILDSCHIRM: das Feld "Bundesland" misst das längste
      // Bundesland ("Nordrhein-Westfalen") - auf einem schmalen Gerät
      // läuft der Text dabei aus dem Rahmen. Für diesen Weg zählt nur,
      // dass die Auswahl da ist und der Wert ankommt.
      await zeigeEinrichtung(tester, breite: 520);

      // DER MODUS: "Bundesland" statt "Entfernung".
      await waehleImDropdown<DistanceFilterMode>(
        tester,
        find.byType(DropdownButtonFormField<DistanceFilterMode>).first,
        DistanceFilterMode.state.label,
      );

      // JETZT gibt es die Bundesland-Auswahl (statt des Schiebers).
      final auswahl = dropdownMitLabel(
        L10n.tWithoutContext('setupp.stateLabel'),
      );
      expect(auswahl, findsOneWidget);

      await waehleImDropdown<String>(tester, auswahl, kGermanStates[2]);

      expect(
        tester.widget<DropdownButtonFormField<String>>(auswahl).initialValue,
        kGermanStates[2],
      );

      await lassTimerLaufen(tester);
    });

    testWidgets('das Bundesland-Feld laeuft auf einem schmalen Bildschirm '
        'nicht aus dem Rahmen', (tester) async {
      // DER SCHMALE BILDSCHIRM: 390 Pixel (der Normalfall).
      //
      // BEFUND (24.11.2026): Ohne "isExpanded" lief das Feld um 41 Pixel
      // aus dem Rahmen (der Text des längsten Bundeslands). Die beiden
      // anderen Dropdowns derselben Seite hatten es - dieses nicht.
      await zeigeEinrichtung(tester);

      await waehleImDropdown<DistanceFilterMode>(
        tester,
        find.byType(DropdownButtonFormField<DistanceFilterMode>).first,
        DistanceFilterMode.state.label,
      );

      // JETZT gibt es die Bundesland-Auswahl.
      final auswahl = dropdownMitLabel(
        L10n.tWithoutContext('setupp.stateLabel'),
      );
      expect(auswahl, findsOneWidget);

      expect(
        tester.takeException(),
        isNull,
        reason:
            'Das Feld muss auf einem normalen Bildschirm passen - sonst '
            'sieht der Nutzer einen abgeschnittenen Text.',
      );

      await lassTimerLaufen(tester);
    });

    testWidgets('der Modus "Ganz Deutschland" erklaert sich', (tester) async {
      await zeigeEinrichtung(tester);

      await waehleImDropdown<DistanceFilterMode>(
        tester,
        find.byType(DropdownButtonFormField<DistanceFilterMode>).first,
        DistanceFilterMode.germany.label,
      );

      // DER HINWEIS: der Nutzer soll wissen, was dieser Modus bedeutet.
      expect(
        find.text(L10n.tWithoutContext('setupp.germanyNote')),
        findsOneWidget,
      );

      await lassTimerLaufen(tester);
    });
  });
}
