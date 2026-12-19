// Der Benachrichtigungs-Dienst - Anzeigen, Planung, Tap-Auswertung.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/server/notification_service.dart 93 offene Zeilen.
// Getestet waren nur zwei show-Aufrufe - nicht die Initialisierung,
// nicht der Tap-Handler, nicht die Planung, nicht die Schalter-Logik
// und nicht die vier Kategorie-Wege.
//
// DER GRUND: "Wenn man auf die Benachrichtigung drückt, soll man zum
// Chat kommen" - genau dieser Tap war der Betreiber-Befund, und der
// Weg dafür (Payload auswerten, auf den Handler warten) ist lang.
// Dazu die Schalter: eine abgeschaltete Kategorie darf nicht
// erscheinen, der Ruhemodus auch nicht - und die Altersfreigabe
// trotzdem IMMER.
//
// DER WEG: Ein handgeschriebener Android-Fake an der Plattform-
// Schnittstelle (Muster aus test/security/verification_hint_test.dart)
// und `debugDefaultTargetPlatformOverride`, weil das Plugin seine
// Aufrufe nach Plattform verteilt. Den WidgetRef für die Schalter-
// Prüfung liefert ein Consumer im Widget-Baum.
//
// WAS HIER GEPRÜFT WIRD:
//   * Start aus der Benachrichtigung (App war tot) liefert den Payload,
//   * ein Tap ohne Handler wird verworfen, mit Handler ausgeliefert,
//     und ein SPÄT verdrahteter Handler bekommt ihn noch (Warteschleife),
//   * die Planung nimmt nur Termine in der Zukunft an,
//   * die Schalter: Master, Ruhemodus, jede Kategorie einzeln,
//   * die Altersfreigabe geht auch ohne Einzel-Schalter raus,
//   * die vier Kategorie-Wege nutzen ihre eigenen Kanäle,
//   * Systemmeldungen laufen ohne Schalter.
//
// NICHT ABDECKBAR HIER: die Android-Kanal-Anlage in [initialize]
// (Platform.isAndroid) - die läuft nur auf dem Gerät.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/services/server/notification_service.dart';
import 'package:thestia/services/storage/local_storage.dart';

import '../support/plugin_mocks.dart';

/// Der Speicher im RAM (ohne Plugin).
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

/// Der Android-Fake des Benachrichtigungs-Plugins: merkt sich Anzeigen,
/// Planungen und Absagen.
class _FakePlugin extends AndroidFlutterLocalNotificationsPlugin {
  /// Die gezeigten Benachrichtigungen.
  final List<Map<String, dynamic>> gezeigt = <Map<String, dynamic>>[];

  /// Die geplanten Benachrichtigungen.
  final List<Map<String, dynamic>> geplant = <Map<String, dynamic>>[];

  /// Die abgesagten IDs.
  final List<int> storniert = <int>[];

  /// Der Start aus der Benachrichtigung (App war beendet).
  NotificationAppLaunchDetails? startDetails;

  @override
  Future<bool> initialize({
    required AndroidInitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback?
    onDidReceiveBackgroundNotificationResponse,
  }) async => true;

