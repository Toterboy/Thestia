// Die Meldungen des Chats: Funke, Nachricht und ihre Unterdrückung.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/providers/chat/chat_provider.dart 23 offene Zeilen - die
// Benachrichtigungen für Funke und Nachricht, die Unterdrückung im
// offenen Chat und das Aufräumen beim Kontowechsel.
//
// DER WEG: Der Notifier wird mit einem echten Chat-Service gebaut (alles
// im Speicher), der Benachrichtigungs-Dienst spricht über das
// Plugin-Interface - dort zeichnet ein Fake auf, WAS das System später
// sehen würde.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein neuer Funke und eine Nachricht des Partners erzeugen eine
//     Meldung mit den richtigen Worten,
//   * im offenen Chat gibt es keine Meldung (die Nachricht ist sichtbar),
//   * die Unterdrückung gilt nur für den Partner des offenen Chats und
//     nur bei laufender App,
//   * das Löschen der eigenen Daten leert alles,
//   * der Export liefert die gespeicherten Kontakte mit ihren IDs.
//
// WARUM DIE WORTE WICHTIG SIND: Die Meldung ist der einzige Ort, an dem
// der Nutzer etwas von der Nachricht erfährt - ein leeres "title" wäre
// eine Meldung ohne Aussage.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    hide Message;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/storage/local_storage.dart';

import '../support/plugin_mocks.dart';
import '../support/router_harness.dart';

/// Eine Meldung, die das System gesehen hätte.
class _Gezeigt {
  const _Gezeigt({required this.id, this.title, this.body, this.payload});

  final int id;
  final String? title;
  final String? body;
  final String? payload;
}

/// Der Android-Fake des Benachrichtigungs-Plugins.
///
/// DER GRUND: Der Dienst ruft das Plugin über die Plattform-Schnittstelle
/// auf. Ein Fake dort ersetzt den Geräte-Aufruf - und zeichnet auf, WAS
/// das System-Tray später zeigen würde.
class _FakeBenachrichtigungen extends AndroidFlutterLocalNotificationsPlugin {
  final List<_Gezeigt> gezeigt = <_Gezeigt>[];

  @override
  Future<bool> initialize({
    required AndroidInitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback?
    onDidReceiveBackgroundNotificationResponse,
  }) async {
    return true;
  }

  @override
  Future<NotificationAppLaunchDetails?>
  getNotificationAppLaunchDetails() async {
    return null;
  }

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    AndroidNotificationDetails? notificationDetails,
    String? payload,
  }) async {
    gezeigt.add(_Gezeigt(id: id, title: title, body: body, payload: payload));
  }
}

