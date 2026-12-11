// Die Ersteinrichtung: die Wege beim Blättern (Verwerfen, Zurück).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für die Teile der
// Ersteinrichtung offene Zeilen - `_clearIntro` (die leere Vorstellung
// wird verworfen), die Nachfrage beim Abbruch, das SPEICHERN beim
// Zurück-Blättern (Musik, Geburtstag, Gewohnheiten) und die beiden
// Regler der Filter-Seite.
//
// DER GRUND: Beim Zurück-Blättern werden die Angaben des Schritts
// gespeichert - sonst wäre alles verloren, was der Nutzer auf der
// Seite getippt hat (er blättert gern erst vor und zurück). Und eine
// halbfertige Vorstellung (Text ohne Ton) darf nicht im Profil
// bleiben, wenn der Schritt übersprungen wird.
//
// WAS HIER GEPRÜFT WIRD:
//   * eine nur aus Leerraum bestehende Vorstellung wird verworfen
//     (und dem Server mitgeteilt),
//   * der Abbruch lässt sich abbrechen ("Weitermachen") und führt
//     sonst zur Startseite,
//   * beim Zurück werden die Angaben der Schritte Musik, Geburtstag
//     und Gewohnheiten gespeichert,
//   * der Entfernungs-Regler und die Altersspanne werden übernommen.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/onboarding/settings_privacy_once_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Speicher im RAM.
class _FakeLocalStorage implements LocalStorage {
  final Map<String, String> _daten = <String, String>{};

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
    // DIE AUFGABE-PLUGINS: Die Vorstellung-Seite baut einen Recorder
    // (Aufnahme) und die Profil-Speicherung fragt die Zeitzone - ohne
    // Ersatz meldet das Test-Framework fehlende Plugins als Fehler.
    mockAufnahme();
    mockZeitzone();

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

    // HIVE: die verschlüsselten Schlüssel liegen in Hive-Boxen - ohne
    // initialisierten Hive schlägt der Aufbau fehl.
    final tempDir = await Directory.systemTemp.createTemp('thesia_rest_setup');
    Hive.init(tempDir.path);

    // ANGEMELDET: Ohne Sitzung gibt der Server-Dienst nichts frei.
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  tearDownAll(() async {
    await Hive.close();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    mockKeystore();
    server.schreibvorgaenge.clear();
  });