  @override
  Future<NotificationAppLaunchDetails?>
  getNotificationAppLaunchDetails() async => startDetails;

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    AndroidNotificationDetails? notificationDetails,
    String? payload,
  }) async {
    gezeigt.add(<String, dynamic>{
      'id': id,
      'title': title,
      'body': body,
      'channel': notificationDetails?.channelId,
      'payload': payload,
    });
  }

  @override
  Future<void> zonedSchedule({
    required int id,
    String? title,
    String? body,
    required tz.TZDateTime scheduledDate,
    String? payload,
    DateTimeComponents? matchDateTimeComponents,
    AndroidNotificationDetails? notificationDetails,
    AndroidScheduleMode scheduleMode = AndroidScheduleMode.exact,
  }) async {
    geplant.add(<String, dynamic>{
      'id': id,
      'title': title,
      'channel': notificationDetails?.channelId,
      'wann': scheduledDate,
    });
  }

  @override
  Future<void> cancel({required int id, String? tag}) async {
    storniert.add(id);
  }

  @override
  Future<void> createNotificationChannel(
    AndroidNotificationChannel channel,
  ) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakePlugin plugin;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    mockZeitzone();
  });

  setUp(() {
    plugin = _FakePlugin();
    FlutterLocalNotificationsPlatform.instance = plugin;
  });

  tearDown(() {
    NotificationService.tapHandler = null;
    debugDefaultTargetPlatformOverride = null;
  });

  /// Fährt den Testkörper im Android-Zweig des Plugins aus.
  ///
  /// WICHTIG: `debugDefaultTargetPlatformOverride` muss am ENDE des
  /// Testkörpers wieder auf null stehen - das prüft das Test-Framework
  /// VOR dem tearDown.
  Future<void> alsAndroid(Future<void> Function() koerper) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await koerper();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  /// Liefert einen [WidgetRef] für die Schalter-Prüfung.
  Future<(WidgetRef, ProviderContainer)> refFuer(WidgetTester tester) async {
    final container = ProviderContainer(
      overrides: [localStorageProvider.overrideWithValue(_Speicher())],
    );
    addTearDown(container.dispose);
    late WidgetRef ref;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, widgetRef, _) {
            ref = widgetRef;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pump();
    return (ref, container);
  }

  group('Der Start', () {
    // ANMERKUNG: Diese Tests laufen als NORMALE Tests - die Warte-
    // schleifen des Tap-Pfads brauchen echte Zeit (im Widget-Test läuft
    // die Test-Uhr nur auf Anstoß).
    test('aus der Benachrichtigung liefert den Ziel-Text', () async {
      // DER WEG: Die App war beendet und wurde per Tap auf die
      // Benachrichtigung gestartet - der Payload sagt, wohin.
      final ziele = <String>[];
      NotificationService.tapHandler = ziele.add;
      plugin.startDetails = const NotificationAppLaunchDetails(
        true,
        notificationResponse: NotificationResponse(
          payload: '/interessen',
          notificationResponseType:
              NotificationResponseType.selectedNotification,
        ),
      );

      await alsAndroid(() async {
        await NotificationService.instance.initialize();
      });

      expect(
        ziele,
        <String>['/interessen'],
        reason:
            'Der Ziel-Text muss beim Start ausgewertet werden - sonst '
            'landet der Nutzer auf dem Startbildschirm statt im Chat.',
      );
    });

    test('ein zweiter Start ändert nichts mehr', () async {
      await alsAndroid(() async {
        await NotificationService.instance.initialize();
        await NotificationService.instance.initialize();
      });

      expect(plugin.gezeigt, isEmpty);
    });
  });

  group('Der Tap', () {
    test('ohne Ziel-Text passiert nichts', () async {
      final ziele = <String>[];
      NotificationService.tapHandler = ziele.add;

      await alsAndroid(() async {
        NotificationService.onNotificationTap(
          const NotificationResponse(
            notificationResponseType:
                NotificationResponseType.selectedNotification,
          ),
        );
        NotificationService.onNotificationTap(
          const NotificationResponse(
            payload: '',
            notificationResponseType:
                NotificationResponseType.selectedNotification,
          ),
        );
      });

      expect(
        ziele,
        isEmpty,
        reason: 'Ohne Ziel ist nichts zu tun - und nichts zu melden.',
      );
    });

    test('liefert den Ziel-Text an den Handler', () async {
      final ziele = <String>[];
      NotificationService.tapHandler = ziele.add;

      await alsAndroid(() async {
        NotificationService.onNotificationTap(
          const NotificationResponse(
            payload: '/dating-hour',
            notificationResponseType:
                NotificationResponseType.selectedNotification,
          ),
        );
      });
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(ziele, <String>['/dating-hour']);
    });

    test('ein SPÄT verdrahteter Handler bekommt den Tap noch', () async {
      // DER WEG: Beim Start aus der Benachrichtigung ist der Handler
      // noch nicht verdrahtet (die App baut sich gerade auf). Der
      // Dienst wartet kurz - der Tap darf nicht verloren gehen.
      final ziele = <String>[];

      await alsAndroid(() async {
        NotificationService.onNotificationTap(
          const NotificationResponse(
            payload: '/interessen',
            notificationResponseType:
                NotificationResponseType.selectedNotification,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 300));
        NotificationService.tapHandler = ziele.add;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });

      expect(
        ziele,
        <String>['/interessen'],
        reason:
            'Der Handler wird evtl. erst später verdrahtet - der Tap '
            'muss dann trotzdem ankommen.',
      );
    });

    test('ohne Handler wird der Tap verworfen', () async {
      final ziele = <String>[];

      await alsAndroid(() async {
        NotificationService.onNotificationTap(
          const NotificationResponse(
            payload: '/interessen',
            notificationResponseType:
                NotificationResponseType.selectedNotification,
          ),
        );
        // Länger als die Warteschleife (20 × 50 ms).
        await Future<void>.delayed(const Duration(milliseconds: 1300));
        NotificationService.tapHandler = ziele.add;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });

      expect(
        ziele,
        isEmpty,
        reason:
            'Nach der Wartezeit wird aufgegeben - es gibt niemanden, '
            'dem der Ziel-Text gehören könnte.',
      );
    });
  });

  group('Die Planung', () {
    test('ein Termin in der Zukunft wird übernommen', () async {
      await alsAndroid(() async {
        await NotificationService.instance.scheduleAt(
          id: 5,
          when: DateTime.now().add(const Duration(hours: 1)),
          title: 'Dating Hour',
          body: 'Gleich geht es los',
          channelId: 'events',
        );
      });

      expect(plugin.geplant, hasLength(1));
      expect(plugin.geplant.single['id'], 5);
      expect(plugin.geplant.single['channel'], 'events_v2');
    });

    test('ein Termin in der Vergangenheit wird ignoriert', () async {
      await alsAndroid(() async {
        await NotificationService.instance.scheduleAt(
          id: 6,
          when: DateTime.now().subtract(const Duration(hours: 1)),
          title: 'Zu spät',
          body: 'Vorbei',
          channelId: 'events',
        );
      });

      expect(
        plugin.geplant,
        isEmpty,
        reason:
            'Eine Erinnerung in der Vergangenheit hätte keinen Effekt - '
            'der Aufrufer bekommt aber auch keinen Fehler.',
      );
    });

    test('eine Absage geht an das Plugin', () async {
      await alsAndroid(() async {
        await NotificationService.instance.cancel(7);
      });

      expect(plugin.storniert, <int>[7]);
    });
  });

  group('Die Schalter', () {
    testWidgets('der Master-Schalter unterdrückt alles', (tester) async {
      final (ref, container) = await refFuer(tester);
      await container
          .read(settingsProvider.notifier)
          .setNotificationsEnabled(false);

      await alsAndroid(() async {
        await NotificationService.instance.show(
          id: 1,
          title: 'Hallo',
          body: 'Test',
          ref: ref,
          type: NotificationType.messages,
        );
      });

      expect(plugin.gezeigt, isEmpty);
    });

    testWidgets('der Ruhemodus schaltet alles stumm', (tester) async {
      final (ref, container) = await refFuer(tester);
      await container
          .read(settingsProvider.notifier)
          .setzeRuhemodus(DateTime.now().add(const Duration(hours: 12)));

      await alsAndroid(() async {
        await NotificationService.instance.show(
          id: 1,
          title: 'Hallo',
          body: 'Test',
          ref: ref,
          type: NotificationType.matches,
        );
      });

      expect(
        plugin.gezeigt,
        isEmpty,
        reason:
            'Nach einem Treffen schweigt die App - bis auf Anrufe '
            '(die laufen über einen anderen Weg).',
      );
    });

    testWidgets('jede Kategorie hat ihren eigenen Schalter', (tester) async {
      final (ref, container) = await refFuer(tester);
      final notifier = container.read(settingsProvider.notifier);
      await notifier.setNotifyMatches(false);
      await notifier.setNotifyLikes(false);
      await notifier.setNotifyMessages(false);
      await notifier.setNotifyDatingHour(false);

      await alsAndroid(() async {
        for (final type in NotificationType.values) {
          await NotificationService.instance.show(
            id: 1,
            title: 'Hallo',
            body: 'Test',
            ref: ref,
            type: type,
          );
        }
      });

      expect(
        plugin.gezeigt,
        hasLength(1),
        reason:
            'Vier Kategorien sind abgeschaltet - nur die Altersfreigabe '
            'hat keinen eigenen Schalter und geht trotzdem raus.',
      );
      expect(plugin.gezeigt.single['title'], 'Hallo');
    });

    testWidgets('die Altersfreigabe geht auch ohne Einzel-Schalter raus', (
      tester,
    ) async {
      final (ref, _) = await refFuer(tester);

      await alsAndroid(() async {
        await NotificationService.instance.show(
          id: 9,
          title: 'Alles geprüft',
          body: 'Deine Altersprüfung wurde freigegeben.',
          channelId: 'verification',
          ref: ref,
          type: NotificationType.verification,
        );
      });

      expect(
        plugin.gezeigt.single['channel'],
        'verification_v2',
        reason:
            'Die Freigabe betrifft den Vollzugang - sie darf nicht an '
            'einem Freizeit-Schalter hängen.',
      );
    });
  });

  group('Die Kategorie-Wege', () {
    testWidgets('jeder Weg nutzt seinen eigenen Kanal', (tester) async {
      final (ref, _) = await refFuer(tester);

      await alsAndroid(() async {
        await NotificationService.instance.showMessageNotification(
          id: 1,
          title: 'Neu',
          body: 'Eine Nachricht',
          ref: ref,
        );
        await NotificationService.instance.showLikeNotification(
          id: 2,
          title: 'Like',
          body: 'Jemand mag dich',
          ref: ref,
        );
        await NotificationService.instance.showMatchNotification(
          id: 3,
          title: 'Match',
          body: 'Ihr habt euch gefunden',
          ref: ref,
        );
        await NotificationService.instance.showEventNotification(
          id: 4,
          title: 'Dating Hour',
          body: 'Bald geht es los',
          ref: ref,
        );
      });

      expect(
        plugin.gezeigt.map((g) => g['channel']).toList(),
        <String>['messages_v2', 'likes_v2', 'matches_v2', 'events_v2'],
        reason:
            'Die Kanäle trennen die Kategorien - sonst kann der Nutzer '
            'sie nicht getrennt stumm schalten.',
      );
      expect(
        plugin.gezeigt.map((g) => g['payload']).toSet(),
        <String>{'/interessen', '/dating-hour'},
        reason:
            'Der Ziel-Text führt in den passenden Bereich (Nachrichten '
            'über den Interessen-Screen, siehe Befund 09.11.2026).',
      );
    });

    test('Systemmeldungen laufen ohne Schalter', () async {
      await alsAndroid(() async {
        await NotificationService.instance.showSystemNotice(
          id: 11,
          title: 'Dein Konto',
          body: 'Etwas ist passiert.',
        );
      });

      expect(plugin.gezeigt.single['channel'], 'system_v2');
    });
  });
}
