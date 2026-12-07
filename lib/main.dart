import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:http/io_client.dart' show IOClient;
import 'package:firebase_messaging/firebase_messaging.dart';

import 'package:thestia/app.dart';
import 'package:thestia/routing/route_restore.dart' show setPendingRouteRestore;
import 'package:thestia/providers/chat/p2p_presence_provider.dart';
import 'package:thestia/providers/settings/user_preferences_provider.dart'
    show sharedPrefsProvider;
import 'package:thestia/screens/core/loading_screen.dart';
import 'package:thestia/screens/core/update_required_screen.dart';
import 'package:thestia/services/storage/app_config_service.dart';
import 'package:thestia/services/server/crash_journal.dart';
import 'package:thestia/services/server/server_time_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/server/notification_service.dart';
import 'package:thestia/services/profile/secure_location_storage.dart';
import 'package:thestia/services/storage/secure_supabase_session_storage.dart';
import 'package:thestia/services/storage/secure_storage_namespaces.dart';
import 'package:thestia/services/auth/startup_watchdog.dart';
import 'package:thestia/services/server/supabase_database_service.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/widgets/common/startup_failure_screen.dart';
import 'package:thestia/models/signal/signal_key_models.dart';
import 'package:thestia/models/verification/photo_moderation_models.dart';
import 'package:thestia/models/verification/report_models.dart';
import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/theme/app_theme.dart';
import 'package:thestia/utils/chat/chat_backgrounds.dart';
import 'package:thestia/utils/security/cert_pinning.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/utils/security/pinned_http_overrides.dart';
import 'package:thestia/utils/security/pinned_realtime_transport.dart';
import 'package:thestia/utils/common/best_effort.dart';

/// Einstiegspunkt der App.
///
/// Startup-Strategie (Fixes für ANR + zu spät ladende Willkommensscreens):
/// - main() startet NUR die Bootstrap-UI ([_BootstrapApp], siehe runApp)
///   und die schweren Dienste im Hintergrund. Die Initialisierung (Env,
///   Supabase, SharedPreferences) läuft im Bootstrap-Widget - der Nutzer
///   sieht sofort Logo + drehenden Ladekreis statt des statischen
///   native-Splash-Logos. Der native Splash wird mit
///   [FlutterNativeSplash.preserve] nur bis zum ersten Flutter-Frame
///   gehalten.
/// - Unabhängige Initialisierungen (Supabase + SharedPreferences) laufen
///   parallel statt sequenziell.
/// - [Supabase.initialize] (Netzwerk) läuft mit Timeout, damit ein toter
///   Endpunkt den Start nie unbegrenzt blockiert.
/// - Schwere, nicht kritische Dienste (Hive, Serverzeit, Notifications)
///   starten im Hintergrund (unawaited).
/// Legacy-Key der Supabase-Session nach SDK-Konvention.
///
/// Gespiegelt aus `SecureSupabaseLocalStorage`, damit die Namespace-
/// Migration wirklich denselben Key findet, den 0.9.1 geschrieben hat.
/// Ohne das bliebe die Session im alten Keystore-Alias und jeder
/// Bestandsnutzer wäre nach dem Update abgemeldet.
String _supabaseSessionKey() {
  const raw = String.fromEnvironment('SUPABASE_URL');
  if (raw.isNotEmpty) {
    // Unparsbare URL -> Fallback unten.
    final token = bestEffortOrSync('Uri.parse', () {
      final host = Uri.parse(raw).host;
      return host.isNotEmpty ? 'sb-${host.split('.').first}-auth-token' : '';
    }, '');
    if (token.isNotEmpty) return token;
  }
  return 'sb-auth-token';
}

