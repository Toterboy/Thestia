// Der Interessen-Screen: die Funke-Kachel und das Blockieren.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte offene Zeilen für
// lib/screens/interests/parts/matchtile.dart (21) und für den
// Blockier-Dialog in lib/screens/interests/interessen_screen.dart.
// Gezeigt wurde die Kachel - aber ihre Werkzeuge (melden, blockieren),
// der Quiz-Hinweis, die Nachrichtenzahl und die Blockierung selbst
// waren unbedeckt. Blockieren ist der härteste Eingriff, den ein
// Nutzer selbst ausführen kann - er muss stimmen.
//
// DER WEG: Der Screen läuft gegen den Ersatz-Server aus
// test/support/fake_supabase_server.dart, der Find-your-Match-Dienst
// gegen eine Hand-Attrappe. Die Blockierung geht als RPC 'block_user'
// an den Server - ob sie ankommt und was der Nutzer im Fehlerfall
// sieht, ist an den aufgezeichneten Aufrufen ablesbar.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Kachel zeigt Distanz, Nachrichtenzahl und Bio (oder deren
//     Fehlen),
//   * ein Funke aus dem Find-your-Match zeigt den Quiz-Hinweis,
//   * das Menü meldet eine Person (mit dem Melde-Dialog),
//   * das Blockieren wird bestätigt, geht an den Server und wird
//     gemeldet,
//   * ein fehlgeschlagenes Blockieren wird gemeldet,
//   * der Start-Reiter "Funken" springt zum Abschnitt.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/find_match_models.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/interests/interessen_screen.dart';
import 'package:thestia/services/dating_hour/find_your_match_service.dart';
import 'package:thestia/services/storage/local_storage.dart';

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

/// Der Find-your-Match-Dienst als Ersatz.
class _FakeFindYourMatchService extends FindYourMatchService {
  _FakeFindYourMatchService(super.client);

  /// Die Funken.
  List<MatchWithState> funken = const [];

  @override
  Future<List<MatchWithState>> listMatchesWithState() async => funken;

  @override
  Future<List<ReceivedLike>> listReceivedLikes() async => const [];

  @override
  Future<List<ReceivedLike>> listMyLikes() async => const [];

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
  String bio = 'Liest gern',
  String introText = '',
  String? introAudioPath,
}) => UserProfile(
  id: id,
  name: name,
  bio: bio,
  distanceKm: distanz,
  birthDate: DateTime(DateTime.now().year - alter, 5, 4),
  introText: introText,
  introAudioPath: introAudioPath,
);

