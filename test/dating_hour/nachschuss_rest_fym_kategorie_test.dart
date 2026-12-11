// "Find your Spark" nach Kategorie: die übrigen Wege.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/swipe/find_your_match_category_screen.dart 11 offene
// Zeilen - die drei Rückmeldungen des Likes (fehlgeschlagen, schon ein
// Funke, gesendet), das Verschieben der Altersspanne, das Wählen einer
// Kategorie und der Hinweis bei leerer Kategorie mit MENSCHEN in
// anderen waren ungetestet.
//
// DER WEG: Der Ersatz-Server beantwortet die RPCs aus dem RAM; für den
// abgelehnten Like gibt es den Fehler-Schalter (rpcFehler).
//
// WAS HIER GEPRÜFT WIRD:
//   * ein abgelehnter Like wird gesagt (stillschweigend verlorene
//     Likes waren der BEFUND des Betreibers),
//   * ein bestehender Funke wird benannt,
//   * ein gewöhnlicher Like kommt mit dem Namen an,
//   * die Altersspanne lässt sich verschieben,
//   * eine Kategorie lässt sich wählen,
//   * eine leere Kategorie nennt die anderen - mit ihren Zahlen.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/screens/swipe/find_your_match_category_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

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
  /// Der Ersatz-Server.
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
    server.rpcFehler.clear();
  });

  /// Zwei Kategorien, beide mit Menschen.
  void kategorienMitMenschen() {
    server.rpcAntworten['get_find_match_categories'] = <dynamic>[
      <String, dynamic>{'category': 'Musik', 'cnt': 3},
      <String, dynamic>{'category': 'Gaming', 'cnt': 4},
    ];
  }

  /// Ein Kandidat in der gewählten Kategorie.
  void kandidat({String name = 'Mira'}) {
    server.rpcAntworten['get_find_match_by_category'] = <dynamic>[
      <String, dynamic>{
        'user_id': 'partner-1',
        'name': name,
        'age': 28,
        'intro_text': 'Liest gern',
      },
    ];
  }

  /// Baut den Bildschirm.
  Future<void> zeigeScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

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
        child: MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: const FindYourMatchCategoryScreen(),
        ),
      ),
    );
    await tester.pump();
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

  /// Tippt auf den Like-Knopf und wartet auf die Rückmeldung.
  Future<void> tippeLike(WidgetTester tester) async {
    await tester.tap(find.text(L10n.tWithoutContext('fymb.like')));
    await tester.pump();
    await warteAufServer(tester);
  }

  group('Der Like nach Kategorie', () {
    testWidgets('ein abgelehnter Like wird dem Nutzer gesagt', (tester) async {
      kategorienMitMenschen();
      kandidat();
      server.rpcFehler.add('like_user');

      await zeigeScreen(tester);
      await warteAufServer(tester);
      await tippeLike(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('match.likeFailed')),
        findsOneWidget,
        reason:
            'Ein Like, das nicht ankam, muss auffallen - sonst hält der '
            'Nutzer die andere Person für desinteressiert.',
      );
    });

    testWidgets('ein bestehender Funke wird benannt', (tester) async {
      kategorienMitMenschen();
      kandidat(name: 'Jona');
      server.rpcAntworten['like_user'] = <String, dynamic>{
        'is_match': false,
        'already_matched': true,
      };

      await zeigeScreen(tester);
      await warteAufServer(tester);
      await tippeLike(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(
          L10n.tWithoutContext('match.likeAlreadyMatched')
              .replaceAll('{name}', 'Jona'),
        ),
        findsOneWidget,
        reason:
            'Es gibt schon einen Funke - der Nutzer soll das erfahren '
            'statt zweimal denselben Funken zu versuchen.',
      );
    });

    testWidgets('ein gewöhnlicher Like kommt mit dem Namen an', (tester) async {
      kategorienMitMenschen();
      kandidat();
      server.rpcAntworten['like_user'] = <String, dynamic>{'is_match': false};

      await zeigeScreen(tester);
      await warteAufServer(tester);
      await tippeLike(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(
          L10n.tWithoutContext('match.liked').replaceAll('{name}', 'Mira'),
        ),
        findsOneWidget,
        reason: 'Der Nutzer soll wissen, wem er Likes geschickt hat.',
      );
    });
  });

  group('Das Stöbern', () {
    testWidgets('die Altersspanne lässt sich verschieben', (tester) async {
      kategorienMitMenschen();
      server.rpcAntworten['get_find_match_by_category'] = <dynamic>[];

      await zeigeScreen(tester);
      await warteAufServer(tester);

      final minVorher = tester.widget<Slider>(find.byType(Slider).first).value;
      await tester.drag(find.byType(Slider).first, const Offset(120, 0));
      await tester.pump();
      await warteAufServer(tester);

      expect(tester.takeException(), isNull);
      final minDanach = tester.widget<Slider>(find.byType(Slider).first).value;
      expect(
        minDanach,
        greaterThan(minVorher),
        reason:
            'Der Regler muss die Spanne ändern - sonst kann niemand das '
            'Alter der Kandidaten begrenzen.',
      );
    });

    testWidgets('eine Kategorie lässt sich wählen', (tester) async {
      kategorienMitMenschen();
      server.rpcAntworten['get_find_match_by_category'] = <dynamic>[];

      await zeigeScreen(tester);
      await warteAufServer(tester);

      // Die erste Kategorie ist vorgewählt - die zweite wird gekippt.
      await tester.tap(find.text('Gaming (4)'));
      await tester.pump();
      await warteAufServer(tester);

      expect(tester.takeException(), isNull);
      final chip = tester.widget<ChoiceChip>(
        find.ancestor(
          of: find.text('Gaming (4)'),
          matching: find.byType(ChoiceChip),
        ),
      );
      expect(
        chip.selected,
        isTrue,
        reason: 'Die getippte Kategorie muss als gewählt erscheinen.',
      );
      expect(
        server.rpcAufrufe.any(
          (c) => c['funktion'] == 'get_find_match_by_category',
        ),
        isTrue,
        reason: 'Die Kandidaten der gewählten Kategorie kommen vom Server.',
      );
    });

    testWidgets('eine leere Kategorie nennt die anderen mit Zahlen', (
      tester,
    ) async {
      kategorienMitMenschen();
      // IN KEINER Kategorie gibt es Kandidaten - aber in der anderen
      // Kategorie sind Menschen (die Zahlen kommen von den Kategorien).
      server.rpcAntworten['get_find_match_by_category'] = <dynamic>[];

      await zeigeScreen(tester);
      await warteAufServer(tester);

      // Die erste Kategorie (Musik) ist vorgewählt - der Hinweis nennt
      // die andere.
      final erwartet = L10n.tWithoutContext('fymb.emptyOther')
          .replaceAll('{kategorie}', 'Musik')
          .replaceAll('{liste}', 'Gaming (4)');
      expect(
        find.text(erwartet),
        findsOneWidget,
        reason:
            'Eine leere Kategorie ist keine Sackgasse - der Hinweis muss '
            'sagen, wo anders Menschen sind (mit Zahl).',
      );

      // Und das Wählen der anderen Kategorie (dort ebenfalls leer).
      await tester.tap(find.text('Gaming (4)'));
      await tester.pump();
      await warteAufServer(tester);

      final zweitErwartet = L10n.tWithoutContext('fymb.emptyOther')
          .replaceAll('{kategorie}', 'Gaming')
          .replaceAll('{liste}', 'Musik (3)');
      expect(
        find.text(zweitErwartet),
        findsOneWidget,
        reason:
            'Nach dem Wählen zeigt der Hinweis die jetzt gewählte Kategorie '
            'und die andere mit ihrer Zahl.',
      );
    });
  });
}
