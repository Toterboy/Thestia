// Der Mood-Provider (Tages-Stimmung).
//
// ANLASS (20.12.2026, Funktions-Inventar): Der Provider war bisher nur
// über den Picker-Bildschirm indirekt getestet - Lade-Weg,
// Fehler-Übersetzung und der Zustand nach dem Setzen waren nie
// geprüft. Genau diese Teile hängen aber am Daten-Rundlauf (Export,
// Profil-Karte).
//
// WAS HIER GEPRÜFT WIRD:
//   * beim Aufbau wird der Stand vom Server geladen,
//   * setMood aktualisiert den Zustand und meldet dem Server,
//   * ein Lade-Fehler bleibt unauffaellig (null statt Absturz),
//   * laden() wartet das Ergebnis ab (der Export braucht das).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/profile/user_mood.dart';
import 'package:thestia/providers/profile/mood_provider.dart';
import 'package:thestia/services/server/mood_service.dart';

import '../support/plugin_mocks.dart';

/// Der Mood-Dienst als Attrappe: merkt sich Aufrufe, kann werfen.
class _FakeDienst extends MoodService {
  _FakeDienst()
    : super(supabase.SupabaseClient('https://example.supabase.co', 'test-key'));

  /// Was das Laden liefern soll (oder der Wurf).
  Mood? ladefund;
  bool laedtFehler = false;

  /// Die gesetzten Moods.
  final List<Mood> gesetzt = <Mood>[];

  @override
  Future<Mood?> getTodayMood() async {
    if (laedtFehler) throw Exception('Server weg');
    return ladefund;
  }

  @override
  Future<void> setMood(Mood mood) async {
    gesetzt.add(mood);
  }
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    mockPfadProvider();
    mockKeystore();
  });

  /// Ein Container mit dem Mood-Dienst als Attrappe.
  ///
  /// Ein ZUHÖRER hält den autoDispose-Provider am Leben - sonst wird
  /// er zwischen zwei Lesungen entsorgt und lädt jedes Mal neu.
  ProviderContainer containerMit(_FakeDienst dienst) {
    final container = ProviderContainer(
      overrides: [moodServiceProvider.overrideWithValue(dienst)],
    );
    addTearDown(container.dispose);
    final zuhoerer = container.listen(moodProvider, (vorher, nachher) {});
    addTearDown(zuhoerer.close);
    return container;
  }

  group('Der Mood-Provider', () {
    test('beim Aufbau wird der Stand geladen', () async {
      final dienst = _FakeDienst()..ladefund = Mood.tired;
      final container = containerMit(dienst);

      expect(container.read(moodProvider), isNull, reason: 'Start: leer.');
      // Das Laden läuft asynchron.
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(moodProvider),
        Mood.tired,
        reason: 'Der Server-Stand muss uebernommen werden.',
      );
    });

    test('setMood aktualisiert den Zustand', () async {
      final dienst = _FakeDienst();
      final container = containerMit(dienst);

      await container.read(moodProvider.notifier).setMood(Mood.flirty);

      expect(dienst.gesetzt, <Mood>[Mood.flirty]);
      expect(
        container.read(moodProvider),
        Mood.flirty,
        reason: 'Nach dem Setzen zeigt die Karte sofort die neue Stimmung.',
      );
    });

    test('ein Lade-Fehler bleibt unauffaellig', () async {
      final dienst = _FakeDienst()..laedtFehler = true;
      final container = containerMit(dienst);

      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(moodProvider),
        isNull,
        reason:
            'Ein Fehler beim Laden darf die App nicht abstuerzen - '
            'einfach keine Stimmung zeigen.',
      );
    });

    test('laden() wartet das Ergebnis ab', () async {
      final dienst = _FakeDienst()..ladefund = Mood.relaxed;
      final container = containerMit(dienst);

      final ergebnis = await container.read(moodProvider.notifier).laden();

      expect(
        ergebnis,
        Mood.relaxed,
        reason:
            'Der Export liest die Stimmung ueber laden() - ohne Abwarten '
            'kam dort immer null heraus (BEFUND 20.12.2026).',
      );
    });
  });
}