Future<void> main() async {
  StartupWatchdog.reached(0);

  // Zertifikat-Pinning für ALLE Dart-TLS-Verbindungen (v0.9.0, als
  // ERSTES: danach erzeugte HttpClients erben den Check) – schützt
  // u. a. den kompletten Supabase-Traffic vor MITM.
  HttpOverrides.global = ThestiaHttpOverrides();

  // v0.9.2: Binding VOR der Keystore-Migration aufbauen.
  //
  // `ensureInitialized()` stand previously hinter dem await der Migration.
  // Die Migration spricht über Platform-Channels mit dem Keystore - ohne
  // Binding ist das der erste Kanalaufruf des Prozesses, und ein Fehler
  // dort kommt vor `FlutterError.onError` und
  // `PlatformDispatcher.instance.onError` zustande. Ein solcher Fehler
  // beendet den Prozess kommentarlos: keine Logs, kein Fehlerbildschirm,
  // nur der Splash. Das ist die Systemmeldung "Die App konnte nicht
  // gestartet werden" - der typische Android-Text für einen beim Start
  // gestorbenen Prozess.
  final widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  StartupWatchdog.reached(1);

  // v0.9.2: Der Plattform-Fehlerbehandler steht hier und nicht weiter
  // unten bei runApp.
  //
  // Vorher war die Lücke genau das, was wir jetzt suchen: zwischen
  // ensureInitialized() und runApp() - also über der Keystore-
  // Migration - gab es keinen Handler für Platform-Fehler.
  // FlutterError.onError (Widget-/Framework-Fehler) kam erst bei
  // runApp(). Eine PlatformException aus einem Plugin in diesem Fenster
  // hatte damit nirgends eine Adresse: nicht im Crash-Journal, nicht
  // im Fehlerbildschirm. Der Watchdog meldete nur "keystore" -
  // ohne Fehlertext, und genau so sieht ein echter Absturz aus.
  //
  // `return false` heißt: an die Standardbehandlung weitergeben. Das
  // Verhalten der App bleibt unverändert, nur die Sichtbarkeit kommt
  // dazu.
  PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(CrashJournal.capture(error, stack));
    debugPrint('[MAIN] Platform-Fehler: $error');
    return false;
  };

  // Security (Audit 2026-09-26): Keystore-Werte einmalig aus dem alten
  // Default-Namespace in die neuen, getrennten Namespaces verschieben.
  // Ohne das wären nach dem Update alle Tokens unlesbar (Massen-Logout).
  // Idempotent + fail-closed: nur wenn der Ziel-Namespace leer ist.
  // AWAITED, nicht unawaited: der Supabase-Client startet gleich danach und
  // liest die Session. Liefe die Migration parallel, fände er sie nicht -
  // und bei `resetOnError: true` (Default in v11) löscht ein Dekrypt-
  // Fehlschlag dann die Werte aller anderen Namespaces mit.
  //
  // v0.9.2: try/catch + 8 Sekunden Limit. `migrateLegacyNamespaces` fängt
  // Fehler pro Namespace ab, aber ein Fehler VOR dieser Schleife (Plugin-
  // Kanal, Konstanten) würde durchschlagen. Und ein Keystore, der auf
  // manchen Geräten hängt (biometrisch gesicherte Schlüssel, defekte
  // TEE), würde ohne Limit endlos auf dem Splash stehen, bis Android die
  // App killt - von außen exakt wie ein Absturz, ohne jeden Logeintrag.
  //
  // Der Fehler ist bewusst NICHT fatal: die Migration ist idempotent, der
  // Legacy-Wert bleibt beim Fehlschlag erhalten, der nächste Start
  // versucht es erneut. Ein unbrauchbarer Keystore kostet Push-Funktionen,
  // aber er darf die App nicht unsichtbar machen.
  try {
    await migrateLegacyNamespaces(
      extraSessionKeys: [_supabaseSessionKey()],
    ).timeout(const Duration(seconds: 8));
  } catch (e) {
    debugPrint('[MAIN] Keystore-Migration uebersprungen: $e');
    StartupWatchdog.reached(2, error: e);
  }
  StartupWatchdog.reached(2);

  FlutterError.onError = (details) {
    // BEFUND (13.11.2026, Sicherheits-Review): Der Aufruf war unbedingt -
    // also auch im Release-Build. Exception-Texte können personenbezogene
    // Daten enthalten (Supabase-Fehler mit E-Mail-Adresse), und das
    // Systemprotokoll (logcat) ist für jeden mit adb oder auf einem
    // fremden Gerät lesbar. Das Crash-Journal redigiert seine Texte
    // (crash_journal.dart), dieser Weg nicht. Im Release bleibt deshalb
    // nur das redigierte Journal - genau das wollte der Projektstand.
    if (kDebugMode) {
      FlutterError.dumpErrorToConsole(details);
    }
    // Crash-Journal (v0.8.0): letzten Absturz lokal speichern. Beim
    // nächsten Start fragt die App, ob ein Report gesendet werden soll.
    unawaited(CrashJournal.capture(details.exception, details.stack));
    if (kDebugMode) {
      // StackTraces/Exceptions nicht in Release-Builds loggen (M11).
      debugPrint('[GLOBAL_ERROR] ${details.exception}\n${details.stack}');
    }
  };

  ErrorWidget.builder = (details) {
    if (kDebugMode) {
      debugPrint('[ERROR_WIDGET] ${details.exception}\n${details.stack}');
    }
    return Material(
      child: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, size: 48, color: Colors.red),
                  const SizedBox(height: 16),
                  Text(
                    L10n.t(context, 'common.errorOccurred'),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    details.exception.toString(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  };

  // Splash aktiv halten, bis der erste Frame der BOOTSTRAP-UI (Lade-Screen
  // mit drehendem Kreis) präsentiert wird - danach übernimmt Flutter.
  // (Das Binding steht seit v0.9.2 oben, VOR der Keystore-Migration.)
  FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);
  // Der Plattform-Fehlerbehandler ist bewusst NICHT hier, sondern
  // direkt nach ensureInitialized() gesetzt - siehe Kommentar dort.

  // Supabase-User-ID-Getter registrieren, damit AppConstants.currentUserId
  // die echte User-ID liefert, sobald eine Session aktiv ist.
  AppConstants.registerUserIdGetter(() => SupabaseService.currentUser?.id);

  // Bootstrap-UI anzeigen (Logo + drehender Kreis): Der EINZIGE runApp-
  // Aufruf. Die Initialisierung (Env, Supabase, Prefs) läuft DANACH im
  // Bootstrap-Widget (_initializeApp) - der Nutzer sieht sofort einen
  // Ladekreis statt des statischen native-Splash-Logos, und sobald die
  // Initialisierung steht, tauscht der FutureBuilder zur echten App.
  // (Bewusst KEIN zweites runApp: das Ersetzen des Widget-Baums per
  // runApp kann mit Frame-Scheduling/Splash-Removal interferieren und
  // ließ die App beim Logo hängen.)
  runApp(const _BootstrapApp());
  StartupWatchdog.reached(3);

  // Schwere/nicht kritische Dienste im Hintergrund starten, damit sie
  // weder den ersten Frame noch die erste Route blockieren.
  unawaited(_initializeServices());
}

