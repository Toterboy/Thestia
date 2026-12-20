// Der Interessen-Screen: die gesendeten Likes (Abschnitt "Gesendet").
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/interests/parts/ownlikestabstate.dart 20 offene Zeilen.
// Die Liste war gezeigt, aber nicht bedienbar: das Zurücknehmen eines
// Likes (inklusive Fehlschlag), die Verifizierung, die Distanz, das
// Sendedatum und die Nachlade-Wege waren unbedeckt. Wer nur geliked
// hat, muss sehen, was mit seinem Like geschieht - und ihn zurücknehmen
// können.
//
// DER WEG: Der Screen läuft gegen den Ersatz-Server aus
// test/support/fake_supabase_server.dart, der Find-your-Match-Dienst
// gegen eine Hand-Attrappe. Das Zurücknehmen geht über die REST-
// Schnittstelle (DELETE auf 'likes') - der Ersatz-Server kann dort
// antworten oder schweigen.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein eigener Like zeigt Verifizierung, Distanz, Sendedatum und
//     Intro-Audio,
//   * zwei Likes werden getrennt dargestellt,
//   * ein fehlgeschlagenes Zurücknehmen bleibt sichtbar (nichts
//     verschwindet still),
//   * beim Ziehen und nach App-Rückkehr wird neu geladen.
//
// OFFEN: Die nicht-eingebetteten Zweige der Liste (eigener
// Leerzustand, eigener RefreshIndicator) bleiben unbedeckt - der
// Screen baut den Abschnitt IMMER eingebettet (embedded: true), ohne
// Lib-Änderung sind diese Zeilen nicht erreichbar.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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

/// Der Find-your-Match-Dienst als Ersatz - mit Zähler für die Abrufe.
class _FakeFindYourMatchService extends FindYourMatchService {
  _FakeFindYourMatchService(super.client);

  /// Die eigenen (gesendeten) Likes.
  List<ReceivedLike> eigeneLikes = const [];

  /// Wie oft wurden die eigenen Likes abgerufen?
  int eigeneAufrufe = 0;

  @override
  Future<List<ReceivedLike>> listMyLikes() async {
    eigeneAufrufe++;
    return eigeneLikes;
  }

  @override
  Future<List<ReceivedLike>> listReceivedLikes() async => const [];

  @override
  Future<List<MatchWithState>> listMatchesWithState() async => const [];

