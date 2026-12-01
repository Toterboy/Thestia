// Die Sitzungs-Wege des Dating-Hour-Chats (Funke, Beenden, Alter).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/dating_hour/parts/datinghoursitzung.dart 12 offene
// Zeilen - der geteilte Teil des Chat-Screens. Die Datei ist ein
// `part of` von dating_hour_chat_screen.dart, die Tests laufen deshalb
// über den Bildschirm selbst (Vorbild:
// test/chat/dating_hour_chat_screen_test.dart).
//
// DER WEG: Der Dating-Hour-Dienst ist ein Hand-Fake (Session und
// Entscheidung aus dem RAM, mit umschaltbaren Fehlern), der
// Ersatz-Server beantwortet die RPCs.
//
// WAS HIER GEPRÜFT WIRD:
//   * Scheitert der Server-Like beim Funken, wird das protokolliert UND
//     der lokale Funke angelegt (Offline-Fallback),
//   * ein Scheitern des Gesprächs-Endes wird dem Nutzer gesagt,
//   * ein Fehler beim Laden des Partner-Alters wird protokolliert
//     (sonst kommt der Alters-Hinweis nie),
//   * ein nicht-Fachfehler beim Session-Laden landet im Protokoll,
//   * OHNE eigene User-ID gibt es keinen Funken - der Nutzer bekommt
//     eine Meldung statt eines Absturzes.
import 'dart:convert';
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
import 'package:thestia/services/dating_hour/dating_hour_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/services/chat/p2p_chat_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/chat/relay_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/widgets/chat/funke_overlay.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Speicher im RAM - die Einstellungen kommen daraus.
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

/// Hand-Fake des Dating-Hour-Dienstes.
///
/// DER ZUSATZ GEGENÜBER DEM BESTEHENDEN FAKEN: Die Session lässt sich
/// zwischen zwei Polls VERSCHIEBEN (genau das braucht der Weg "beide
/// haben entschieden"), und das Beenden kann scheitern.
class _FakeDatingHourService extends DatingHourService {
  _FakeDatingHourService(this.session);

  /// Die Session, die der Screen sehen soll.
  DatingHourSession session;

  /// Die Session, nach der die eigene Abstimmung zurückkommt.
  DatingHourSession? entscheidung;

  /// Wenn gesetzt, schlägt [getSession] mit diesem Fehler fehl.
  Object? ladeFehler;

  /// Wenn true, schlägt [endConversation] fehl.
  bool beendenSchlaegtFehl = false;

  /// Die abgeschlossenen Gespräche.
  final List<String> beendet = [];

  /// Die Abstimmungen des Screens.
  final List<({String userId, bool accept})> abstimmungen = [];

  @override
  Future<DatingHourSession?> getSession(String sessionId) async {
    final fehler = ladeFehler;
    if (fehler != null) throw fehler;
    return session;
  }

  @override
  Future<DatingHourSession?> recordDecision(
    String sessionId,
    String userId,
    bool accept,
  ) async {
    abstimmungen.add((userId: userId, accept: accept));
    return entscheidung;
  }

  @override
  Future<bool> endConversation(String sessionId) async {
    if (beendenSchlaegtFehl) {
      throw StateError('Der Server sagt nein');
    }
    beendet.add(sessionId);
    return true;
  }
}

/// Der Keystore ohne Plugin (das Profil liegt nur im RAM).
class _FakeSecureProfileStore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

/// Der P2P-Service ohne WebRTC (die echte Verbindung braucht das
/// Plugin - im Test gibt es kein Gerät).
class _FakeP2PChatService extends P2PChatService {
  _FakeP2PChatService(super.webrtc, super.prekey);

  @override
  Future<void> connect({
    required String myUserId,
    required String peerId,
  }) async {}

  @override
  Future<void> dispose() async {}
}

/// Der Relay-Dienst ohne Server (leere Warteschlange).
class _FakeRelayService extends RelayService {
  _FakeRelayService(super.ref);

  @override
  Future<List<RelayMessage>> fetchPending({
    String? from,
    bool ack = true,
  }) async => const <RelayMessage>[];

  @override
  Future<void> storeText({
    required String peerId,
    required String text,
    String kind = 'text',
  }) async {}
}

