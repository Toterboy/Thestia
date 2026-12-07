// Weniger Popups in den Chatfenstern (07.12.2026).
//
// BETREIBERBEFUND: "Es sind generell eher zu viele Popups in den
// Chatfenstern." Drei Quellen dafür:
//   * das Quiz-Banner ließ sich gar nicht wegtun und kam bei jedem
//     Öffnen wieder,
//   * der Verbindungs-Hinweis war nur "pro Öffnen" wegtippbar,
//   * Quiz-Banner und Date-Rad kamen gleichzeitig (beide ab 50-70
//     Nachrichten).
//
// WAS HIER GEPRÜFT WIRD:
//   * maximal ein Vorschlag zur Zeit (das Quiz hat Vorrang - es ist
//     bei gesperrten Chats der Weg zur Foto-Freischaltung),
//   * das Quiz-Banner lässt sich schließen und bleibt weg,
//   * der Verbindungs-Hinweis bleibt nach dem Schließen dauerhaft weg.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/find_match_models.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/screens/chat/chat_detail_screen.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/dating_hour/quiz_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/utils/common/constants.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'hilfen.dart';

/// Der Quiz-Dienst im Test: das Quiz ist gesperrt (dann erscheint das
/// Banner überhaupt erst).
class _FakeQuiz extends QuizService {
  _FakeQuiz() : super(moodClient);

  @override
  Future<QuizState?> getState(int matchId) async => const QuizState(
    matchId: 7,
    partnerId: 'partner-1',
    unlockLevel: 0,
    failedAttempts: 0,
    createdVia: 'find_match',
  );
}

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

  /// Baut den Chat mit [nachrichten] Nachrichten. Der [speicher] bleibt
  /// über mehrere Bildschirme hinweg derselbe - nur so lässt sich
  /// prüfen, dass eine Schließ-Entscheidung BLEIBT.
  Future<void> zeigeChat(
    WidgetTester tester, {
    required FakeLocalStorage speicher,
    required int nachrichten,
  }) async {
    // Der Hinweis auf den Chat-Hintergrund stört nur.
    await speicher.saveString(
      AppConstants.prefsSettingsKey,
      '{"chatBackgroundSeen": true}',
    );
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
    for (var i = 0; i < nachrichten; i++) {
      service.addMessage(
        match.id,
        Message(
          id: 'm_$i',
          senderId: i.isEven ? 'partner-1' : 'ich',
          receiverId: i.isEven ? 'ich' : 'partner-1',
          text: 'Nachricht $i',
          timestamp: DateTime.now().subtract(
            Duration(minutes: nachrichten - i),
          ),
        ),
      );
    }
    final notifier = ChatNotifier(service);

    await chatDetailScreenPump(
      tester,
      ChatDetailScreen(matchId: match.id),
      notifier,
      overrides: [
        localStorageProvider.overrideWithValue(speicher),
        quizServiceProvider.overrideWithValue(_FakeQuiz()),
      ],
    );
    // Die Hintergrund-Aufrufe haben eigene Zeitgrenzen.
    await tester.pump(const Duration(seconds: 25));
    await tester.pump();
  }

  /// Der Schließen-Knopf einer Karte (an ihrer Zeile ausgerichtet).
  Finder schliesserVon(String textKey) {
    final zeile = find.ancestor(
      of: find.text(L10n.tWithoutContext(textKey)),
      matching: find.byType(Row),
    );
    return find.descendant(
      of: zeile,
      matching: find.widgetWithIcon(IconButton, Icons.close),
    );
  }

  group('Weniger Popups', () {
    testWidgets('das Quiz hat Vorrang - und nie zusammen mit dem Rad', (
      tester,
    ) async {
      final speicher = FakeLocalStorage();
      await zeigeChat(tester, speicher: speicher, nachrichten: 110);

      // Bei einem gesperrten Chat ist das Quiz der Weg zur Foto-
      // Freischaltung - es kommt zuerst.
      expect(
        find.text(L10n.tWithoutContext('chat.quizBanner')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('chat.ideaWheelBtn')),
        findsNothing,
        reason:
            'Betreiberwunsch: "zu viele Popups" - maximal ein Vorschlag '
            'zur Zeit. Das Rad wartet, bis das Quiz weg ist.',
      );

      // Nach dem Schließen des Quiz ist das Rad der NÄCHSTE Vorschlag -
      // nicht gleichzeitig, sondern danach.
      await tester.tap(schliesserVon('chat.quizBanner'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(L10n.tWithoutContext('chat.ideaWheelBtn')),
        findsOneWidget,
      );
    });

    testWidgets('das Quiz-Banner lässt sich schließen und bleibt weg', (
      tester,
    ) async {
      final speicher = FakeLocalStorage();
      await zeigeChat(tester, speicher: speicher, nachrichten: 110);

      await tester.tap(schliesserVon('chat.quizBanner'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(L10n.tWithoutContext('chat.quizBanner')), findsNothing);
      // Das Rad rückt nach - und wird auch geschlossen.
      expect(
        find.text(L10n.tWithoutContext('chat.ideaWheelBtn')),
        findsOneWidget,
      );
      await tester.tap(schliesserVon('chat.ideaWheelBtn'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Und beim nächsten Öffnen bleibt beides weg - beide
      // Entscheidungen sind gemerkt.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await zeigeChat(tester, speicher: speicher, nachrichten: 110);
      expect(
        find.text(L10n.tWithoutContext('chat.ideaWheelBtn')),
        findsNothing,
        reason: 'Auch die Rad-Entscheidung bleibt gemerkt.',
      );
      expect(
        find.text(L10n.tWithoutContext('chat.quizBanner')),
        findsNothing,
        reason:
            'Vorher kam das Quiz-Banner bei JEDEM Öffnen wieder - genau '
            'das war der Betreiberbefund.',
      );
    });

    testWidgets('der Verbindungs-Hinweis bleibt dauerhaft weg', (tester) async {
      final speicher = FakeLocalStorage();
      await zeigeChat(tester, speicher: speicher, nachrichten: 5);

      expect(
        find.text(L10n.tWithoutContext('chat.relayBannerShort')),
        findsOneWidget,
        reason: 'Ohne Direktverbindung erklärt der Hinweis die Lage.',
      );

      await tester.tap(schliesserVon('chat.relayBannerShort'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(L10n.tWithoutContext('chat.relayBannerShort')),
        findsNothing,
      );

      // Neues Öffnen: der Hinweis bleibt weg (vorher "pro Öffnen").
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await zeigeChat(tester, speicher: speicher, nachrichten: 5);
      expect(
        find.text(L10n.tWithoutContext('chat.relayBannerShort')),
        findsNothing,
        reason:
            'Der Betreiberwunsch: weniger Popups - eine Weg-Klick-'
            'Entscheidung soll bleiben.',
      );
    });
  });
}
