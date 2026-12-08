// "Find your Match": die übrigen Wege (Sync, Like-Rückmeldungen, Editor).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/swipe/find_your_match_screen.dart 12 offene Zeilen - der
// gescheiterte Server-Sync der Vorstellung, die beiden übrigen
// Like-Rückmeldungen, die Kategorie-Karte, der Moduswechsel, das
// Abfangen des System-Zurück im Editor und die Anzeige-Zustände des
// Kandidaten (Audio-Vorstellung, keine Vorstellung) waren ungetestet.
//
// DER WEG: Der Ersatz-Server beantwortet die RPCs aus dem RAM; für den
// abgelehnten Like und den gescheiterten Sync gibt es eigene
// Fehlerantworten.
//
// WAS HIER GEPRÜFT WIRD:
//   * Scheitert der Server-Sync, ist die Vorstellung LOKAL trotzdem
//     gespeichert - der Weg geht weiter, der Fehler wird protokolliert,
//   * ein abgelehnter Like und ein bestehender Funke werden benannt,
//   * die Kategorie-Karte führt in die Kategorie-Sicht,
//   * der Moduswechsel bringt die Wahl zurück,
//   * das System-Zurück schließt nur den Editor (nicht den Screen),
//   * ein Kandidat mit Audio-Vorstellung zeigt den Abspieler, ein
//     Kandidat ohne Vorstellung sagt das.
//
// NICHT ERREICHBAR: Das Bundesland des Kandidaten (Zeilen 347/348) -
// die Fabrik UserProfile.fromPublicView liest den Schlüssel "state"
// nicht, der Wert ist im Deck immer leer.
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
import 'package:thestia/screens/swipe/find_your_match_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/widgets/profile/intro_audio_player.dart';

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

/// Ein Kandidat, wie ihn die RPC liefert.
///
/// HINWEIS: `state` (Bundesland) steht bewusst NICHT hier - die
/// Fabrik [UserProfile.fromPublicView] liest den Schlüssel nicht (siehe
/// den Bericht zum Test).
Map<String, dynamic> _kandidat({
  required String id,
  required String name,
  String vorstellung = 'Ich reise gern und koche gern.',
  String? audio,
  List<String> interessen = const <String>['Kochen', 'Reisen'],
}) {
  return <String, dynamic>{
    'user_id': id,
    'name': name,
    'bio': 'Kurz und bündig',
    'age': 31,
    'interests': interessen,
    'intro_text': vorstellung,
    'distance_km': 12,
    'match_score': 72,
    'is_verified': true,
    'intro_audio_path': ?audio,
  };
}

