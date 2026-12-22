import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart' show Color;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/utils/common/best_effort.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Kategorie einer Benachrichtigung – für die Einzel-Schalter in den
/// Einstellungen (Matches, Likes, Chatnachrichten, Dating Hour).
///
/// [verification] hat keinen eigenen Schalter: die Freigabe der
/// Altersprüfung betrifft den Vollzugang - dafür reicht der
/// Master-Schalter ("Benachrichtigungen").
enum NotificationType { matches, likes, messages, datingHour, verification }

/// Zentraler Benachrichtigungs-Dienst.
///
/// Kapselt die Lokal-Benachrichtigungen in iOS und Android und sorgt
/// dafür, dass die Betriebssystem-Berechtigungen vor der ersten Nutzung
/// eingeholt werden. Jede Benachrichtigung wird gegen die Einzel-Schalter
/// der Einstellungen geprüft.
class NotificationService {
  NotificationService._();

  static final NotificationService _instance = NotificationService._();
  static NotificationService get instance => _instance;

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;

  /// Initialisiert den Dienst, legt die Standard-Kanäle an und holt die
  /// Benachrichtigungs-Berechtigung (Android 13+).
  /// Der Tap-Handler für lokale Benachrichtigungen (BEFUND 09.11.2026).
  ///
  /// Statisch, weil `initialize` eine statische Funktion braucht.
  static void onNotificationTap(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;
    unawaited(_deliverTapPayload(payload));
  }

  Future<void> initialize() async {
    if (_initialized) return;

    // Zeitzonen für geplante Benachrichtigungen (Dating Hour).
    tzdata.initializeTimeZones();
    // Fallback: UTC bleibt aktiv.
    await bestEffort('getLocation', () async {
      final tzInfo = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(tzInfo.identifier));
    });