  @override
  Future<void> respondToLike(int likeId, {required bool accept}) async {}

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
  bool verifiziert = false,
  String? introAudio,
}) => UserProfile(
  id: id,
  name: name,
  bio: 'Liest gern',
  isVerified: verifiziert,
  distanceKm: distanz,
  introAudioPath: introAudio,
  birthDate: DateTime(DateTime.now().year - alter, 5, 4),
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
    // ANGEMELDET: Ohne Sitzung weiß der Screen nicht, wessen Like das
    // ist - das Zurücknehmen ginge dann gar nicht.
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
    server.fehlerAntworten.clear();
    server.antwortetMitFehler = false;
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

  /// Baut den Interessen-Screen und klappt den Abschnitt "Gesendet" auf.
  Future<_FakeFindYourMatchService> zeigeScreen(
    WidgetTester tester, {
    List<ReceivedLike> likes = const [],
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final service = _FakeFindYourMatchService(
      supabase.Supabase.instance.client,
    );
    service.eigeneLikes = likes;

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

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(_FakeLocalStorage()),
          findYourMatchServiceProvider.overrideWithValue(service),
        ],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await pumpFrames(tester);

    // "Gesendet" aufklappen - die Listen sind zugeklappte Blasen.
    await tester.tap(find.text(L10n.tWithoutContext('interests.tabSent')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    return service;
  }

  group('Die gesendeten Likes', () {
    testWidgets('zeigen Verifizierung, Distanz, Datum und Intro-Audio', (
      tester,
    ) async {
      final mira = person(
        name: 'Mira',
        verifiziert: true,
        distanz: 12,
        introAudio: '/tmp/mira.m4a',
      );
      await zeigeScreen(
        tester,
        likes: [
          // VOR DREI TAGEN gesendet: das Datum steht als solches da.
          ReceivedLike(
            likeId: 1,
            profile: mira,
            createdAt: DateTime.now().subtract(const Duration(days: 3)),
          ),
          ReceivedLike(
            likeId: 2,
            profile: person(
              id: '22222222-2222-3333-4444-555555555555',
              name: 'Nina',
            ),
          ),
        ],
      );

      expect(tester.takeException(), isNull);
      // Beide Likes stehen da - getrennt voneinander.
      expect(find.textContaining('Mira'), findsOneWidget);
      expect(find.textContaining('Nina'), findsOneWidget);
      // Die Verifizierung ist sichtbar (NUTZERWUNSCH 31.10.2026).
      expect(
        find.byIcon(Icons.verified),
        findsOneWidget,
        reason: 'Die Verifizierung muss in der Liste sichtbar sein.',
      );
      // Die Distanz steht bei der Person.
      expect(
        find.textContaining(mira.distanceLabel(L10n.tWithoutContext)),
        findsOneWidget,
      );
      // Das Sendealter steht als Zeitspanne da (nicht als Rohdatum).
      expect(
        find.textContaining('Tagen gesendet'),
        findsOneWidget,
        reason: 'Der Nutzer soll sehen, wann der Like rausging.',
      );
      // Und das Intro-Audio ist erreichbar.
      expect(find.byType(IntroAudioPlayer), findsOneWidget);
    });

    testWidgets('ein fehlgeschlagenes Zurücknehmen bleibt sichtbar', (
      tester,
    ) async {
      // DER SERVER SCHWEIGT: das DELETE auf 'likes' scheitert.
      server.fehlerAntworten['/rest/v1/likes'] = (
        status: 500,
        body: '{"message":"Serverfehler"}',
      );
      await zeigeScreen(
        tester,
        likes: [
          ReceivedLike(
            likeId: 1,
            profile: person(
              name: 'Mira',
              id: '11111111-2222-3333-4444-555555555555',
            ),
          ),
        ],
      );

      // Das Personen-Menü öffnen und "Like zurückziehen" wählen. Das
      // Menü blendet sich Stück für Stück ein - deshalb mehrere kleine
      // Pump-Vorgänge.
      await tester.tap(find.byIcon(Icons.more_vert));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(
        find.text(L10n.tWithoutContext('interests.likeWithdrawTooltip')),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(tester.takeException(), isNull);
      // Der Like ist NICHT verschwunden - sonst dächte der Nutzer, er
      // sei zurückgenommen, obwohl er beim Server weiter besteht.
      expect(
        find.textContaining('Mira'),
        findsOneWidget,
        reason:
            'Nach einem Fehlschlag darf die Zeile nicht still '
            'verschwinden.',
      );
      expect(
        find.text(L10n.tWithoutContext('interests.likeWithdrawn')),
        findsNothing,
        reason: 'Ohne Erfolg darf keine Erfolgsmeldung erscheinen.',
      );
    });

    testWidgets('das Ziehen lädt die eigenen Likes neu', (tester) async {
      final dienst = await zeigeScreen(
        tester,
        likes: [ReceivedLike(likeId: 1, profile: person(name: 'Mira'))],
      );
      final vorher = dienst.eigeneAufrufe;

      await tester.fling(
        find.textContaining('Mira'),
        const Offset(0, 300),
        900,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 700));

      expect(tester.takeException(), isNull);
      expect(
        dienst.eigeneAufrufe,
        greaterThan(vorher),
        reason: 'Beim Ziehen müssen die eigenen Likes neu geladen werden.',
      );
    });

    testWidgets('nach der App-Rückkehr wird neu geladen', (tester) async {
      final dienst = await zeigeScreen(
        tester,
        likes: [ReceivedLike(likeId: 1, profile: person(name: 'Mira'))],
      );
      final vorher = dienst.eigeneAufrufe;

      // Erst in den Hintergrund ...
      setzeLebenszyklus(tester, AppLifecycleState.paused);
      // ... und zurück: ein anderes Gerät könnte Likes geändert haben.
      setzeLebenszyklus(tester, AppLifecycleState.resumed);
      await pumpFrames(tester);
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      expect(
        dienst.eigeneAufrufe,
        greaterThan(vorher),
        reason:
            'Bei der Rückkehr müssen die eigenen Likes neu geladen '
            'werden.',
      );

      // AUFRÄUMEN: Der Zeit-Dienst startet bei "Rückkehr" einen
      // Perioden-Timer - der muss vor dem Testende wieder weg.
      setzeLebenszyklus(tester, AppLifecycleState.paused);
      ServerTimeService.instance.resetForTesting();
    });
  });
}
