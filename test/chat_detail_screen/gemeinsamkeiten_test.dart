// Die Gemeinsamkeiten-Leiste im Chat (07.12.2026).
//
// BETREIBERWUNSCH: "Die Gemeinsamkeiten sollen für die ersten 24
// Stunden nach Beginn des Funkens bleiben und danach weg sein, also
// diese Leiste im Chat. Generell soll man sie auch einfach so schon
// schließen können."
//
// WAS HIER GEPRÜFT WIRD:
//   * frischer Funke (unter 24 Stunden): die Leiste ist da,
//   * alter Funke (über 24 Stunden): die Leiste bleibt weg,
//   * der Schließen-Knopf blendet sie aus.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/chat/find_match_models.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/screens/chat/chat_detail_screen.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/dating_hour/find_your_match_service.dart';
import 'package:thestia/providers/chat/chat_provider.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'hilfen.dart';

/// Der Funke-Dienst im Test: liefert den Server-Stand des Matches
/// (dort steckt der Zeitstempel des Funk-Beginns).
class _FakeFunkeDienst extends FindYourMatchService {
  _FakeFunkeDienst(this.matches) : super(moodClient);

  final List<MatchWithState> matches;

  @override
  Future<List<MatchWithState>> listMatchesWithState() async => matches;
}

void main() {
  // DER STIMMUNGS-DIENST: Der Chat zeigt die Stimmungskarte - ohne den
  // Client schlägt der Aufbau fehl.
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

  /// Baut den Chat mit geteiltem Interesse "Pop" und einem
  /// Server-Funken, dessen Beginn [funkeBeginn] war.
  Future<void> zeigeChat(
    WidgetTester tester, {
    required DateTime funkeBeginn,
  }) async {
    final service = ChatService();
    // EIN Server-Funke (die ID "7") - nur dann wertet der Chat den
    // Server-Stand aus (lokale IDs überspringen ihn).
    final match = service.restoreServerMatch(
      '7',
      UserProfile(
        id: 'partner-1',
        name: 'Mira',
        bio: '',
        birthDate: DateTime.now().subtract(const Duration(days: 365 * 24)),
        interests: <String>['Pop', 'Wandern'],
      ),
      DateTime.now(),
    )!;
    service.addMessage(
      match.id,
      Message(
        id: 'm_1',
        senderId: 'partner-1',
        receiverId: 'ich',
        text: 'Hallo, magst du Kaffee?',
        timestamp: DateTime.now(),
      ),
    );
    final notifier = ChatNotifier(service);

    await chatDetailScreenPump(
      tester,
      ChatDetailScreen(matchId: match.id),
      notifier,
      overrides: [
        // Das eigene Profil MIT dem geteilten Interesse - sonst gibt
        // es keine Gemeinsamkeit und die Leiste nie.
        profileProvider.overrideWith((ref) {
          final profil = ProfileNotifier(
            FakeLocalStorage(),
            FakeSecureProfileStore(),
          );
          profil.setProfile(
            UserProfile(
              id: 'ich',
              name: 'Lena',
              bio: '',
              birthDate: DateTime(1995, 6, 1),
              interests: <String>['Pop'],
            ),
          );
          return profil;
        }),
        findYourMatchServiceProvider.overrideWithValue(
          _FakeFunkeDienst([
            MatchWithState(
              matchId: 7,
              partner: UserProfile(
                id: 'partner-1',
                name: 'Mira',
                bio: '',
                birthDate: DateTime.now().subtract(
                  const Duration(days: 365 * 24),
                ),
                interests: <String>['Pop', 'Wandern'],
              ),
              unlockLevel: 0,
              failedAttempts: 0,
              createdAt: funkeBeginn,
            ),
          ]),
        ),
      ],
    );
    // Der Server-Stand wird asynchron geladen - der Herz-Teil braucht
    // einen Frame länger.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // Die Hintergrund-Aufrufe (Sicherheitsnummer u. a.) haben eigene
    // Zeitgrenzen - die müssen verstreichen, sonst steht ein Timer am
    // Testende offen.
    await tester.pump(const Duration(seconds: 25));
  }

  testWidgets('ein frischer Funke zeigt die Gemeinsamkeiten-Leiste', (
    tester,
  ) async {
    await zeigeChat(tester, funkeBeginn: DateTime.now());

    expect(
      find.text('Hallo, magst du Kaffee?'),
      findsOneWidget,
      reason:
          'Der Chat-Screen muss aufgebaut sein, sonst prüft der Test nichts.',
    );
    expect(
      find.textContaining('Gemeinsam:'),
      findsOneWidget,
      reason:
          'In den ersten 24 Stunden hilft die Leiste beim Kennenlernen '
          '("beide mögen Pop").',
    );
  });

  testWidgets('nach 24 Stunden bleibt die Leiste weg', (tester) async {
    await zeigeChat(
      tester,
      funkeBeginn: DateTime.now().subtract(const Duration(hours: 25)),
    );

    expect(
      find.textContaining('Gemeinsam:'),
      findsNothing,
      reason:
          'Der Betreiberwunsch: die Leiste soll "für die ersten 24 '
          'Stunden nach Beginn des Funkens bleiben und danach weg sein".',
    );
  });

  testWidgets('der Schließen-Knopf blendet die Leiste aus', (tester) async {
    await zeigeChat(tester, funkeBeginn: DateTime.now());
    expect(find.textContaining('Gemeinsam:'), findsOneWidget);

    // Der Schließen-Knopf DIESER Leiste (im Chat gibt es weitere
    // Schließen-Symbole - z. B. am Date-Rad).
    final leisteZeile = find.ancestor(
      of: find.byType(ActionChip),
      matching: find.byType(Row),
    );
    await tester.tap(
      find.descendant(of: leisteZeile, matching: find.byIcon(Icons.close)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.textContaining('Gemeinsam:'),
      findsNothing,
      reason:
          'Der Betreiberwunsch: "generell soll man sie auch einfach so '
          'schon schließen können."',
    );
  });
}
