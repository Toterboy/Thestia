// Der Dating-Hour-Chat: Nachrichten-Blasen, Zustellung und der
// Verbindungsaufbau zum Partner.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte offene Zeilen für
// lib/screens/dating_hour/parts/datinghourp2p.dart (39),
// lib/screens/dating_hour/parts/messagebubble.dart (27) und
// lib/screens/dating_hour/dating_hour_chat_screen.dart (15). Die
// Blasen selbst waren nie gerendert, der Relay-Empfang über den
// Wake-up-Ping nie ausgelöst, und die Wege "ohne Sitzung" und "ohne
// P2P-Kanal" waren ungetestet - dabei entscheidet genau dort, ob eine
// Nachricht den Partner überhaupt erreicht.
//
// DER WEG: Der Screen läuft gegen den Ersatz-Server aus
// test/support/fake_supabase_server.dart. P2P und Relay werden durch
// Hand-Attrappen ersetzt (kein WebRTC im Test) - so lässt sich jeder
// Kanal einzeln öffnen oder schließen und beobachten, was rausgeht.
//
// WAS HIER GEPRÜFT WIRD:
//   * eigene und fremde Nachrichten erscheinen als Blasen (mit Namen
//     und Uhrzeit),
//   * eine Frage-Karte übernimmt die Frage als Nachricht,
//   * die Gewohnheiten des Partners stehen in der Kopfzeile,
//   * der Timer zeigt die Minuten bis zum automatischen Funke,
//   * ohne P2P-Kanal geht die Nachricht über das Relay (mit
//     Push-Hinweis an den Partner),
//   * Relay-Nachrichten landen im Verlauf (gedoppelt werden sie
//     ignoriert), der Wake-up-Ping holt sie sofort ab,
//   * ohne Supabase-Session wird P2P übersprungen, das Senden und die
//     Entscheidung werden als Fehler gemeldet,
//   * im Hintergrund pausiert der Timer, bei Rückkehr läuft er weiter,
//   * ein fehlgeschlagener Verbindungsaufbau stürzt nicht ab, der
//     Handshake-Retry ist gedrosselt.
import 'dart:async';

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
import 'package:thestia/services/server/server_time_service.dart';
import 'package:thestia/services/server/supabase_database_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Die eigene Nutzer-ID (ein wohlgeformtes UUID, wie die App es kennt).
const String eigeneId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';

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

/// Der Dating-Hour-Dienst als Ersatz - mit Zähler für die Sitzungs-Abrufe.
class _FakeDatingHourService extends DatingHourService {
  _FakeDatingHourService(this.session);

  final DatingHourSession session;

  /// Wie oft wurde die Sitzung abgerufen?
  int sitzungsAufrufe = 0;

  @override
  Future<DatingHourSession?> getSession(String sessionId) async {
    sitzungsAufrufe++;
    return session;
  }

  @override
  Future<DatingHourSession?> recordDecision(
    String sessionId,
    String userId,
    bool accept,
  ) async => session;

  @override
  Future<bool> endConversation(String sessionId) async => true;
}

/// Der Datenbank-Dienst als Ersatz - die Gewohnheiten der Gegenseite.
class _FakeSupabaseDatabaseService extends SupabaseDatabaseService {
  _FakeSupabaseDatabaseService(super.client);

  @override
  Future<Map<String, dynamic>?> fetchPublicProfile(String userId) async {
    return {'smoking': 'nein', 'alcohol': 'selten', 'drugs': 'selten'};
  }
}

/// Der Relay-Dienst als Ersatz.
///
/// [abholbar] sind die Nachrichten, die der Partner hinterlegt hat -
/// der Fake gibt sie bei jedem Abruf zurück (so ist der Doppel-Schutz
/// des Bildschirms prüfbar). [scheitertAblegen] stellt den Fall "das
/// Relay nimmt die Nachricht nicht" dar.
class _FakeRelayService extends RelayService {
  _FakeRelayService(super.ref);

  /// Die abzulegenden Texte (was die App rausschicken wollte).
  final List<String> abgelegt = [];

  /// Die wartenden Nachrichten des Partners.
  List<RelayMessage> abholbar = [];

  /// Wenn true, wirft [storeText].
  bool scheitertAblegen = false;

