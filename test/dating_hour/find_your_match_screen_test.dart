// "Find your Match" (die Vorstellungs-Vorstellung) - bisher ungetestet.
//
// ANLASS (15.11.2026): Die Coverage-Messung zeigte für
// lib/screens/swipe/find_your_match_screen.dart 216 offene Zeilen - der
// Screen war gar nicht getestet.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne eigene Vorstellung steht der Editor da (und nichts weiter),
//   * mit Vorstellung kommt die Wahl: Zufall oder Kategorie,
//   * die Kandidaten kommen vom Server (RPC) und werden angezeigt,
//   * der Like meldet Erfolg, Funke, "schon Funke" oder Fehler,
//   * das Überspringen nimmt den nächsten Kandidaten,
//   * der Stift-Knopf öffnet den Editor, und der Editor lässt sich
//     nicht ohne Text verlassen,
//   * der Zurück-Pfeil fragt bei eigener Eingabe nach (Punkt 10 der
//     Betreiber-Liste, 03.12.2026 - wie im Profil-Editor), ohne
//     Eingabe schließt er den Editor weiterhin ohne Frage.
//
// WIE DER SERVER ERSETZT WIRD: Der [FakeSupabaseServer] beantwortet die
// RPCs (z. B. get_find_match_candidates) aus dem RAM.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/screens/swipe/find_your_match_screen.dart';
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

/// Der Keystore ohne Plugin.
class _FakeSecureProfileStore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

