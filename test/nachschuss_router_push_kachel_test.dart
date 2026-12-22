// Der UnifiedPush-Schalter in den Einstellungen (Google-freier Push).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/settings/parts/unifiedpushtilestate.dart 13 offene
// Zeilen - Ein- und Ausschalten und der Fehlerfall (kein Distributor)
// waren ungetestet; nur der Aufbau des Feldes war abgedeckt.
//
// DER GRUND: Der Schalter ist die einzige Stelle, an der der Nutzer
// Google-freien Push bekommt. Ohne Vorbereitung testet er "An" und
// nichts passiert (kein Distributor, kein Endpunkt) - der Nutzer
// glaubt, Push läuft, und bekommt nie eine Nachricht.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Schalter zeigt den Serverstand (Endpunkt vorhanden = an),
//   * Ausschalten meldet ab und löscht den Endpunkt beim Server,
//   * Einschalten registriert beim Distributor,
//   * ohne Distributor kommt eine Meldung statt eines stillen Scheiterns.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;
import 'package:unifiedpush/unifiedpush.dart';
import 'package:unifiedpush_platform_interface/unifiedpush_platform_interface.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/models/verification/guardian_status.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/guardian_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/settings/settings_screen.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/services/server/unified_push_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/services/verification/guardian_service.dart';

import 'support/fake_supabase_server.dart';
import 'support/plugin_mocks.dart';

/// Der Speicher im RAM.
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

/// Der Eltern-Dienst als Ersatz.
///
/// DER GRUND: Die Einstellungen lesen den Stand der Aufsicht. Wirft der
/// Dienst (kein Netz), pflanzt der Anbieter einen Wiederholungs-Timer -
/// der würde am Testende stehen bleiben.
class _FakeGuardianDienst extends GuardianService {
  _FakeGuardianDienst() : super(SupabaseService.client);

  @override
  Future<GuardianStatus> fetchStatus() async =>
      const GuardianStatus(loaded: true, status: 'none');
}

/// Der Distributor als Ersatz ("ntfy" auf dem Gerät).
class _Distributor extends UnifiedPushPlatform {
  /// Die installierten Distributor-Apps.
  List<String> installiert = const ['org.example.ntfy'];

  bool registriert = false;
  bool abgemeldet = false;
  String? gewaehlt;

  /// Der Callback für einen neuen Endpunkt (vom Dienst verdrahtet).
  ///
  /// DER GRUND FÜR DEN `dynamic`-CAST: [UnifiedPush] kapselt den
  /// Callback in einen asynchronen Wrapper, dessen statischer Typ
  /// trotzdem `void` ist - nur über den Cast kann der Test auf das
  /// Ende der Arbeit warten.
  Future<void> Function(PushEndpoint endpoint, String instance)? neuerEndpunkt;

  @override
  Future<List<String>> getDistributors(List<String> features) async =>
      installiert;

  @override
  Future<String?> getDistributor() async => gewaehlt;

  @override
  Future<void> saveDistributor(String distributor) async {
    gewaehlt = distributor;
  }

  @override
  Future<void> register(
    String instance,
    List<String> features,
    String? messageForDistributor,
    String? vapid,
  ) async {
    registriert = true;
  }

  @override
  Future<bool> tryUseCurrentOrDefaultDistributor() async => false;

  @override
  Future<void> unregister(String instance) async {
    abgemeldet = true;
  }

  @override
  Future<void> initializeCallback({
    void Function(PushEndpoint endpoint, String instance)? onNewEndpoint,
    void Function(FailedReason reason, String instance)? onRegistrationFailed,
    void Function(String instance)? onUnregistered,
    void Function(PushMessage message, String instance)? onMessage,
  }) async {
    neuerEndpunkt = (endpoint, instance) async {
      final callback = onNewEndpoint as dynamic;
      await callback?.call(endpoint, instance);
    };
  }

  @override
  Future<void> initializeOnTempUnavailable(
    void Function(String instance)? onTempUnavailable,
  ) async {}

  @override
  void setLinuxOptions(LinuxOptions options) {}
}

/// Die Benachrichtigungs-Plattform als Ersatz (kein Android im Test).
class _Meldungen extends AndroidFlutterLocalNotificationsPlugin {
  @override
  Future<bool> initialize({
    required AndroidInitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback?
    onDidReceiveBackgroundNotificationResponse,
  }) async => true;
}