  @override
  Future<void> storeText({
    required String peerId,
    required String text,
    String kind = 'text',
  }) async {
    abgelegt.add(text);
    if (scheitertAblegen) throw StateError('Relay nicht erreichbar');
  }

  @override
  Future<List<RelayMessage>> fetchPending({
    String? from,
    bool ack = true,
  }) async => abholbar;
}

/// Der P2P-Service ohne WebRTC.
///
/// Die Kanäle werden hier von Hand gesteuert: eingehende Nachrichten,
/// Wake-up-Pings und der Erfolg des Sendens. So ist jeder Zweig des
/// Bildschirms einzeln erreichbar.
class _FakeP2PChatService extends P2PChatService {
  _FakeP2PChatService(super.webrtc, super.prekey);

  final StreamController<String> einkommend = StreamController.broadcast();
  final StreamController<void> pings = StreamController.broadcast();

  /// Wie oft wurde eine Verbindung aufgebaut?
  int aufbauten = 0;

  /// Wie oft wurde der Handshake nachgeholt?
  int nachfassVersuche = 0;

  /// Wenn true, wirft der Verbindungsaufbau.
  bool aufbauScheitert = false;

  /// Wenn true, wirft der Handshake-Retry.
  bool nachfassenScheitert = false;

  /// Was meldet [trySendText]?
  bool sendenKlappt = false;

  /// Ist der Kanal offen?
  bool kanalOffen = false;

  /// Die Texte, die aus der Outbox genommen wurden.
  final List<String> ausgereiht = [];

  /// Wurde der Wake-up-Ping an den Partner geschickt?
  int pingsGeschickt = 0;

  @override
  Stream<String> get incomingMessages => einkommend.stream;

  @override
  Stream<void> get relayPing => pings.stream;

  @override
  bool get isConnected => kanalOffen;

  @override
  Future<void> connect({
    required String myUserId,
    required String peerId,
  }) async {
    aufbauten++;
    if (aufbauScheitert) throw StateError('Kein Kanal zum Partner');
  }

  @override
  Future<void> ensureConnected({
    required String myUserId,
    required String peerId,
  }) async {
    nachfassVersuche++;
    if (nachfassenScheitert) throw StateError('Kein Kanal zum Partner');
  }

  @override
  Future<bool> trySendText(String text) async => sendenKlappt;

  @override
  bool dequeueText(String text) {
    ausgereiht.add(text);
    return true;
  }

  @override
  Future<void> sendRelayPing() async {
    pingsGeschickt++;
  }

  @override
  Future<void> dispose() async {}
}