/// Ergebnis der Start-Initialisierung (siehe [_initializeApp]).
class _BootstrapInit {
  const _BootstrapInit(
    this.storage,
    this.prefs,
    this.localeCode, {
    this.updateRequired = false,
  });
  final SharedPreferencesStorage storage;
  final SharedPreferences prefs;
  final String localeCode;

  /// Serverseitige Mindestversion (app_config.min_app_version_build)
  /// nicht erfüllt - Bootstrap zeigt den Update-Screen statt der App.
  final bool updateRequired;
}

/// Start-Initialisierung: Env, Supabase (Netzwerk, mit Timeout) und
/// SharedPreferences (parallel). Liefert null, wenn die Basis-Initialisierung
/// grundsätzlich scheiterte (z. B. Prefs nicht lesbar) - die Bootstrap-UI
/// zeigt dann einen Fehler-Screen mit Wiederholen statt endlos zu laden.
Future<_BootstrapInit?> _initializeApp() async {
  // Env laden (lokale Datei, schnell). Schlägt das fehl, startet die App
  // im Limit-Modus weiter (Supabase-Init erkennt fehlende Env-Werte).
  try {
    await dotenv.load(fileName: '.env');
  } catch (e) {
    debugPrint('[MAIN] .env konnte nicht geladen werden (Limit-Modus): $e');
  }

  try {
    // Parallele Initialisierung: Supabase (Netzwerk, mit Timeout) und
    // SharedPreferences gleichzeitig statt nacheinander.
    final prefsFuture = SharedPreferences.getInstance();
    await _initializeSupabase();
    final prefs = await prefsFuture;

    // Migration (Keystore-Zugriff) im Hintergrund: EncryptedSharedPreferences
    // können auf manchen Geräten träge sein.
    // v0.9.2: derselbe Keystore, zweite Angriffsstelle.
    //
    // Die erste Stelle (Namespaces-Migration, Zeile 121) hat try/catch
    // und ein 8-Sekunden-Limit. Diese hier hatte nichts - und liegt
    // im Startfenster, in dem die App laut Beobachtung ohne
    // Fehlermeldung stirbt: ein hängender oder nativ abstürzender
    // Zugriff auf EncryptedSharedPreferences reißt den Prozess mit,
    // und `unawaited` bedeutet, dass niemand auf das Ergebnis wartet
    // und niemand den Fehler sieht.
    //
    // Das passt zu beiden beobachteten Absturzstellen: einmal an der
    // Namespace-Migration ("keystore"), einmal hier ("ui"). Es ist
    // plausibel dieselbe Ursache - ein Keystore, auf dem genau diese
    // beiden Zugriffe klemmen.
    //
    // Der Kommentar oben nennt das Risiko bereits ("Encrypted-
    // Preferences können auf manchen Geräten träge sein") - es war nur
    // nie abgesichert.
    unawaited(
      SecureLocationStorage.migrateFromSharedPreferences(
        prefs,
      ).timeout(const Duration(seconds: 8)).catchError((Object e) {
        debugPrint('[MAIN] Standort-Migration uebersprungen: $e');
      }),
    );

    // Firebase (FCM) im Hintergrund: Push ist optional und darf den Start
    // nie verzögern; ohne Timeout kann es ohne Google-Dienste hängen.
    // F-Droid-Build (--dart-define=FDROID=true): Firebase komplett aus.
    if (!AppConstants.fdroidBuild) {
      unawaited(_initializeFirebase());
    }

    // Letzte Route für die Wiederherstellung nach Prozesstod merken
    // (v0.9.1) - der Router verbraucht sie genau einmal nach Login+Setup.
    bestEffortSync('setPendingRouteRestore', () {
      final lastRoute = prefs.getString('last_route');
      if (lastRoute != null && lastRoute.isNotEmpty) {
        setPendingRouteRestore(lastRoute);
      }
    });

    // Das Mindest-Build-Gate (app_config.min_app_version_build)
    // braucht Netz - und es stand auf dem kritischen Pfad: der
    // erste Frame der App wartete auf einen Server-Roundtrip (bis zu
    // 6 s Timeout, im schlechtesten Fall bis zum App-Check im Store).
    //
    // Jetzt läuft es so:
    //
    //   1) Der Cache wird ausgewertet - das ist ein lokaler Zugriff
    //      und kostet nichts. Der Gate gilt also ab dem zweiten
    //      Start.
    //   2) Ohne Cache (erster Start nach dem Update) wird der Server
    //      mit KURZEM Timeout gefragt. Das ist der einzige Fall, in
    //      dem der Start noch wartet - und danach ist der Cache da.
    //   3) Der frische Serverwert läuft im Hintergrund nach
    //      (app.dart) und aktualisiert den Cache.
    //
    // Fail-open bleibt: ein Fehler oder ein Timeout heißt "kein
    // Update nötig" - genau wie es das Verhalten der Abfrage vorher
    // war.
    final build = await AppConfigService.currentBuildNumber();
    var minBuild = AppConfigService.cachedMinAppVersionBuild(prefs);
    if (minBuild == null) {
      minBuild = await AppConfigService.fetchMinAppVersionBuild(
        timeout: const Duration(seconds: 2),
      );
      if (minBuild != null) {
        // Das Schreiben des Caches darf den Start NIE verhindern -
        // ein Fehler hier ist kein Grund für den Fehlerbildschirm.
        try {
          await AppConfigService.cacheMinAppVersionBuild(prefs, minBuild);
        } catch (e) {
          debugPrint('[MAIN] Mindest-Build-Cache nicht schreibbar: $e');
        }
      }
    }

    return _BootstrapInit(
      SharedPreferencesStorage(prefs),
      prefs,
      prefs.getString('app_locale') ?? 'de',
      updateRequired: AppConfigService.isBuildBelowMinBuild(
        build,
        minBuild ?? 0,
      ),
    );
  } catch (e) {
    debugPrint('[MAIN] Initialisierung fehlgeschlagen: $e');
    // Schritt 4 mit Fehlertext festhalten. Ohne das weiß der
    //nächste Start nur "irgendwo vor der App", und genau das hat die
    // Fehlersuche bisher blockiert.
    StartupWatchdog.reached(4, error: e);
    return null;
  }
}