  /// Baut die Ersteinrichtung.
  Future<ProviderContainer> zeigeEinrichtung(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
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

    final container = ProviderContainer(
      overrides: [
        localStorageProvider.overrideWithValue(_FakeLocalStorage()),
        secureProfileStoreProvider.overrideWithValue(_FakeSecureProfileStore()),
        profileProvider.overrideWith((ref) {
          final notifier = ProfileNotifier(
            ref.watch(localStorageProvider),
            ref.watch(secureProfileStoreProvider),
          );
          notifier.setProfile(
            const UserProfile(id: 'ich', name: 'Lena', bio: ''),
          );
          return notifier;
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return container;
  }

  /// Blättert einen Schritt weiter.
  Future<void> weiter(WidgetTester tester) async {
    await tester.tap(find.text(L10n.tWithoutContext('onb.next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
  }

  /// Blättert über die Filterseite zur Profilseite und füllt sie aus
  /// (ohne Bio und Interessen lässt der Pflicht-Schritt nicht weiter).
  Future<void> profilAusfuellen(WidgetTester tester) async {
    await weiter(tester);
    await tester.enterText(
      find.byType(TextFormField).first,
      'Ich mag lange Spaziergänge.',
    );
    await tester.pump();
    final chip = find.widgetWithText(FilterChip, 'Sport');
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await tester.pump();
  }

  /// Blättert bis zum Schritt [nummer] (1-basiert wie die Anzeige).
  Future<void> bisSchritt(WidgetTester tester, int nummer) async {
    await profilAusfuellen(tester);
    // Schritt 2 ist die Profilseite - ab hier einfach weiter.
    for (var i = 2; i < nummer; i++) {
      await weiter(tester);
    }
  }

  /// Die Profil-Schreibvorgänge des Servers.
  List<Map<String, dynamic>> profilSchreibvorgaenge() =>
      server.schreibvorgaenge.where((s) => s['tabelle'] == 'profiles').toList();

  group('Die Vorstellung', () {
    testWidgets('eine leere Vorstellung wird verworfen', (tester) async {
      await zeigeEinrichtung(tester);
      await bisSchritt(tester, 3);

      // NUR LEERRAUM: Der Schritt ist damit nichts wert - er darf
      // nicht als halbfertige Vorstellung im Profil bleiben.
      await tester.enterText(find.byType(TextField).first, '   ');
      await tester.pump();
      await weiter(tester);

      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump(const Duration(milliseconds: 300));

      final schreibvorgaenge = profilSchreibvorgaenge();
      expect(
        schreibvorgaenge.any((s) => s['intro_text'] == ''),
        isTrue,
        reason:
            'Der leere Text wird dem Server mitgeteilt - sonst bliebe '
            'eine alte Vorstellung stehen.',
      );
    });
  });

  group('Der Abbruch', () {
    testWidgets('"Weitermachen" lässt einen auf der Einrichtung', (
      tester,
    ) async {
      await zeigeEinrichtung(tester);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('setup.abortTitle')),
        findsOneWidget,
      );
      await tester.tap(find.text(L10n.tWithoutContext('setup.abortContinue')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.byType(SettingsPrivacyOnceScreen),
        findsOneWidget,
        reason: 'Nach "Weitermachen" geht die Einrichtung weiter.',
      );
    });

    testWidgets('"Später fortsetzen" führt zur Startseite', (tester) async {
      await zeigeEinrichtung(tester);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // UX-BEFUND (08.12.2026): Der Ausstieg heißt jetzt "Später
      // fortsetzen" - er ist KEINE Sackgasse mehr (der Router lässt
      // durch, die Einrichtung bleibt in den Einstellungen erreichbar).
      await tester.tap(find.text(L10n.tWithoutContext('setup.abortLater')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.text('Startseite'),
        findsOneWidget,
        reason:
            'Der Abbruch verlässt die Einrichtung - aber erst nach '
            'der Nachfrage.',
      );
    });
  });

  group('Das Speichern beim Zurück', () {
    testWidgets('die Musik-Angaben werden gespeichert', (tester) async {
      await zeigeEinrichtung(tester);
      await bisSchritt(tester, 5);

      // ZURÜCK: Die Seite speichert ihre Angaben.
      await tester.tap(find.byTooltip(L10n.tWithoutContext('common.back')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      final schreibvorgaenge = profilSchreibvorgaenge();
      expect(
        schreibvorgaenge.any((s) => s.containsKey('music_liked')),
        isTrue,
        reason:
            'Beim Verlassen der Musik-Seite werden die Angaben '
            'gespeichert - sonst wären sie weg.',
      );
    });

    testWidgets('die Gewohnheiten werden gespeichert', (tester) async {
      await zeigeEinrichtung(tester);
      await bisSchritt(tester, 6);

      await tester.tap(find.byTooltip(L10n.tWithoutContext('common.back')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      final schreibvorgaenge = profilSchreibvorgaenge();
      expect(
        schreibvorgaenge.any((s) => s.containsKey('smoking')),
        isTrue,
        reason:
            'Beim Verlassen der Gewohnheiten-Seite werden die Angaben '
            'gespeichert.',
      );
    });

    testWidgets('der Geburtstags-Stil wird gespeichert', (tester) async {
      await zeigeEinrichtung(tester);
      await bisSchritt(tester, 4);

      await tester.tap(find.byTooltip(L10n.tWithoutContext('common.back')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      final schreibvorgaenge = profilSchreibvorgaenge();
      expect(
        schreibvorgaenge.any((s) => s.containsKey('birthday_style')),
        isTrue,
        reason:
            'Beim Verlassen der Geburtstags-Seite wird der Stil '
            'gespeichert.',
      );
    });
  });

  group('Die Regler', () {
    /// Lässt die entprellte Server-Synchronisierung ablaufen.
    ///
    /// DER WEG: Die Regler feuern während des Ziehens ununterbrochen -
    /// der Server-Sync ist deshalb entprellt und startet einen Timer.
    /// Ohne Warten stünde er am Ende des Tests noch herum.
    Future<void> syncAblauf(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        await tester.pump(const Duration(seconds: 1));
      }
    }

    testWidgets('die Entfernung wird übernommen', (tester) async {
      await zeigeEinrichtung(tester);

      // DER REGLER: Er sitzt auf der Filter-Seite (Schritt 1).
      final regler = find.byType(Slider).first;
      await tester.ensureVisible(regler);
      await tester.pump();
      final prefix = L10n.tWithoutContext('setupp.maxDistance')
          .split('{')
          .first;
      final vorher = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .firstWhere((t) => t.startsWith(prefix), orElse: () => '');

      await tester.drag(regler, const Offset(80, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await syncAblauf(tester);

      expect(tester.takeException(), isNull);
      final nachher = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .firstWhere((t) => t.startsWith(prefix), orElse: () => '');
      expect(
        nachher,
        isNot(vorher),
        reason:
            'Der gewählte Wert wird angezeigt - und ändert sich '
            'beim Ziehen.',
      );
    });

    testWidgets('die Altersspanne wird übernommen', (tester) async {
      await zeigeEinrichtung(tester);

      // DER ALTERS-REGLER: Der zweite Regler der Seite.
      final regler = find.byType(Slider).at(1);
      await tester.ensureVisible(regler);
      await tester.pump();
      const suchtext = 'Bevorzugte Altersspanne';
      final vorher = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .firstWhere((t) => t.contains(suchtext), orElse: () => '');

      await tester.drag(regler, const Offset(60, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await syncAblauf(tester);

      expect(tester.takeException(), isNull);
      final nachher = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .firstWhere((t) => t.contains(suchtext), orElse: () => '');
      expect(
        nachher,
        isNot(vorher),
        reason:
            'Die gewählte Spanne wird angezeigt - und ändert sich '
            'beim Ziehen.',
      );
    });
  });
}
