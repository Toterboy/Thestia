// Die Gefahrenzone - genau EINMAL auffindbar (NUTZERWUNSCH 19.12.2026).
//
// DER NUTZERWUNSCH: "Die Gefahrenzone haben wir zweimal. Die
// Gefahrenzone aus den normalen Einstellungen raus - 'Abmelden' ist der
// letzte Button, darunter nur noch die Version. Die Gefahrenzone kommt
// unter Datenschutz -> Account. Und Datenschutz und Account im Design
// anpassen: runde Kästen statt gerader Trennlinien, wie die anderen
// Einstellungen auch."
//
// WAS HIER GEPRÜFT WIRD:
//   * in den Einstellungen ist die Gefahrenzone WEG - "Abmelden" ist
//     der letzte Knopf,
//   * im Datenschutz-Bereich steht sie GENAU EINMAL, unter "Account",
//     mit beiden Lösch-Wegen ("Daten löschen", "Account dauerhaft
//     löschen"),
//   * die Datenschutz-Seite hat runde Karten statt der geraden
//     Trennlinien zwischen den Abschnitten,
//   * "Daten löschen" führt von dort in den Lösch-Bildschirm.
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
import 'package:thestia/screens/privacy/privacy_screen.dart';
import 'package:thestia/screens/settings/settings_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/plugin_mocks.dart';