/// Der Router des Tests: nach dem Funke und nach der Absage springt
/// der Bildschirm weiter - ohne Router wäre das ein Absturz.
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
  late _FakeP2PChatService p2p;
  late _FakeRelayService relay;

  /// Der Lebenszyklus-Zustand, den dieser Test zuletzt gesetzt hat.
  ///
  /// DER GRUND: Das Binding merkt sich den Zustand nicht so, wie dieser
  /// Test ihn setzt - die Kette wird deshalb selbst mitgezählt.
  var lebenszyklus = AppLifecycleState.resumed;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    // HIVE: die Schlüssel des Signal-Protokolls liegen in Hive-Boxen.
    await mockHive();
    server = FakeSupabaseServer(userId: eigeneId);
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
  });

  tearDownAll(() async {
    await Hive.close();
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Der Lebenszyklus beginnt bei jedem Test wieder in "resumed".
    lebenszyklus = AppLifecycleState.resumed;
    server.pfade.clear();
    server.rpcAufrufe.clear();
    server.funktionsAufrufe.clear();
    server.funktionsAntworten.clear();
    // DIE ZEITABGLEICH: Bei App-Rückkehr gleicht der Zeit-Dienst die
    // Serverzeit ab. Mit einer plausiblen Antwort endet der Abgleich
    // nach dem ersten Versuch - sonst lägen Wartezeiten im Test.
    server.funktionsAntworten['server-time'] = <String, dynamic>{
      'serverTime': DateTime.now().toUtc().toIso8601String(),
    };
  });

  /// Eine laufende Sitzung: vier Minuten Restzeit, niemand entschieden.
  DatingHourSession laufendeSitzung() {
    final jetzt = DateTime.now();
    return DatingHourSession(
      id: 'session-1',
      eventId: 'event-1',
      userA: 'partner',
      userB: eigeneId,
      startedAt: jetzt.subtract(const Duration(minutes: 1)),
      expiresAt: jetzt.add(const Duration(minutes: 4)),
    );
  }

  /// Die Sitzung ist in der Entscheidungsphase: die fünf Minuten sind
  /// um, der automatische Funke steht noch aus.
  DatingHourSession entscheidungsphase() {
    final jetzt = DateTime.now();
    return DatingHourSession(
      id: 'session-1',
      eventId: 'event-1',
      userA: 'partner',
      userB: eigeneId,
      startedAt: jetzt.subtract(const Duration(minutes: 6)),
      expiresAt: jetzt.subtract(const Duration(minutes: 1)),
      autoMatchAt: jetzt.add(const Duration(minutes: 4)),
    );
  }

  /// Setzt den App-Lebenszyklus.
  ///
  /// DER WEG: Die Zustände hängen als Kette zusammen
  /// (resumed ↔ inactive ↔ hidden ↔ paused) - ein direkter Sprung ist
  /// nicht erlaubt. Der Test geht deshalb stufenweise.
  void setzeLebenszyklus(WidgetTester tester, AppLifecycleState ziel) {
    const reihe = [
      AppLifecycleState.resumed,
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    final start = reihe.indexOf(lebenszyklus);
    final ende = reihe.indexOf(ziel);
    if (start < 0 || ende < 0 || start == ende) return;
    final schritt = ende > start ? 1 : -1;
    for (var i = start + schritt; ; i += schritt) {
      tester.binding.handleAppLifecycleStateChanged(reihe[i]);
      if (i == ende) break;
    }
    lebenszyklus = ziel;
  }

  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Lässt den Bildschirm neu bauen.
  ///
  /// DER WEG: Nachrichten werden gespeichert, aber der Bildschirm baut
  /// sich nicht von selbst neu - sein eigener Sitzungs-Poll lädt alle
  /// zehn Sekunden frisch. Der Test wartet genau diesen Takt ab.
  Future<void> warteAufNeuaufbau(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 11));
    await pumpFrames(tester);
  }

  /// Lässt die echte Ereignisschleife laufen - die Edge-Function-Aufrufe
  /// kommen nur dort an.
  Future<void> lassServerArbeiten(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Baut den Bildschirm mit den Attrappen.
  ///
  /// [angemeldet]=false stellt eine fehlende Supabase-Session dar -
  /// genau der Fall, in dem kein P2P aufgebaut werden darf.
  Future<_FakeDatingHourService> zeigeScreen(
    WidgetTester tester, {
    DatingHourSession? sitzung,
    bool angemeldet = true,
    void Function(_FakeP2PChatService p2p)? p2pBereiten,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    if (angemeldet) {
      await alsNutzerAnmelden(supabase.Supabase.instance.client, eigeneId);
    } else {
      // ABMELDEN: Der Vorgang braucht die echte Ereignisschleife - im
      // Prüftakt des Tests bliebe er sonst für immer stehen.
      await tester.runAsync(() async {
        await supabase.Supabase.instance.client.auth.signOut();
      });
    }

    final service = _FakeDatingHourService(sitzung ?? laufendeSitzung());
    final router = _router();
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(_FakeLocalStorage()),
          datingHourServiceProvider.overrideWithValue(service),
          supabaseDatabaseServiceProvider.overrideWithValue(
            _FakeSupabaseDatabaseService(supabase.Supabase.instance.client),
          ),
          p2pChatServiceProvider.overrideWith((ref) {
            p2p = _FakeP2PChatService(
              ref.watch(webRTCServiceProvider),
              ref.watch(preKeyServiceProvider),
            );
            p2pBereiten?.call(p2p);
            ref.onDispose(p2p.dispose);
            return p2p;
          }),
          relayServiceProvider.overrideWith((ref) {
            relay = _FakeRelayService(ref);
            return relay;
          }),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(
              _FakeLocalStorage(),
              _FakeSecureProfileStore(),
            );
            notifier.setProfile(
              UserProfile(
                id: eigeneId,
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
    // DIE ATTRAPPEN: Sie entstehen beim ersten Zugriff - hier werden sie
    // garantiert angelegt, damit die Tests sie erreichen können (auch
    // wenn kein Weg des Bildschirms sie bisher brauchte).
    final container = ProviderScope.containerOf(
      tester.element(find.byType(DatingHourChatScreen)),
    );
    container.read(p2pChatServiceProvider);
    container.read(relayServiceProvider);
    await pumpFrames(tester);
    return service;
  }

  /// Schreibt eine Nachricht über die System-Tastatur und sendet sie.
  ///
  /// DER WEG: Das Eingabefeld der App ist gesperrt (die eigene Tastatur
  /// tippt darüber) - erst der Umschalter macht es zur System-Tastatur,
  /// in die der Test schreiben kann.
  Future<void> schreibeUndSende(WidgetTester tester, String text) async {
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await pumpFrames(tester);
  }

  group('Die Nachrichten-Blasen', () {
    testWidgets('eigene und fremde Nachrichten erscheinen', (tester) async {
      await zeigeScreen(tester);

      // Eine eigene Nachricht über die Eingabe.
      await schreibeUndSende(tester, 'Hallo von mir');
      await lassServerArbeiten(tester);

      // Eine eingehende Direktnachricht des Partners.
      p2p.einkommend.add('Hallo von dir');
      await pumpFrames(tester);
      await warteAufNeuaufbau(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('Hallo von mir'), findsOneWidget);
      expect(find.text('Hallo von dir'), findsOneWidget);
      // Der Namens-Header über der Gruppe: beide Seiten sind
      // unterscheidbar - sonst weiß niemand, wer was gesagt hat.
      final imVerlauf = find.byType(ListView);
      expect(
        find.descendant(
          of: imVerlauf,
          matching: find.text(L10n.tWithoutContext('chat.you')),
        ),
        findsOneWidget,
        reason: 'Die eigene Nachricht braucht den Absender "Du".',
      );
      expect(
        find.descendant(of: imVerlauf, matching: find.text('Teilnehmer A')),
        findsOneWidget,
      );
      // Und jede Blase trägt die Uhrzeit (die Zeitanzeige des Timers
      // in der Kopfzeile zählt hier nicht mit).
      expect(
        find.descendant(
          of: find.byType(ListView),
          matching: find.byWidgetPredicate(
            (w) => w is Text && RegExp(r'^\d{2}:\d{2}$').hasMatch(w.data ?? ''),
          ),
        ),
        findsNWidgets(2),
        reason: 'Jede Nachricht braucht eine Zeitangabe.',
      );
    });

    testWidgets('eine Frage-Karte wird zur Nachricht', (tester) async {
      await zeigeScreen(tester);

      // Welche Frage die erste Karte zeigt, rechnet die App aus
      // (Rundlauf über die Stunde) - hier genauso nachgerechnet.
      final stunde = DateTime.now().hour;
      const fragen = [
        'Welche Stadt möchte du unbedingt mal besuchen?',
        'Bester Reise-Moment deines Lebens?',
        'Flug, Zug oder Auto, was magst du am liebsten?',
      ];
      final erwartet = fragen[stunde % fragen.length];

      await tester.tap(find.widgetWithText(ActionChip, 'Reise ✈️'));
      await pumpFrames(tester);
      await lassServerArbeiten(tester);
      await warteAufNeuaufbau(tester);

      expect(tester.takeException(), isNull);
      // Die Frage steht als eigene Nachricht im Verlauf ...
      expect(
        find.text(erwartet),
        findsOneWidget,
        reason:
            'Ein Tipp auf die Frage-Karte muss die Frage als '
            'Nachricht übernehmen.',
      );
      // ... und wurde an den Partner geschickt.
      expect(relay.abgelegt, contains(erwartet));
    });

    testWidgets('die Gewohnheiten des Partners stehen in der Kopfzeile', (
      tester,
    ) async {
      await zeigeScreen(tester);

      expect(tester.takeException(), isNull);
      // Auch die dritte Gewohnheit (Drogen) wird gezeigt - die beiden
      // anderen stehen schon länger dort.
      expect(find.text('Drogen: selten'), findsOneWidget);
    });

    testWidgets('der Timer zeigt die Minuten bis zum automatischen Funke', (
      tester,
    ) async {
      await zeigeScreen(tester, sitzung: entscheidungsphase());

      expect(tester.takeException(), isNull);
      // In der Entscheidungsphase zählt der Timer den automatischen
      // Funke herunter - und NICHT die abgelaufenen fünf Minuten.
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && RegExp(r'^0[34]:[0-5]\d$').hasMatch(w.data ?? ''),
        ),
        findsWidgets,
        reason:
            'In der Entscheidungsphase muss die Restzeit bis zum '
            'automatischen Funke stehen.',
      );
    });
  });

  group('Die Zustellung', () {
    testWidgets('ohne P2P-Kanal geht die Nachricht über das Relay', (
      tester,
    ) async {
      await zeigeScreen(tester);

      await schreibeUndSende(tester, 'Geht über das Relay');
      await lassServerArbeiten(tester);
      await warteAufNeuaufbau(tester);

      expect(tester.takeException(), isNull);
      // Die Nachricht ist im Verlauf ...
      expect(find.text('Geht über das Relay'), findsOneWidget);
      // ... liegt im Relay ab ...
      expect(relay.abgelegt, contains('Geht über das Relay'));
      // ... ist aus der Outbox genommen (kein Doppel bei Kanalöffnung) ...
      expect(p2p.ausgereiht, contains('Geht über das Relay'));
      // ... der Partner wurde geweckt ...
      expect(p2p.pingsGeschickt, greaterThan(0));
      // ... und bekam den Hinweis, dass eine Nachricht wartet.
      expect(
        server.funktionsAufrufe.any(
          (c) =>
              c['funktion'] == 'notify-user' &&
              c['target_user_id'] == 'partner',
        ),
        isTrue,
        reason:
            'Der Partner muss erfahren, dass eine Nachricht wartet - '
            'sonst schreibt man ins Leere.',
      );
    });

    testWidgets('bei offenem Kanal geht die Nachricht direkt', (tester) async {
      await zeigeScreen(
        tester,
        p2pBereiten: (dienstP2p) {
          dienstP2p.sendenKlappt = true;
          dienstP2p.kanalOffen = true;
        },
      );

      await schreibeUndSende(tester, 'Direkt zugestellt');
      await warteAufNeuaufbau(tester);

      expect(tester.takeException(), isNull);
      // Die Nachricht ist im Verlauf ...
      expect(find.text('Direkt zugestellt'), findsOneWidget);
      // ... und geht NICHT zusätzlich über das Relay (kein Doppel).
      expect(
        relay.abgelegt,
        isEmpty,
        reason: 'Bei offenem Kanal darf nichts ins Relay gelegt werden.',
      );
      expect(p2p.ausgereiht, isEmpty);
    });

    testWidgets('Relay-Nachrichten kommen in den Verlauf', (tester) async {
      await zeigeScreen(tester);

      relay.abholbar = [
        RelayMessage(
          id: 11,
          senderId: 'partner',
          text: 'Über das Relay',
          kind: 'text',
          createdAt: DateTime.now(),
        ),
        RelayMessage(
          id: 12,
          senderId: 'partner',
          text: 'Noch eine',
          kind: 'text',
          createdAt: DateTime.now(),
        ),
      ];
      // Der Timer holt alle ~3 Sekunden ab.
      await tester.pump(const Duration(seconds: 4));
      await lassServerArbeiten(tester);
      await warteAufNeuaufbau(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('Über das Relay'), findsOneWidget);
      expect(find.text('Noch eine'), findsOneWidget);

      // Der nächste Abruf liefert dasselbe noch einmal - doppelt darf
      // nichts im Verlauf landen.
      await tester.pump(const Duration(seconds: 4));
      await lassServerArbeiten(tester);
      await warteAufNeuaufbau(tester);
      expect(find.text('Über das Relay'), findsOneWidget);
    });

    testWidgets('der Wake-up-Ping holt Nachrichten sofort ab', (tester) async {
      await zeigeScreen(tester);

      relay.abholbar = [
        RelayMessage(
          id: 13,
          senderId: 'partner',
          text: 'Dritte Nachricht',
          kind: 'text',
          createdAt: DateTime.now(),
        ),
      ];
      // Der Partner meldet sich - ohne auf den Timer zu warten.
      p2p.pings.add(null);
      await pumpFrames(tester);
      await lassServerArbeiten(tester);
      await warteAufNeuaufbau(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text('Dritte Nachricht'),
        findsOneWidget,
        reason: 'Der Wake-up-Ping muss die Nachricht sofort holen.',
      );
    });
  });

  group('Ohne Supabase-Session', () {
    testWidgets('P2P wird übersprungen, das Senden wird gemeldet', (
      tester,
    ) async {
      await zeigeScreen(tester, angemeldet: false);

      expect(tester.takeException(), isNull);
      // Es wurde keine Verbindung aufgebaut - ohne eigene auth.uid()
      // wäre das Signaling-Thema falsch adressiert.
      expect(p2p.aufbauten, isZero);

      await schreibeUndSende(tester, 'Wird nichts');

      expect(
        find.text(L10n.tWithoutContext('dh.chat.sendFailed')),
        findsOneWidget,
        reason:
            'Ohne Sitzung kann die Nachricht nicht zugestellt '
            'werden - der Nutzer muss es erfahren.',
      );
      expect(relay.abgelegt, isEmpty);
    });

    testWidgets('eine Entscheidung ohne eigene ID wird abgewiesen', (
      tester,
    ) async {
      // ABGELAUFEN: erst dann erscheinen die Entscheidungs-Knöpfe.
      final jetzt = DateTime.now();
      await zeigeScreen(
        tester,
        angemeldet: false,
        sitzung: DatingHourSession(
          id: 'session-1',
          eventId: 'event-1',
          userA: 'partner',
          userB: eigeneId,
          startedAt: jetzt.subtract(const Duration(minutes: 6)),
          expiresAt: jetzt.subtract(const Duration(minutes: 1)),
        ),
      );
      await pumpFrames(tester);

      await tester.tap(find.text(L10n.tWithoutContext('dh.chat.accept')));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining(L10n.tWithoutContext('common.errorOccurred')),
        findsWidgets,
        reason:
            'Ohne eigene Nutzer-ID kann niemandem eine Entscheidung '
            'zugeschrieben werden - das muss sichtbar sein.',
      );
    });
  });

  group('Der Lebenszyklus', () {
    testWidgets('im Hintergrund pausiert der Timer, bei Rückkehr läuft '
        'er weiter', (tester) async {
      final dienst = await zeigeScreen(tester);
      await tester.pump(const Duration(seconds: 2));
      final vorher = dienst.sitzungsAufrufe;

      // In den Hintergrund: der Timer (inkl. Polling) pausiert.
      setzeLebenszyklus(tester, AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 3));
      expect(
        dienst.sitzungsAufrufe,
        vorher,
        reason: 'Im Hintergrund darf nicht weiter abgefragt werden.',
      );

      // Zurück im Vordergrund: der Stand wird nachgeholt.
      setzeLebenszyklus(tester, AppLifecycleState.resumed);
      await pumpFrames(tester);
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      expect(
        dienst.sitzungsAufrufe,
        greaterThan(vorher),
        reason:
            'Bei der Rückkehr muss der Sitzungs-Stand nachgeholt '
            'werden.',
      );

      // AUFRÄUMEN: Bei "Rückkehr" startet der Zeit-Dienst einen
      // Perioden-Timer - er muss vor dem Testende wieder weg.
      setzeLebenszyklus(tester, AppLifecycleState.paused);
      ServerTimeService.instance.resetForTesting();
    });
  });

  group('Der Verbindungsaufbau', () {
    testWidgets('ein fehlgeschlagener Aufbau stoppt nicht, der Retry ist '
        'gedrosselt', (tester) async {
      // Der Aufbau und das Nachfassen schlagen fehl - der Bildschirm
      // darf darüber nicht kaputtgehen.
      final dienst = await zeigeScreen(
        tester,
        p2pBereiten: (dienstP2p) {
          dienstP2p.aufbauScheitert = true;
          dienstP2p.nachfassenScheitert = true;
        },
      );

      // Der Timer tickt: nach ~25 Takten wird das Nachfassen versucht,
      // der nächste Versuch innerhalb der Sperfrunde wird übersprungen.
      await tester.pump(const Duration(seconds: 26));
      await pumpFrames(tester);
      await tester.pump(const Duration(seconds: 25));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      // Genau EIN Nachfassen-Versuch: der zweite Takt innerhalb der
      // Drosselgrenze hat nichts zu suchen.
      expect(
        p2p.nachfassVersuche,
        1,
        reason:
            'Der Handshake-Retry muss gedrosselt sein - sonst '
            'frisst er im Mobilfunk unnötig Strom und Daten.',
      );
      expect(dienst.sitzungsAufrufe, greaterThan(0));
    });
  });
}
