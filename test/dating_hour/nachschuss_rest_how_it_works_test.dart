// "So funktioniert's" der Dating Hour: der Übergang zum Event.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/dating_hour/dating_hour_how_it_works_screen.dart 12
// offene Zeilen - der ganze Weg des Knopfes am Ende der Erklärung war
// ungetestet.
//
// DER WEG: Der Knopf merkt den Stand LOKAL, sichert ihn per
// "Best effort" beim Server nach - und springt dann zum Event. Der
// Server-Fall ist programmierbar (Ersatz-Server mit eigener
// Fehlerantwort): Ohne ihn wäre der Fehlerpfad des Syncs nicht
// erreichbar.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Knopf merkt die Erklärung als gesehen (lokal UND beim
//     Server - sonst erscheint sie bei jeder Neuinstallation wieder),
//   * ein scheiternder Server-Sync blockiert den Übergang NICHT,
//     wird aber protokolliert,
//   * danach steht der Nutzer auf der Event-Seite.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/dating_hour/dating_hour_how_it_works_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';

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

void main() {
  /// Der Ersatz-Server (der Intro-Sync geht dorthin).
  late FakeSupabaseServer server;

  /// Der eigene Protokoll-Fänger (die Fehlermeldung steht im Log).
  final protokoll = <String>[];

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
    server.fehlerAntworten.clear();
    server.pfade.clear();
    server.schreibvorgaenge.clear();
    protokoll.clear();
  });

  group('Die Erklärung der Dating Hour', () {
    testWidgets('der Knopf merkt die Erklärung und geht zum Event', (
      tester,
    ) async {
      // DER SERVER SAGT NEIN: Der Sync darf den Übergang nicht
      // blockieren (best effort) - aber er muss sichtbar werden.
      server.fehlerAntworten['/rest/v1/profiles'] = (
        status: 400,
        body: jsonEncode(<String, dynamic>{'message': 'Server sagt nein'}),
      );

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final router = GoRouter(
        initialLocation: '/erklaerung',
        routes: [
          GoRoute(
            path: '/erklaerung',
            builder: (context, state) => const DatingHourHowItWorksScreen(),
          ),
          GoRoute(
            path: AppRoutes.datingHourEvent,
            builder: (context, state) =>
                const Scaffold(body: Center(child: Text('Event-Seite'))),
          ),
        ],
      );
      addTearDown(router.dispose);

      final container = ProviderContainer(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(_Speicher()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: ThemeData(useMaterial3: true),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // DER PROTOKOLL-FÄNGER: Die App meldet den gescheiterten Sync per
      // debugPrint - nur so ist der Fehlerpfad im Test sichtbar. Der
      // Wert wird VOR dem Ende des Tests zurückgesetzt (sonst mäkelt
      // das Framework über die veränderte Debug-Variable).
      final vorher = debugPrint;
      debugPrint = (meldung, {wrapWidth}) => protokoll.add(meldung ?? '');
      try {
        final weiter = find.text(L10n.tWithoutContext('dh.how.next'));
        await tester.ensureVisible(weiter);
        await tester.pump();
        await tester.tap(weiter);
        await tester.pump();
        // Der Sync läuft als "best effort" HINTERHER - er braucht die
        // echte Ereignisschleife.
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          });
          await tester.pump(const Duration(milliseconds: 100));
        }
      } finally {
        debugPrint = vorher;
      }

      expect(tester.takeException(), isNull);
      expect(
        container.read(settingsProvider).datingHourIntroSeen,
        isTrue,
        reason:
            'Die Erklärung muss lokal gemerkt werden - sonst sieht der '
            'Nutzer sie bei jedem Start wieder.',
      );
      expect(
        find.text('Event-Seite'),
        findsOneWidget,
        reason:
            'Ein scheiternder Server-Sync darf den Übergang nicht '
            'blockieren - der Nutzer wollte zum Event.',
      );
      expect(
        protokoll.any((m) => m.contains('Intro-Flag-Sync fehlgeschlagen')),
        isTrue,
        reason:
            'Der gescheiterte Sync darf nicht stillschweigen - ohne '
            'Protokoll sieht niemand, warum die Erklärung beim nächsten '
            'Login womöglich wieder kommt.',
      );
    });
  });
}
