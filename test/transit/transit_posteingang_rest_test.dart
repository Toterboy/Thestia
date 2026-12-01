// Der Posteingang der Grüße (Soft-Ping-Inbox) auf dem Transit-Radar.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/swipe/parts/softpinginboxstate.dart 37 offene Zeilen:
// der LEBENSZYKLUS (im Hintergrund nicht pollen, beim Zurückkommen
// sofort neu laden), der Nachlade-Timer mit Leerlauf-Streckung, die
// Fehlerwege (Serverausfall, fehlgeschlagene Annahme) und die Wege
// nach der Annahme (zum Chat, zu den Funken).
//
// DER GRUND: Die Inbox ist der einzige Weg, wie ein Gruß ankommt, den
// man Stunden später liest. Pollt sie im Hintergrund weiter, kostet
// sie Akku und fällt auf; bleibt nach einem Serverfehler eine alte
// Karte stehen, tippt der Nutzer auf "annehmen" und es passiert
// sichtbar nichts - genau der Befund, den die Fehlerbehandlung
// beheben sollte. Und nach der Annahme muss der Nutzer zum Chat
// KÖNNEN: "Funke wurde angezeigt, ist dann aber wieder verschwunden".
//
// WAS HIER GEPRÜFT WIRD:
//   * die eigene Zeile eines Grußes wird gezeigt,
//   * im Hintergrund wird nicht gepollt, beim Zurück sofort neu
//     geladen (der neue Gruß erscheint ohne Warten),
//   * der Nachlade-Timer streckt sich im Leerlauf (15 s -> 2 min)
//     statt alle 15 Sekunden den Server zu fragen,
//   * ein Serverfehler leert den Posteingang ohne Absturz,
//   * die Annahme führt mit Chat-ID in den Chat, ohne Chat-ID zu den
//     Funken,
//   * ein Fehler beim Annehmen wird gemeldet (statt still zu
//     verschwinden).
//
// OHNE ECHTEN SERVER: Der Posteingang läuft über den Fake-Server aus
// test/support/fake_supabase_server.dart - die Antworten stellt der
// Test, damit ist der Weg steuerbar.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/swipe/transit_radar_screen.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import '../transit_radar_screen/hilfen.dart';

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    // Der Posteingang läuft über die Datenbank (list_my_soft_pings).
    server = FakeSupabaseServer(userId: 'ich');
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
      authOptions: const supabase.FlutterAuthClientOptions(
        detectSessionInUri: false,
        persistSession: false,
        autoRefreshToken: false,
      ),
    );
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    mockKeystore();
    server.rpcAntworten['list_my_soft_pings'] = <dynamic>[];
    server.rpcAntworten.remove('accept_soft_ping');
    server.rpcFehler.clear();
    server.rpcAufrufe.clear();
  });

  /// Stellt einen Gruß in den Posteingang.
  void stelleGruss({
    String id = 'ping-1',
    String? name = 'Mira',
    String customLine = '',
  }) {
    server.rpcAntworten['list_my_soft_pings'] = <dynamic>[
      <String, dynamic>{
        'id': id,
        'messageKey': 'wave',
        'customLine': customLine,
        'createdAt': DateTime.now().toIso8601String(),
        'expiresAt': DateTime.now()
            .add(const Duration(hours: 48))
            .toIso8601String(),
        'senderName': name,
        'placeKind': 'train',
        'placeText': 'Wagen 3',
      },
    ];
  }

  /// Wie oft der Server nach Grüßen gefragt wurde.
  int grussFragen() => server.rpcAufrufe
      .where((c) => c['funktion'] == 'list_my_soft_pings')
      .length;

  /// Baut den Radar (mit Posteingang) und wartet auf die erste Antwort.
  Future<FakeTransit> zeigeRadar(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final transit = FakeTransit();
    final container = transitRadarScreenContainer(transit: transit);
    addTearDown(container.dispose);
    final router = GoRouter(
      initialLocation: '/radar',
      routes: [
        GoRoute(path: '/radar', builder: (_, _) => const TransitRadarScreen()),
        GoRoute(
          path: AppRoutes.interessen,
          builder: (_, _) => const Scaffold(body: Text('Funken-Liste')),
        ),
        GoRoute(
          path: '/chat/:matchId',
          builder: (_, _) => const Scaffold(body: Text('Chat Detail')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await aufbauen(tester, container, router);
    await serverAntwortAbwarten(tester);
    return transit;
  }

  group('Der Posteingang der Gruesse', () {
    testWidgets('die eigene Zeile eines Grußes steht da', (tester) async {
      stelleGruss(customLine: 'Ich war im Wagen 3');
      await zeigeRadar(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text('Ich war im Wagen 3'),
        findsOneWidget,
        reason:
            'Die eigene Zeile des Absenders ist der Ort, den der '
            'Suchende sonst nicht kennt.',
      );
      expect(find.text('Wagen 3'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('im Hintergrund wird nicht gepollt, beim Zurueck sofort '
        'neu geladen', (tester) async {
      stelleGruss();
      await zeigeRadar(tester);
      final vorher = grussFragen();

      // In den Hintergrund: der Timer wird gestoppt.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      await serverAntwortAbwarten(tester);

      expect(
        grussFragen(),
        vorher,
        reason:
            'Im Hintergrund darf nicht gepollt werden - das war der '
            'Akkufund (03.11.2026).',
      );

      // Ein neuer Gruß kommt an, während die App im Hintergrund war.
      stelleGruss(id: 'ping-2', name: 'Noah');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await serverAntwortAbwarten(tester);

      expect(tester.takeException(), isNull);
      expect(
        grussFragen(),
        greaterThan(vorher),
        reason:
            'Beim Zurückkommen wird SOFORT neu geladen - sonst wartet '
            'der Nutzer bis zu zwei Minuten auf den neuen Gruß.',
      );
      expect(
        find.textContaining('Noah'),
        findsWidgets,
        reason: 'Der neue Gruß muss ohne Warten erscheinen.',
      );

      // AUFRÄUMEN: Beim Zurückkommen startet der Server-Zeit-Dienst
      // einen 5-Minuten-Timer und will dreimal nachladen (mit
      // 8-Sekunden-Zeitlimiten) - beides muss vor dem Testende weg,
      // sonst meckert der Widget-Test über laufende Timer. Das Warten
      // lässt alle Versuche durchlaufen, der Sprung in den Hintergrund
      // stoppt den Perioden-Timer.
      await tester.pump(const Duration(seconds: 30));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('der Nachlade-Timer streckt sich im Leerlauf', (tester) async {
      // LEER: ohne Gruß ist Stillstand der Normalfall - dann darf der
      // Timer nicht alle 15 Sekunden den Server fragen.
      await zeigeRadar(tester);
      expect(grussFragen(), 1, reason: 'Beim Aufbau wird einmal geladen.');

      // Erster Tick: 15 Sekunden.
      await tester.pump(const Duration(seconds: 15));
      await serverAntwortAbwarten(tester);
      expect(grussFragen(), 2, reason: 'Der erste Tick kommt nach 15 s.');

      // Zweiter Tick: erst nach 2 Minuten (die Leerlauf-Streckung).
      await tester.pump(const Duration(minutes: 2));
      await serverAntwortAbwarten(tester);
      expect(grussFragen(), 3, reason: 'Danach streckt sich das Intervall.');

      // Eine Minute später ist immer noch nichts passiert.
      await tester.pump(const Duration(minutes: 1));
      await serverAntwortAbwarten(tester);
      expect(
        grussFragen(),
        3,
        reason:
            'Gestreckt heißt gestreckt - kein heimliches 15-Sekunden-'
            'Polling.',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ein Serverfehler leert den Posteingang ohne Absturz', (
      tester,
    ) async {
      stelleGruss();
      await zeigeRadar(tester);
      expect(
        find.text(L10n.tWithoutContext('transit.inboxTitle')),
        findsOneWidget,
      );

      // Der Server fällt aus - beim nächsten Nachladen.
      server.rpcFehler.add('list_my_soft_pings');
      await tester.pump(const Duration(seconds: 15));
      await serverAntwortAbwarten(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('transit.inboxTitle')),
        findsNothing,
        reason:
            'Nach einem Fehler bleibt keine alte Karte stehen, auf '
            'die der Nutzer tippt und die nichts tut.',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('die Annahme fuehrt mit Chat-ID in den Chat', (tester) async {
      stelleGruss();
      // Die Annahme liefert den neuen Funken MIT Chat-ID (Migration 194).
      server.rpcAntworten['accept_soft_ping'] = <String, dynamic>{
        'matched': true,
        'match_id': 5,
      };
      await zeigeRadar(tester);

      await knopfTippen(tester, L10n.tWithoutContext('transit.accept'));
      await serverAntwortAbwarten(tester);
      expect(
        find.text(L10n.tWithoutContext('transit.toChat')),
        findsOneWidget,
        reason:
            'Nach der Annahme muss der Weg zum Chat sichtbar sein - '
            'vorher verschwand der Funke ersatzlos.',
      );

      await tester.tap(find.text(L10n.tWithoutContext('transit.toChat')));
      await tester.pump();
      await serverAntwortAbwarten(tester);
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text('Chat Detail'),
        findsOneWidget,
        reason: 'Mit Chat-ID geht es direkt in den Chat des neuen Funkens.',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ohne Chat-ID geht es zu den Funken', (tester) async {
      stelleGruss();
      // Älterer Server: die Annahme liefert keine Chat-ID.
      server.rpcAntworten['accept_soft_ping'] = <String, dynamic>{
        'matched': true,
        'match_id': 0,
      };
      await zeigeRadar(tester);

      await knopfTippen(tester, L10n.tWithoutContext('transit.accept'));
      await serverAntwortAbwarten(tester);
      await tester.tap(find.text(L10n.tWithoutContext('transit.toChat')));
      await tester.pump();
      await serverAntwortAbwarten(tester);
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text('Funken-Liste'),
        findsOneWidget,
        reason:
            'Ohne Chat-ID bleibt der Weg zu den Funken, wo der '
            'Funke steht.',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ein Fehler beim Annehmen wird gemeldet', (tester) async {
      stelleGruss();
      // Die Annahme schlägt fehl (z. B. der Gruß ist abgelaufen).
      server.rpcFehler.add('accept_soft_ping');
      await zeigeRadar(tester);

      await knopfTippen(tester, L10n.tWithoutContext('transit.accept'));
      await serverAntwortAbwarten(tester);

      expect(tester.takeException(), isNull);
      expect(
        // Die Meldung beginnt mit dem Titel und einem Doppelpunkt -
        // der Titel allein steht auch als Überschrift da.
        find.textContaining('${L10n.tWithoutContext('transit.inboxTitle')}:'),
        findsOneWidget,
        reason:
            'Der Fehler wird gemeldet - vorher wurde er komplett '
            'verschluckt und der Nutzer sah sichtbar nichts.',
      );
      expect(
        server.rpcAufrufe.any((c) => c['funktion'] == 'accept_soft_ping'),
        isTrue,
        reason: 'Der Versuch muss wirklich beim Server angekommen sein.',
      );

      await tester.pumpWidget(const SizedBox());
    });
  });
}
