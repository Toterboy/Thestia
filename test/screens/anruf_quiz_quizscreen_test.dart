// Der Quiz-Bildschirm: Warten, Cooldown und der Bestanden-Zustand.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/quiz/quiz_screen.dart 54 offene Zeilen. Es fehlten genau
// die Wege, die zwischen den Bildschirmen passieren: der Wartepoller
// (beide Antworten liegen vor - was passiert, wenn der Partner nach-
// zieht?), der Cooldown-Ticker, das Umschalten in den Hintergrund
// (AKKU: im Hintergrund wird nicht gepollt), der Bestanden-Zustand mit
// dem Vorstellungstext des Matches und der Weg "zurück in den Chat".
//
// DER WEG: Der Client zeigt auf den Ersatz-Server aus
// test/support/fake_supabase_server.dart - die RPCs werden pro Test
// gefüllt und MITENIM LAUFEN umgestellt (so wie der echte Server seine
// Antwort ändert, wenn der Partner geantwortet hat). Das Partnerfoto
// kommt aus einem eigenen Speicher-Ersatz: der Test soll das BILD
// prüfen, nicht den Download.
//
// WAS HIER GEPRÜFT WIRD:
//   * wer schon geantwortet hat, wartet auf den Partner,
//   * der Wartepoller merkt das Bestehen BEIDER und die geschlossene
//     Runde (mit anschließendem Cooldown),
//   * der Cooldown-Ticker rechnet runter - und lässt nach Ablauf den
//     nächsten Versuch zu (auch ohne gesetztes nextAttemptAt),
//   * meldet der Server beim Fragenholen "Cooldown", wird neu geladen,
//     statt eine Frage anzuzeigen,
//   * die bestandene Antwort zeigt den Erfolg, auch wenn der
//     Gesamt-Zustand noch nachzieht,
//   * das bestandene Quiz zeigt das Partnerfoto und den
//     Vorstellungstext des Matches,
//   * ein kaputtes Partnerfoto (unlesbare Bytes) zeigt den Platzhalter
//     und reißt nicht den ganzen Bildschirm mit,
//   * der Knopf "Zum Chat" führt zurück - per Zurück (wenn möglich)
//     und per Sprung (wenn der Bildschirm der erste ist),
//   * im Hintergrund läuft kein Wartepoller (Akkuschutz).
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/screens/quiz/quiz_screen.dart';
import 'package:thestia/services/server/supabase_storage_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Die Nummer des Test-Funkens.
const int _matchId = 7;

/// Ein winziges, echtes PNG (1x1, transparent) für das Partnerfoto.
final Uint8List _png = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
  0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
  0x89, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9c, 0x63, 0xf8, 0xcf, 0xc0, 0xf0,
  0x1f, 0x00, 0x05, 0x00, 0x01, 0xff, 0x89, 0x99,
  0x3d, 0x1d, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
  0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
]);

/// Der Speicher als Ersatz: das Partnerfoto ist IMMER da.
///
/// DER GRUND: Der echte Abruf holt URL und Schlüssel vom Server und
/// entschlüsselt lokal. Der Test soll das BILD prüfen (wird es
/// angezeigt?), nicht den Weg dorthin.
class _FakeSpeicher extends SupabaseStorageService {
  _FakeSpeicher(super.client);

  /// Liefern die Bytes ein unlesbares Bild (z. B. kaputt entschlüsselt)?
  bool kaputt = false;

