// Der Dating-Hour-Einstellungen-Bildschirm: Alter, Geschlecht,
// Gewohnheiten und der Rückweg.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/dating_hour/dating_hour_preferences_screen.dart 20 offene
// Zeilen. Der Bildschirm war im Aufbau getestet - aber KEINE einzige
// Bedienung: Slider, Auswahlknöpfe, Schalter, Gewohnheiten und der
// Zurück-Knopf waren unbedeckt. Und genau die Werte, die hier
// eingestellt werden, bestimmen, wen man in der Dating Hour trifft.
//
// DER WEG: Der Bildschirm läuft gegen den Ersatz-Server aus
// test/support/fake_supabase_server.dart. Was gespeichert wird, ist
// an den aufgezeichneten RPC-Aufrufen ablesbar - der Test prüft
// also nicht nur "irgendwas passiert", sondern WAS beim Server
// ankommt.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Zurück-Knopf ohne Rückweg springt zum Event,
//   * der Zurück-Knopf im Stapel kehrt wirklich zurück,
//   * alle Bedienelemente ändern die gespeicherten Werte,
//   * das Abschicken im Freitext-Feld speichert sofort,
//   * ohne eigene Eingabe gilt der erste Vorschlag.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/settings/user_preferences_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/dating_hour/dating_hour_preferences_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/settings/habitude_selector.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Speicher im RAM - die Einstellungen kommen daraus.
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