    // Small Icon: die weiße Herz-Silhouette als Vector Drawable
    // (tool/images/generate_notification_icon.dart). Android behandelt
    // sie als reine Alpha-Maske und färbt sie mit der Akzentfarbe ein -
    // deshalb monochrom. Das Launcher-Icon ist ein voll opakes
    // Adaptive-Icon und erscheint in der Statusleiste als VIERECK.
    const androidSettings = AndroidInitializationSettings('notification_icon');
    const iosSettings = DarwinInitializationSettings(
      requestSoundPermission: true,
      requestBadgePermission: true,
      requestAlertPermission: true,
    );
    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    // DER TAP (BEFUND 09.11.2026, Betreiber): "Wenn man auf die
    // Benachrichtigung drückt, dass man eine neue Nachricht erhalten
    // hat, soll man zum Interessen Screen kommen."
    //
    // DER GRUND (live geprüft): Der Payload wurde gesetzt
    // (payload: '/interessen'), aber es gab KEINEN Handler dafür - der
    // Tap öffnete die App und sonst nichts.
    //
    // `onDidReceiveNotificationResponse` feuert bei einem Tap auf eine
    // LOKALE Benachrichtigung (im Vordergrund oder aus dem Hintergrund).
    // `getNotificationAppLaunchDetails` liefert den Payload, mit dem die
    // App per Tap auf die Benachrichtigung GESTARTET wurde (App war
    // beendet) - das wird hier einmalig ausgewertet.
    await _plugin.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: onNotificationTap,
    );

    // App per Tap auf die Benachrichtigung gestartet (App war zu)?
    final startDetails = await _plugin.getNotificationAppLaunchDetails();
    if (startDetails?.didNotificationLaunchApp == true) {
      final payload = startDetails?.notificationResponse?.payload;
      if (payload != null && payload.isNotEmpty) {
        // Der Hook wird evtl. erst später verdrahtet (App-Root) - dann
        // wartet die Navigation kurz.
        await _deliverTapPayload(payload);
      }
    }

    // Berechtigung für Android 13+ (POST_NOTIFICATIONS) und die
    // Benachrichtigungs-Kanäle: Wichtigkeit hoch, Ton, Vibration -
    // und die veralteten Kanäle alter Installationen werden entfernt
    // (NUTZERWUNSCH 19.12.2026: "nicht nur still", siehe
    // [registriereAndroidKanaele]).
    if (Platform.isAndroid) {
      final androidPlugin = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await androidPlugin?.requestNotificationsPermission();
      if (androidPlugin != null) {
        await registriereAndroidKanaele(androidPlugin);
      }
    }

    _initialized = true;
  }

  /// Kanal-Version (BEFUND 19.12.2026).
  ///
  /// DER GRUND: Android-Notifications-Kanäle sind NACH DER ANLAGE fest
  /// - spätere Änderungen an Ton, Vibration oder Wichtigkeit greifen bei
  /// Geräten, die den Kanal schon kennen, NICHT mehr. Wer also einmal
  /// einen stillen oder zu wenig wichtigen Kanal angelegt hat, behält
  /// ihn für immer. Die Heilung ist ein NEUER Kanal mit neuem Namen
  /// (Versionssuffix): er wird mit den richtigen Einstellungen
  /// angelegt, und die alten Kanäle werden beim Start entfernt.
  ///
  /// Diese Kanäle waren betroffen (gemessen an der Git-Historie):
  /// 'likes' und 'events' liefen mit IMPORTANCE_DEFAULT (kein Popup,
  /// kein Heads-up), und der Kanal 'system' wurde von [showSystemNotice]
  /// benutzt, aber nie angelegt - auf Android 8+ landeten solche
  /// Meldungen IM MÜLL ("No Channel found"), sie wurden nie angezeigt.
  static const String kanalVersion = 'v2';

  /// Die Kanal-ID zu einem logischen Namen ('messages', 'likes', ...).
  /// Alle Aufrufer nennen weiter den logischen Namen; hier hängt die
  /// Version dran.
  static String kanalId(String logisch) => '${logisch}_$kanalVersion';

  /// Kanäle, die es in alten Installationen noch geben kann - sie
  /// werden beim Start entfernt, damit niemand zwei Kanäle namens
  /// "Nachrichten" in den Systemeinstellungen sieht.
  static const List<String> _veralteteKanaele = <String>[
    'messages',
    'likes',
    'matches',
    'events',
    'verification',
    'system',
    'fcm_fallback_notification_channel',
  ];

  /// Die Kanal-Definitionen.
  ///
  /// ALLE Kanäle: höchste Wichtigkeit, Ton, Vibration (NUTZERWUNSCH
  /// 19.12.2026: "diese Benachrichtigung [soll man] erhalten und sie
  /// nicht nur still [bekommen]"). Der Standard-Ton des Systems ist
  /// gewollt - was der Nutzer stumm schalten möchte, schaltet er über
  /// die Einzel-Schalter in den Einstellungen oder über die
  /// Systemeinstellungen am Kanal selbst.
  static final List<AndroidNotificationChannel> kanale =
      <AndroidNotificationChannel>[
        const AndroidNotificationChannel(
          'messages_v2',
          'Nachrichten',
          description: 'Neue Chatnachrichten',
          importance: Importance.high,
          playSound: true,
          enableVibration: true,
        ),
        const AndroidNotificationChannel(
          'likes_v2',
          'Likes',
          description: 'Jemand hat dein Profil geliked',
          importance: Importance.high,
          playSound: true,
          enableVibration: true,
        ),
        const AndroidNotificationChannel(
          'matches_v2',
          'Matches',
          description: 'Neue Matches',
          importance: Importance.high,
          playSound: true,
          enableVibration: true,
        ),
        const AndroidNotificationChannel(
          'events_v2',
          'Event Erinnerungen',
          description: 'Erinnerung an Events oder Start bald',
          importance: Importance.high,
          playSound: true,
          enableVibration: true,
        ),
        const AndroidNotificationChannel(
          'verification_v2',
          'Verifizierung',
          description: 'Freigabe deiner Altersprüfung',
          importance: Importance.high,
          playSound: true,
          enableVibration: true,
        ),
        const AndroidNotificationChannel(
          'system_v2',
          'Systemmeldungen',
          description: 'Meldungen über dein eigenes Konto',
          importance: Importance.high,
          playSound: true,
          enableVibration: true,
        ),
      ];

  /// Legt die Android-Kanäle an und entfernt die veralteten.
  ///
  /// WARUM GETRENNT VON [initialize]: die Kanal-Anlage lief bisher
  /// hinter `Platform.isAndroid` - im Test auf dem PC ist das immer
  /// falsch, die Kanal-Einstellungen waren damit nicht prüfbar. Diese
  /// Methode kann ein Test direkt mit einem Fake aufrufen.
  Future<void> registriereAndroidKanaele(
    AndroidFlutterLocalNotificationsPlugin plugin,
  ) async {
    for (final alt in _veralteteKanaele) {
      await bestEffort(
        'deleteNotificationChannel',
        () => plugin.deleteNotificationChannel(channelId: alt),
      );
    }
    for (final kanal in kanale) {
      await plugin.createNotificationChannel(kanal);
    }
  }

  /// Namen und Beschreibungen der Kanäle (logischer Name -> Texte).
  static const Map<String, (String, String)> _kanalTexte =
      <String, (String, String)>{
        'messages': ('Nachrichten', 'Neue Chatnachrichten'),
        'likes': ('Likes', 'Jemand hat dein Profil geliked'),
        'matches': ('Matches', 'Neue Matches'),
        'events': (
          'Event Erinnerungen',
          'Erinnerung an Events oder Start bald',
        ),
        'verification': ('Verifizierung', 'Freigabe deiner Altersprüfung'),
        'system': ('Systemmeldungen', 'Meldungen über dein eigenes Konto'),
      };

  /// Die gemeinsamen Android-Einstellungen für jede Anzeige.
  ///
  /// Small-Icon = die weiße Herz-Silhouette (Vector Drawable, reine
  /// Alpha-Maske, siehe tool/images/generate_notification_icon.dart).
  /// Large-Icon = das farbige, runde Thestia-Logo rechts neben dem Text
  /// (tool/images/generate_launcher_icon.py). Groß-Stil: der Text ist
  /// bei langen Meldungen aufklappbar.
  static AndroidNotificationDetails androidDetails({
    required String channelId,
    required String body,
    NotificationVisibility? visibility,
  }) {
    final texte = _kanalTexte[channelId] ?? _kanalTexte['messages']!;
    return AndroidNotificationDetails(
      kanalId(channelId),
      texte.$1,
      channelDescription: texte.$2,
      icon: 'notification_icon',
      largeIcon: const DrawableResourceAndroidBitmap('notification_large_icon'),
      color: const Color(0xFFFF6B9D),
      importance: Importance.high,
      priority: Priority.high,
      playSound: true,
      enableVibration: true,
      // Aufklappbar: bei langen Texten zeigt die große Ansicht den
      // vollständigen Text statt einer abgeschnittenen Zeile.
      styleInformation: BigTextStyleInformation(
        body,
        contentTitle: null,
        summaryText: null,
      ),
      // Audit N-16: Nachrichteninhalte nicht auf dem Sperrbildschirm
      // zeigen (privat = nur entsperrent sichtbar). Andere Kategorien
      // enthalten ohnehin nur Metadaten.
      visibility: visibility,
    );
  }

  /// Wird aufgerufen, wenn der Nutzer auf eine lokale Benachrichtigung
  /// tippt.
  ///
  /// BEFUND (09.11.2026): Ohne diesen Handler passierte beim Tippen
  /// NICHTS - die App ging auf, aber nicht zum Chat. Der Payload
  /// (z. B. '/interessen') wird jetzt ausgewertet.
  static void Function(String payload)? tapHandler;

  /// Liefert den Tap an den Handler - mit kurzem Warten, falls die App
  /// den Hook noch nicht verdrahtet hat (Start aus der Benachrichtigung).
  static Future<void> _deliverTapPayload(String payload) async {
    for (var i = 0; i < 20; i++) {
      final handler = tapHandler;
      if (handler != null) {
        handler(payload);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    appLog(
      '[Notification] Kein Tap-Handler verdrahtet - Ziel $payload verwaessert.',
    );
  }

  /// Prüft Master-Schalter + Einzel-Schalter für [type].
  bool _isEnabledFor(WidgetRef ref, NotificationType type) {
    final settings = ref.read(settingsProvider);
    if (!settings.notificationsEnabled) return false;
    // DER RUHEMODUS (Plan 0.11.0, "Begegnung statt Bildschirm"): Nach
    // einem echten Treffen kann der Nutzer die App stumm schalten - "bis
    // morgen". Die App soll Abwesenheit feiern statt Bindung zu erzeugen.
    //
    // Die Anrufe kommen trotzdem an (ein Anruf ist eine Einladung, keine
    // Forderung) - sie laufen über das Signaling, nicht über den
    // Benachrichtigungsdienst.
    final ruhemodusBis = settings.ruhemodusBis;
    if (ruhemodusBis != null && ruhemodusBis.isAfter(DateTime.now())) {
      return false;
    }
    switch (type) {
      case NotificationType.matches:
        return settings.notifyMatches;
      case NotificationType.likes:
        return settings.notifyLikes;
      case NotificationType.messages:
        return settings.notifyMessages;
      case NotificationType.datingHour:
        return settings.notifyDatingHour;
      case NotificationType.verification:
        // Kein eigener Schalter - der Master-Schalter reicht (die
        // Freigabe der Altersprüfung ist keine "Sonderwunsch"-Meldung,
        // sondern betrifft den Vollzugang).
        return true;
    }
  }

  /// Plant eine Benachrichtigung zu einem festen Zeitpunkt – funktioniert
  /// AUCH bei geschlossener App (lokale Planung, kein Push nötig).
  Future<void> scheduleAt({
    required int id,
    required DateTime when,
    required String title,
    required String body,
    required String channelId,
  }) async {
    if (!_initialized) await initialize();
    final scheduled = tz.TZDateTime.from(when, tz.local);
    if (scheduled.isBefore(tz.TZDateTime.now(tz.local))) return;

    await _plugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: scheduled,
      notificationDetails: NotificationDetails(
        android: androidDetails(channelId: channelId, body: body),
        iOS: const DarwinNotificationDetails(
          presentSound: true,
          presentBadge: true,
          presentAlert: true,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  /// Entfernt eine geplante Benachrichtigung.
  Future<void> cancel(int id) async {
    if (!_initialized) await initialize();
    await _plugin.cancel(id: id);
  }

  Future<void> show({
    required int id,
    required String title,
    required String body,
    String? channelId,
    String? payload,
    required WidgetRef ref,
    required NotificationType type,
  }) async {
    // Einzel-Schalter: deaktivierte Kategorien werden nicht angezeigt.
    if (!_isEnabledFor(ref, type)) return;
    if (!_initialized) await initialize();

    // DATENSCHUTZ (08.12.2026, Frontend-Audit): Auf iOS lässt sich die
    // Vorschau pro Benachrichtigung nicht verbergen - nur die
    // Systemeinstellung kann das. Android hat visibility: private, iOS
    // zeigte sonst auf dem Sperrbildschirm den Klartext einer
    // Ende-zu-Ende-verschlüsselten Nachricht und den Klarnamen des
    // Partners. Dort deshalb generische Zeilen; der Tap führt wie
    // gewohnt in den Chat.
    final iosVorschau =
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS &&
        (channelId == 'messages' || channelId == 'matches');
    final zeigeTitle = iosVorschau ? 'Thestia' : title;
    final zeigeBody = iosVorschau
        ? L10n.tWithoutContext(
            channelId == 'matches'
                ? 'notify.previewMatch'
                : 'notify.previewMessage',
          )
        : body;

    final details = NotificationDetails(
      android: androidDetails(
        channelId: channelId ?? 'messages',
        body: zeigeBody,
        // Audit N-16: Nachrichteninhalte nicht auf dem Sperrbildschirm
        // zeigen (privat = nur entsperrent sichtbar). Andere Kategorien
        // enthalten ohnehin nur Metadaten.
        visibility: channelId == 'messages'
            ? NotificationVisibility.private
            : null,
      ),
      iOS: const DarwinNotificationDetails(
        presentSound: true,
        presentBadge: true,
        presentAlert: true,
      ),
    );

    await _plugin.show(
      id: id,
      title: zeigeTitle,
      body: zeigeBody,
      notificationDetails: details,
      payload: payload,
    );
  }

  /// Eine systemeigene Meldung ohne Kategorie-Schalter und ohne
  /// WidgetRef.
  ///
  /// Wofür: Meldungen über den eigenen Zustand, die der Nutzer
  /// auslöst und die deshalb niemandem abgeschaltet werden sollen -
  /// z.B. die Freigabe der Altersverifizierung. Die Freigabe entsteht
  /// serverseitig durch einen Admin, und der Nutzer sieht sonst nichts
  /// davon, bis die App neu startet.
  ///
  /// Bewusst ohne die Kategorie-Schalter der [show]-Methode: ein
  /// Schalter "Likes" darf die Meldung "Dein Alter ist bestätigt"
  /// nicht unterdrücken. Und ohne WidgetRef, weil der Auslöser ein
  /// StateNotifier ist und dort kein WidgetRef zur Verfügung steht.
  Future<void> showSystemNotice({
    required int id,
    required String title,
    required String body,
    String channelId = 'system',
  }) async {
    if (!_initialized) await initialize();
    final details = NotificationDetails(
      android: androidDetails(channelId: channelId, body: body),
      iOS: const DarwinNotificationDetails(
        presentSound: true,
        presentBadge: true,
        presentAlert: true,
      ),
    );
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: details,
    );
  }

  Future<void> showMessageNotification({
    required int id,
    required String title,
    required String body,
    required WidgetRef ref,
  }) async {
    await show(
      id: id,
      title: title,
      body: body,
      channelId: 'messages',
      // BEFUND (09.11.2026, Betreiber): "Wenn man auf die Benachrichtigung
      // drückt, dass man eine neue Nachricht erhalten hat, soll man zum
      // Interessen Screen kommen."
      //
      // DER GRUND: Der Chat braucht den Eintrag in der Partnerliste
      // (der Relay-Abruf läuft über `getMatchById`). Öffnet man den
      // Chat direkt aus der Benachrichtigung, ist der Partner dort
      // manchmal noch nicht geladen - der Chat bleibt dann leer, obwohl
      // die Nachricht zugestellt wurde. Über den Interessen-Screen ist
      // der Partner sicher bekannt.
      payload: '/interessen',
      ref: ref,
      type: NotificationType.messages,
    );
  }

  Future<void> showLikeNotification({
    required int id,
    required String title,
    required String body,
    required WidgetRef ref,
  }) async {
    await show(
      id: id,
      title: title,
      body: body,
      channelId: 'likes',
      payload: '/interessen',
      ref: ref,
      type: NotificationType.likes,
    );
  }

  Future<void> showMatchNotification({
    required int id,
    required String title,
    required String body,
    required WidgetRef ref,
  }) async {
    await show(
      id: id,
      title: title,
      body: body,
      channelId: 'matches',
      payload: '/interessen',
      ref: ref,
      type: NotificationType.matches,
    );
  }

  Future<void> showEventNotification({
    required int id,
    required String title,
    required String body,
    required WidgetRef ref,
  }) async {
    await show(
      id: id,
      title: title,
      body: body,
      channelId: 'events',
      payload: '/dating-hour',
      ref: ref,
      type: NotificationType.datingHour,
    );
  }
}