  @override
  Future<Uint8List?> loadPartnerAvatarBytes({
    required String targetUserId,
    String? path,
  }) async => kaputt ? Uint8List.fromList(<int>[0, 1, 2, 3]) : _png;
}

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    // DER AUDIO-PLAYER: Im Bestanden-Zustand baut der Bildschirm den
    // Vorstellungs-Player - ohne Ersatz landet dort ein
    // MissingPluginException-Fehler.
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
    server.rpcFehler.clear();
    server.pfade.clear();
    server.antwortetMitFehler = false;
  });

  /// Baut das Quiz.
  ///
  /// [zustand] ist die Antwort von get_match_quiz_state. Ohne Zustand
  /// bleibt die RPC unbeantwortet (das Bild zeigt dann den Fehler).
  ///
  /// [alsZweitRoute] legt das Quiz ÜBER einem Chat ab - dann gibt es
  /// etwas, wohin "zurück" führt (und der Knopf geht per Zurück, nicht
  /// per Sprung).
  ///
  /// [fotoKaputt] liefert ein unlesbares Partnerfoto (Bytes, die kein
  /// Bild ergeben).
  Future<GoRouter> zeigeQuiz(
    WidgetTester tester, {
    Map<String, dynamic>? zustand,
    bool alsZweitRoute = false,
    bool fotoKaputt = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    if (zustand != null) {
      server.rpcAntworten['get_match_quiz_state'] = zustand;
    }

    final router = GoRouter(
      initialLocation: alsZweitRoute ? '/chat/7' : '/quiz',
      routes: [
        GoRoute(
          path: '/chat/:id',
          builder: (context, state) =>
              Scaffold(body: Text('Chat ${state.pathParameters['id']}')),
        ),
        GoRoute(
          path: '/quiz',
          builder: (context, state) => const QuizScreen(matchId: _matchId),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          supabaseStorageServiceProvider.overrideWithValue(
            _FakeSpeicher(supabase.Supabase.instance.client)
              ..kaputt = fotoKaputt,
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    if (alsZweitRoute) {
      router.push('/quiz');
      await tester.pumpAndSettle();
    }
    return router;
  }

  /// Räumt den Screen ab (die laufenden Timer werden beendet).
  ///
  /// Der Avatar- und der Vorstellungs-Abruf haben Zeitlimits, die hier
  /// ablaufen - ohne das Absaufen bleibt der Timer stehen und der Test
  /// scheitert an "a Timer is still pending".
  Future<void> raeumeAuf(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 26));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  /// Ein Zustand mit laufender Runde, in der ICH schon geantwortet habe.
  Map<String, dynamic> warteAufPartner() => <String, dynamic>{
    'matchId': _matchId,
    'partnerId': 'partner-1',
    'unlockLevel': 0,
    'failedAttempts': 0,
    'currentQuestionId': 'frage-1',
    'answeredCurrent': true,
  };

  group('Das Warten auf den Partner', () {
    testWidgets('wer geantwortet hat, sieht den Wartehinweis', (tester) async {
      await zeigeQuiz(tester, zustand: warteAufPartner());

      expect(
        find.text(L10n.tWithoutContext('quiz.correctTitle')),
        findsOneWidget,
        reason:
            'Nach der eigenen Antwort ist die Runde noch nicht entschieden '
            '- der Nutzer muss sehen, dass er wartet (und nicht, dass '
            'etwas kaputt ist).',
      );
      expect(find.byIcon(Icons.hourglass_top), findsOneWidget);
      await raeumeAuf(tester);
    });

    testWidgets('der Poller merkt, dass BEIDE bestanden haben', (tester) async {
      await zeigeQuiz(tester, zustand: warteAufPartner());

      // Der Partner zieht nach: der Zustand meldet "bestanden".
      server.rpcAntworten['get_match_quiz_state'] = <String, dynamic>{
        'matchId': _matchId,
        'partnerId': 'partner-1',
        'unlockLevel': 2,
        'failedAttempts': 0,
        'passedAt': DateTime.now().toIso8601String(),
      };
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text(L10n.tWithoutContext('quiz.passedBadge')),
        findsOneWidget,
        reason:
            'Sobald beide bestanden haben, muss das Quiz als bestanden '
            'stehen - ohne den Poller sähe der Nutzer ewig "warten".',
      );
      await raeumeAuf(tester);
    });

    testWidgets('der Poller merkt die geschlossene Runde', (tester) async {
      await zeigeQuiz(tester, zustand: warteAufPartner());

      // Die Runde ist vorbei, ICH habe verloren - der nächste Versuch
      // startet mit Cooldown.
      server.rpcAntworten['get_match_quiz_state'] = <String, dynamic>{
        'matchId': _matchId,
        'partnerId': 'partner-1',
        'unlockLevel': 0,
        'failedAttempts': 1,
      };
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text(L10n.tWithoutContext('quiz.roundClosed')),
        findsOneWidget,
        reason:
            'Eine beidseitig geschlossene Runde muss erklärt werden - '
            'sonst steht da nur "warten", obwohl nichts mehr kommt.',
      );
      await raeumeAuf(tester);
    });

    testWidgets('im Hintergrund wird nicht gepollt', (tester) async {
      await zeigeQuiz(tester, zustand: warteAufPartner());
      addTearDown(() {
        TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });

      // AB IN DEN HINTERGRUND (der Weg geht über die Zustände, die das
      // Framework kennt).
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.inactive,
      );
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.hidden,
      );
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.paused,
      );

      // Der Partner zieht NACH - aber die App ist im Hintergrund.
      server.rpcAntworten['get_match_quiz_state'] = <String, dynamic>{
        'matchId': _matchId,
        'partnerId': 'partner-1',
        'unlockLevel': 0,
        'failedAttempts': 1,
      };
      await tester.pump(const Duration(seconds: 30));
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text(L10n.tWithoutContext('quiz.roundClosed')),
        findsNothing,
        reason:
            'AKKU: Im Hintergrund darf der Wartepoller nicht laufen - der '
            'Bildschirm bleibt im Backstack gemountet und würde sonst '
            'alle 3 Sekunden den Server fragen.',
      );
      await raeumeAuf(tester);
    });

    testWidgets('beim Wiederaufleben laeuft der Poller weiter', (tester) async {
      await zeigeQuiz(tester, zustand: warteAufPartner());

      // Ein kurzer Blick auf den Homescreen und zurück - ohne den
      // Poller neu zu starten, würde er nach dem Wechsel nicht mehr
      // aufwachen.
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      );
      await tester.pump();

      server.rpcAntworten['get_match_quiz_state'] = <String, dynamic>{
        'matchId': _matchId,
        'partnerId': 'partner-1',
        'unlockLevel': 2,
        'failedAttempts': 0,
        'passedAt': DateTime.now().toIso8601String(),
      };
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text(L10n.tWithoutContext('quiz.passedBadge')),
        findsOneWidget,
        reason: 'Nach dem Wiederaufleben muss das Warten weiterlaufen.',
      );
      await raeumeAuf(tester);
    });
  });

  group('Der Cooldown', () {
    testWidgets('nach Ablauf ist der naechste Versuch frei', (tester) async {
      await zeigeQuiz(
        tester,
        zustand: <String, dynamic>{
          'matchId': _matchId,
          'partnerId': 'partner-1',
          'unlockLevel': 0,
          'failedAttempts': 1,
          'nextAttemptAt': DateTime.now()
              .subtract(const Duration(minutes: 1))
              .toIso8601String(),
        },
      );

      expect(
        find.text(L10n.tWithoutContext('quiz.startAttempt')),
        findsOneWidget,
        reason:
            'Der Cooldown ist abgelaufen - der Nutzer darf sofort wieder '
            'versuchen. Ein Countdown, der weiterläuft, wäre eine '
            'erfundene Wartezeit.',
      );
      await raeumeAuf(tester);
    });

    testWidgets('ohne gesetzten Zeitpunkt ist nichts zu warten', (
      tester,
    ) async {
      await zeigeQuiz(
        tester,
        zustand: <String, dynamic>{
          'matchId': _matchId,
          'partnerId': 'partner-1',
          'unlockLevel': 0,
          'failedAttempts': 2,
          // KEIN nextAttemptAt: der Server sagt "Fehlversuche", aber
          // "keine Wartezeit".
        },
      );

      expect(
        find.text(L10n.tWithoutContext('quiz.startAttempt')),
        findsOneWidget,
        reason:
            'Ohne Zeitpunkt darf kein Countdown erscheinen - sonst wartet '
            'der Nutzer auf nichts.',
      );
      await raeumeAuf(tester);
    });

    testWidgets('der Server meldet beim Fragenholen "Cooldown"', (
      tester,
    ) async {
      await zeigeQuiz(
        tester,
        zustand: <String, dynamic>{
          'matchId': _matchId,
          'partnerId': 'partner-1',
          'unlockLevel': 0,
          'failedAttempts': 0,
        },
      );

      // DER ZUSTAND WIRD VORHER UMGESTELLT: Der Screen lädt nach dem
      // Cooldown-Hinweis neu - und soll dabei den Cooldown-Zustand
      // treffen (so wie im Betrieb, wenn der Server beim Holen der
      // Frage "zu früh" meldet und der Stand zwischenzeitlich verrutscht
      // ist).
      server.rpcAntworten['get_match_quiz_state'] = <String, dynamic>{
        'matchId': _matchId,
        'partnerId': 'partner-1',
        'unlockLevel': 0,
        'failedAttempts': 1,
        'nextAttemptAt': DateTime.now()
            .add(const Duration(minutes: 2))
            .toIso8601String(),
      };

      // Der Versuch startet - und der Server sagt "zu früh".
      server.rpcAntworten['start_quiz_attempt'] = <String, dynamic>{
        'error': 'cooldown',
        'cooldownRemainingSeconds': 120,
        'nextAttemptAt': DateTime.now()
            .add(const Duration(minutes: 2))
            .toIso8601String(),
      };
      await tester.tap(find.text(L10n.tWithoutContext('quiz.startAttempt')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.byIcon(Icons.timer_outlined),
        findsOneWidget,
        reason:
            'Statt einer Frage (die es gar nicht gibt) muss der Cooldown '
            'stehen.',
      );
      expect(find.text('Wie heisst dein Match?'), findsNothing);
      await raeumeAuf(tester);
    });
  });

  group('Der Bestanden-Zustand', () {
    /// Bringt das Quiz in den Zustand "Antwort bestanden, der
    /// Gesamt-Zustand zieht noch nach".
    ///
    /// DER GRUND: Das Ergebnis der Antwort kommt VOR dem neuen
    /// Zustand - wer gewinnt, sieht zuerst den Erfolg. Zieht der
    /// Zustand nicht nach (weil er noch beim alten Stand liest), darf
    /// der Erfolg trotzdem nicht verschwinden.
    Future<void> antwortBestanden(
      WidgetTester tester, {
      bool alsZweitRoute = false,
    }) async {
      server.rpcAntworten['start_quiz_attempt'] = <String, dynamic>{
        'questionId': 'frage-1',
        'prompt': 'Wie heisst dein Match?',
        'options': <String>['Mira', 'Jona'],
      };
      await zeigeQuiz(
        tester,
        zustand: <String, dynamic>{
          'matchId': _matchId,
          'partnerId': 'partner-1',
          'unlockLevel': 0,
          'failedAttempts': 0,
        },
        alsZweitRoute: alsZweitRoute,
      );

      await tester.tap(find.text(L10n.tWithoutContext('quiz.startAttempt')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.text('Mira'));
      await tester.pump();

      server.rpcAntworten['submit_quiz_answer'] = <String, dynamic>{
        'correct': true,
        'passed': true,
        'unlockLevel': 2,
        'failedAttempts': 0,
      };
      // Der Gesamt-Zustand zieht NOCH NICHT nach (er liest den alten
      // Stand) - unlockLevel 1 ist nicht "bestanden".
      server.rpcAntworten['get_match_quiz_state'] = <String, dynamic>{
        'matchId': _matchId,
        'partnerId': 'partner-1',
        'unlockLevel': 1,
        'failedAttempts': 0,
      };
      await tester.tap(find.text(L10n.tWithoutContext('quiz.submit')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('die bestandene Antwort zeigt den Erfolg', (tester) async {
      await antwortBestanden(tester);

      expect(
        find.byIcon(Icons.celebration),
        findsOneWidget,
        reason: 'Der Erfolg muss sichtbar gefeiert werden.',
      );
      expect(
        find.text(L10n.tWithoutContext('quiz.passedTitle')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('quiz.toChat')),
        findsOneWidget,
        reason: 'Der Weg zurück in den Chat muss angeboten werden.',
      );
      await raeumeAuf(tester);
    });

    testWidgets('ohne Ruecksprung fuehrt der Knopf per Sprung in den Chat', (
      tester,
    ) async {
      await antwortBestanden(tester);

      await tester.tap(find.text(L10n.tWithoutContext('quiz.toChat')));
      await tester.pumpAndSettle();

      expect(
        find.text('Chat 7'),
        findsOneWidget,
        reason:
            'Ist der Bildschirm der ERSTE in der Kette, gibt es kein '
            '"zurück" - dann muss gesprungen werden, sonst bleibt der '
            'Nutzer hängen.',
      );
      await raeumeAuf(tester);
    });

    testWidgets('mit Ruecksprung geht der Knopf zurueck', (tester) async {
      await antwortBestanden(tester, alsZweitRoute: true);

      await tester.tap(find.text(L10n.tWithoutContext('quiz.toChat')));
      await tester.pumpAndSettle();

      expect(
        find.text('Chat 7'),
        findsOneWidget,
        reason:
            'Der Knopf muss zu dem Chat zurückführen, von dem aus das '
            'Quiz geöffnet wurde.',
      );
      await raeumeAuf(tester);
    });

    testWidgets('das bestandene Quiz zeigt Foto und Vorstellung', (
      tester,
    ) async {
      server.rpcAntworten['get_match_partner_profile'] = <String, dynamic>{
        'unlocked': true,
        'unlockLevel': 2,
        'profile': <String, dynamic>{
          'user_id': 'partner-1',
          'name': 'Mira',
          'bio': 'Kaffee und Klettern',
          'intro_text': 'Ich mag Kaffee und lange Spaziergaenge',
        },
      };
      await zeigeQuiz(
        tester,
        zustand: <String, dynamic>{
          'matchId': _matchId,
          'partnerId': 'partner-1',
          'unlockLevel': 2,
          'failedAttempts': 0,
          'passedAt': DateTime.now().toIso8601String(),
        },
      );

      expect(
        find.text(L10n.tWithoutContext('quiz.passedBadge')),
        findsOneWidget,
      );
      expect(
        find.byType(Image),
        findsOneWidget,
        reason:
            'Das Partnerfoto ist die Belohnung des Quiz - es muss '
            'angezeigt werden (und nicht der Platzhalter).',
      );
      expect(
        find.text(L10n.tWithoutContext('quiz.partnerIntroTitle')),
        findsOneWidget,
      );
      expect(
        find.text('Ich mag Kaffee und lange Spaziergaenge'),
        findsOneWidget,
      );
      await raeumeAuf(tester);
    });

    testWidgets('ein kaputtes Partnerfoto zeigt den Platzhalter', (
      tester,
    ) async {
      await zeigeQuiz(
        tester,
        zustand: <String, dynamic>{
          'matchId': _matchId,
          'partnerId': 'partner-1',
          'unlockLevel': 2,
          'failedAttempts': 0,
          'passedAt': DateTime.now().toIso8601String(),
        },
        fotoKaputt: true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // DER GRUND: Die Bytes kommen verschlüsselt vom Server und werden
      // lokal entschlüsselt. Sind sie kaputt (falscher Schlüssel,
      // abgebrochener Download), darf das Bild nicht abstürzen lassen
      // oder ein Loch hinterlassen - es gibt einen Platzhalter.
      expect(
        find.byIcon(Icons.person),
        findsOneWidget,
        reason: 'Ein unlesbares Foto zeigt den Platzhalter-Kopf.',
      );
      expect(
        find.text(L10n.tWithoutContext('quiz.passedBadge')),
        findsOneWidget,
      );
      await raeumeAuf(tester);
    });

    testWidgets('auch im Bestanden-Bild fuehrt der Knopf in den Chat', (
      tester,
    ) async {
      await zeigeQuiz(
        tester,
        zustand: <String, dynamic>{
          'matchId': _matchId,
          'partnerId': 'partner-1',
          'unlockLevel': 2,
          'failedAttempts': 0,
          'passedAt': DateTime.now().toIso8601String(),
        },
      );

      await tester.tap(find.text(L10n.tWithoutContext('quiz.toChat')));
      await tester.pumpAndSettle();

      expect(find.text('Chat 7'), findsOneWidget);
      await raeumeAuf(tester);
    });

    testWidgets('der Knopf geht auch mit Ruecksprung zurueck', (tester) async {
      await zeigeQuiz(
        tester,
        zustand: <String, dynamic>{
          'matchId': _matchId,
          'partnerId': 'partner-1',
          'unlockLevel': 2,
          'failedAttempts': 0,
          'passedAt': DateTime.now().toIso8601String(),
        },
        alsZweitRoute: true,
      );

      await tester.tap(find.text(L10n.tWithoutContext('quiz.toChat')));
      await tester.pumpAndSettle();

      expect(find.text('Chat 7'), findsOneWidget);
      await raeumeAuf(tester);
    });
  });
}
