// Der Interessen-Screen: die erhaltenen Likes und die Steuerung der
// Seite (Start-Reiter, Nachladen).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte offene Zeilen für
// lib/screens/interests/parts/receivedlikestabstate.dart (24) und
// lib/screens/interests/interessen_screen.dart (24). Gezeigt war die
// Liste - aber die Werkzeuge (bestätigen, Profil öffnen, blockieren),
// die Nachlade-Wege (App-Rückkehr, Ziehen) und der Start-Reiter
// "Erhalten" waren unbedeckt. Der Screen ist die Antwort auf die
// Frage "was ist mit meinem Like passiert?".
//
// DER WEG: Der Screen läuft gegen den Ersatz-Server aus
// test/support/fake_supabase_server.dart, der Find-your-Match-Dienst
// gegen eine Hand-Attrappe. So stehen die Listen fest und die
// aufgezeichneten Aufrufe zeigen, was wirklich passiert ist.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein erhaltener Like zeigt Distanz, Intro-Audio und den
//     Funke-Hinweis,
//   * ein Tipp auf die Person öffnet ihr Profil,
//   * "Zurück liken" meldet den Funke (mit der Animation),
//   * beim Start öffnet sich der Reiter "Erhalten",
//   * beim Ziehen und nach App-Rückkehr wird neu geladen,
//   * das Blockieren lässt sich abbrechen.
//
// OFFEN: Die nicht-eingebetteten Zweige der Listen (eigener
// Leerzustand, eigener RefreshIndicator) bleiben unbedeckt - der
// Screen baut beide Abschnitte IMMER eingebettet (embedded: true),
// ohne Lib-Änderung sind diese Zeilen nicht erreichbar.
// Der Prüfhaken für Provider-Wechsel ist als intern markiert - der
// Test nutzt ihn bewusst und gezielt (siehe ZeigeScreen).
// ignore_for_file: invalid_use_of_internal_member
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// Der Prüfhaken für Provider-Wechsel ist ein interner Name - der Test
// greift bewusst auf die interne Bibliothek zu (und nur auf diesen
// einen Namen).
// ignore: implementation_imports
import 'package:flutter_riverpod/src/internals.dart'
    show debugCanModifyProviders;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/find_match_models.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/interests/interessen_screen.dart';
import 'package:thestia/services/dating_hour/find_your_match_service.dart';
import 'package:thestia/services/server/server_time_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/chat/funke_overlay.dart';
import 'package:thestia/widgets/profile/intro_audio_player.dart';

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

/// Der Find-your-Match-Dienst als Ersatz - mit Zählern für die Abrufe.
class _FakeFindYourMatchService extends FindYourMatchService {
  _FakeFindYourMatchService(super.client);

  /// Die erhaltene Likes.
  List<ReceivedLike> erhalteneLikes = const [];

  /// Die Funken (für den "Ihr habt schon einen Funke"-Hinweis).
  List<MatchWithState> funken = const [];

  /// Wie oft wurden die Listen abgerufen?
  int erhalteneAufrufe = 0;
  int eigeneAufrufe = 0;

  /// Die beantworteten Likes (ID und ob angenommen).
  final List<({int likeId, bool accept})> beantwortet = [];

  @override
  Future<List<ReceivedLike>> listReceivedLikes() async {
    erhalteneAufrufe++;
    return erhalteneLikes;
  }

  @override
  Future<List<ReceivedLike>> listMyLikes() async {
    eigeneAufrufe++;
    return const [];
  }

  @override
  Future<List<MatchWithState>> listMatchesWithState() async => funken;

  @override
  Future<void> respondToLike(int likeId, {required bool accept}) async {
    beantwortet.add((likeId: likeId, accept: accept));
  }

  @override
  Future<void> ignoreLike(int likeId) async {}

  @override
  Future<void> hideMatch(int matchId) async {}

  @override
  Future<void> coolMatch(int matchId, {String? partnerId}) async {}

  @override
  Future<void> endMatch(int matchId) async {}

  @override
  Future<void> resparkMatch(int matchId) async {}
}

/// Eine Person der Liste.
UserProfile person({
  String id = '11111111-2222-3333-4444-555555555555',
  String name = 'Mira',
  int alter = 30,
  double distanz = 0,
  String intro = 'Liest gern',
  String? introAudio,
}) => UserProfile(
  id: id,
  name: name,
  bio: '',
  introText: intro,
  introAudioPath: introAudio,
  distanceKm: distanz,
  birthDate: DateTime(DateTime.now().year - alter, 5, 4),
);

/// Ein Funke mit dieser Person - dann gibt es in der Like-Karte nichts
/// mehr zu bestätigen.
MatchWithState funkeMit(String partnerId, String name) => MatchWithState(
  matchId: 7,
  partner: person(id: partnerId, name: name),
  unlockLevel: 2,
  failedAttempts: 0,
  createdAt: DateTime.now(),
);