/// Initialisiert Firebase (FCM) im Hintergrund, mit Timeouts und vollständig
/// fehlertolerant. Erfolgt die Initialisierung später als der FCM-Token-Sync
/// nach dem Login, wird Push für diese Sitzung schlicht übersprungen.
Future<void> _initializeFirebase() async {
  try {
    await Firebase.initializeApp().timeout(const Duration(seconds: 8));
  } catch (e) {
    debugPrint('[MAIN] Firebase-Init fehlgeschlagen (Push deaktiviert): $e');
    return;
  }

  try {
    await FirebaseMessaging.instance.requestPermission().timeout(
      const Duration(seconds: 5),
    );
    FirebaseMessaging.onMessage.listen((message) {
      // N-17: Kein Benachrichtigungsinhalt in Release-Logs.
      if (kDebugMode) {
        debugPrint(
          '[MAIN] FCM-Message erhalten: ${message.notification?.title}',
        );
      }
    });
    FirebaseMessaging.instance.onTokenRefresh.listen((token) {
      if (kDebugMode) debugPrint('[MAIN] FCM-Token erneuert');
      // Fix: Rotierte Token persistieren (vorher nur geloggt) - sonst
      // stirbt Push still bis zum nächsten Login (neues Token, alte
      // Server-Zeile).
      unawaited(() async {
        try {
          if (!SupabaseService.isInitialized) return;
          await SupabaseDatabaseService(
            SupabaseService.client,
          ).updateOwnProfile({'fcm_token': token});
        } catch (e) {
          if (kDebugMode) {
            debugPrint(
              '[MAIN] FCM-Token-Refresh persistieren fehlgeschlagen: $e',
            );
          }
        }
      }());
    });
  } catch (e) {
    debugPrint('[MAIN] FCM-Listener/Permission fehlgeschlagen: $e');
  }
}

