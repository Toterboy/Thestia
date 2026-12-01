// Die Eltern-Bildschirme: Entscheidung mit 18 und Freigabe-Anfrage.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte 14 offene Zeilen in
// lib/screens/guardian/guardian_transition_screen.dart und 11 in
// lib/screens/guardian/guardian_consent_screen.dart. Der komplette
// Entscheidungs-Weg (Zugriff beenden, Nachfrist, behalten) und die
// Übersetzung der Server-Fehler waren ungetestet.
//
// DER GRUND: Die Entscheidung mit 18 ist einmalig - wer sie falsch
// abfängt (z. B. die Nachfrist mit der falschen Monatszahl schickt),
// sieht nie wieder denselben Bildschirm. Und ein Serverfehler ohne
// Meldung lässt den Nutzer glauben, die Anfrage sei angekommen.
//
// WAS HIER GEPRÜFT WIRD:
//   * "Zugriff beenden" geht an den Server und führt zur Startseite,
//   * die Nachfrist trägt die eingestellte Monatszahl ein,
//   * ein Serverfehler zeigt eine Meldung statt still zu bleiben,
//   * die Freigabe-Anfrage übersetzt JEDE Server-Antwort.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/verification/guardian_status.dart';
import 'package:thestia/providers/settings/guardian_provider.dart';
import 'package:thestia/routing/app_routes.dart';
import 'package:thestia/screens/guardian/guardian_consent_screen.dart';
import 'package:thestia/screens/guardian/guardian_transition_screen.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/services/verification/guardian_service.dart';
import 'package:thestia/widgets/common/buttons.dart';

import 'support/fake_supabase_server.dart';
import 'support/plugin_mocks.dart';

/// Der Eltern-Dienst als Ersatz (kein Netz im Test).
class _FakeGuardianDienst extends GuardianService {
  _FakeGuardianDienst() : super(SupabaseService.client);

  /// Der Stand, den der Dienst liefert.
  GuardianStatus stand = const GuardianStatus(loaded: true, status: 'none');

  /// Das Ergebnis der nächsten Aktion.
  GuardianResult ergebnis = const GuardianResult.ok();

  /// Die getroffenen Entscheidungen (Richtung und Monate).
  final List<({String policy, int? monate})> entscheidungen = [];

  /// Die angeforderten Freigaben.
  final List<String> freigaben = [];

  @override
  Future<GuardianStatus> fetchStatus() async => stand;

  @override
  Future<GuardianResult> setAccessPolicy(
    String policy, {
    int? graceMonths,
  }) async {
    entscheidungen.add((policy: policy, monate: graceMonths));
    return ergebnis;
  }

  @override
  Future<GuardianResult> requestConsent(String guardianEmail) async {
    freigaben.add(guardianEmail);
    return ergebnis;
  }
}

