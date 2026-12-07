// Die Verbindungs-Anzeige im Chat-Kopf (07.12.2026).
//
// BETREIBERBEFUND: "Im Chat steht ja oben E2E entweder in Gelb oder
// Grün. Daran kann man aber erkennen, ob die Person online ist oder
// nicht und ob sie im Chat ist." Die Farbe kodierte also die Präsenz.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Anzeige sagt nur noch den WEG ("E2E" über den Server,
//     "P2P" direkt) in einer neutralen Theme-Farbe,
//   * kein offenes Schloss mehr (beide Wege sind verschlüsselt),
//   * der Tooltip nennt den Weg, nicht den Anwesenheitsstatus.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/screens/chat/chat_detail_screen.dart';
import 'package:thestia/services/chat/chat_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'hilfen.dart';

void main() {
  moodClient = supabase.SupabaseClient(
    'https://example.supabase.co',
    'test-key',
  );
  late FakeSupabaseServer server;

  tearDownAll(() async {
    await moodClient.dispose();
  });

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
    mockAufnahme();
    mockAudioPlayer();
    mockZeitzone();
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

  testWidgets('die Anzeige zeigt den Weg, nicht wer gerade online ist', (
    tester,
  ) async {
    final service = ChatService();
    final match = service.restoreServerMatch(
      '7',
      UserProfile(
        id: 'partner-1',
        name: 'Mira',
        bio: '',
        birthDate: DateTime.now().subtract(const Duration(days: 365 * 24)),
      ),
      DateTime.now(),
    )!;
    service.addMessage(
      match.id,
      Message(
        id: 'm_1',
        senderId: 'partner-1',
        receiverId: 'ich',
        text: 'Hallo!',
        timestamp: DateTime.now(),
      ),
    );
    final notifier = ChatNotifier(service);

    await chatDetailScreenPump(
      tester,
      ChatDetailScreen(matchId: match.id),
      notifier,
    );
    await tester.pump(const Duration(seconds: 25));
    await tester.pump();

    // Ohne Direktverbindung sagt die Anzeige "E2E" ...
    expect(find.text('E2E'), findsOneWidget);
    expect(find.text('P2P'), findsNothing);

    // ... in der NEUTRALEN Theme-Farbe. Vorher grün (online) bzw.
    // orange (wartend) - daran war die Anwesenheit abzulesen.
    final scheme = Theme.of(tester.element(find.text('E2E'))).colorScheme;
    final text = tester.widget<Text>(find.text('E2E'));
    expect(
      text.style?.color,
      scheme.onSecondaryContainer,
      reason:
          'Betreiberbefund: die Farbe verriet, ob die andere Person '
          'gerade in der App ist. Jetzt ist sie neutral.',
    );

    // Das Schloss bleibt zu - BEIDE Wege sind Ende-zu-Ende
    // verschlüsselt, ein offenes Schloss wäre irreführend.
    expect(find.byIcon(Icons.lock), findsWidgets);
    expect(find.byIcon(Icons.lock_open), findsNothing);

    // Und der Tooltip nennt den Weg.
    expect(
      find.byTooltip(L10n.tWithoutContext('chat.verbindungE2E')),
      findsOneWidget,
    );
  });
}
