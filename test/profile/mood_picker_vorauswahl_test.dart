// Die Vorauswahl im Mood-Picker (BEFUND 20.12.2026).
//
// DER FEHLER: initState las den Mood-Provider EINMALIG. Der Provider
// lädt aber asynchron - war der Server noch nicht fertig (z. B.
// Direktstart des Screens), blieb `_selected` null: die Doku verspricht
// "Bereits gespeicherte Moods werden vorausgewählt", im Grid war aber
// nichts vorgewählt. Jetzt folgt die Vorauswahl dem Lade-Ergebnis (wie
// bei den Aufblitz-Fixen: erst zeigen, wenn der Zustand steht) - aber
// nie gegen eine eigene Auswahl des Nutzers.
//
// WAS HIER GEPRÜFT WIRD:
//   * das späte Lade-Ergebnis wird zur Vorauswahl,
//   * ohne Lade-Ergebnis bleibt nichts vorgewählt (Speichern gesperrt),
//   * eine eigene Wahl bleibt auch nach dem Lade-Ergebnis stehen.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_mood.dart';
import 'package:thestia/providers/profile/mood_provider.dart';
import 'package:thestia/screens/mood/mood_picker_screen.dart';
import 'package:thestia/services/server/mood_service.dart';
import 'package:thestia/widgets/common/buttons.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Mood-Dienst als Attrappe: das Laden kommt erst auf Freigabe.
///
/// WICHTIG: der Client kommt aus der initialisierten Sitzung
/// (`autoRefreshToken: false`) - ein selbst gebauter SupabaseClient
/// startet einen periodischen Auto-Refresh-Timer, der im Test als
/// "Timer is still pending" hängen bleibt.
class _FakeDienst extends MoodService {
  _FakeDienst(super.client);

  /// Das Lade-Ergebnis kommt erst, wenn der Test es freigibt.
  final Completer<void> ladeFreigabe = Completer<void>();
  Mood? ladefund;

  /// Die gesetzten Moods.
  final List<Mood> gesetzt = <Mood>[];

  @override
  Future<Mood?> getTodayMood() async {
    await ladeFreigabe.future;
    return ladefund;
  }

  @override
  Future<void> setMood(Mood mood) async {
    gesetzt.add(mood);
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockZeitzone();

    final server = FakeSupabaseServer(userId: 'ich');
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

  /// Baut den Picker (im Router - das Speichern poppt zurück).
  Future<void> zeigePicker(WidgetTester tester, _FakeDienst dienst) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Startseite'))),
        ),
        GoRoute(
          path: '/mood',
          builder: (context, state) => const MoodPickerScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [moodServiceProvider.overrideWithValue(dienst)],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    router.push('/mood');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Der Speichern-Knopf.
  PrimaryButton speichernKnopf(WidgetTester tester) =>
      tester.widget<PrimaryButton>(find.byType(PrimaryButton));

  group('Die Vorauswahl', () {
    testWidgets('das späte Lade-Ergebnis wird zur Vorauswahl', (tester) async {
      final dienst = _FakeDienst(supabase.Supabase.instance.client);
      await zeigePicker(tester, dienst);

      // Ohne Lade-Ergebnis ist nichts gewählt - Speichern ist gesperrt.
      expect(speichernKnopf(tester).onPressed, isNull);

      // Der Server meldet den gespeicherten Stand - SPÄT.
      dienst.ladefund = Mood.happy;
      dienst.ladeFreigabe.complete();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        speichernKnopf(tester).onPressed,
        isNotNull,
        reason:
            'BEFUND 20.12.2026: die Vorauswahl blieb bei langsamer Ladung '
            'aus - jetzt folgt sie dem Lade-Ergebnis.',
      );

      // Und die Vorauswahl ist auch gespeicherte Stimmung.
      await tester.tap(find.byType(PrimaryButton));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(dienst.gesetzt, <Mood>[
        Mood.happy,
      ], reason: 'Die Vorauswahl war der geladene Stand.');
      // Der Bestätigungs-Snackbar hat einen Timer - auslaufen lassen.
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('eine eigene Wahl bleibt nach dem Lade-Ergebnis stehen', (
      tester,
    ) async {
      final dienst = _FakeDienst(supabase.Supabase.instance.client);
      await zeigePicker(tester, dienst);

      // Der Nutzer tippt SELBST - bevor der Server antwortet.
      await tester.tap(find.text(L10n.tWithoutContext(Mood.relaxed.labelKey)));
      await tester.pump();

      dienst.ladefund = Mood.happy;
      dienst.ladeFreigabe.complete();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      await tester.tap(find.byType(PrimaryButton));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        dienst.gesetzt,
        <Mood>[Mood.relaxed],
        reason:
            'Wer selbst gewählt hat, dessen Wahl bleibt - das Lade-Ergebnis '
            'darf sie nicht überschreiben.',
      );
      // Der Bestätigungs-Snackbar hat einen Timer - auslaufen lassen.
      await tester.pump(const Duration(seconds: 5));
    });
  });
}