/// Der Keystore ohne Plugin (die Einstellungen liegen nur im RAM).
class _FakeSecurePrefs extends SecurePreferencesStorage {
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

void main() {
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
    server.pfade.clear();
    // Es gibt ein aktuelles Event - ohne das kann nicht gespeichert
    // werden (der Weg ist separat getestet).
    final jetzt = DateTime.now();
    server.rpcAntworten['get_current_or_next_dating_hour'] = <dynamic>[
      <String, dynamic>{
        'id': 'event-1',
        'event_date': jetzt.toIso8601String(),
        'day_of_week': jetzt.weekday,
        'start_hour': 20,
        'start_minute': 0,
        'end_hour': 21,
        'end_minute': 0,
        'starts_at': jetzt.toIso8601String(),
        'ends_at': jetzt.add(const Duration(hours: 1)).toIso8601String(),
        'status': 'scheduled',
      },
    ];
  });

  /// Baut den Bildschirm.
  ///
  /// [mitStapel]=true öffnet ihn ÜBER einer anderen Seite - erst dann
  /// gibt es einen echten Rückweg (canPop).
  Future<void> zeigeScreen(
    WidgetTester tester, {
    bool mitStapel = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: mitStapel ? '/start' : '/dh-prefs',
      routes: [
        if (mitStapel)
          GoRoute(
            path: '/start',
            builder: (context, state) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => context.push('/dh-prefs'),
                  child: const Text('Einstellungen öffnen'),
                ),
              ),
            ),
          ),
        GoRoute(
          path: '/dh-prefs',
          builder: (context, state) => const DatingHourPreferencesScreen(),
        ),
        GoRoute(
          path: AppRoutes.datingHourEvent,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Dating Hour'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(_FakeLocalStorage()),
          securePrefsProvider.overrideWithValue(_FakeSecurePrefs()),
        ],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    // Der Bildschirm fragt die zuletzt gespeicherten Vorstellungen ab -
    // das geht nur in der echten Ereignisschleife.
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }

    if (mitStapel) {
      await tester.tap(find.text('Einstellungen öffnen'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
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

  /// Der aufgezeichnete Speichern-Aufruf.
  Map<String, dynamic>? speicherAufruf() {
    for (final aufruf in server.rpcAufrufe) {
      if (aufruf['funktion'] == 'save_dating_hour_preferences') return aufruf;
    }
    return null;
  }

  group('Die Dating-Hour-Einstellungen', () {
    testWidgets('ohne Rückweg springt der Zurück-Knopf zum Event', (
      tester,
    ) async {
      // Ohne Stapel führt pop() ins Leere - der Bildschirm muss dann
      // selbst zum Event springen (sonst "tut der Knopf nichts").
      await zeigeScreen(tester);

      await tester.tap(find.byType(BackButton));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(tester.takeException(), isNull);
      expect(
        find.text('Dating Hour'),
        findsOneWidget,
        reason: 'Ohne Rückweg muss der Knopf zum Event führen.',
      );
    });

    testWidgets('im Stapel kehrt der Zurück-Knopf zurück', (tester) async {
      await zeigeScreen(tester, mitStapel: true);

      await tester.tap(find.byType(BackButton));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(tester.takeException(), isNull);
      expect(
        find.text('Einstellungen öffnen'),
        findsOneWidget,
        reason: 'Mit Rückweg muss der Knopf wirklich zurückspringen.',
      );
    });

    testWidgets('alle Bedienelemente ändern die gespeicherten Werte', (
      tester,
    ) async {
      await zeigeScreen(tester);

      // ALTERSBEREICH: den unteren Regler nach rechts schieben.
      final regler = find.byType(Slider).first;
      await tester.ensureVisible(regler);
      await tester.pump();
      await tester.drag(regler, const Offset(150, 0));
      await tester.pump();

      // GESCHLECHT: eine eigene Auswahl.
      final frauen = find.text(L10n.tWithoutContext('dh.gender.women'));
      await tester.ensureVisible(frauen);
      await tester.pump();
      await tester.tap(frauen);
      await tester.pump();

      // AUTOMATISCHE TEILNAHME: einschalten.
      final schalter = find.byType(SwitchListTile);
      await tester.ensureVisible(schalter);
      await tester.pump();
      await tester.tap(schalter);
      await tester.pump();

      // EIGENSCHAFT: der Vorschlag "Ehrlichkeit".
      final eigenschaft = find.text(
        L10n.tWithoutContext('dh.prefs.trait.honesty'),
      );
      await tester.ensureVisible(eigenschaft);
      await tester.pump();
      await tester.tap(eigenschaft);
      await tester.pump();

      // GEWOHNHEITEN: je eine Stufe pro Thema (Reihenfolge wie im
      // Bildschirm: Rauchen, Alkohol, andere Drogen).
      final selektoren = find.byType(HabitudeSelector);
      expect(selektoren, findsNWidgets(3));
      for (final (index, stufe) in [
        (0, 'Nie'),
        (1, 'Gelegentlich'),
        (2, 'Täglich'),
      ]) {
        final knopf = find.descendant(
          of: selektoren.at(index),
          matching: find.text(stufe),
        );
        await tester.ensureVisible(knopf);
        await tester.pump();
        await tester.tap(knopf);
        await tester.pump();
      }

      // SPEICHERN: der Schalter wird vorher geprüft - danach springt
      // der Bildschirm zum Event zurück.
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
      final knopf = find.text(L10n.tWithoutContext('dh.prefs.save'));
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      final aufruf = speicherAufruf();
      expect(
        aufruf,
        isNotNull,
        reason: 'Die Vorstellungen müssen beim Server landen.',
      );
      final p = aufruf!['p_preferences'] as Map<String, dynamic>;
      expect(
        (p['ageMin'] as num) > 18,
        isTrue,
        reason: 'Der Altersregler muss seinen Wert durchgegeben haben.',
      );
      expect(p['genderPreference'], 'women');
      expect(p['preferredTrait'], 'Ehrlichkeit');
      expect(p['smoking'], 'never');
      expect(p['alcohol'], 'occasionally');
      expect(p['drugs'], 'daily');
    });

    testWidgets('das Abschicken im Freitext-Feld speichert sofort', (
      tester,
    ) async {
      await zeigeScreen(tester);

      final feld = find.byType(TextField);
      await tester.ensureVisible(feld);
      await tester.pump();
      await tester.enterText(feld, 'Zuverlässigkeit');
      await tester.pump();
      // Enter im Feld speichert (so wie der Nutzer es erwartet).
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      final aufruf = speicherAufruf();
      expect(aufruf, isNotNull, reason: 'Enter muss das Speichern auslösen.');
      final p = aufruf!['p_preferences'] as Map<String, dynamic>;
      expect(
        p['preferredTrait'],
        'Zuverlässigkeit',
        reason: 'Der eigene Text muss gespeichert werden.',
      );
    });

    testWidgets('ohne eigene Eingabe gilt der erste Vorschlag', (tester) async {
      await zeigeScreen(tester);

      // Nur ein Leerzeichen: nach dem Trimmen ist die Eigenschaft leer.
      final feld = find.byType(TextField);
      await tester.ensureVisible(feld);
      await tester.pump();
      await tester.enterText(feld, ' ');
      await tester.pump();

      final knopf = find.text(L10n.tWithoutContext('dh.prefs.save'));
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await lassServerArbeiten(tester);

      expect(tester.takeException(), isNull);
      final aufruf = speicherAufruf();
      expect(aufruf, isNotNull);
      final p = aufruf!['p_preferences'] as Map<String, dynamic>;
      expect(
        p['preferredTrait'],
        'Humor',
        reason:
            'Ohne eigene Eingabe muss der erste Vorschlag gelten - '
            'ein leerer Wert würde die Suche verschlechtern.',
      );
    });
  });
}