void main() {
  late FakeSupabaseServer server;
  late _Distributor distributor;
  ProviderContainer? container;
  late _Speicher speicher;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockZeitzone();
    // HIVE: Die Einstellungen und der Eltern-Bereich öffnen Boxen -
    // ohne den Pfad schlägt das im Test fehl.
    await mockHive();
    // DIE VERSIONSZEILE: Sie läuft über das Paket-Info-Plugin; ohne
    // Antwort käme eine ungefangene Meldung nach Testende.
    mockPackageInfo();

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

  setUp(() {
    // DER ZUSTAND DES GERÄTS: Distributor installiert, Meldungen
    // antworten wie auf einem Telefon. Die Plattform wird pro Test
    // gesetzt (siehe [alsAndroid]) - ein offener Schalter würde das
    // Test-Framework am Ende stören.
    distributor = _Distributor();
    UnifiedPushPlatform.instance = distributor;
    FlutterLocalNotificationsPlatform.instance = _Meldungen();
    server.zeilen.clear();
    server.schreibvorgaenge.clear();
    speicher = _Speicher();
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    UnifiedPushService.suppressCheck = null;
    container?.dispose();
    container = null;
  });

  /// Führt den Testkörper auf einem TELEFON aus.
  ///
  /// DER GRUND: Das Benachrichtigungs- und das UnifiedPush-Plugin
  /// entscheiden über die Plattform. Die Einstellung muss aber VOR
  /// Testende wieder weg sein - das prüft das Framework am Ende eines
  /// jeden Tests (nicht erst im tearDown).
  Future<void> alsAndroid(Future<void> Function() koerper) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await koerper();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  /// Zeigt die Einstellungen mit dem Schalter.
  Future<void> zeigeScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: AppRoutes.settings,
      routes: [
        GoRoute(
          path: AppRoutes.settings,
          builder: (context, state) => const SettingsScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);

    final lokal = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(speicher),
        secureProfileStoreProvider.overrideWithValue(_Keystore()),
        guardianServiceProvider.overrideWithValue(_FakeGuardianDienst()),
        profileProvider.overrideWith((ref) {
          final notifier = ProfileNotifier(speicher, _Keystore());
          notifier.setProfile(
            const UserProfile(id: 'ich', name: 'Lena', bio: ''),
          );
          return notifier;
        }),
      ],
    );
    container = lokal;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: lokal,
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    // DER ENTPRELL-TIMER: Das Merken der Voreinstellungen wartet 1,5 s.
    await tester.pump(const Duration(milliseconds: 1600));
  }

  /// Scrollt zum UnifiedPush-Schalter.
  Future<void> scrolleZumSchalter(WidgetTester tester) async {
    final text = L10n.tWithoutContext('settings.unifiedPush');
    for (var i = 0; i < 60 && find.text(text).evaluate().isEmpty; i++) {
      await tester.timedDrag(
        find.byType(Scrollable).first,
        const Offset(0, -300),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
    final ziel = find.text(text);
    expect(ziel, findsOneWidget, reason: 'Der Schalter muss erreichbar sein.');
    await tester.ensureVisible(ziel);
    await tester.pump();
  }

  /// Lässt die Abfrage des Serverstands ankommen.
  Future<void> warte(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Der Schalter (Titel + Untertitel).
  Finder schalter() => find.widgetWithText(
    SwitchListTile,
    L10n.tWithoutContext('settings.unifiedPush'),
  );

  group('Der UnifiedPush-Schalter', () {
    testWidgets('zeigt den Serverstand und schaltet aus', (tester) async {
      await alsAndroid(() async {
        server.zeilen['profiles'] = <String, dynamic>{
          'up_endpoint': 'https://ntfy.sh/up-abc',
        };
        await zeigeScreen(tester);
        await scrolleZumSchalter(tester);
        await warte(tester);

        expect(
          find.text(L10n.tWithoutContext('settings.unifiedPushOn')),
          findsOneWidget,
          reason:
              'Ein Endpunkt beim Server heißt: Push ist an - der '
              'Untertitel muss das zeigen.',
        );

        await tester.tap(schalter());
        await warte(tester);

        expect(tester.takeException(), isNull);
        expect(
          distributor.abgemeldet,
          isTrue,
          reason: 'Beim Ausschalten muss abgemeldet werden.',
        );
        final schreibungen = server.schreibvorgaenge.where(
          (s) => s['tabelle'] == 'profiles' && s.containsKey('up_endpoint'),
        );
        expect(
          schreibungen,
          isNotEmpty,
          reason:
              'Der Endpunkt muss beim Server gelöscht werden - sonst '
              'schickt die Edge Function weiter Metadaten.',
        );
        expect(
          find.text(L10n.tWithoutContext('settings.unifiedPushOff')),
          findsOneWidget,
          reason: 'Danach steht der Schalter wieder auf aus.',
        );
      });
    });

    testWidgets('ohne Endpunkt schaltet er ein', (tester) async {
      await alsAndroid(() async {
        server.zeilen['profiles'] = <String, dynamic>{'up_endpoint': null};
        await zeigeScreen(tester);
        await scrolleZumSchalter(tester);
        await warte(tester);

        expect(
          find.text(L10n.tWithoutContext('settings.unifiedPushOff')),
          findsOneWidget,
        );

        await tester.tap(schalter());
        await warte(tester);

        expect(tester.takeException(), isNull);
        expect(
          distributor.registriert,
          isTrue,
          reason:
              'Ohne Registrierung beim Distributor kommt kein Push an - '
              'genau das ist der Zweck des Schalters.',
        );
        // DER ENDPUNKT KOMMT VOM DISTRIBUTOR: sobald er einen liefert,
        // steht er im Profil - erst dann kann die Edge Function
        // Metadaten schicken.
        //
        // PLATTFORM-ABHÄNGIG (02.12.2026, CI-Befund): `unifiedpush`
        // 6.2.0 kehrt in `initialize()` auf LINUX vor `initializeCallback`
        // zurück (linuxOptions == null) - die CI läuft auf Linux, der
        // Stecker bleibt leer, `?.call` würde ins Leere tippen (das war
        // der rote Lauf 643). Auf Windows/Android läuft der volle Weg
        // über den Stecker; auf Linux fährt die Testing-Naht denselben
        // Schreibpfad.
        if (distributor.neuerEndpunkt != null) {
          await distributor.neuerEndpunkt?.call(
            PushEndpoint('https://ntfy.sh/up-neu', null),
            'default',
          );
        } else {
          await UnifiedPushService.liefereEndpunkt('https://ntfy.sh/up-neu');
        }
        await warte(tester);

        expect(
          server.schreibvorgaenge.where(
            (s) =>
                s['tabelle'] == 'profiles' &&
                s['up_endpoint'] == 'https://ntfy.sh/up-neu',
          ),
          isNotEmpty,
          reason:
              'Der Endpunkt des Distributors muss im Profil stehen - '
              'sonst bekommt der Nutzer nie eine Nachricht.',
        );
      });
    });

    testWidgets('ohne Distributor kommt eine verständliche Meldung', (
      tester,
    ) async {
      await alsAndroid(() async {
        distributor.installiert = const [];
        server.zeilen['profiles'] = <String, dynamic>{'up_endpoint': null};
        await zeigeScreen(tester);
        await scrolleZumSchalter(tester);
        await warte(tester);

        await tester.tap(schalter());
        await warte(tester);

        expect(tester.takeException(), isNull);
        expect(
          distributor.registriert,
          isFalse,
          reason: 'Ohne Distributor gibt es nichts zu registrieren.',
        );
        // Der Hinweis auf den fehlenden Distributor ("Keine Push-
        // Distributor-App gefunden (z. B. ntfy ...)") steht nicht mehr im
        // Klartext auf dem Bildschirm - er geht ins interne appLog
        // (Sicherheits-Runde). Geprüft wird der Schlüssel
        // 'common.errorRetry': DER FEHLER IST SICHTBAR - ein stiller
        // Fehlschlag ließ den Nutzer glauben, Push läuft.
        expect(
          find.text(L10n.tWithoutContext('common.errorRetry')),
          findsOneWidget,
          reason:
              'Ein stiller Fehlschlag lässt den Nutzer glauben, Push '
              'läuft - die Meldung muss erscheinen. Der Hinweis auf ntfy '
              'steht im internen Log (Sicherheits-Runde).',
        );
        expect(
          find.textContaining('Keine Push-Distributor'),
          findsNothing,
          reason: 'Der Rohfehler gehört nicht auf den Bildschirm (appLog).',
        );
        expect(
          find.text(L10n.tWithoutContext('settings.unifiedPushOn')),
          findsNothing,
          reason: 'Ohne Distributor darf der Schalter nicht auf an springen.',
        );
      });
    });
  });
}
