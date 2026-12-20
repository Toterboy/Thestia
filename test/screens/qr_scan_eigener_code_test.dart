// Der eigene Code - die Ersatz-ID ohne geladenes Profil.
//
// BEFUND (20.12.2026): In _onUserFound stand ein LEERES `if (myId.isEmpty)
// {}` mit dem Kommentar "Eigenes Profil noch nicht geladen:
// Supabase-ID verwenden." - die Ersatzlogik war die Zeile darunter
// (Supabase-ID ?? Profil-ID). Das tote if ist weg; dieser Test hält
// fest, dass die Ersatzlogik auch ohne geladenes Profil greift: der
// eigene Code muss abgewiesen werden, auch wenn die Profil-ID noch leer
// ist.
//
// WAS HIER GEPRÜFT WIRD:
//   * mit leerer Profil-ID greift die Supabase-ID der Sitzung,
//   * der eigene Code wird abgewiesen (kein Like an sich selbst),
//   * mit geladener Profil-ID bleibt alles wie gehabt.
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
import 'package:thestia/screens/qr/qr_scan_screen.dart';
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
    // Der Code gehört mir selbst (die Sitzung ist "ich").
    server.rpcAntworten['find_user_by_code'] = <dynamic>[
      <String, dynamic>{'user_id': 'ich'},
    ];
  });

  /// Baut den Screen - [profilId] ist die (noch) geladene Profil-ID.
  Future<void> zeigeScreen(
    WidgetTester tester, {
    String profilId = 'ich',
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/qr',
      routes: [
        GoRoute(path: '/qr', builder: (context, state) => const QrScanScreen()),
        GoRoute(
          path: AppRoutes.interessen,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Funken'))),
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
              UserProfile(id: profilId, name: 'Lena', bio: ''),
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

  /// Tippt auf "Code eingeben" und gibt [code] ein.
  Future<void> codeEingeben(WidgetTester tester, String code) async {
    await tester.tap(find.text(L10n.tWithoutContext('qr.enterCode')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.enterText(find.byType(TextField).first, code);
    await tester.pump();
    await tester.tap(
      find.widgetWithText(FilledButton, L10n.tWithoutContext('qr.searchUser')),
    );
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('Der eigene Code', () {
    testWidgets('auch ohne geladenes Profil wird er abgewiesen', (
      tester,
    ) async {
      // Die Profil-ID ist noch leer (das Profil lädt asynchron) - die
      // Supabase-ID der Sitzung ("ich") muss die Rolle übernehmen.
      await zeigeScreen(tester, profilId: '');
      await codeEingeben(tester, 'ABCDEFGH');

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('qr.ownCode')),
        findsOneWidget,
        reason:
            'Ohne Profil-ID greift die Sitzungs-ID - der eigene Code '
            'darf nicht als fremder Code durchgehen (dann entstünde '
            'ein Like an sich selbst).',
      );
      expect(
        server.rpcAufrufe.any((c) => c['funktion'] == 'like_user'),
        isFalse,
      );
    });

    testWidgets('mit geladener Profil-ID bleibt alles wie gehabt', (
      tester,
    ) async {
      await zeigeScreen(tester, profilId: 'ich');
      await codeEingeben(tester, 'ABCDEFGH');

      expect(tester.takeException(), isNull);
      expect(find.text(L10n.tWithoutContext('qr.ownCode')), findsOneWidget);
    });
  });
}
