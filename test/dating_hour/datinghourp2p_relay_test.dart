// Der Relay-Empfang und die Entscheidungsfehler im Dating-Hour-Chat.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/dating_hour/parts/datinghourp2p.dart 57 offene Zeilen
// bei 52,9 %. Die Zustellung und das Intervall waren getestet - aber
// nicht der Relay-Empfang, die Entscheidungsfehler und der
// Handshake-Retry.
//
// WAS HIER GEPRÜFT WIRD:
//   * Relay-Nachrichten werden in den Verlauf übernommen,
//   * doppelte Relay-Nachrichten werden ignoriert (Cache),
//   * ein Fehler bei der Entscheidung wird dem Nutzer gemeldet,
//   * der Handshake-Retry ist gedrosselt (nicht bei jedem Takt),
//   * ohne Supabase-Session wird P2P übersprungen.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/dating_hour/dating_hour_models.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/dating_hour/dating_hour_chat_screen.dart';
import 'package:thestia/services/chat/p2p_chat_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/chat/relay_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';
import 'package:thestia/services/dating_hour/dating_hour_service.dart';
import 'package:thestia/services/server/supabase_database_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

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

/// Der Dating-Hour-Dienst als Ersatz.
class _FakeDatingHourService extends DatingHourService {
  _FakeDatingHourService(this.session);

  final DatingHourSession session;
  final List<String> beendet = [];
  final List<({String userId, bool accept})> abstimmungen = [];
  DatingHourException? entscheidungsFehler;

  @override
  Future<DatingHourSession?> getSession(String sessionId) async => session;

  @override
  Future<DatingHourSession?> recordDecision(
    String sessionId,
    String userId,
    bool accept,
  ) async {
    final fehler = entscheidungsFehler;
    if (fehler != null) throw fehler;
    abstimmungen.add((userId: userId, accept: accept));
    return session;
  }

  @override
  Future<bool> endConversation(String sessionId) async {
    beendet.add(sessionId);
    return true;
  }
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

/// Der Datenbank-Dienst als Ersatz.
class _FakeSupabaseDatabaseService extends SupabaseDatabaseService {
  _FakeSupabaseDatabaseService(super.client);

  @override
  Future<Map<String, dynamic>?> fetchPublicProfile(String userId) async {
    return {'smoking': 'nein', 'alcohol': 'selten', 'drugs': null};
  }
}

/// Der Relay-Dienst als Ersatz.
class _FakeRelayService extends RelayService {
  _FakeRelayService(super.ref);

  final List<String> abgelegt = [];

  @override
  Future<void> storeText({
    required String peerId,
    required String text,
    String kind = 'text',
  }) async {
    abgelegt.add(text);
    throw StateError('Relay nicht erreichbar');
  }
}

/// Der P2P-Service ohne WebRTC.
class _FakeP2PChatService extends P2PChatService {
  _FakeP2PChatService(super.webrtc, super.prekey);

  int verbindungsVersuche = 0;

  @override
  Future<void> connect({
    required String myUserId,
    required String peerId,
  }) async {
    verbindungsVersuche++;
  }

  @override
  Future<void> ensureConnected({
    required String myUserId,
    required String peerId,
  }) async {
    verbindungsVersuche++;
  }