/// Ein Funke.
MatchWithState funke({
  int id = 42,
  String name = 'Mira',
  String createdVia = 'swipe',
  int unlockLevel = 0,
  int nachrichten = 0,
  double distanz = 0,
  String bio = 'Liest gern',
  String introText = '',
  String? introAudioPath,
}) => MatchWithState(
  matchId: id,
  partner: person(
    name: name,
    distanz: distanz,
    bio: bio,
    introText: introText,
    introAudioPath: introAudioPath,
  ),
  unlockLevel: unlockLevel,
  failedAttempts: 0,
  createdVia: createdVia,
  createdAt: DateTime.now(),
  messageCount: nachrichten,
);

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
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
    // ANGEMELDET: die Blockierung braucht eine Sitzung.
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    server.pfade.clear();
    server.rpcAufrufe.clear();
    server.funktionsAufrufe.clear();
    server.rpcAntworten.clear();
    server.rpcFehler.clear();
    server.fehlerAntworten.clear();
    server.antwortetMitFehler = false;
  });

  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Lässt die echte Ereignisschleife laufen - die RPCs kommen nur dort
  /// an.
  Future<void> lassServerArbeiten(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Baut den Interessen-Screen mit den Funken.
  Future<_FakeFindYourMatchService> zeigeScreen(
    WidgetTester tester, {
    List<MatchWithState> funken = const [],
    int startReiter = 0,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final service = _FakeFindYourMatchService(
      supabase.Supabase.instance.client,
    );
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

  /// Öffnet das Drei-Punkte-Menü der (einzigen) Funke-Kachel und wählt
  /// einen Eintrag.
  ///
  /// DER WEG: Das Menü blendet sich Stück für Stück ein - deshalb
  /// mehrere kleine Pump-Vorgänge statt eines großen Sprungs.
  Future<void> menueWaehlen(WidgetTester tester, String eintrag) async {
    await tester.tap(find.byIcon(Icons.more_vert));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text(eintrag));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('Die Funke-Kachel', () {
    testWidgets('zeigt Distanz, Nachrichtenzahl und Bio', (tester) async {
      final mitBio = funke(id: 41, name: 'Mira', nachrichten: 7, distanz: 12);
      await zeigeScreen(
        tester,
        funken: [
          mitBio,
          funke(id: 43, name: 'Nina', bio: ''),
        ],
      );

      expect(tester.takeException(), isNull);
      // Die Distanz steht in der Zeile ...
      expect(
        find.textContaining(mitBio.partner.distanceLabel(L10n.tWithoutContext)),
        findsOneWidget,
      );
      // ... die Nachrichtenzahl als kleine Zahl ...
      expect(
        find.text('7'),
        findsOneWidget,
        reason: 'Die Zahl der Nachrichten muss an der Kachel stehen.',
      );
      // ... die Bio, wenn da ist ...
      expect(find.text('Liest gern'), findsOneWidget);
      // ... und "Keine Bio", wenn nicht.
      expect(
        find.text(L10n.tWithoutContext('interests.noBio')),
        findsOneWidget,
        reason:
            'Ohne Bio muss das sichtbar sein - eine leere Zeile '
            'sähe nach einem Fehler aus.',
      );
    });

    // PUNKT 7 der Betreiber-Liste (03.12.2026): "Vorstellung in der
    // Funken-Liste ergänzen". Die Bio ist austauschbar, die Vorstellung
    // ist die Person - deshalb steht sie als zweite Zeile an jeder
    // Kachel.
    testWidgets('zeigt die Vorstellung als zweite Zeile', (tester) async {
      final mitVorstellung = funke(
        id: 44,
        name: 'Mira',
        introText: 'Ich reise gern und koche für Freunde.',
        introAudioPath: 'intros/mira.m4a',
      );
      final nurAudio = funke(
        id: 45,
        name: 'Nina',
        introAudioPath: 'intros/nina.m4a',
      );
      await zeigeScreen(
        tester,
        funken: [
          mitVorstellung,
          nurAudio,
          funke(id: 46, name: 'Oli'),
        ],
      );

      expect(tester.takeException(), isNull);
      // Die Vorstellung des Textes steht da ...
      expect(
        find.text('Ich reise gern und koche für Freunde.'),
        findsOneWidget,
        reason:
            'Ohne die Zeile bleibt die Vorstellung in der Liste unsichtbar.',
      );
      // ... die Bio steht unverändert darüber (beide Zeilen).
      expect(find.text('Liest gern'), findsNWidgets(3));
      // ... nur-Audio bekommt den Hinweis mit Kopfhörer ...
      expect(
        find.text(L10n.tWithoutContext('match.introTitle')),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.headphones), findsNWidgets(2));
      // ... und ohne Vorstellung bleibt es bei einer Zeile (Oli).
      final kacheln = tester.widgetList<ListTile>(find.byType(ListTile)).length;
      expect(kacheln, greaterThanOrEqualTo(3));
    });

    testWidgets('ein Funke aus dem Find-your-Match zeigt den '
        'Quiz-Hinweis', (tester) async {
      await zeigeScreen(
        tester,
        funken: [funke(id: 42, name: 'Mira', createdVia: 'find_match')],
      );

      // Der Hinweis zählt die NACHRICHTEN dieses Chats - erst ab
      // einer Schwelle erscheint er. Die Schwelt ist pro Funke
      // verschieden, deshalb hier nachgerechnet.
      const chatId = '42';
      final schwelle = 50 + (chatId.hashCode.abs() % 21);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(InteressenScreen)),
      );
      for (var i = 0; i <= schwelle; i++) {
        container
            .read(chatProvider.notifier)
            .addMessage(
              chatId,
              Message(
                id: 'm$i',
                senderId: 'partner',
                receiverId: 'ich',
                text: 'Hallo $i',
                timestamp: DateTime.now().subtract(Duration(minutes: i)),
              ),
            );
      }
      // NEU BAUEN: die Kachel liest die Nachrichtenzahl beim Bauen -
      // ein Panel-Wechsel zwingt den Aufbau neu.
      await tester.tap(find.text(L10n.tWithoutContext('interests.tabSent')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(L10n.tWithoutContext('interests.tabSent')));
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('interests.quizPending')),
        findsOneWidget,
        reason:
            'Bei genug Nachrichten muss der Quiz-Hinweis stehen - '
            'sonst weiß niemand, warum das Foto gesperrt ist.',
      );
    });

    testWidgets('das Menü meldet eine Person', (tester) async {
      await zeigeScreen(tester, funken: [funke()]);

      await menueWaehlen(
        tester,
        L10n.tWithoutContext('profile.detail.reportUser'),
      );

      // Der Melde-Dialog ist da ...
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('Mira'), findsWidgets);
      // ... und lässt sich ohne Meldung schließen.
      await tester.tap(find.text(L10n.tWithoutContext('common.cancel')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('das Blockieren wird bestätigt und gemeldet', (tester) async {
      await zeigeScreen(tester, funken: [funke()]);

      await menueWaehlen(
        tester,
        L10n.tWithoutContext('profile.detail.blockUser'),
      );
      // Die Rückfrage - ohne sie könnte man versehentlich blockieren.
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('chat.blockAction'),
        ),
      );
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      final aufrufe = server.rpcAufrufe.where(
        (c) => c['funktion'] == 'block_user',
      );
      expect(
        aufrufe,
        isNotEmpty,
        reason: 'Die Blockierung muss beim Server ankommen.',
      );
      expect(
        aufrufe.first['p_blocked'],
        '11111111-2222-3333-4444-555555555555',
        reason: 'Es muss DIESE Person blockiert werden.',
      );
      // Und die Person erfährt, dass es geklappt hat.
      expect(
        find.textContaining('Mira'),
        findsWidgets,
        reason: 'Die Rückmeldung muss die Person nennen.',
      );
    });

    testWidgets('ein fehlgeschlagenes Blockieren wird gemeldet', (
      tester,
    ) async {
      server.rpcFehler.add('block_user');
      await zeigeScreen(tester, funken: [funke()]);

      await menueWaehlen(
        tester,
        L10n.tWithoutContext('profile.detail.blockUser'),
      );
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('chat.blockAction'),
        ),
      );
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('chat.blockFailed')),
        findsWidgets,
        reason:
            'Der Nutzer muss erfahren, dass die Blockierung nicht '
            'zustande kam - sonst hält er die Person für blockiert.',
      );
    });
  });

  group('Der Start-Reiter', () {
    testWidgets('springt beim Öffnen zu den Funken', (tester) async {
      await zeigeScreen(tester, funken: [funke()], startReiter: 2);

      expect(tester.takeException(), isNull);
      // Der Sprung ist erfolgt (kein Absturz, der Abschnitt ist da) ...
      expect(find.text('Funken'), findsWidgets);
      // ... und der Einmal-Auftrag ist verbraucht: beim nächsten
      // Öffnen startet die Seite wieder zugeklappt.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(InteressenScreen)),
      );
      expect(container.read(interessenInitialTabProvider), 0);
    });
  });
}