/// Initialisiert Supabase mit Timeout.
///
/// Ohne Timeout kann ein langsames/unerreichbares Netzwerk den App-Start
/// unbegrenzt blockieren ("Thestia isn't responding"). Bei Timeout oder Fehler
/// startet die App im Limit-Modus weiter
/// ([SupabaseService.isInitialized] == false).
Future<void> _initializeSupabase() async {
  // v0.9.2: `dotenv.env` WIRFT, wenn die Datei nicht geladen wurde -
  // genauer: der Zugriff auf die Map tut es (NotInitializedError).
  //
  // In Release-Builds ist `.env` bewusst NICHT gebündelt; die Werte
  // kommen als --dart-define herein. Dieser Zugriff hat deshalb
  // ausnahmslos geworfen und die App starb in JEDEM Release-Build -
  // unabhängig vom Gerät. Der Fehlerbildschirm meldete daraufhin die
  // Schritte "keystore" und "ui"; das war die Position, an der die
  // Initialisierung gerade stand, nicht die Fehlerursache.
  //
  // `AppConstants.supabaseUrlBase` macht es seit jeher richtig:
  // erst Define, dann dotenv nur wenn geladen, sonst leer. Genau diese
  // Reihenfolge wird hierher übernommen.
  // ACHTUNG: `String.fromEnvironment` funktioniert NUR mit einem
  // Compile-Zeit-Konstanten als Argument. Mit einer Laufzeitvariablen
  // liefert sie "" - nicht den Define-Wert.
  //
  // Genau das war der Fehler in der ersten Fassung dieses Fixes: eine
  // Helferfunktion mit `key` als Parameter. Ergebnis war, dass beide
  // Defines leer ankamen, _initializeSupabase() per `return`
  // ausstieg, ohne einen einzigen Netzwerkversuch zu machen, und die
  // App im Limit-Modus ohne Auth-Backend im Blackscreen endete.
  //
  // Also: keine Schleife, kein Map, kein dynamischer Schlüssel.
  // Jeder Zugriff ist ein eigenes literal.
  final supabaseUrl = () {
    const v = String.fromEnvironment('SUPABASE_URL');
    return v.isNotEmpty
        ? v.trim()
        : (dotenv.isInitialized
              ? (dotenv.env['SUPABASE_URL'] ?? '').trim()
              : '');
  }();

  final supabaseAnonKey = () {
    const v = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
    return v.isNotEmpty
        ? v.trim()
        : (dotenv.isInitialized
              ? (dotenv.env['SUPABASE_PUBLISHABLE_KEY'] ?? '').trim()
              : '');
  }();

  if (supabaseUrl.isEmpty ||
      supabaseUrl.contains('example.com') ||
      supabaseAnonKey.isEmpty) {
    return;
  }

  // Host für das strikte Pinning aus der URL ableiten (ohne Schema/Port).
  final supabaseHost = supabaseUrl
      .replaceFirst(RegExp(r'^https?://'), '')
      .split('/')
      .first;

  // SICHERHEIT (Audit 16.11.2026): Ist der konfigurierte Host NICHT
  // gepinnt, arbeitet die App ab hier mit einem fail-closed-Client
  // (jede TLS-Verbindung wird abgelehnt - das ist die gewollte Haltung:
  // ein unbekannter Host darf nicht über den System-Trust laufen).
  // Damit das nicht still passiert, wird es hier laut.
  if (!CertPinning.isPinnedHost(supabaseHost)) {
    debugPrint(
      '[MAIN] ACHTUNG: $supabaseHost ist NICHT gepinnt - alle '
      'Serververbindungen werden abgebrochen (fail-closed). Pins eintragen: '
      'dart run tool/scripts/rotate_cert_pins.dart',
    );
  }

  try {
    await Supabase.initialize(
      url: supabaseUrl,
      publishableKey: supabaseAnonKey,
      // Deep-Link-Handling für Passwort-Reset / E-Mail-Bestätigung
      // (thestia://reset-password): supabase_flutter hört über app_links auf
      // eingehende URIs.
      //
      // SICHERHEIT (03.11.2026): Es wird AUSSCHLIESSLICH der PKCE-Code
      // akzeptiert.
      //
      // Warum: "thestia://" ist ein exportiertes Custom Scheme - JEDE
      // App auf dem Gerät kann die Thestia-App mit einer URI starten.
      // Übernimmt die App eine URI mit access_token oder token_hash, legt
      // sie eine Session für genau dieses Konto an - und zwar OHNE jeden
      // Nachweis, dass der Nutzer den Link in seiner E-Mail auch
      // geöffnet hat.
      //
      // Das ist eine Session-Fixierung: eine bösartige App startet
      // Thestia mit dem eigenen Recovery-Link, der Nutzer landet im
      // Passwort-Reset-Screen und setzt ahnungslos ein Passwort - und
      // lädt danach Fotos, Chats und Standort in das Konto des
      // Angreifers. In einer Dating-App mit Bild- und Standortdaten ist
      // das ein Datenabfluss.
      //
      // Beide vom Betreiber genutzten Flows sind PKCE-basiert:
      //   * resetPasswordForEmail sendet einen code_challenge
      //   * signUp sendet einen code_challenge
      // Der Link in der E-Mail enthält deshalb einen ?code=..., und der
      // Austausch läuft über den code_verifier, den NUR diese App kennt.
      // Ein fremder Code lässt sich hier nicht einlösen - die
      // Fixierung ist damit ausgeschlossen.
      //
      // access_token und token_hash werden deshalb abgelehnt. Sie sind
      // der Implicit-Flow bzw. der E-Mail-OTP-Flow; beide wären hier
      // unbenutzte Freiheitsgrade und genau die Angriffsfläche.
      //
      // QR-Deep-Links (thestia://user/...) tragen kein Auth-Token und
      // fallen ohnehin nicht darunter.
      authOptions: FlutterAuthClientOptions(
        // Audit H-6: Session (inkl. Refresh-Token) im Keystore/Keychain
        // statt im Klartext-SharedPreferences persistieren.
        localStorage: SecureSupabaseLocalStorage(),
        detectSessionInUriPredicate: (uri) {
          final query = uri.queryParameters;
          final fragment = Uri.splitQueryString(uri.fragment);
          bool has(String key) =>
              query.containsKey(key) || fragment.containsKey(key);
          // NUR der PKCE-Code. Siehe die Erklärung oben.
          if (has('access_token') || has('token_hash')) return false;
          return has('code') || has('error');
        },
      ),
      // SECURITY (Audit 2026-09-26): STRIKTES Zertifikat-Pinning für den
      // gesamten Supabase-Traffic (Auth, PostgREST/DB, Storage, Edge
      // Functions, Realtime).
      //
      // Warum ein eigener Client nötig ist: `HttpOverrides.global` erzeugt
      // Clients MIT System-Root-Store. Dart ruft `badCertificateCallback` nur
      // auf, wenn die Systemvalidierung FEHLGESCHLAGEN ist - eine auf dem
      // Gerät nachinstallierte Fremd-CA (MDM/Enterprise-Root, Stalkerware)
      // wurde also akzeptiert und umging den Pin. Genau der Fall, den Pinning
      // verhindern soll.
      //
      // `CertPinning.pinnedHttpClient()` nutzt `SecurityContext(
      // withTrustedRoots: false)`: der Callback läuft damit IMMER. Für den
      // Supabase-Host ist das unkritisch - dort wird ausschließlich der
      // gepinnte Supabase-Endpunkt kontaktiert, es gibt keine ungepinnten
      // Fremd-Hosts in diesem Pfad. Für andere Hosts (WebRTC-Signaling)
      // wird derselbe strikte Client bereits separat genutzt.
      // `http` (IOClient) verpackt den dart:io-Client für den
      // PostgREST/Storage/Realtime-Stack von supabase_flutter.
      httpClient: IOClient(CertPinning.pinnedHttpClient(supabaseHost)),
      // DER REALTIME-WEBSOCKET braucht einen eigenen Transport:
      // realtime_client erzeugt ihn sonst mit `IOWebSocketChannel.connect`
      // OHNE Client - also mit System-Root-Store und damit außerhalb
      // des Pinnings. Über diesen Kanal laufen Chat-Events, das
      // Transit-Signaling und die Soft-Pings. (Sicherheitsprüfung
      // 08.11.2026, Advisory GHSA-frr6-h895-5pxp.)
      realtimeClientOptions: const RealtimeClientOptions(
        transport: gepinnterRealtimeTransport,
      ),
    ).timeout(const Duration(seconds: 4));
  } on TimeoutException {
    debugPrint('[MAIN] Supabase.initialize Timeout (> 4s), Limit-Modus.');
  } catch (e) {
    debugPrint('[MAIN] Supabase.initialize fehlgeschlagen: $e');
  }
}

