import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/settings/user_preferences_provider.dart'
    show sharedPrefsProvider;
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/core/update_required_screen.dart';
import 'package:thestia/services/storage/app_config_service.dart';
import 'package:thestia/services/security/sicherheits_config_service.dart';
import 'package:thestia/widgets/common/sicherheits_update_dialog.dart';
import 'package:thestia/services/chat/global_relay_inbox.dart';
import 'package:thestia/services/server/notification_service.dart';
import 'package:thestia/services/server/unified_push_service.dart';
import 'package:thestia/theme/app_theme.dart';
import 'package:thestia/widgets/settings/usage_time_gate.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Laufende Instanz des globalen Relay-Eingangs (für [App.dispose]).
final globalRelayInboxProvider = StateProvider<GlobalRelayInbox?>(
  (ref) => null,
);

/// Wurzel-Widget der App.
///
/// Baut das Theme (Light/Dark je nach Einstellung) und den Router auf.
/// Registriert ZUSÄTZLICH den FCM-Foreground-Handler: Notification-
/// Messages werden bei geöffneter App NICHT vom System angezeigt
/// (Android/iOS übergeben sie an onMessage) - früher zeigte die App bei
/// offenem Screen GAR KEINE Benachrichtigung (Nutzerfeedback: "keine
/// Benachrichtigung in der App und auch nicht in Android"). Jetzt zeigt
/// der Handler eine Lokal-Benachrichtigung - außer der Absender-Chat ist
/// gerade offen (dann ist die Nachricht sichtbar und es soll keiner
/// kommen, NUTZERWUNSCH).
class App extends ConsumerStatefulWidget {
  const App({super.key});

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> {
  /// Verhindert doppeltes Registrieren des Splash-Remove-Callbacks.
  static bool _splashRemoveScheduled = false;
  bool _fcmListenerRegistered = false;
  GlobalRelayInbox? _inbox;

  /// Der Server verlangt inzwischen einen neueren Build, als der
  /// installierte ist.
  ///
  /// PERFORMANCE (31.10.2026): Der Mindest-Build stand beim Start auf
  /// dem kritischen Pfad - der erste Frame wartete auf einen
  /// Server-Roundtrip. Jetzt wird der beim Start aus dem lokalen
  /// Cache gelesen (siehe main.dart), und der Serverwert läuft hier
  /// im Hintergrund nach. Ist er strenger geworden, erscheint der
  /// Update-Hinweis als Deckschicht - ohne dass der Start gewartet
  /// hat.
  bool _lateUpdateRequired = false;

  @override
  void initState() {
    super.initState();
    _setupFcmForegroundListener();
    _setupNotificationNavigation();
    // NUTZERWUNSCH: UnifiedPush-Path mit derselben Chat-offen-
    // Unterdrückung verdrahten (F-Droid-Variante).
    UnifiedPushService.suppressCheck = (peerId) =>
        shouldSuppressNotificationForPeer(ref, peerId);
    // NUTZERWUNSCH "Nachrichten außerhalb des Chats": Globaler Relay-
    // Eingang - verteilt entschlüsselte Nachrichten app-weit, solange
    // die App im Vordergrund ist und kein Chat-Screen selbst pollt.
    GlobalRelayInbox.notifier = _showRelayInboxNotification;
    final inbox = GlobalRelayInbox(ref);
    _inbox = inbox;
    // WICHTIG (06.11.2026): Ein Provider darf im initState NICHT
    // verändert werden. Riverpod wirft dann "Tried to modify a
    // provider while the widget tree was building" - im Debug-Build
    // als Ausnahme (live im Emulator gesehen), im Release als
    // inkonsistenter Zustand. Die Zuweisung wartet deshalb einen
    // Frame.
    //
    // Aktuell liest niemand den Provider - die Zuweisung ist der
    // Anker für den globalen Relay-Eingang. Sie bleibt, damit der
    // Zustand für alle erreichbar ist, die ihn brauchen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(globalRelayInboxProvider.notifier).state = inbox;
    });
    inbox.start();
    _checkMinBuildInBackground();
    _checkSicherheitsUpdateInBackground();
  }

  /// Prüft im Hintergrund auf ein Sicherheits-Update.
  ///
  /// NUTZERWUNSCH 15.12.2026: "beim Appstart nach einem Update für das
  /// Signal Protokoll gesucht werden (nicht angezeigt)". Gezeigt wird
  /// also nur, WENN es ein geprüftes Update gibt - dann als Popup
  /// ("Sicherheitsupdate"), und der Nutzer entscheidet.
  ///
  /// FAIL-CLOSED: ohne gültige Signatur (oder ohne eingebauten
  /// Vertrauensanker) passiert nichts.
  void _checkSicherheitsUpdateInBackground() {
    unawaited(() async {
      try {
        final dienst = SicherheitsConfigService();
        final config = await dienst.holeVerfuegbaresUpdate();
        if (config == null || !mounted) return;
        await zeigeSicherheitsUpdate(
          context: context,
          config: config,
          anwenden: () => dienst.wendeAn(config),
        );
      } catch (e) {
        if (kDebugMode) {
          appLog('[App] Sicherheits-Update-Prüfung fehlgeschlagen: $e');
        }
      }
    }());
  }

  /// Verdrahtet die Navigation aus Benachrichtigungen.
  ///
  /// BEFUND (09.11.2026, Betreiber): "Wenn man auf die Benachrichtigung
  /// drückt, dass man eine neue Nachricht erhalten hat, soll man zum
  /// Interessen Screen kommen."
  ///
  /// DER GRUND (live geprüft): Es gab keinen Tap-Handler - weder für
  /// lokale Benachrichtigungen noch für den FCM-Push. Der Tap auf die
  /// Benachrichtigung öffnete die App, mehr nicht.
  ///
  /// Drei Wege werden hier verbunden:
  ///  1) Lokale Benachrichtigung, App im Vordergrund -> Tap-Payload.
  ///  2) FCM-Push, App im Hintergrund -> `onMessageOpenedApp`.
  ///  3) FCM-Push, App war beendet -> `getInitialMessage`.
  ///
  /// Bei (2) und (3) kommt die Meldung vom SERVER (notify-user). Deren
  /// Metadaten tragen die Art ('messages', 'likes', 'matches'). Alle
  /// drei Arten führen zum Interessen-Screen - dort stehen die Chats und
  /// die Funken. Der Server kann keinen genaueren Zielpfad nennen: die
  /// Match-ID des Empfängers kennt nur dieser selbst.
  void _setupNotificationNavigation() {
    NotificationService.tapHandler = (payload) {
      unawaited(_navigateFromNotification(payload));
    };

    // (2) FCM: App im Hintergrund, der Nutzer tippt auf die Meldung.
    try {
      FirebaseMessaging.onMessageOpenedApp.listen((message) {
        unawaited(_navigateFromNotification(_routeForPush(message.data)));
      });
    } catch (e) {
      appLog('[App] FCM-Tap-Handler nicht verfuegbar: $e');
    }

    // (3) FCM: App war beendet, der Nutzer tippt auf die Meldung.
    unawaited(() async {
      try {
        final message = await FirebaseMessaging.instance.getInitialMessage();
        if (message == null) return;
        // Ein Moment Pause: der Router steht dann sicher.
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await _navigateFromNotification(_routeForPush(message.data));
      } catch (e) {
        appLog('[App] Start-Nachricht nicht auswertbar: $e');
      }
    }());
  }

  /// Der Zielpfad einer Server-Benachrichtigung.
  ///
  /// Alle Server-Arten (Nachricht, Like, Funke) führen zum
  /// Interessen-Screen: dort stehen die Chats UND die Funken. Der
  /// Server kennt die Match-ID des Empfängers nicht - deshalb kann er
  /// keinen genaueren Pfad nennen.
  static String _routeForPush(Map<String, dynamic> data) {
    final kind = data['kind'] as String?;
    if (kind == 'dating_hour') return '/dating-hour';
    // Die Freigabe der Altersprüfung (Migration 218) fährt auf die
    // Verifikations-Info - dort steht, was die Freigabe bedeutet.
    if (kind == 'verification') return AppRoutes.verificationInfo;
    return '/interessen';
  }

  /// Navigiert zum Ziel einer Benachrichtigung.
  Future<void> _navigateFromNotification(String route) async {
    if (!mounted) return;
    try {
      final router = ref.read(routerProvider);
      // Der Router ist erst bereit, wenn Auth + Einstellungen geladen
      // sind - der Redirect bringt die App dann automatisch zum Ziel.
      router.go(route);
    } catch (e) {
      appLog('[App] Navigation aus Benachrichtigung fehlgeschlagen: $e');
    }
  }

  /// Prüft den serverseitigen Mindest-Build im Hintergrund.
  ///
  /// Der Wert beim Start kam aus dem lokalen Cache. Ist der Server
  /// inzwischen strenger geworden, fällt das hier auf - der
  /// Update-Hinweis erscheint dann als Deckschicht über der laufenden
  /// App.
  ///
  /// Fail-open: ein Fehler beim Lesen bleibt ohne Folgen - der
  /// Cache gilt weiter, und der nächste Start fragt wieder.
  void _checkMinBuildInBackground() {
    unawaited(() async {
      try {
        final prefs = ref.read(sharedPrefsProvider);
        final frisch = await AppConfigService.fetchMinAppVersionBuild();
        if (frisch == null) return;
        if (prefs != null) {
          await AppConfigService.cacheMinAppVersionBuild(prefs, frisch);
        }
        final build = await AppConfigService.currentBuildNumber();
        if (!mounted) return;
        if (!AppConfigService.isBuildBelowMinBuild(build, frisch)) return;
        setState(() => _lateUpdateRequired = true);
      } catch (e) {
        if (kDebugMode) {
          appLog('[App] Mindest-Build-Pruefung fehlgeschlagen: $e');
        }
      }
    }());
  }

  /// Lokale Benachrichtigung für Relay-Nachrichten, die außerhalb des
  /// Chats zugestellt wurden. L10n-Fallback über den App-Kontext.
  Future<void> _showRelayInboxNotification({
    required int id,
    String? title,
    required String body,
    required String senderId,
  }) async {
    // Chat mit dem Absender offen -> Nachricht ist sichtbar (kein Ping).
    if (shouldSuppressNotificationForPeer(ref, senderId)) return;
    await ref
        .read(notificationServiceProvider)
        .showMessageNotification(
          id: id,
          title: title ?? L10n.t(context, 'random.fallbackPartnerName'),
          body: body,
          ref: ref,
        );
  }

  @override
  void dispose() {
    _inbox?.stop();
    super.dispose();
  }

  /// FCM im Vordergrund: Metadaten-Push in eine Lokal-Benachrichtigung
  /// übersetzen (gleiche Kanäle/Icon wie der System-Pfad). Die Server-
  /// Metadaten enthalten `kind` + `from_hash` (Audit 4, L-4: die rohe
  /// Absender-UUID reiste sonst mit jedem Push an Google).
  void _setupFcmForegroundListener() {
    if (_fcmListenerRegistered) return;
    try {
      FirebaseMessaging.onMessage.listen((message) {
        _handleForegroundMessage(
          Map<String, String>.from(message.data),
          message.notification?.title,
          message.notification?.body,
        );
      });
      _fcmListenerRegistered = true;
    } catch (e) {
      // Firebase nicht initialisiert (z. B. Build ohne google-services):
      // Push läuft dann über den System-/UnifiedPush-Pfad weiter.
      appLog('[App] FCM-Foreground-Listener nicht verfügbar: $e');
    }
  }

  Future<void> _handleForegroundMessage(
    Map<String, String> data,
    String? title,
    String? body,
  ) async {
    final kind = data['kind'] ?? '';
    final from = data['from_hash'] ?? '';
    // NUTZERWUNSCH: Chat mit dem Absender offen + App im Vordergrund ->
    // die Nachricht ist gerade sichtbar, keine Benachrichtigung nötig.
    if (shouldSuppressNotificationForPeer(ref, from)) return;

    final kindIndex = switch (kind) {
      'messages' => 0,
      'likes' => 1,
      // 'soft_ping' = der Gruß nach einer Begegnung (Transit Spark) -
      // gleiche Gewichtung wie ein Funke.
      'matches' || 'soft_ping' => 2,
      'dating_hour' => 3,
      // Die Freigabe der Altersprüfung (Migration 218) und die
      // Entscheidung zum Profilbild-Einspruch. Sie gehen auf den
      // Profil-Bildschirm - dort sieht der Nutzer das Abzeichen.
      'verification' ||
      'photo_appeal' ||
      'photo_appeal_approved' ||
      'photo_appeal_rejected' => 4,
      _ => 0,
    };
    const fallbacks = [
      ('Du hast eine neue Nachricht erhalten.', 'messages'),
      ('Jemand hat deine Vorstellung entdeckt.', 'likes'),
      ('Neuer Funke!', 'matches'),
      ('Dating Hour Erinnerung.', 'events'),
      ('Deine Alterspruefung wurde freigegeben.', 'verification'),
    ];
    // Serverseitig generierte Titel (notify-user) stehen in der
    // notification-Sektion; Fallback: feste Servertexte.
    await ref
        .read(notificationServiceProvider)
        .show(
          id: DateTime.now().millisecondsSinceEpoch & 0xFFFFFF,
          title: title ?? 'Thestia',
          body: body ?? fallbacks[kindIndex].$1,
          channelId: fallbacks[kindIndex].$2,
          payload: null,
          ref: ref,
          type: switch (kindIndex) {
            0 => NotificationType.messages,
            1 => NotificationType.likes,
            2 => NotificationType.matches,
            3 => NotificationType.datingHour,
            _ => NotificationType.verification,
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    // Fallback: Nativen Splash entfernen, falls das Bootstrap (main.dart)
    // noch nicht entfernt hat. Der Übergang zum Lade-Screen (initialRoute
    // /loading) ist optisch identisch -> nahtlos ohne Flackern.
    if (!_splashRemoveScheduled) {
      _splashRemoveScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        FlutterNativeSplash.remove();
      });
    }

    final settings = ref.watch(settingsProvider);
    final router = ref.watch(routerProvider);
    final theme = ThestiaTheme.fromName(settings.themeName);
    final locale = ref.watch(localeProvider);

    final brightness = settings.useDarkMode == null
        ? null
        : (settings.useDarkMode! ? Brightness.dark : Brightness.light);

    return L10nScope(
      child: MaterialApp.router(
        title: 'Thestia',
        debugShowCheckedModeBanner: false,
        locale: locale,
        // Audit/Fix: Delegates für de+en PFLICHT. Ohne sie unterstützt
        // Flutters DefaultMaterialLocalizations nur 'en' - bei gesetzter
        // Locale 'de' wurde gar kein MaterialLocalizations geladen und
        // Material-Widgets (AppBar, PopupMenuButton, Tooltips) crashten
        // mit "No MaterialLocalizations found" (graür Fehler-Screen).
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('de'), Locale('en')],
        // Gecachte Themes (AppTheme.of): stabile Identität, kein Neubau von
        // ColorScheme.fromSeed bei jedem Settings-Change.
        theme: AppTheme.of(theme, Brightness.light),
        darkTheme: AppTheme.of(theme, Brightness.dark),
        // Sofort umschalten. Mit der Standard-Animation (200 ms) lief die
        // ganze Oberfläche inkl. Chat-Hintergründe erst sichtbar hinterher -
        // der Wechsel wirkt dadurch "verzögert".
        themeAnimationDuration: Duration.zero,
        themeMode: brightness == null
            ? ThemeMode.system
            : (brightness == Brightness.dark
                  ? ThemeMode.dark
                  : ThemeMode.light),
        routerConfig: router,
        // Der Update-Hinweis als Deckschicht über der laufenden App.
        // Er erscheint, wenn der Server strenger geworden ist, seitdem
        // der Cache gefüllt wurde (siehe _checkMinBuildInBackground).
        //
        // "Trotzdem fortfahren" ist hier aktiv - die App läuft ja
        // bereits. Beim Start (main.dart) ist derselbe Bildschirm eine
        // Sperre; dort bleibt der Knopf ohne Wirkung.
        builder: (context, child) {
          // Die Nutzungszeit-Sperre (v0.10.0) umschliesst JEDE Route - auch
          // die rechtlichen Seiten. Sie wird VOR dem Update-Hinweis
          // eingebaut: das Update-Gate ist technisch wichtiger, die
          // Nutzungszeit ist eine Hausregel.
          final mitSperre = UsageTimeGate(
            child: child ?? const SizedBox.shrink(),
          );
          if (!_lateUpdateRequired) return mitSperre;
          return Stack(
            children: [
              mitSperre,
              Positioned.fill(
                child: UpdateRequiredScreen(
                  onDismiss: () => setState(() => _lateUpdateRequired = false),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