/// Der Speicher im RAM - die Einstellungen werden daraus gelesen.
class _Speicher implements LocalStorage {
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
class _Keystore implements SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
    // HIVE: der Abschnitt "Ende-zu-Ende-Verschlüsselung" liest die
    // gesicherten Schlüssel aus einer Hive-Box.
    final tempDir = await Directory.systemTemp.createTemp(
      'thesia_gefahrenzone',
    );
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
  });

  /// Baut einen der beiden Bildschirme mit einem Router (die Einträge
  /// navigieren - die Wege werden hier als kurze Ersatz-Bildschirme
  /// aufgebaut, wie in settings_screen_wege_test).
  Future<void> zeige(
    WidgetTester tester, {
    required String start,
    required Widget screen,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final storage = _Speicher();
    final secure = _Keystore();
    final router = GoRouter(
      initialLocation: start,
      routes: [
        GoRoute(path: '/', builder: (ctx, state) => screen),
        GoRoute(
          path: '/einstellungen',
          builder: (ctx, state) => const SettingsScreen(),
        ),
        GoRoute(
          path: '/datenschutz',
          builder: (ctx, state) => const PrivacyScreen(),
        ),
        GoRoute(
          path: '/delete-data',
          builder: (ctx, state) => const Scaffold(body: Text('Datenloeschung')),
        ),
        GoRoute(
          path: '/login',
          builder: (ctx, state) => const Scaffold(body: Text('Anmeldung')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(storage),
          secureProfileStoreProvider.overrideWithValue(secure),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(storage, secure);
            notifier.setProfile(
              const UserProfile(id: 'ich', name: 'Lena', bio: ''),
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
  }

  /// Scrollt bis zum Ziel (beide Bildschirme sind lange Listen).
  ///
  /// DER WEG: wie in settings_screen_wege_test - Schritt für Schritt,
  /// bis der Text im Baum ist (die Liste baut nur, was im Bild ist).
  Future<void> scrolleZu(WidgetTester tester, Finder ziel) async {
    for (var i = 0; i < 60 && ziel.evaluate().isEmpty; i++) {
      await tester.timedDrag(
        find.byType(Scrollable).first,
        const Offset(0, -300),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  group('Die Einstellungen', () {
    testWidgets('haben keine Gefahrenzone mehr', (tester) async {
      await zeige(
        tester,
        start: '/einstellungen',
        screen: const SettingsScreen(),
      );

      // UNTEN ANGEKOMMEN ("Abmelden" ist der letzte Knopf) - wäre die
      // Gefahrenzone noch da, stünde sie direkt darunter.
      await scrolleZu(
        tester,
        find.text(L10n.tWithoutContext('settings.logout')),
      );
      expect(
        find.text(L10n.tWithoutContext('settings.logout')),
        findsOneWidget,
        reason:
            'Der Weg bis unten muss gegangen sein - sonst wäre der '
            'folgende "nicht da"-Beweis wertlos.',
      );
      await scrolleZu(
        tester,
        find.text(L10n.tWithoutContext('settings.logout')),
      );
      expect(
        find.text(L10n.tWithoutContext('privacy.dangerZone')),
        findsNothing,
        reason:
            'NUTZERWUNSCH 19.12.2026: "Die Gefahrenzone aus den normalen '
            'Einstellungen raus" - sie lebt nur noch unter '
            'Datenschutz -> Account.',
      );
      expect(
        find.text(L10n.tWithoutContext('privacy.deleteAccount')),
        findsNothing,
      );
      expect(
        find.text(L10n.tWithoutContext('settings.deleteData')),
        findsNothing,
      );
    });
  });

  group('Der Datenschutz-Bereich', () {
    testWidgets('hat die Gefahrenzone genau einmal unter Account', (
      tester,
    ) async {
      await zeige(tester, start: '/datenschutz', screen: const PrivacyScreen());
      await scrolleZu(
        tester,
        find.text(L10n.tWithoutContext('privacy.dangerZone')),
      );

      // GENAU EINMAL.
      expect(
        find.text(L10n.tWithoutContext('privacy.dangerZone')),
        findsOneWidget,
        reason:
            'Die zweite Gefahrenzone ist raus - die eine gehört unter '
            'Datenschutz -> Account.',
      );

      // UNTER ACCOUNT: in derselben Karte wie die Konto-Einträge
      // (E-Mail, Passwort).
      final kontoKarte = find.ancestor(
        of: find.text(L10n.tWithoutContext('privacy.changeEmail')),
        matching: find.byType(Card),
      );
      expect(kontoKarte, findsOneWidget);
      expect(
        find.descendant(
          of: kontoKarte,
          matching: find.text(L10n.tWithoutContext('privacy.dangerZone')),
        ),
        findsOneWidget,
        reason: 'Die Gefahrenzone steht unter "Account".',
      );

      // BEIDE Lösch-WEGE stehen dort zusammen.
      expect(
        find.descendant(
          of: kontoKarte,
          matching: find.text(L10n.tWithoutContext('settings.deleteData')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: kontoKarte,
          matching: find.text(L10n.tWithoutContext('privacy.deleteAccount')),
        ),
        findsOneWidget,
      );
    });

    testWidgets('hat runde Karten statt gerader Trennlinien', (tester) async {
      await zeige(tester, start: '/datenschutz', screen: const PrivacyScreen());

      // NUTZERWUNSCH (19.12.2026): "runde Kästen statt gerader
      // Trennlinien, wie die anderen Einstellungen auch." Die alten
      // Abschnitts-Trenner (Divider mit viel Luft) sind weg - die
      // Abschnitte stecken in Karten.
      expect(
        find.byWidgetPredicate(
          (w) => w is Divider && w.height == 32,
          description: 'Abschnitts-Trennlinie',
        ),
        findsNothing,
      );
      await scrolleZu(
        tester,
        find.text(L10n.tWithoutContext('privacy.legalSection')),
      );
      expect(find.byType(Card), findsWidgets);
    });

    testWidgets('"Daten löschen" öffnet den Lösch-Bildschirm', (tester) async {
      await zeige(tester, start: '/datenschutz', screen: const PrivacyScreen());
      await scrolleZu(
        tester,
        find.text(L10n.tWithoutContext('settings.deleteData')),
      );
      final eintrag = find.text(L10n.tWithoutContext('settings.deleteData'));
      await tester.ensureVisible(eintrag);
      await tester.pump();
      await tester.tap(eintrag);
      await tester.pumpAndSettle();

      expect(find.text('Datenloeschung'), findsOneWidget);
    });
  });
}