void main() {
  /// Der Ersatz-Server.
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockAufnahme();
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
    server.rpcAntworten.clear();
    server.rpcAufrufe.clear();
    server.rpcFehler.clear();
    server.fehlerAntworten.clear();
    server.antwortetMitFehler = false;
  });

  /// Baut den Screen mit dem angegebenen eigenen Profil.
  Future<void> zeigeScreen(
    WidgetTester tester, {
    bool mitVorstellung = true,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/find-your-match',
      routes: [
        GoRoute(
          path: '/find-your-match',
          builder: (context, state) => const FindYourMatchScreen(),
        ),
        GoRoute(
          path: AppRoutes.findYourMatchCategory,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Kategorie-Sicht'))),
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
              UserProfile(
                id: 'ich',
                name: 'Lena',
                bio: '',
                introText: mitVorstellung ? 'Meine Vorstellung' : '',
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
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Wartet, bis der Server geantwortet hat.
  Future<void> warteAufServer(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Kippt die Wahl weg und wartet auf die Kandidaten.
  Future<void> zeigeKandidaten(WidgetTester tester) async {
    await tester.tap(find.text(L10n.tWithoutContext('fymb.choiceRandom')));
    await tester.pump();
    await warteAufServer(tester);
  }

  group('Der Screen "Find your Match"', () {
    testWidgets('ein gescheiteter Server-Sync stoppt das Speichern nicht', (
      tester,
    ) async {
      server.fehlerAntworten['/rest/v1/profiles'] = (
        status: 400,
        body: '{"message":"Spalte unbekannt"}',
      );
      await zeigeScreen(tester, mitVorstellung: false);

      await tester.enterText(find.byType(TextFormField), 'Meine Vorstellung');
      await tester.pump();
      final knopf = find.text(L10n.tWithoutContext('match.saveContinue'));
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await warteAufServer(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('fymb.choiceTitle')),
        findsOneWidget,
        reason:
            'Die Vorstellung ist LOKAL gespeichert - ein störender Server '
            'darf den Nutzer nicht vor der Wahl blockieren.',
      );
      expect(
        server.schreibvorgaenge,
        isEmpty,
        reason: 'Der abgelehnte Schreibvorgang kam nicht an.',
      );
    });

    testWidgets('ein abgelehnter Like wird dem Nutzer gesagt', (tester) async {
      server.rpcAntworten['get_find_match_candidates'] = <dynamic>[
        _kandidat(id: 'kandidat-1', name: 'Mira'),
      ];
      server.rpcFehler.add('like_user');
      await zeigeScreen(tester);
      await zeigeKandidaten(tester);

      await tester.tap(find.byIcon(Icons.favorite));
      await tester.pump();
      await warteAufServer(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('match.likeFailed')),
        findsOneWidget,
        reason:
            'Ein Like, der nicht ankam, muss auffallen - sonst hält der '
            'Nutzer die andere Person für desinteressiert.',
      );
      // Der Kandidat bleibt stehen (der Like kann erneut versucht werden).
      expect(find.textContaining('Mira'), findsWidgets);
    });

    testWidgets('ein bestehender Funke wird benannt', (tester) async {
      server.rpcAntworten['get_find_match_candidates'] = <dynamic>[
        _kandidat(id: 'kandidat-1', name: 'Jona'),
      ];
      server.rpcAntworten['like_user'] = <String, dynamic>{
        'is_match': false,
        'already_matched': true,
      };
      await zeigeScreen(tester);
      await zeigeKandidaten(tester);

      await tester.tap(find.byIcon(Icons.favorite));
      await tester.pump();
      await warteAufServer(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(
          L10n.tWithoutContext(
            'match.likeAlreadyMatched',
          ).replaceAll('{name}', 'Jona'),
        ),
        findsOneWidget,
        reason:
            'Es gibt schon einen Funke - der Nutzer soll das erfahren, '
            'nicht zweimal denselben versuchen.',
      );
    });

    testWidgets('die Kategorie-Karte führt in die Kategorie-Sicht', (
      tester,
    ) async {
      await zeigeScreen(tester);

      await tester.tap(find.text(L10n.tWithoutContext('fymb.choiceCategory')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.text('Kategorie-Sicht'),
        findsOneWidget,
        reason:
            'Die zweite Art, jemanden kennenzulernen, muss erreichbar '
            'sein.',
      );
    });

    testWidgets('ein Kandidat mit Text-Vorstellung zeigt den Text', (
      tester,
    ) async {
      server.rpcAntworten['get_find_match_candidates'] = <dynamic>[
        _kandidat(
          id: 'kandidat-1',
          name: 'Mira',
          vorstellung: 'Ich reise gern und koche gern.',
          audio: null,
        ),
      ];
      await zeigeScreen(tester);
      await zeigeKandidaten(tester);

      expect(
        find.text('Ich reise gern und koche gern.'),
        findsOneWidget,
        reason:
            'Betreiberbefund (07.12.2026): "die Vorstellungen von '
            'anderen werden nicht angezeigt" - die Karte zeigt den '
            'Text der Vorstellung, sobald der Server ihn liefert.',
      );
    });

    testWidgets('ohne Altersprüfung erklärt der Leer-Zustand den Grund', (
      tester,
    ) async {
      server.rpcAntworten['get_find_match_candidates'] = <dynamic>[];
      await zeigeScreen(tester);
      await zeigeKandidaten(tester);

      expect(
        find.text(L10n.tWithoutContext('match.emptyUnverified')),
        findsOneWidget,
        reason:
            'Betreiberbefund (08.12.2026): "die Vorstellungen von '
            'anderen laden nicht". Der Server liefert ohne bestandene '
            'Altersprüfung bewusst keine Vorschläge (Migration 156: '
            'beide Seiten müssen geprüft sein) - das steht jetzt da, '
            'statt dass die Liste still leer bleibt.',
      );
    });

    testWidgets('der Zurück-Pfeil bringt die Wahl zurück', (tester) async {
      server.rpcAntworten['get_find_match_candidates'] = <dynamic>[
        _kandidat(id: 'kandidat-1', name: 'Mira'),
      ];
      await zeigeScreen(tester);
      await zeigeKandidaten(tester);

      expect(find.text(L10n.tWithoutContext('fymb.choiceTitle')), findsNothing);
      // BEFUND (07.12.2026): der Wechsel-Knopf rechts ist weg - der
      // Zurück geht eine Ebene zurück (Deck -> Wahl). Im Test gibt es
      // keine AppBar-Zurück-Taste (der Screen ist dort die Startseite),
      // deshalb derselbe Weg wie dort: Navigator.maybePop.
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      await nav.maybePop();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('fymb.choiceTitle')),
        findsOneWidget,
        reason:
            'Der Zurück-Pfeil geht nur EINE Ebene zurück: vom Deck in '
            'die Wahl - nicht gleich raus aus Find your Spark.',
      );
    });

    testWidgets('das System-Zurück schließt nur den Editor', (tester) async {
      await zeigeScreen(tester, mitVorstellung: false);
      expect(find.byType(TextFormField), findsOneWidget);

      // DAS SYSTEM-ZURÜCK (Wischen vom Rand): Der Screen fängt es ab
      // und schließt NUR den Editor.
      await tester.binding.handlePopRoute();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        find.byType(TextFormField),
        findsNothing,
        reason:
            'Der Editor ist kein eigener Screen - das Zurück darf ihn '
            'schließen, den Screen aber stehen lassen.',
      );
      expect(
        find.text(L10n.tWithoutContext('match.empty')),
        findsOneWidget,
        reason:
            'Ohne eigene Vorstellung und ohne Kandidaten steht der '
            'Leerzustand da (nicht ein leeres Wortlos).',
      );
    });

    testWidgets('ein Kandidat mit Audio-Vorstellung zeigt den Abspieler', (
      tester,
    ) async {
      server.rpcAntworten['get_find_match_candidates'] = <dynamic>[
        _kandidat(
          id: 'kandidat-1',
          name: 'Mira',
          audio: 'partner-1/audio/intro.m4a',
        ),
      ];
      await zeigeScreen(tester);
      await zeigeKandidaten(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.byType(IntroAudioPlayer),
        findsOneWidget,
        reason:
            'Wer eine Audio-Vorstellung hinterlegt hat, soll sie anhören '
            'können.',
      );
    });

    testWidgets('ein Kandidat ohne Vorstellung sagt das', (tester) async {
      server.rpcAntworten['get_find_match_candidates'] = <dynamic>[
        _kandidat(id: 'kandidat-1', name: 'Jona', vorstellung: ''),
      ];
      await zeigeScreen(tester);
      await zeigeKandidaten(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('match.noIntro')),
        findsOneWidget,
        reason:
            'Eine leere Stelle sieht nach Fehler aus - die App sagt, dass '
            'keine Vorstellung da ist.',
      );
      expect(find.byType(IntroAudioPlayer), findsNothing);
    });
  });
}