void main() {
  late FakeSupabaseServer server;
  late _FakeGuardianDienst dienst;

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
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    dienst = _FakeGuardianDienst();
    server.rpcAufrufe.clear();
  });

  /// Zeigt einen der beiden Bildschirme mit dem Ersatz-Dienst.
  Future<void> zeige(
    WidgetTester tester,
    Widget bildschirm, {
    required String start,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: start,
      routes: [
        GoRoute(path: start, builder: (context, state) => bildschirm),
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Startseite'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          guardianServiceProvider.overrideWithValue(dienst),
        ],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Wartet, bis die Aktion beim Dienst gelandet ist.
  Future<void> warte(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('Die Entscheidung mit 18', () {
    testWidgets('Zugriff beenden geht an den Server und führt zu Home', (
      tester,
    ) async {
      await zeige(
        tester,
        const GuardianTransitionScreen(),
        start: AppRoutes.guardianTransition,
      );

      await tester.tap(
        find.widgetWithText(
          OutlinedButton,
          L10n.tWithoutContext('guardian.transitionEnd'),
        ),
      );
      await warte(tester);

      expect(tester.takeException(), isNull);
      expect(
        dienst.entscheidungen,
        hasLength(1),
        reason: 'Die Entscheidung muss beim Dienst ankommen.',
      );
      expect(dienst.entscheidungen.first.policy, 'ended');
      expect(
        dienst.entscheidungen.first.monate,
        isNull,
        reason: 'Beenden braucht keine Monatszahl.',
      );
      expect(
        find.text('Startseite'),
        findsOneWidget,
        reason:
            'Nach der Entscheidung ist die App wieder auf der '
            'Startseite - der Bildschirm ist einmalig.',
      );
    });

    testWidgets('die Nachfrist trägt die eingestellten Monate ein', (
      tester,
    ) async {
      await zeige(
        tester,
        const GuardianTransitionScreen(),
        start: AppRoutes.guardianTransition,
      );

      // DER SLIDER: von 3 auf 5 Monate - die Anzeige und der Knopf
      // müssen denselben Wert haben.
      final slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChanged!(5);
      await tester.pump();

      await tester.tap(
        find.widgetWithText(
          OutlinedButton,
          L10n.tWithoutContext(
            'guardian.transitionGrace',
          ).replaceAll('{months}', '5'),
        ),
      );
      await warte(tester);

      expect(tester.takeException(), isNull);
      expect(
        dienst.entscheidungen,
        hasLength(1),
        reason: 'Die Nachfrist muss beim Dienst ankommen.',
      );
      expect(dienst.entscheidungen.first.policy, 'grace');
      expect(
        dienst.entscheidungen.first.monate,
        5,
        reason:
            'Der Slider und der Knopf müssen dieselbe Zahl nennen - '
            'sonst bekommt der Nutzer eine andere Frist als angezeigt.',
      );
      expect(find.text('Startseite'), findsOneWidget);
    });

    testWidgets('ein Serverfehler zeigt eine Meldung', (tester) async {
      dienst.ergebnis = const GuardianResult.failed('server');
      await zeige(
        tester,
        const GuardianTransitionScreen(),
        start: AppRoutes.guardianTransition,
      );

      await tester.tap(
        find.widgetWithText(
          PrimaryButton,
          L10n.tWithoutContext('guardian.transitionKeep'),
        ),
      );
      await warte(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('guardian.errorGeneric')),
        findsOneWidget,
        reason:
            'Ohne Meldung denkt der Nutzer, die Entscheidung sei '
            'angekommen - obwohl der Server sie abgelehnt hat.',
      );
      expect(
        find.text('Startseite'),
        findsNothing,
        reason: 'Bei einem Fehler bleibt der Bildschirm offen.',
      );
      expect(dienst.entscheidungen.single.policy, 'indefinite');
    });
  });

  group('Die Freigabe-Anfrage', () {
    /// Schickt eine Adresse an den Dienst und zeigt die Meldung.
    Future<void> anfrage(
      WidgetTester tester,
      String adresse, {
      GuardianResult? ergebnis,
    }) async {
      dienst.ergebnis = ergebnis ?? const GuardianResult.ok();
      await zeige(
        tester,
        const GuardianConsentScreen(),
        start: AppRoutes.guardianConsent,
      );

      await tester.enterText(find.byType(TextFormField), adresse);
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('guardian.sendBtn')));
      await warte(tester);
    }

    testWidgets('dieselbe Adresse meldet der Server ab', (tester) async {
      // DER WEG: Der Bildschirm fängt die eigene Kontoadresse selbst
      // ab - hier entscheidet der SERVER mit demselben Code, und genau
      // der muss durch die Übersetzung laufen (das ist die Stelle, an
      // der spätere Server-Codes übersetzt werden).
      await anfrage(
        tester,
        'eltern@example.de',
        ergebnis: const GuardianResult.failed('same_email'),
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('guardian.errorSameEmail')),
        findsOneWidget,
      );
      expect(dienst.freigaben, [
        'eltern@example.de',
      ], reason: 'Die Anfrage ging raus - der Server hat sie abgelehnt.');
    });

    testWidgets('für dieses Konto ist keine Freigabe nötig', (tester) async {
      await anfrage(
        tester,
        'eltern@example.de',
        ergebnis: const GuardianResult.failed('not_eligible'),
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('guardian.errorNotEligible')),
        findsOneWidget,
        reason: 'Der Nutzer muss wissen, warum nichts passiert.',
      );
    });

    testWidgets('eine kaputte Adresse wird benannt', (tester) async {
      await anfrage(
        tester,
        'eltern@example.de',
        ergebnis: const GuardianResult.failed('invalid_email'),
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('guardian.errorInvalidEmail')),
        findsOneWidget,
      );
    });

    testWidgets('nach zu vielen Versuchen kommt die Bitte zu warten', (
      tester,
    ) async {
      await anfrage(
        tester,
        'eltern@example.de',
        ergebnis: const GuardianResult.failed('rate_limited'),
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('guardian.errorRateLimited')),
        findsOneWidget,
      );
    });

    testWidgets('ein unbekannter Fehler bleibt verständlich', (tester) async {
      await anfrage(
        tester,
        'eltern@example.de',
        ergebnis: const GuardianResult.failed('netz_weg'),
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('guardian.errorGeneric')),
        findsOneWidget,
        reason:
            'Auch ein Code, den die App nicht kennt, braucht einen '
            'verständlichen Satz.',
      );
    });

    testWidgets('die Bestätigung zeigt die versendete Adresse', (tester) async {
      await anfrage(tester, 'Elternteil@Beispiel.de');

      expect(tester.takeException(), isNull);
      expect(dienst.freigaben, ['elternteil@beispiel.de']);
      expect(
        find.text(L10n.tWithoutContext('guardian.sentTitle')),
        findsOneWidget,
        reason: 'Der Nutzer sieht, dass die Anfrage rausgegangen ist.',
      );
    });
  });
}
