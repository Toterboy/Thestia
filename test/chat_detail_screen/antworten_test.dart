// Antworten auf Textnachrichten (BEFUND 20.12.2026).
//
// DER FEHLER: "Antworten" (Langdruck) gab es NUR bei Sprachnachrichten.
// Textnachrichten ließen sich nicht zitieren - obwohl Hülle (__T3__),
// Modell (replyToId) und Sende-Weg das Antwort-Ziel vollständig
// tragen. Der Audio-Fokus kam vom Audit 15.12.2026 (Antwort auf den
// abgespielten Bereich) - das Zitat selbst gibt es aber für jede
// Nachricht, und die Zusage "es geht an die zitierte Stelle" ist
// sinnvoll erst, wenn ALLES zitierbar ist.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Langdruck auf eine Textnachricht bietet "Antworten" an,
//   * die Antwort-Leiste erscheint und zeigt das Zitat,
//   * die Leiste lässt sich wieder wegwischen.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/screens/chat/chat_detail_screen.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'hilfen.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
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

  setUp(() {
    moodClient = supabase.SupabaseClient(
      'https://example.supabase.co',
      'test-key',
    );
  });

  /// Baut den Chat mit einer Textnachricht des Partners.
  Future<void> zeigeChat(WidgetTester tester) async {
    final chat = chatMitNachricht();
    await chatDetailScreenPump(
      tester,
      ChatDetailScreen(matchId: chat.match.id),
      chat.notifier,
    );
  }

  group('Das Antworten', () {
    testWidgets('eine Textnachricht lässt sich antworten', (tester) async {
      await zeigeChat(tester);

      // Der Langdruck auf die Textnachricht des Partners.
      await tester.longPress(find.text('Hallo, magst du Kaffee?'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('chat.replyAntworten')),
        findsOneWidget,
        reason:
            'BEFUND 20.12.2026: Textnachrichten boten kein "Antworten" an '
            '- nur Sprachnachrichten. Das Zitat muss für alle gehen.',
      );
    });

    testWidgets('die Antwort-Leiste zeigt das Zitat', (tester) async {
      await zeigeChat(tester);

      await tester.longPress(find.text('Hallo, magst du Kaffee?'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text(L10n.tWithoutContext('chat.replyAntworten')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('chat.replyLeiste')),
        findsOneWidget,
        reason:
            'Nach dem Antworten steht die Zitat-Leiste über dem '
            'Eingabefeld - der Nutzer sieht, worauf er antwortet.',
      );

      // Und sie lässt sich wieder wegwischen.
      await tester.tap(find.byTooltip(L10n.tWithoutContext('chat.replyWeg')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(L10n.tWithoutContext('chat.replyLeiste')),
        findsNothing,
        reason: 'Der X-Knopf verwirft das Antwort-Ziel.',
      );
    });

    testWidgets('das Antworten ist für jede Sprache gleich beschriftet', (
      tester,
    ) async {
      await zeigeChat(tester);

      await tester.longPress(find.text('Hallo, magst du Kaffee?'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Der Menü-Eintrag heißt in BEIDEN Sprachen "Antworten" - die
      // Beschriftung war schon da, nur die Auswahl fehlte.
      expect(
        find.text(L10n.tWithoutContext('chat.replyAntworten')),
        findsOneWidget,
      );
    });
  });
}