Future<void> _initializeServices() async {
  unawaited(ServerTimeService.instance.initialize());
  unawaited(NotificationService.instance.initialize());

  // Hive-Initialisierung mit Fehlerbehandlung.
  // Ohne Hive sind Encryption/Reports/DatingHour nicht funktionsfähig.
  bool hiveOk = false;
  try {
    await Hive.initFlutter();
    _registerHiveAdapters();
    hiveOk = true;
  } catch (e) {
    debugPrint('[MAIN] KRITISCH: Hive.initFlutter fehlgeschlagen: $e');
    debugPrint(
      '[MAIN] Verschlüsselung, Reports und DatingHour sind nicht verfügbar.',
    );
  }
  if (!hiveOk) {
    // Hive-abhängige Services deaktivieren/nicht initialisieren.
    // Die App läuft mit eingeschränkter Funktionalität weiter.
  }

  // App-Dokumentenverzeichnis für die Pfadprüfung des eigenen
  // Chat-Hintergrundbildes binden (v0.9.1): Es werden ausschließlich
  // Bilder aus diesem Verzeichnis gerendert.
  try {
    final docs = await getApplicationDocumentsDirectory();
    ChatBackgrounds.bindAppDocsDir(docs.path);
  } catch (e) {
    debugPrint('[MAIN] Doku-Verzeichnis nicht bindbar: $e');
  }
}

