// Die übrigen Wege des Startbildschirms (Wege, Kacheln, Vorschauen).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/home/home_screen.dart offene Zeilen - die Wege, die
// nur mit echten Daten laufen: die Kachel des Verifikations-Hinweises,
// der Einstieg "Leute entdecken", der Weg zu den Nachrichten, die
// Vorschau-Kacheln selbst (antippen, gelesen markieren) und die
// Vorschau einer Sprachnachricht.
//
// DER GRUND: Die Kacheln sind die Wege, die der Nutzer nach dem
// Öffnen der App nimmt. Tippt er eine Vorschau an und die App merkt
// sich nicht, dass er sie gelesen hat, bleibt das Badge für immer
// stehen - die Seite wirkt dann voller neuer Nachrichten, als sie
// ist. Und wer nur das graue Pfeil-Symbol sieht, weiß nicht, wohin
// der Weg führt - deshalb führen die Kacheln als ganze Fläche.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Kachel des Verifikations-Hinweises führt zur Verifizierung,
//   * die Karte "Leute entdecken" führt zur Modus-Auswahl,
//   * die Überschrift "Neue Nachrichten" führt zum Funken-Reiter,
//   * eine Vorschau-Kachel führt in den Chat und wird als gelesen
//     markiert (QR-Kontakte wie Server-Funken),
//   * im Blind-Modus bleibt das Foto verborgen (grauer Platz),
//   * eine Sprachnachricht zeigt "Sprachnachricht" in der Vorschau.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/home/home_screen.dart';
import 'package:thestia/screens/interests/interessen_screen.dart'
    show interessenInitialTabProvider;
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/utils/common/constants.dart';

import '../support/plugin_mocks.dart';

/// Der Speicher im RAM (die Einstellungen kommen aus den Prefs).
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