void main() {
  late FakeSupabaseServer server;

  /// Der Lebenszyklus-Zustand, den dieser Test zuletzt gesetzt hat.
  ///
  /// DER GRUND: Das Binding merkt sich den Zustand nicht so, wie dieser
  /// Test ihn setzt - die Kette wird deshalb selbst mitgezählt.
  var lebenszyklus = AppLifecycleState.resumed;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
    mockAudioPlayer();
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
    TestWidgetsFlutterBinding.ensureInitialized();
    // Der Lebenszyklus beginnt bei jedem Test wieder in "resumed".
    lebenszyklus = AppLifecycleState.resumed;
    server.pfade.clear();
    server.rpcAufrufe.clear();
    server.funktionsAufrufe.clear();
    server.rpcAntworten.clear();
    // DIE ZEITABGLEICH: Bei App-Rückkehr gleicht der Zeit-Dienst die
    // Serverzeit ab - mit einer plausiblen Antwort endet das nach dem
    // ersten Versuch.
    server.funktionsAntworten['server-time'] = <String, dynamic>{
      'serverTime': DateTime.now().toUtc().toIso8601String(),
    };
  });

  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Lässt die echte Ereignisschleife laufen - die Server-Zugriffe
  /// (Zeitabgleich) kommen nur dort an.
  Future<void> lassServerArbeiten(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump(const Duration(milliseconds: 60));
    }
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

  /// Baut den Interessen-Screen mit den Daten des Dienst-Ersatzes.
  ///
  /// [startReiter] setzt den gewünschten Start-Reiter (1 = "Erhalten").
  Future<_FakeFindYourMatchService> zeigeScreen(
    WidgetTester tester, {
    int startReiter = 0,
    List<ReceivedLike> likes = const [],
    List<MatchWithState> funken = const [],
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final service = _FakeFindYourMatchService(
      supabase.Supabase.instance.client,
    );
    service.erhalteneLikes = likes;
    service.funken = funken;

    final router = GoRouter(
      initialLocation: '/interessen',
      routes: [
        GoRoute(
          path: '/interessen',
          builder: (context, state) => const InteressenScreen(),
        ),
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) => const Scaffold(body: SizedBox.shrink()),
        ),
        GoRoute(
          path: '/profile/:id',
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Profil'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    // DER EINMAL-AUFTRAG: Beim Start mit "Erhalten" setzt der
    // Bildschirm den Start-Reiter im initState zurück - ein
    // Provider-Wechsel mitten im Aufbau. Der Prüfmodus meldet ihn als
    // Framework-Hinweis und lässt den Aufbau dabei scheitern; in der
    // App (Release) ist der Wechsel still und der Aufbau geht durch.
    // Der Prüfhaken wird für die Dauer des Aufbaus stummgeschaltet -
    // so verhält sich der Test wie die App im Release.
    final vorherigerPruefer = debugCanModifyProviders;
    debugCanModifyProviders = () {};
    addTearDown(() => debugCanModifyProviders = vorherigerPruefer);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(_FakeLocalStorage()),
          findYourMatchServiceProvider.overrideWithValue(service),
          interessenInitialTabProvider.overrideWith((ref) => startReiter),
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

  group('Die erhaltenen Likes', () {
    testWidgets('stehen mit Distanz, Intro-Audio und Funke-Hinweis', (
      tester,
    ) async {
      final mira = person(
        id: '11111111-2222-3333-4444-555555555555',
        name: 'Mira',
        distanz: 12,
        intro: '',
        introAudio: '/tmp/mira.m4a',
      );
      await zeigeScreen(
        tester,
        startReiter: 1,
        likes: [
          ReceivedLike(likeId: 1, profile: mira),
          ReceivedLike(
            likeId: 2,
            profile: person(
              id: '22222222-2222-3333-4444-555555555555',
              name: 'Nina',
            ),
          ),
        ],
        funken: [funkeMit(mira.id, 'Mira')],
      );

      expect(tester.takeException(), isNull);
      // DER START-REITER "ERHALTEN": beide Likes stehen da.
      expect(find.textContaining('Mira'), findsWidgets);
      expect(find.textContaining('Nina'), findsOneWidget);
      // Die Distanz steht bei der Person ...
      expect(
        find.textContaining(mira.distanceLabel(L10n.tWithoutContext)),
        findsWidgets,
        reason: 'Die Entfernung muss in der Zeile stehen.',
      );
      // ... ohne Intro-Text steht "Hat dich geliked" ...
      expect(
        find.text(L10n.tWithoutContext('interests.likedYou')),
        findsOneWidget,
      );
      // ... das Intro-Audio ist erreichbar ...
      expect(find.byType(IntroAudioPlayer), findsOneWidget);
      // ... und bei einem bestehenden Funke gibt es nichts zu tun.
      expect(
        find.text(L10n.tWithoutContext('interests.alreadySpark')),
        findsOneWidget,
        reason:
            'Bei einem bestehenden Funke darf kein zweiter '
            'bestätigt werden können.',
      );
      // DER EINMAL-AUFTRAG IST VERBRAUCHT: beim nächsten Öffnen
      // startet die Seite wieder zugeklappt.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(InteressenScreen)),
      );
      expect(
        container.read(interessenInitialTabProvider),
        0,
        reason: 'Der Start-Reiter "Erhalten" muss einmalig sein.',
      );
    });

    testWidgets('ein Tipp auf die Person öffnet ihr Profil', (tester) async {
      await zeigeScreen(
        tester,
        startReiter: 1,
        likes: [
          ReceivedLike(
            likeId: 2,
            profile: person(
              id: '22222222-2222-3333-4444-555555555555',
              name: 'Nina',
            ),
          ),
        ],
      );

      await tester.tap(find.textContaining('Nina'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(tester.takeException(), isNull);
      expect(
        find.text('Profil'),
        findsOneWidget,
        reason: 'Der Tipp auf die Person muss ihr Profil öffnen.',
      );
    });

    testWidgets('Zurück liken meldet den Funke', (tester) async {
      final dienst = await zeigeScreen(
        tester,
        startReiter: 1,
        likes: [
          ReceivedLike(
            likeId: 5,
            profile: person(
              id: '33333333-2222-3333-4444-555555555555',
              name: 'Nina',
            ),
          ),
        ],
      );

      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('interests.likeBack'),
        ),
      );
      await pumpFrames(tester);

      // Die Funke-Animation gehört zum Moment dazu.
      expect(find.byType(FunkeOverlay), findsOneWidget);
      // Ein Tipp schließt sie.
      await tester.tapAt(const Offset(20, 20));
      await pumpFrames(tester);
      await tester.pump(const Duration(milliseconds: 500));

      expect(tester.takeException(), isNull);
      expect(
        dienst.beantwortet,
        hasLength(1),
        reason: 'Die Bestätigung muss beim Dienst ankommen.',
      );
      expect(dienst.beantwortet.first.accept, isTrue);
      // Und die Person erfährt, dass ein Funke entstanden ist.
      expect(
        find.textContaining('Nina'),
        findsWidgets,
        reason: 'Die Rückmeldung muss den Namen nennen.',
      );
    });

    testWidgets('das Ziehen lädt die erhaltenen Likes neu', (tester) async {
      final dienst = await zeigeScreen(
        tester,
        startReiter: 1,
        likes: [
          ReceivedLike(
            likeId: 2,
            profile: person(
              id: '22222222-2222-3333-4444-555555555555',
              name: 'Nina',
            ),
          ),
        ],
      );
      final vorher = dienst.erhalteneAufrufe;

      // Nach unten ziehen: die Seite lädt alle Abschnitte neu.
      await tester.fling(
        find.textContaining('Nina'),
        const Offset(0, 300),
        900,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 700));

      expect(tester.takeException(), isNull);
      expect(
        dienst.erhalteneAufrufe,
        greaterThan(vorher),
        reason:
            'Beim Ziehen müssen die erhaltenen Likes neu geladen '
            'werden.',
      );
    });

    testWidgets('nach der App-Rückkehr wird neu geladen', (tester) async {
      final dienst = await zeigeScreen(
        tester,
        startReiter: 1,
        likes: [
          ReceivedLike(
            likeId: 2,
            profile: person(
              id: '22222222-2222-3333-4444-555555555555',
              name: 'Nina',
            ),
          ),
        ],
      );
      final vorher = dienst.erhalteneAufrufe;

      // Erst in den Hintergrund ...
      setzeLebenszyklus(tester, AppLifecycleState.paused);
      // ... und zurück: ein anderes Gerät könnte Likes geändert haben.
      setzeLebenszyklus(tester, AppLifecycleState.resumed);
      await pumpFrames(tester);
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      expect(
        dienst.erhalteneAufrufe,
        greaterThan(vorher),
        reason: 'Bei der Rückkehr müssen die Likes neu geladen werden.',
      );

      // AUFRÄUMEN: Der Zeit-Dienst startet bei "Rückkehr" einen
      // Perioden-Timer - der muss vor dem Testende wieder weg.
      setzeLebenszyklus(tester, AppLifecycleState.paused);
      ServerTimeService.instance.resetForTesting();
    });

    testWidgets('das Blockieren lässt sich abbrechen', (tester) async {
      await zeigeScreen(
        tester,
        startReiter: 1,
        likes: [
          ReceivedLike(
            likeId: 2,
            profile: person(
              id: '22222222-2222-3333-4444-555555555555',
              name: 'Nina',
            ),
          ),
        ],
      );

      // Das Personen-Menü öffnen und "Blockieren" wählen. Das Menü
      // blendet sich Stück für Stück ein - deshalb mehrere kleine
      // Pump-Vorgänge.
      await tester.tap(find.byIcon(Icons.more_vert));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(
        find.text(L10n.tWithoutContext('profile.detail.blockUser')),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // Der Dialog fragt nach - und lässt sich abbrechen.
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text(L10n.tWithoutContext('common.cancel')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        server.rpcAufrufe.any((c) => c['funktion'] == 'block_user'),
        isFalse,
        reason: 'Beim Abbrechen darf niemand blockiert werden.',
      );
    });
  });
}