void _registerHiveAdapters() {
  Hive.registerAdapter(SignalIdentityKeyPairAdapterAdapter());
  Hive.registerAdapter(SignalPreKeyRecordAdapterAdapter());
  Hive.registerAdapter(SignalSignedPreKeyRecordAdapterAdapter());
  Hive.registerAdapter(SignalSessionRecordAdapterAdapter());
  Hive.registerAdapter(SignalSenderKeyRecordAdapterAdapter());
  Hive.registerAdapter(EncryptedMessageAdapterAdapter());
  Hive.registerAdapter(SignalIdentityKeyStoreAdapterAdapter());
  // Datinghour-Modelle werden nicht mehr lokal persistiert (serverseitig in
  // Supabase). Daher keine Hive-Adapter nötig.
  //
  // DIE AUFZÄHLUNGEN (Befund 23.11.2026, gefunden von einem Test):
  // PhotoModerationFlag hat zwei Felder vom Typ PhotoModerationType und
  // PhotoModerationStatus. Ohne ihre Adapter kann Hive das Flag nicht
  // schreiben ("Cannot read, unknown typeId 20/21") - die Meldung
  // wäre damit unmöglich. Die Adapter der Modelle allein reichen
  // nicht: Hive kennt jeden Typ nur über seinen Adapter.
  Hive.registerAdapter(PhotoModerationTypeAdapter());
  Hive.registerAdapter(PhotoModerationStatusAdapter());
  Hive.registerAdapter(PhotoModerationFlagAdapter());
  Hive.registerAdapter(UserModerationRecordAdapter());
  Hive.registerAdapter(UserReportAdapter());
}

/// Wurzel-Widget beim Start: zeigt während [_initializeApp] den Lade-Screen
/// (Logo + drehender Kreis, optisch identisch zum nativen Splash) und
/// mountet danach die echte App (inkl. ProviderScope mit den Overrides aus
/// der Initialisierung). Bleibt für die gesamte Laufzeit die Wurzel - nur
/// das KIND wird getauscht (kein zweites runApp).
class _BootstrapApp extends StatefulWidget {
  const _BootstrapApp();

  @override
  State<_BootstrapApp> createState() => _BootstrapAppState();
}

class _BootstrapAppState extends State<_BootstrapApp> {
  late Future<_BootstrapInit?> _initFuture = _initializeApp();
  bool _splashRemoveScheduled = false;

  /// Befund über den LETZTEN Startversuch.
  ///
  /// Wird nur einmal gelesen, und nur wenn die Basis-Initialisierung
  /// diesmal scheitert: dann ist der Bildschirm mit dem Grund
  /// wichtiger als ein erneuter Ladeversuch. Genau das ist der Fall,
  /// den der Nutzer auf Android 11 sieht - Splash, dann Systemmeldung,
  /// und beim nächsten Versuch wieder dasselbe ohne jede Erklärung.
  StartupFailure? _previousFailure;
  bool _previousFailureChecked = false;

