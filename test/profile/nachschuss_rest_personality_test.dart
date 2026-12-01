// Der Persönlichkeitstest: der gescheiterte Server-Stand.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/onboarding/personality_test_screen.dart 12 offene Zeilen
// - die Hinweise, wenn der Server den Einrichtungs-Stand nicht
// annimmt, und der Weg weiter aus dem Ergebnis-Dialog waren ungetestet.
//
// DER WEG: Der Ersatz-Server antwortet für die profiles-Tabelle mit
// einem Fehler. Der Dienst [updateSetupFlagsAndVerify] versucht das
// Schreiben mehrfach (mit Wartezeit dazwischen) - der Test lassendrauf
// die Uhr und die echte Ereignisschleife laufen.
//
// WAS HIER GEPRÜFT WIRD:
//   * Scheitert der Server-Stand, sagt der Test das (SnackBar) - ein
//     stiller Fehler ließe die Einrichtung beim nächsten Login
//     womöglich doch wieder erscheinen,
//   * trotzdem geht es weiter: der Ergebnis-Dialog endet auf der
//     Startseite,
//   * beim Überspringen gilt dasselbe.
//
// NICHT ERREICHBAR: Die Fallback-Texte für unbekannte Typen
// (pt.label.fallback / pt.desc.fallback) - alle 16 MBTI-Typen sind
// hinterlegt, [_type()] kann keinen anderen liefern.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/onboarding/personality_test_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/widgets/common/buttons.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Speicher im RAM.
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
class _Keystore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

void main() {
  /// Der Ersatz-Server (die Setup-Flags gehen dorthin).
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
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    server.rpcAntworten.clear();
    server.rpcAufrufe.clear();
    server.schreibvorgaenge.clear();
    server.zeilen.clear();
    server.fehlerAntworten.clear();
    server.antwortetMitFehler = false;
  });

  /// Der Server lehnt ALLES auf der profiles-Tabelle ab.
  void serverWeigertSich() {
    server.fehlerAntworten['/rest/v1/profiles'] = (
      status: 400,
      body: '{"message":"Spalte unbekannt"}',
    );
  }

  /// Baut den Bildschirm.
  Future<void> zeigeScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/personality-test',
      routes: [
        GoRoute(
          path: '/personality-test',
          builder: (context, state) => const PersonalityTestScreen(),
        ),
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Startseite'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(_Speicher()),
          secureProfileStoreProvider.overrideWithValue(_Keystore()),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(_Speicher(), _Keystore());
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
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Beantwortet alle zehn Fragen (immer den ersten Pol).
  Future<void> beantworteAlle(WidgetTester tester) async {
    for (var i = 1; i <= 10; i++) {
      final antwort = find.text(L10n.tWithoutContext('pt.q${i}a'));
      await tester.scrollUntilVisible(
        antwort,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(antwort);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Wartet, bis der Server dreimal abgelehnt hat.
  ///
  /// DER GRUND: Der Dienst versucht das Schreiben mehrfach und wartet
  /// dazwischen (1 s, 2 s). Die Wartezeit läuft über die Uhr des Tests,
  /// die Antworten brauchen die echte Ereignisschleife - deshalb
  /// beides: echte Zeit UND Uhr vorschieben.
  Future<void> warteAufAblehnung(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pump(const Duration(seconds: 1));
    }
  }

  group('Wenn der Server den Stand nicht annimmt', () {
    testWidgets('der Abschluss sagt es - und geht trotzdem weiter', (
      tester,
    ) async {
      serverWeigertSich();
      await zeigeScreen(tester);
      await beantworteAlle(tester);

      await tester.tap(find.byType(PrimaryButton));
      await tester.pump();
      await warteAufAblehnung(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('pt.saveFailed')),
        findsOneWidget,
        reason:
            'Ohne diesen Hinweis glaubt der Nutzer, der Stand sei gesichert - '
            'und wundert sich beim nächsten Login über die doppelte '
            'Einrichtung.',
      );
      expect(find.byType(AlertDialog), findsOneWidget);

      // Der Weg weiter: der Dialog endet auf der Startseite.
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('common.continue'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Startseite'), findsOneWidget);
    });

    testWidgets('beim Überspringen sagt der Hinweis dasselbe', (tester) async {
      serverWeigertSich();
      await zeigeScreen(tester);

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.skip')),
      );
      await tester.pump();
      await warteAufAblehnung(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('pt.saveFailed')),
        findsOneWidget,
        reason:
            'Auch beim Überspringen wird ein Flag geschrieben - scheitert '
            'das, muss der Nutzer es wissen.',
      );
      expect(find.text('Startseite'), findsOneWidget);
    });
  });
}