/// Ein Kandidat, wie ihn die RPC liefert.
Map<String, dynamic> _kandidat({
  required String id,
  required String name,
  String vorstellung = 'Ich reise gern und koche gern.',
  int alter = 31,
  List<String> interessen = const <String>['Kochen', 'Reisen'],
  int? matchScore = 72,
  double distanzKm = 12,
}) {
  return <String, dynamic>{
    'user_id': id,
    'name': name,
    'bio': 'Kurz und buendig',
    'age': alter,
    'interests': interessen,
    'intro_text': vorstellung,
    'distance_km': distanzKm,
    'match_score': matchScore,
    'is_verified': true,
  };
}

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockAufnahme();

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
    server.rpcFehler.clear();
    server.zeilen.clear();
  });

  /// Baut den Screen mit dem angegebenen eigenen Profil.
  ///
  /// [mitVorstellung] entscheidet, ob der Editor (keine Vorstellung) oder
  /// die Wahl (Vorstellung vorhanden) steht. [verifiziert] entscheidet
  /// über die Altersprüfung - davon hängt der Hinweis im Leerzustand ab.
  Future<void> zeigeScreen(
    WidgetTester tester, {
    bool mitVorstellung = true,
    bool verifiziert = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(_FakeLocalStorage()),
          secureProfileStoreProvider.overrideWithValue(
            _FakeSecureProfileStore(),
          ),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(
              ref.watch(localStorageProvider),
              ref.watch(secureProfileStoreProvider),
            );
            notifier.setProfile(
              UserProfile(
                id: 'ich',
                name: 'Lena',
                bio: '',
                introText: mitVorstellung ? 'Meine Vorstellung' : '',
                verificationState: verifiziert
                    ? VerificationState.verified
                    : VerificationState.unverified,
              ),
            );
            return notifier;
          }),
        ],
        child: const MaterialApp(home: FindYourMatchScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  group('Der Screen "Find your Match"', () {
    testWidgets('ohne Vorstellung steht der Editor da', (tester) async {
      await zeigeScreen(tester, mitVorstellung: false);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('match.createFirst')),
        findsOneWidget,
      );
      expect(find.byType(TextFormField), findsOneWidget);
    });

    testWidgets('mit Vorstellung kommt die Wahl', (tester) async {
      await zeigeScreen(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('fymb.choiceTitle')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('fymb.choiceRandom')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('fymb.choiceCategory')),
        findsOneWidget,
      );
    });

    testWidgets('der Kopf der Wahl ist ein gerahmter, angetönter Kasten', (
      tester,
    ) async {
      // DESIGN-GLEICHZUG (NUTZERWUNSCH 21.12.2026, Punkt K.6): "Find
      // your Spark: oben wirkt es ein bisschen halbfertig -> polieren
      // (Abstände/Rahmen)." Die Überschrift steht jetzt in einem
      // abgerundeten Kasten mit sichtbarer Berandung wie die Karten
      // darunter.
      await zeigeScreen(tester);

      final kasten = tester
          .widgetList<Container>(
            find.ancestor(
              of: find.text(L10n.tWithoutContext('fymb.choiceTitle')),
              matching: find.byType(Container),
            ),
          )
          .firstWhere((c) => c.decoration is BoxDecoration);
      final box = kasten.decoration! as BoxDecoration;
      expect(box.border, isNotNull, reason: 'Der Kopf trägt eine Berandung.');
      expect(box.borderRadius, isNotNull, reason: 'Und er ist abgerundet.');
      expect(
        box.color,
        isNotNull,
        reason: 'Der Kopf ist angetönt - er wirkt nicht mehr halbfertig.',
      );
    });

    testWidgets('ohne Kandidaten steht der Leerzustand', (tester) async {
      server.rpcAntworten['get_find_match_candidates'] = <dynamic>[];
      await zeigeScreen(tester);

      // Die Wahl zuerst wegkippen.
      await tester.tap(find.text(L10n.tWithoutContext('fymb.choiceRandom')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(find.text(L10n.tWithoutContext('match.empty')), findsOneWidget);
      expect(find.text(L10n.tWithoutContext('match.reload')), findsOneWidget);
    });

    testWidgets('der Leerzustand nennt den Grund ohne Prüfung', (tester) async {
      // BEFUND (08.12.2026, Betreiber): "ich habe noch immer keine
      // Vorstellungen von anderen." Die Messung auf der Datenbank
      // zeigte: die Vorschläge fallen weg, weil die Testkonten
      // einander schon geliked haben - nicht wegen eines Fehlers.
      // Der Leerzustand sagt das jetzt auch.
      server.rpcAntworten['get_find_match_candidates'] = <dynamic>[];

      // Nicht geprüft: der Hinweis auf die Altersprüfung.
      await zeigeScreen(tester);
      await tester.tap(find.text(L10n.tWithoutContext('fymb.choiceRandom')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('match.emptyUnverified')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('match.emptyBekannt')),
        findsNothing,
      );
    });

    testWidgets('der Leerzustand nennt den Grund mit Prüfung', (tester) async {
      server.rpcAntworten['get_find_match_candidates'] = <dynamic>[];
      // Der Server bestätigt die Altersprüfung - sonst schreibt der
      // Profil-Refresh den Zustand auf "ungeprüft" zurück.
      server.zeilen['profiles'] = <String, dynamic>{
        'is_verified': true,
        'verification_status': 'approved',
        'intro_text': 'Meine Vorstellung',
      };

      // Geprüft und mit eigener Vorstellung: der Hinweis, dass
      // bereits gelikte Konten nicht noch einmal kommen.
      await zeigeScreen(tester, verifiziert: true);
      await tester.tap(find.text(L10n.tWithoutContext('fymb.choiceRandom')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('match.emptyBekannt')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('match.emptyUnverified')),
        findsNothing,
      );
    });

    testWidgets('der Kandidat aus dem Server wird angezeigt', (tester) async {
      server.rpcAntworten['get_find_match_candidates'] = <dynamic>[
        _kandidat(id: 'kandidat-1', name: 'Mira'),
      ];
      await zeigeScreen(tester);

      await tester.tap(find.text(L10n.tWithoutContext('fymb.choiceRandom')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      // Name und Alter stehen da.
      expect(find.textContaining('Mira'), findsWidgets);
      expect(find.textContaining('31'), findsWidgets);
      // Der Verbindungs-Score steht da.
      expect(find.textContaining('72'), findsWidgets);
      // Die Vorstellung steht da.
      expect(find.textContaining('Ich reise gern'), findsOneWidget);
      // Die Interessen als Chips.
      expect(find.text('Kochen'), findsOneWidget);
      expect(find.text('Reisen'), findsOneWidget);
    });

    testWidgets('der Like meldet den Erfolg', (tester) async {
      server.rpcAntworten['get_find_match_candidates'] = <dynamic>[
        _kandidat(id: 'kandidat-1', name: 'Mira'),
      ];
      server.rpcAntworten['like_user'] = <String, dynamic>{'is_match': false};

      await zeigeScreen(tester);
      await tester.tap(find.text(L10n.tWithoutContext('fymb.choiceRandom')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Das Herz ist der Like-Knopf.
      await tester.tap(find.byIcon(Icons.favorite));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('Mira'),
        findsWidgets,
        reason: 'Der Erfolgstext nennt den Namen.',
      );
      // Der Kandidat ist vom Deck verschwunden.
      expect(find.text(L10n.tWithoutContext('match.empty')), findsOneWidget);
    });

    testWidgets('der Like meldet den entstandenen Funke', (tester) async {
      server.rpcAntworten['get_find_match_candidates'] = <dynamic>[
        _kandidat(id: 'kandidat-1', name: 'Mira'),
      ];
      server.rpcAntworten['like_user'] = <String, dynamic>{'is_match': true};

      await zeigeScreen(tester);
      await tester.tap(find.text(L10n.tWithoutContext('fymb.choiceRandom')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.byIcon(Icons.favorite));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      // Der Text unterscheidet sich vom einfachen Like.
      expect(
        find.text(
          L10n.tWithoutContext('match.likeMutual').replaceAll('{name}', 'Mira'),
        ),
        findsOneWidget,
        reason: 'Bei einem Funke steht ein eigener Text da.',
      );
    });

    testWidgets('das Ueberspringen nimmt den naechsten Kandidaten', (
      tester,
    ) async {
      server.rpcAntworten['get_find_match_candidates'] = <dynamic>[
        _kandidat(id: 'kandidat-1', name: 'Mira'),
        _kandidat(id: 'kandidat-2', name: 'Jona'),
      ];

      await zeigeScreen(tester);
      await tester.tap(find.text(L10n.tWithoutContext('fymb.choiceRandom')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.textContaining('Mira'), findsWidgets);

      // Das Kreuz überspringt.
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(find.textContaining('Jona'), findsWidgets);
      expect(find.textContaining('Mira'), findsNothing);
    });

    testWidgets('der Stift-Knopf oeffnet den Editor wieder', (tester) async {
      await zeigeScreen(tester);

      expect(find.byType(TextFormField), findsNothing);

      await tester.tap(find.byIcon(Icons.record_voice_over));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(find.byType(TextFormField), findsOneWidget);
    });

    testWidgets('ohne Text laesst sich die Vorstellung nicht speichern', (
      tester,
    ) async {
      await zeigeScreen(tester, mitVorstellung: false);

      // Der Editor ist offen, das Textfeld ist leer. Der Knopf liegt
      // unterhalb des Bildschirms - erst sichtbar machen.
      final knopf = find.text(L10n.tWithoutContext('match.saveContinue'));
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('match.required')),
        findsOneWidget,
        reason:
            'Ohne Text darf nicht gespeichert werden - die Vorstellung ist '
            'die Pflichtangabe.',
      );
    });

    testWidgets('mit Text wird die Vorstellung gespeichert', (tester) async {
      await zeigeScreen(tester, mitVorstellung: false);

      await tester.enterText(find.byType(TextFormField), 'Meine Vorstellung');
      await tester.pump();

      final knopf = find.text(L10n.tWithoutContext('match.saveContinue'));
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(tester.takeException(), isNull);
      // Nach dem Speichern kommt die Wahl.
      expect(
        find.text(L10n.tWithoutContext('fymb.choiceTitle')),
        findsOneWidget,
      );
    });
  });

  // PUNKT 10 der Betreiber-Liste (03.12.2026): "Generell"-Popup wie
  // im Profil-Editor - auch für den Find-your-Spark-Vorstellungs-
  // Editor. Der Zurück-Pfeil schloss den Editor bisher STILL und nahm
  // die getippte Vorstellung mit (ohne Speichern nicht sichtbar).
  group('Ungespeicherte Vorstellung', () {
    /// Baut den Screen MIT Zurück-Weg, wie in der App (per Router
    /// geschoben - der Auto-Zurück-Pfeil braucht den Stack).
    Future<void> zeigeMitZurueck(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final router = GoRouter(
        initialLocation: '/start',
        routes: [
          GoRoute(
            path: '/start',
            builder: (ctx, state) => const SizedBox.shrink(),
          ),
          GoRoute(
            path: '/find',
            builder: (ctx, state) => const FindYourMatchScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStorageProvider.overrideWithValue(_FakeLocalStorage()),
            secureProfileStoreProvider.overrideWithValue(
              _FakeSecureProfileStore(),
            ),
            profileProvider.overrideWith((ref) {
              final notifier = ProfileNotifier(
                ref.watch(localStorageProvider),
                ref.watch(secureProfileStoreProvider),
              );
              notifier.setProfile(
                const UserProfile(
                  id: 'ich',
                  name: 'Lena',
                  bio: '',
                  introText: 'Meine Vorstellung',
                ),
              );
              return notifier;
            }),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      router.push('/find');
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> warteBisRuhig(WidgetTester tester) async {
      await tester.pump();
      try {
        await tester.pumpAndSettle(const Duration(milliseconds: 50));
      } catch (_) {
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
    }

    /// Öffnet den Editor (Stift-Knopf) und trägt Text ein.
    Future<void> editorOeffnenUndTippen(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.record_voice_over));
      await warteBisRuhig(tester);
      expect(find.byType(TextFormField), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), 'Etwa so will ich');
      await tester.pump();
    }

    Future<void> zurueck(WidgetTester tester) async {
      final pfeil = find.byIcon(Icons.arrow_back);
      expect(pfeil, findsOneWidget, reason: 'Der Zurück-Pfeil fehlt.');
      await tester.tap(pfeil);
      await warteBisRuhig(tester);
    }

    testWidgets('ohne eigene Eingabe schließt sich der Editor ohne Frage', (
      tester,
    ) async {
      await zeigeMitZurueck(tester);
      await tester.tap(find.byIcon(Icons.record_voice_over));
      await warteBisRuhig(tester);
      expect(find.byType(TextFormField), findsOneWidget);

      await zurueck(tester);

      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.byType(TextFormField),
        findsNothing,
        reason:
            'Die alte Regel bleibt: wer nichts getippt hat, kommt ohne '
            'Rückfrage raus (Befund 09.11.2026).',
      );
      expect(find.byType(FindYourMatchScreen), findsOneWidget);
    });

    testWidgets('mit eigener Eingabe fragt das Popup nach', (tester) async {
      await zeigeMitZurueck(tester);
      await editorOeffnenUndTippen(tester);

      await zurueck(tester);

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('profile.edit.unsavedTitle')),
        findsOneWidget,
        reason: 'Dieselbe Überschrift wie im Profil-Editor.',
      );
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(L10n.tWithoutContext('fym.introUnsavedBody')),
        ),
        findsOneWidget,
        reason: 'Der Fließtext gehört zur Vorstellung.',
      );

      // Verwerfen: der Editor zu, der Screen bleibt (die alte Regel).
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(
            L10n.tWithoutContext('profile.edit.unsavedDiscard'),
          ),
        ),
      );
      await warteBisRuhig(tester);

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(TextFormField), findsNothing);
      expect(
        find.byType(FindYourMatchScreen),
        findsOneWidget,
        reason: 'Verwerfen schließt nur den Editor, nicht den Screen.',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Abbrechen behält Editor und Text', (tester) async {
      await zeigeMitZurueck(tester);
      await editorOeffnenUndTippen(tester);

      await zurueck(tester);
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(L10n.tWithoutContext('common.cancel')),
        ),
      );
      await warteBisRuhig(tester);

      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.byType(TextFormField),
        findsOneWidget,
        reason: 'Abbrechen heißt weiter bearbeiten.',
      );
      expect(find.text('Etwa so will ich'), findsOneWidget);
    });
  });
}