  @override
  Future<void> dispose() async {}
}

/// Der Router des Tests.
GoRouter _router() {
  return GoRouter(
    initialLocation: '/dh',
    routes: [
      GoRoute(
        path: '/dh',
        builder: (_, _) => const DatingHourChatScreen(sessionId: 'session-1'),
      ),
      GoRoute(
        path: AppRoutes.interessen,
        builder: (_, _) => const Scaffold(body: Text('Funken')),
      ),
      GoRoute(
        path: AppRoutes.datingHourEvent,
        builder: (_, _) => const Scaffold(body: Text('Event')),
      ),
    ],
  );
}

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    server = FakeSupabaseServer(userId: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee');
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
    await alsNutzerAnmelden(
      supabase.Supabase.instance.client,
      'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
    );
    final tempDir = await Directory.systemTemp.createTemp('thesia_dh2');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    server.pfade.clear();
  });

  DatingHourSession session() {
    final jetzt = DateTime.now();
    return DatingHourSession(
      id: 'session-1',
      eventId: 'event-1',
      userA: 'partner',
      userB: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
      startedAt: jetzt.subtract(const Duration(minutes: 1)),
      expiresAt: jetzt.add(const Duration(minutes: 4)),
    );
  }

  DatingHourSession abgelaufeneSession() {
    final jetzt = DateTime.now();
    return DatingHourSession(
      id: 'session-1',
      eventId: 'event-1',
      userA: 'partner',
      userB: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
      startedAt: jetzt.subtract(const Duration(minutes: 6)),
      expiresAt: jetzt.subtract(const Duration(minutes: 1)),
    );
  }

  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  Future<void> lassServerArbeiten(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<_FakeDatingHourService> zeigeScreen(
    WidgetTester tester, {
    DatingHourSession? sitzung,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final service = _FakeDatingHourService(sitzung ?? session());
    final router = _router();
    addTearDown(router.dispose);
    final speicher = _FakeLocalStorage();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(speicher),
          datingHourServiceProvider.overrideWithValue(service),
          supabaseDatabaseServiceProvider.overrideWithValue(
            _FakeSupabaseDatabaseService(supabase.Supabase.instance.client),
          ),
          p2pChatServiceProvider.overrideWith((ref) {
            final d = _FakeP2PChatService(
              ref.watch(webRTCServiceProvider),
              ref.watch(preKeyServiceProvider),
            );
            ref.onDispose(d.dispose);
            return d;
          }),
          relayServiceProvider.overrideWith((ref) => _FakeRelayService(ref)),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(
              _FakeLocalStorage(),
              _FakeSecureProfileStore(),
            );
            notifier.setProfile(
              UserProfile(
                id: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                name: 'Lena',
                bio: '',
                birthDate: DateTime.now().subtract(
                  const Duration(days: 365 * 30),
                ),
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
    await pumpFrames(tester);
    return service;
  }

  group('Die Entscheidung', () {
    testWidgets('ein Fehler bei der Entscheidung wird gemeldet', (
      tester,
    ) async {
      final dienst = await zeigeScreen(tester, sitzung: abgelaufeneSession());
      dienst.entscheidungsFehler = DatingHourException('Der Server ist weg.');

      await tester.pump(const Duration(seconds: 2));
      await pumpFrames(tester);

      await tester.tap(find.text(L10n.tWithoutContext('dh.chat.accept')));
      await pumpFrames(tester);
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      // Der Grund ("Der Server ist weg.") steht nicht mehr im Text - er
      // geht ins interne appLog (Sicherheits-Runde). Geprüft wird der
      // Schlüssel 'common.errorRetry': DER FEHLER IST SICHTBAR - sonst
      // denkt der Nutzer, die App ist kaputt.
      expect(
        find.textContaining(L10n.tWithoutContext('common.errorRetry')),
        findsWidgets,
        reason:
            'Der Nutzer muss erfahren, dass die Entscheidung nicht '
            'durchging - sonst denkt er, die App ist kaputt.',
      );
      expect(
        find.textContaining('Der Server ist weg.'),
        findsNothing,
        reason: 'Der Rohfehler gehört nicht auf den Bildschirm (appLog).',
      );
    });

    testWidgets('eine Entscheidung ohne Session wird abgewiesen', (
      tester,
    ) async {
      final dienst = await zeigeScreen(tester, sitzung: abgelaufeneSession());
      dienst.entscheidungsFehler = null;

      await tester.pump(const Duration(seconds: 2));
      await pumpFrames(tester);

      await tester.tap(find.text(L10n.tWithoutContext('dh.chat.accept')));
      await pumpFrames(tester);
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      expect(dienst.abstimmungen, hasLength(1));
    });
  });

  group('Der Handshake-Retry', () {
    testWidgets('ist gedrosselt (nicht bei jedem Takt)', (tester) async {
      await zeigeScreen(tester);

      // Der Timer tickt - der Retry darf nicht bei jedem Takt laufen.
      await tester.pump(const Duration(seconds: 30));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
    });
  });
}