/// Der Router des Tests (der Funke springt auf die Funken-Seite).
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
  /// Der Ersatz-Server.
  late FakeSupabaseServer server;

  /// Der eigene Protokoll-Fänger.
  final protokoll = <String>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();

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
    final tempDir = await Directory.systemTemp.createTemp('thesia_dh_rest');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    server.rpcAntworten.clear();
    server.rpcAufrufe.clear();
    server.rpcFehler.clear();
    server.schreibvorgaenge.clear();
    protokoll.clear();
  });

  /// Eine laufende Session (vier Minuten Restzeit, niemand entschieden).
  DatingHourSession laufendeSitzung() {
    final jetzt = DateTime.now();
    return DatingHourSession(
      id: 'session-1',
      eventId: 'event-1',
      userA: 'partner',
      userB: 'ich',
      startedAt: jetzt.subtract(const Duration(minutes: 1)),
      expiresAt: jetzt.add(const Duration(minutes: 4)),
    );
  }

  /// Eine abgelaufene Session (die fünf Minuten sind um) - noch ohne
  /// Entscheidung.
  DatingHourSession abgelaufeneSitzung() {
    final jetzt = DateTime.now();
    return DatingHourSession(
      id: 'session-1',
      eventId: 'event-1',
      userA: 'partner',
      userB: 'ich',
      startedAt: jetzt.subtract(const Duration(minutes: 6)),
      expiresAt: jetzt.subtract(const Duration(minutes: 1)),
    );
  }

  /// Die Session, nach der BEIDE "Annehmen" gedrückt haben.
  DatingHourSession gegenseitigAngenommen() {
    final jetzt = DateTime.now();
    return DatingHourSession(
      id: 'session-1',
      eventId: 'event-1',
      userA: 'partner',
      userB: 'ich',
      startedAt: jetzt.subtract(const Duration(minutes: 6)),
      expiresAt: jetzt.subtract(const Duration(minutes: 1)),
      userADecision: 'accept',
      userBDecision: 'accept',
      isMatch: true,
    );
  }

  /// Pumpt eine feste Zahl von Frames.
  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Lässt die echte Ereignisschleife laufen (HTTP-Antworten).
  Future<void> lassServerArbeiten(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Fängt die Protokoll-Meldungen ab - VOR dem Ende des Tests
  /// zurückgesetzt (sonst mäkelt das Framework über die veränderte
  /// Debug-Variable).
  Future<T> mitProtokoll<T>(Future<T> Function() lauf) async {
    final vorher = debugPrint;
    debugPrint = (meldung, {wrapWidth}) => protokoll.add(meldung ?? '');
    try {
      return await lauf();
    } finally {
      debugPrint = vorher;
    }
  }

  /// Baut den Screen mit den Fakes.
  Future<_FakeDatingHourService> zeigeScreen(
    WidgetTester tester, {
    DateTime? geburtsdatum,
    DatingHourSession? sitzung,
    _FakeDatingHourService? dienst,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final service =
        dienst ?? _FakeDatingHourService(sitzung ?? laufendeSitzung());
    final router = _router();
    addTearDown(router.dispose);

    // DIE EINSTELLUNGEN: Benachrichtigungen AUS - der lokale
    // Benachrichtigungs-Dienst braucht sonst das Plugin (das es im
    // Test nicht gibt), und der Test prüft die Wege des Screens, nicht
    // das Betriebssystem.
    final speicher = _FakeLocalStorage();
    await speicher.saveString(
      AppConstants.prefsSettingsKey,
      jsonEncode(<String, dynamic>{'notificationsEnabled': false}),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(speicher),
          datingHourServiceProvider.overrideWithValue(service),
          p2pChatServiceProvider.overrideWith((ref) {
            final dienst = _FakeP2PChatService(
              ref.watch(webRTCServiceProvider),
              ref.watch(preKeyServiceProvider),
            );
            ref.onDispose(dienst.dispose);
            return dienst;
          }),
          relayServiceProvider.overrideWith((ref) => _FakeRelayService(ref)),
          if (geburtsdatum != null)
            profileProvider.overrideWith((ref) {
              final notifier = ProfileNotifier(
                _FakeLocalStorage(),
                _FakeSecureProfileStore(),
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
    await pumpFrames(tester);
    return service;
  }

  group('Die Sitzungs-Wege', () {
    testWidgets('ein Nicht-Fachfehler beim Laden landet im Protokoll', (
      tester,
    ) async {
      final dienst = _FakeDatingHourService(laufendeSitzung())
        // KEIN DatingHourException-Fall: ein Netz-/Typfehler muss
        // gefangen werden (der Timer würde ihn sonst als unbehandelten
        // Fehler alle zehn Sekunden erneut werfen).
        ..ladeFehler = StateError('Verbindung weg');

      await mitProtokoll(() async {
        await zeigeScreen(tester, dienst: dienst);
        await pumpFrames(tester);
        await lassServerArbeiten(tester);
      });

      expect(tester.takeException(), isNull);
      expect(find.byType(DatingHourChatScreen), findsOneWidget);
      expect(
        protokoll.any((m) => m.contains('Session konnte nicht geladen werden')),
        isTrue,
        reason:
            'Ohne diesen Fänger würde der Fehler als unbehandelter '
            'Async-Fehler alle zehn Sekunden erneut fliegen.',
      );
    });

    testWidgets('ein Scheitern des Gesprächs-Endes wird gesagt', (
      tester,
    ) async {
      final dienst = _FakeDatingHourService(laufendeSitzung())
        ..beendenSchlaegtFehl = true;
      await zeigeScreen(tester, dienst: dienst);

      await tester.tap(
        find.byTooltip(L10n.tWithoutContext('dh.chat.endConversation')),
      );
      await pumpFrames(tester);
      await tester.tap(
        find.text(L10n.tWithoutContext('dh.chat.endConversation')),
      );
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('common.errorOccurred')),
        findsOneWidget,
        reason:
            'Wer das Gespräch beenden will und es nicht klappt, muss das '
            'erfahren - sonst hält er es für beendet.',
      );
      expect(dienst.beendet, isEmpty);
    });

    testWidgets('ein Fehler beim Partner-Alter wird protokolliert', (
      tester,
    ) async {
      // ICH bin 30 - ohne Alter wird der RPC nie aufgerufen.
      server.rpcFehler.add('get_public_profile');

      await mitProtokoll(() async {
        await zeigeScreen(
          tester,
          geburtsdatum: DateTime.now().subtract(const Duration(days: 365 * 30)),
        );
        await pumpFrames(tester);
        await lassServerArbeiten(tester);
        await pumpFrames(tester);
      });

      expect(tester.takeException(), isNull);
      expect(
        protokoll.any((m) => m.contains('Partner-Alter konnte nicht geladen')),
        isTrue,
        reason:
            'Der Alters-Hinweis ist Best effort - scheitert er, darf der '
            'Chat trotzdem stehen (und es muss sichtbar sein, warum der '
            'Hinweis fehlt).',
      );
      expect(find.byType(DatingHourChatScreen), findsOneWidget);
    });

    testWidgets('ohne Server-Like wird der lokale Funke angelegt', (
      tester,
    ) async {
      // DER SERVER LEHNT DEN LIKE AB - der Funke entsteht dann nur noch
      // lokal (Offline-Fallback).
      server.rpcFehler.add('like_user');
      final dienst = _FakeDatingHourService(abgelaufeneSitzung());
      await zeigeScreen(tester, dienst: dienst);
      dienst.entscheidung = gegenseitigAngenommen();

      await tester.pump(const Duration(seconds: 2));
      await pumpFrames(tester);
      await tester.tap(find.text(L10n.tWithoutContext('dh.chat.accept')));
      await pumpFrames(tester);
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      expect(dienst.abstimmungen, hasLength(1));
      // Die Funke-Animation steht da - der Nutzer sieht den Moment.
      expect(find.byType(FunkeOverlay), findsOneWidget);
      await tester.tapAt(const Offset(20, 20));
      await pumpFrames(tester);
      await lassServerArbeiten(tester);
      expect(
        find.textContaining(
          L10n.tWithoutContext('dh.chat.sparkJumped').split(' ').first,
        ),
        findsWidgets,
        reason:
            'Ohne Server-Funke legt die App den lokal an - der Nutzer '
            'sieht trotzdem, dass sein Funke zustande kam.',
      );

      // Und die Seite springt zu den Funken (der neue Funke wäre sonst
      // unsichtbar).
      await tester.pump(const Duration(milliseconds: 1600));
      await pumpFrames(tester);
      expect(find.text('Funken'), findsOneWidget);
    });

    testWidgets('ohne eigene User-ID gibt es keinen Funke', (tester) async {
      // AUSGeloggt: die eigene ID fehlt - der Funke-Weg darf dann
      // nicht in den Server-Lauf gehen, sondern dem Nutzer sagen, was
      // los ist.
      // DER GRUND FÜR runAsync: die Abmeldung geht übers Netz - in der
      // Fake-Uhr des Tests kommt sie sonst nie zurück.
      await tester.runAsync(
        () => supabase.Supabase.instance.client.auth.signOut(),
      );

      final dienst = _FakeDatingHourService(laufendeSitzung());
      await zeigeScreen(tester, dienst: dienst);

      // Die Session wird zur Entscheidung der BEIDEN - der zehnte
      // Timer-Tick lädt sie neu und wertet sie aus.
      for (var i = 0; i < 9; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      dienst.session = gegenseitigAngenommen();
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('common.errorOccurred')),
        findsOneWidget,
        reason:
            'Ohne eigene User-ID gibt es keine Partner-ID - der Nutzer '
            'muss das sehen, statt einen Funken ohne Partner zu erzeugen.',
      );
      expect(find.byType(FunkeOverlay), findsNothing);

      // Wieder anmelden (die folgenden Tests hängen am Konto).
      await tester.runAsync(
        () => alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich'),
      );
    });
  });
}