  void _retry() {
    setState(() {
      _initFuture = _initializeApp();
    });
  }

  Future<StartupFailure?> _readPreviousFailure() async {
    if (_previousFailureChecked) return _previousFailure;
    _previousFailureChecked = true;
    await bestEffort('setState', () async {
      final f = await StartupWatchdog.readPreviousAttempt();
      if (mounted) setState(() => _previousFailure = f);
    });
    return _previousFailure;
  }

  @override
  Widget build(BuildContext context) {
    // Nativen Splash entfernen, sobald der erste Frame (Lade-Screen)
    // präsentiert wurde - ab hier übernimmt Flutter.
    if (!_splashRemoveScheduled) {
      _splashRemoveScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        FlutterNativeSplash.remove();
      });
    }

    return FutureBuilder<_BootstrapInit?>(
      future: _initFuture,
      builder: (context, snapshot) {
        // Noch nicht fertig: Lade-Screen zeigen (Logo + drehender Kreis).
        if (snapshot.connectionState != ConnectionState.done) {
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.of(ThestiaTheme.classic, Brightness.light),
            darkTheme: AppTheme.of(ThestiaTheme.classic, Brightness.dark),
            home: const LoadingScreen(),
          );
        }

        // Basis-Initialisierung gescheitert: Fehler-Screen mit Wiederholen
        // statt endlosem Ladekreis.
        final init = snapshot.data;
        if (init == null) {
          // Wenn der VORIGE Versuch ebenfalls gestorben ist, gibt es
          // einen Befund - und der ist wertvoller als ein dritter
          // Ladeversuch, der wieder nichts anzeigt.
          _readPreviousFailure();
          final previous = _previousFailure;
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.of(ThestiaTheme.classic, Brightness.light),
            darkTheme: AppTheme.of(ThestiaTheme.classic, Brightness.dark),
            home: previous != null
                ? StartupFailureScreen(failure: previous, onDismiss: _retry)
                : _StartupErrorScreen(onRetry: _retry),
          );
        }

        // Mindestversions-Gate (v0.8.0): Der Server verlangt mindestens
        // eine Build-Nummer (app_config.min_app_version_build) - alte
        // Clients nach Breaking-Migrationen bekommen einen Update-Screen
        // (mit Rückfallebene "Trotzdem fortfahren").
        if (init.updateRequired) {
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.of(ThestiaTheme.classic, Brightness.light),
            darkTheme: AppTheme.of(ThestiaTheme.classic, Brightness.dark),
            home: const UpdateRequiredScreen(),
          );
        }

        // Initialisierung abgeschlossen: echte App mit den Overrides
        // (lokaler Storage, Prefs, gespeicherte Sprache) mounten.
        // Der Start gilt ab hier als erfolgreich - erst jetzt ist
        // markAlive() berechtigt.
        StartupWatchdog.reached(5);
        StartupWatchdog.markAlive();
        return ProviderScope(
          overrides: [
            localStorageProvider.overrideWithValue(init.storage),
            sharedPrefsProvider.overrideWithValue(init.prefs),
            localeProvider.overrideWith((ref) => Locale(init.localeCode)),
          ],
          child: const _P2pStart(child: L10nScope(child: App())),
        );
      },
    );
  }
}

/// Startet die P2P-Präsenz beim Mounten der App (07.12.2026).
///
/// BETREIBERWUNSCH: "P2P soll immer dann laufen, wenn eine Person im
/// Chat eines anderen ist ... sie muss nicht im Chat sein." Der
/// Lebenszyklus hält die Signal-Kanäle der Matches offen, solange die
/// App im Vordergrund ist, und unterbricht nach 5 Sekunden im
/// Hintergrund. Der Start hängt bewusst HIER - Tests mounten die App
/// nicht über main() und bleiben von echten Kanälen verschont.
class _P2pStart extends ConsumerWidget {
  const _P2pStart({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.read(p2pLebenszyklusProvider);
    return child;
  }
}

/// Minimaler Fehler-Screen, falls die Basis-Initialisierung (z. B.
/// SharedPreferences) grundsätzlich scheitert. Ohne ihn hinge die App
/// endlos im Lade-Screen.
class _StartupErrorScreen extends StatelessWidget {
  const _StartupErrorScreen({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.red),
              const SizedBox(height: 16),
              Text(
                L10n.t(context, 'startup.failedTitle'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                L10n.t(context, 'startup.failedBody'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: onRetry,
                child: Text(L10n.t(context, 'admin.retry')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