void main() {
  late _FakeBenachrichtigungen plugin;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await mockPfadProvider();
    mockKeystore();
    // HIVE: der Chat- und der Signal-Dienst legen ihre Boxen dort ab.
    await mockHive();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    plugin = _FakeBenachrichtigungen();
    FlutterLocalNotificationsPlatform.instance = plugin;
    mockZeitzone();
  });

  /// Fährt den Testkörper im Android-Zweig des Plugins aus.
  ///
  /// DER GRUND: Der Dienst spricht das Android-Plugin an - im Test gibt
  /// es kein Gerät, also muss der Zweig umgeleitet werden. Und:
  /// `debugDefaultTargetPlatformOverride` muss am Ende eines Tests wieder
  /// auf null stehen (das prüft das Test-Framework), deshalb wird es
  /// hier im `finally` zurückgesetzt - auch wenn der Test vorher
  /// fehlgeschlagen ist.
  Future<void> alsAndroid(Future<void> Function() koerper) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await koerper();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  UserProfile partner() => UserProfile(
    id: 'partner-1',
    name: 'Mira',
    bio: '',
    birthDate: DateTime.now().subtract(const Duration(days: 24 * 365)),
  );

  Message nachrichtVonPartner() => Message(
    id: 'm_1',
    senderId: 'partner-1',
    receiverId: 'ich',
    text: 'Hallo, magst du Kaffee?',
    timestamp: DateTime.now(),
  );

  /// Baut den Notifier und fängt einen echten WidgetRef ein.
  ///
  /// Die Meldungen brauchen einen Ref (die Schalter der Einstellungen
  /// werden dort gelesen) - genau wie in der App.
  Future<(ChatNotifier, WidgetRef)> notifierMitRef(WidgetTester tester) async {
    final notifier = ChatNotifier(ChatService());
    WidgetRef? gefangen;
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(TestSpeicher()),
        ],
        child: Consumer(
          builder: (context, ref, child) {
            gefangen = ref;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pump();
    return (notifier, gefangen!);
  }

  group('Die Meldungen', () {
    testWidgets('ein neuer Funke meldet sich', (tester) async {
      await alsAndroid(() async {
        final (notifier, ref) = await notifierMitRef(tester);

        notifier.addMatch(partner(), ref: ref);
        await tester.pump();

        expect(plugin.gezeigt, hasLength(1));
        expect(plugin.gezeigt.first.title, 'Neuer Funke!');
        expect(
          plugin.gezeigt.first.body,
          contains('Mira'),
          reason:
              'Die Meldung muss sagen, MIT WEM sich etwas getan hat - '
              'sonst ist sie nur ein leises Pingen.',
        );
      });
    });

    testWidgets('eine Nachricht des Partners meldet sich', (tester) async {
      await alsAndroid(() async {
        final (notifier, ref) = await notifierMitRef(tester);
        notifier.addMatch(partner());
        final match = notifier.state.single;

        notifier.addMessage(match.id, nachrichtVonPartner(), ref: ref);
        await tester.pump();

        expect(plugin.gezeigt, hasLength(1));
        expect(plugin.gezeigt.first.title, 'Mira');
        expect(plugin.gezeigt.first.body, 'Hallo, magst du Kaffee?');
      });
    });

    testWidgets('im offenen Chat gibt es keine Meldung', (tester) async {
      await alsAndroid(() async {
        final (notifier, ref) = await notifierMitRef(tester);
        notifier.addMatch(partner());
        final match = notifier.state.single;
        // DER OFFENE CHAT: die Nachricht erscheint gerade auf dem
        // Bildschirm - eine Meldung wäre eine Falschmeldung.
        ref.read(activeChatIdProvider.notifier).state = match.id;

        notifier.addMessage(match.id, nachrichtVonPartner(), ref: ref);
        await tester.pump();

        expect(
          plugin.gezeigt,
          isEmpty,
          reason:
              'Wer die Nachricht schon sieht, darf nicht noch einmal '
              'gestört werden.',
        );
      });
    });
  });

  group('Die Unterdrückung', () {
    testWidgets('sie gilt nur für den Partner des offenen Chats', (
      tester,
    ) async {
      await alsAndroid(() async {
        final (_, ref) = await notifierMitRef(tester);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        ref.read(activeChatPeerIdProvider.notifier).state = 'partner-1';

        // AUDIT 4 (L-4): Die Push-Metadaten tragen nur noch die
        // Kurzform (from_hash) - verglichen wird die nachgerechnete.
        expect(
          shouldSuppressNotificationForPeer(ref, shortIdHash('partner-1')),
          isTrue,
          reason: 'Der Chat mit der Person ist offen und die App läuft.',
        );
        expect(
          shouldSuppressNotificationForPeer(ref, shortIdHash('jemand-anderes')),
          isFalse,
        );
        expect(
          shouldSuppressNotificationForPeer(null, shortIdHash('partner-1')),
          isFalse,
        );
        expect(shouldSuppressNotificationForPeer(ref, ''), isFalse);
      });
    });

    testWidgets('im Hintergrund wird weiter gemeldet', (tester) async {
      await alsAndroid(() async {
        final (_, ref) = await notifierMitRef(tester);
        ref.read(activeChatPeerIdProvider.notifier).state = 'partner-1';
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);

        expect(
          shouldSuppressNotificationForPeer(ref, shortIdHash('partner-1')),
          isFalse,
          reason:
              'Im Hintergrund sieht der Nutzer die Nachricht nicht - '
              'die System-Meldung ist dann der einzige Hinweis.',
        );
        // ZURÜCK IN DEN VORDERGRUND: sonst beeinflusst dieser Test die
        // danach folgenden.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
    });
  });

  group('Das Aufräumen', () {
    test('das Löschen der eigenen Daten leert alles', () async {
      final notifier = ChatNotifier(ChatService());
      notifier.addMatch(partner());
      expect(notifier.state, hasLength(1));

      await notifier.deleteOwnedData('ich');

      expect(
        notifier.state,
        isEmpty,
        reason:
            'Beim Kontowechsel darf Konto B nichts von Konto A sehen - '
            'und die Löschung muss alles entfernen.',
      );
    });

    test('der Export liefert die gespeicherten Kontakte', () {
      final notifier = ChatNotifier(ChatService());
      final match = notifier.findOrCreateMatch(
        '11111111-2222-3333-4444-555555555555',
      );
      expect(match, isNotNull);

      final export = notifier.exportQrContacts();

      expect(export, hasLength(1));
      expect(export.single['matchId'], match!.id);
      expect(
        export.single['partnerId'],
        '11111111-2222-3333-4444-555555555555',
      );
    });
  });
}