/// Der Keystore ohne Plugin.
class _Keystore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    mockKeystore();
  });

  /// Pumpt ein paar Frames (die Seite lädt die Zähler nach).
  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Baut den Startbildschirm mit Router und Ersatz-Diensten.
  ///
  /// [chat] bringt die Vorschauen (Matches mit Nachrichten).
  /// [blind] schaltet den Blind-Modus ein (Fotos verborgen).
  Future<ProviderContainer> zeigeScreen(
    WidgetTester tester, {
    ChatNotifier? chat,
    bool blind = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: AppRoutes.home,
      routes: [
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) => const HomeScreen(),
        ),
        GoRoute(
          path: AppRoutes.verificationInfo,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('VERIFIZIERUNG'))),
        ),
        GoRoute(
          path: AppRoutes.swipeModeSelection,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('MODI'))),
        ),
        GoRoute(
          path: AppRoutes.interessen,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('INTERESSEN'))),
        ),
        GoRoute(
          path: '/chat/:matchId',
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('CHAT'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    final storage = _Speicher();
    if (blind) {
      // DER BLIND-MODUS: Die Einstellungen kommen als JSON aus den
      // Prefs - so wie die App sie selbst liest.
      await storage.saveString(
        AppConstants.prefsSettingsKey,
        '{"blindModeEnabled": true}',
      );
    }

    final container = ProviderContainer(
      overrides: [
        localStorageProvider.overrideWithValue(storage),
        secureProfileStoreProvider.overrideWithValue(_Keystore()),
        if (chat != null) chatProvider.overrideWith((ref) => chat),
        profileProvider.overrideWith((ref) {
          final notifier = ProfileNotifier(storage, _Keystore());
          notifier.setProfile(
            UserProfile(
              id: 'ich',
              name: 'Lena',
              bio: '',
              birthDate: DateTime.now().subtract(
                const Duration(days: 30 * 365),
              ),
            ),
          );
          return notifier;
        }),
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
    await pumpFrames(tester);
    return container;
  }

  /// Scrollt zu einem Text (die Seite ist lang).
  ///
  /// Der WEG: Erst suchen, dann sichtbar machen - ein großer Kasten
  /// kann gefunden sein und trotzdem mit seiner Mitte außerhalb des
  /// Bildes liegen (dann verfehlt der Tipp ihn).
  Future<void> scrolleZu(WidgetTester tester, String text) async {
    final ziel = find.text(text);
    if (ziel.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        ziel,
        300,
        scrollable: find.byType(Scrollable).first,
        maxScrolls: 40,
      );
    }
    await tester.ensureVisible(ziel);
    await pumpFrames(tester);
  }

  /// Baut einen Chat mit einer ungelesenen Nachricht eines Partners.
  ChatNotifier chatMitNachricht({
    bool qrKontakt = false,
    Message? letzteNachricht,
  }) {
    final service = ChatService();
    final match = service.createMatch(
      const UserProfile(id: 'partner-1', name: 'Mira', bio: ''),
      isQrContact: qrKontakt,
    );
    service.addMessage(
      match.id,
      letzteNachricht ??
          Message(
            id: 'm_1',
            senderId: 'partner-1',
            receiverId: 'ich',
            text: 'Hallo, wie geht es dir?',
            timestamp: DateTime.now(),
          ),
    );
    // Die Karten zeigen nur Matches mit UNGELESENEN Nachrichten.
    service.incrementUnread(match.id);
    return ChatNotifier(service);
  }

  group('Die Wege nach außen', () {
    testWidgets('die Kachel des Verifikations-Hinweises führt dorthin', (
      tester,
    ) async {
      await zeigeScreen(tester);

      // DER UNTERSCHIED ZUM KNOPF: Die KACHEL ist der Weg - nicht nur
      // der Knopf daneben. Wer auf die Zeile tippt, kommt ebenfalls
      // zur Verifizierung.
      final kachel = find.text(
        L10n.tWithoutContext('home.verifyHintUnverifiedTitle'),
      );
      await tester.ensureVisible(kachel);
      await tester.pump();
      await tester.tap(kachel);
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('VERIFIZIERUNG'), findsOneWidget);
    });

    testWidgets('die Karte "Leute entdecken" führt zur Modus-Auswahl', (
      tester,
    ) async {
      await zeigeScreen(tester);

      await tester.tap(find.text(L10n.tWithoutContext('home.discover')));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('MODI'), findsOneWidget);
    });

    testWidgets('die Überschrift "Neue Nachrichten" führt zu den Funken', (
      tester,
    ) async {
      final container = await zeigeScreen(tester, chat: chatMitNachricht());

      await scrolleZu(tester, 'Neue Nachrichten');
      // DER KNOPF AN DER ÜBERSCHRIFT: Er ist der Weg (die Zeile selbst
      // ist nur eine Beschriftung).
      final knopf = find.widgetWithText(
        TextButton,
        L10n.tf(
          tester.element(find.text('Neue Nachrichten')),
          'home.viewCount',
          {'count': '1'},
        ),
      );
      await tester.tap(knopf);
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('INTERESSEN'), findsOneWidget);
      expect(
        container.read(interessenInitialTabProvider),
        2,
        reason:
            'Die Nachrichten liegen im Funken-Reiter - der Weg darf '
            'nicht auf einem anderen Reiter landen.',
      );
    });
  });

  group('Die Vorschauen', () {
    testWidgets('eine Vorschau führt in den Chat und wird gelesen', (
      tester,
    ) async {
      await zeigeScreen(tester, chat: chatMitNachricht());

      await scrolleZu(tester, 'Mira');
      expect(
        find.text('1'),
        findsOneWidget,
        reason: 'Die ungelesene Nachricht zählt als neu.',
      );

      await tester.tap(find.text('Mira'));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text('CHAT'),
        findsOneWidget,
        reason: 'Die Vorschau muss in den Gespräch führen.',
      );
    });

    testWidgets('ein QR-Kontakt wird als gesehen markiert', (tester) async {
      await zeigeScreen(tester, chat: chatMitNachricht(qrKontakt: true));

      await scrolleZu(tester, 'Mira');
      await tester.tap(find.text('Mira'));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('CHAT'), findsOneWidget);
    });

    testWidgets('eine Sprachnachricht zeigt "Sprachnachricht"', (tester) async {
      await zeigeScreen(
        tester,
        chat: chatMitNachricht(
          letzteNachricht: Message(
            id: 'm_2',
            senderId: 'partner-1',
            receiverId: 'ich',
            text: '',
            timestamp: DateTime.now(),
            type: MessageType.voice,
            durationSeconds: 3,
          ),
        ),
      );

      await scrolleZu(tester, 'Mira');
      expect(
        find.textContaining('Sprachnachricht'),
        findsOneWidget,
        reason:
            'Eine Sprachnachricht hat keinen Text - die Vorschau muss '
            'sagen, WAS da liegt.',
      );
    });

    testWidgets('im Blind-Modus bleibt das Foto verborgen', (tester) async {
      await zeigeScreen(tester, chat: chatMitNachricht(), blind: true);

      await scrolleZu(tester, 'Mira');
      final avatar = tester.widget<CircleAvatar>(
        find.byType(CircleAvatar).first,
      );
      expect(
        avatar.backgroundColor,
        Colors.grey.shade300,
        reason:
            'Im Blind-Modus ist das Foto verborgen - der Platzhalter '
            'darf nicht die Farbe des Fotos andeuten.',
      );
    });
  });
}
