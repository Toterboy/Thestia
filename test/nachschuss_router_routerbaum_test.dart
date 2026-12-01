// Der Router: die restlichen Lücken der Umleitung UND der Routerbaum.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/routing/app_router.dart noch 28 offene Zeilen. Es sind drei
// Stellen: das E-Mail-Gate mit eigener Sitzung, das "Was ist neu"-Gate
// mit Markieren, die Dating-Hour-Erklärseite - und der Routerbaum
// selbst (Anbieter-Konstruktor, Fehlerseite, Route-Umleitung
// "/matches").
//
// DER GRUND: Die Umleitung entscheidet, welchen Bildschirm der Nutzer
// sieht. Fehler hier fallen niemandem auf: der Nutzer landet einfach
// auf der falschen Seite oder hängt in einer Schleife.
//
// DER AUFBAU: Teil 1 ruft `umleitung` mit gesetzten Werten auf (wie
// test/auth/app_router_redirect_test.dart). Teil 2 baut den ECHTEN
// Router über `routerProvider` und navigiert ihn - nur so laufen der
// Anbieter-Konstruktor, die Fehlerseite und die Route-Umleitung
// "/matches" wirklich.
//
// DER TRICK IM TEIL 2: Dort nimmt der Test die Meldung "Einstellungen
// geladen" zurück. Die Umleitung steckt ihre erste Prüfung genau da -
// "noch nicht geladen" heißt: keine Entscheidung. Damit zeigt der
// Router IMMER den Pfad, den der Test ansteuert, und kein
// Hintergrundlauf (Anmeldung nach 20 ms) dreht das Ergebnis um.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/models/chat/find_match_models.dart';
import 'package:thestia/models/settings/app_settings.dart';
import 'package:thestia/providers/auth/auth_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/core/error_screen.dart';
import 'package:thestia/screens/core/loading_screen.dart';
import 'package:thestia/screens/interests/interessen_screen.dart';
import 'package:thestia/services/auth/mfa_service.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/services/dating_hour/find_your_match_service.dart';
import 'package:thestia/services/server/whats_new_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/utils/common/constants.dart';

import 'support/fake_supabase_server.dart';
import 'support/plugin_mocks.dart';
import 'support/router_harness.dart';

/// Die Anmeldung, die auf die E-Mail-Bestätigung wartet.
typedef _Anmeldung = ({
  String email,
  String password,
  DateTime createdAt,
  String name,
  String? gender,
  DateTime birthDate,
});

/// Der Aufruf der Umleitung mit dem Ref des Containers.
final umleitungsAnbieter = Provider<Future<String?> Function(String)>((ref) {
  return (pfad) => umleitung(ref, pfad);
});

/// Der Ersatz-Server, der dem Client eine Sitzung OHNE bestätigte
/// E-Mail liefert (frische Registrierung).
///
/// DER WEG: Nicht nur der Abruf "wer bin ich" liefert den Nutzer -
/// auch die Token-Aktualisierung trägt ihn mit. Beide Antworten werden
/// deshalb umgebaut; sonst stünde die Bestätigung doch im Objekt und
/// das E-Mail-Gate der App käme nie zur Geltung.
class _ServerOhneBestaetigung extends http.BaseClient {
  _ServerOhneBestaetigung(this.innen);

  final FakeSupabaseServer innen;

  /// Ist der Umbau aktiv? (Nur die E-Mail-Gate-Tests schalten ihn an.)
  bool aktiv = false;

  /// Nimmt die Bestätigungs-Zeitstempel aus einem Nutzer-Objekt.
  void _entferne(Map<String, dynamic> karte) {
    karte.remove('email_confirmed_at');
    karte.remove('confirmed_at');
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final pfad = request.url.path;
    final betrifft =
        pfad.endsWith('/auth/v1/user') || pfad.contains('/auth/v1/token');
    final antwort = await innen.send(request);
    if (!aktiv || !betrifft) return antwort;

    final text = await antwort.stream.bytesToString();
    final inhalt = jsonDecode(text);
    if (inhalt is! Map<String, dynamic>) return antwort;
    _entferne(inhalt);
    final benutzer = inhalt['user'];
    if (benutzer is Map<String, dynamic>) _entferne(benutzer);
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(jsonEncode(inhalt))),
      antwort.statusCode,
      headers: antwort.headers,
      request: request,
    );
  }
}

/// Der Anbieter der Anmeldung für die Umleitung-Teile.
///
/// DER GRUND: Der Ersatz meldet nach 20 Millisekunden "nicht
/// eingeloggt" - und der Test WARTET darauf (sonst würde der Lauf nach
/// dem Container-Abbau an einem toten Anbieter scheitern). Die
/// Umleitung bekommt ihren Zustand trotzdem selbst gesetzt.
Override schnelleAuth() => authProvider.overrideWith(
  (ref) => AuthNotifier(
    TestAuth(eingeloggt: false),
    ref.read(profileProvider.notifier),
    ref,
  ),
);

/// Ein Speicher, der beim Einstellungs-Schlüssel NIE antwortet.
///
/// DER GRUND: Beim Start meldet der Einstellungs-Anbieter sich selbst
/// als "geladen" - erst dann fällt die Umleitung eine Entscheidung.
/// Für den Router-Test braucht es genau das NICHT: Wer nie "geladen"
/// meldet, sagt IMMER "keine Entscheidung", und der Router zeigt den
/// Pfad, den der Test ansteuert. Ein hängender Abruf ist kein Timer -
/// er stört das Testende nicht.
class _HaltenderSpeicher extends TestSpeicher {
  @override
  Future<String?> getString(String key) {
    if (key == AppConstants.prefsSettingsKey) {
      return Completer<String?>().future;
    }
    return super.getString(key);
  }
}

/// Der Find-your-Match-Dienst als Ersatz (leere Listen).
///
/// DER GRUND: Der Ersatz bekommt den EIGENEN Client der App - ein
/// selbst gebauter Client würde sofort einen periodischen
/// Token-Auffrischungs-Timer starten, und der stünde am Testende.
class _LeererDienst extends FindYourMatchService {
  _LeererDienst() : super(SupabaseService.client);

  @override
  Future<List<ReceivedLike>> listReceivedLikes() async => const [];

  @override
  Future<List<ReceivedLike>> listMyLikes() async => const [];

  @override
  Future<List<MatchWithState>> listMatchesWithState() async => const [];
}

/// Ein Testfall: der Container und die Lage, in der der Router
/// entscheidet.
class _Testfall {
  _Testfall({
    required this.container,
    required this.speicher,
    required this.settings,
    this.verifikation = VerificationState.verified,
    this.flagsBekannt = true,
    this.emailBestaetigt,
    this.emailAusstehend,
    this.registrierungAusstehend,
    this.mfa = const MfaStatus.initial(),
  });

  final ProviderContainer container;
  final TestSpeicher speicher;
  final AppSettings settings;
  final VerificationState verifikation;
  final bool flagsBekannt;

  /// Der Stand der E-Mail-Bestätigung (null = noch unbekannt).
  final bool? emailBestaetigt;

  final String? emailAusstehend;
  final _Anmeldung? registrierungAusstehend;
  final MfaStatus mfa;

  /// Setzt die Lage und fragt die Umleitung für [pfad].
  Future<String?> ziel(String pfad) async {
    container.read(authProvider.notifier).state = const AsyncValue.data(true);
    container.read(profileProvider.notifier).state = UserProfile(
      id: 'ich',
      name: 'Lena',
      bio: '',
      verificationState: verifikation,
    );
    container.read(settingsProvider.notifier).state = settings;
    container.read(settingsLoadedProvider.notifier).state = true;
    container.read(serverSyncDoneProvider.notifier).state = true;
    container.read(setupFlagsKnownProvider.notifier).state = flagsBekannt;
    container.read(passwordRecoveryPendingProvider.notifier).state = false;
    container.read(pendingVerificationEmailProvider.notifier).state =
        emailAusstehend;
    container.read(pendingVerificationCredentialsProvider.notifier).state =
        registrierungAusstehend;
    container.read(mfaStatusProvider.notifier).state = mfa;
    // DER STAND DER E-MAIL-BESTÄTIGUNG: Der Poller im Hintergrund
    // würde ihn überschreiben - hier steht er bewusst auf dem Wert,
    // den die Umleitung prüfen soll.
    container.read(emailConfirmedProvider.notifier).state = emailBestaetigt;

    final umleit = container.read(umleitungsAnbieter);
    return umleit(pfad);
  }
}

void main() {
  /// Der Ersatz-Server (die Sitzung kommt von dort).
  late _ServerOhneBestaetigung server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockZeitzone();
    await mockHive();
    mockAudioPlayer();

    server = _ServerOhneBestaetigung(FakeSupabaseServer(userId: 'ich'));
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
  });

  /// Stellt die Versionsangabe der App ein.
  ///
  /// DER GRUND: `PackageInfo.fromPlatform()` merkt sich den Wert
  /// einmalig - über den Kanal ließe sich die Zahl nach dem ersten
  /// Lesen nicht mehr ändern.
  void setzeBuild(String nummer) {
    PackageInfo.setMockInitialValues(
      appName: 'Thestia',
      packageName: 'de.toterboy.thestia',
      version: '0.10.2',
      buildNumber: nummer,
      buildSignature: 'test',
    );
  }

  setUp(() {
    // DIE VERSION IM TEST: 0 schaltet das "Was ist neu"-Gate ab -
    // außer ein Test schaltet es bewusst ein.
    setzeBuild('0');
    server.aktiv = false;
  });

  /// Die Einstellungen eines fertig eingerichteten Kontos.
  AppSettings fertig() => AppSettings.defaults().copyWith(
    introSeen: true,
    onboardingDone: true,
    onboardingCompleted: true,
    oneTimeSettingsCompleted: true,
    communityGuidelinesAccepted: true,
    personalityTestCompleted: true,
    datingSafetyEducationCompleted: true,
    signupWelcomeSeen: true,
    datingHourIntroSeen: true,
  );

  /// Baut den Testfall mit angemeldetem Konto.
  Future<_Testfall> baueTestfall({
    AppSettings? settings,
    bool emailUnbestaetigt = false,
    bool? emailBestaetigt,
    VerificationState verifikation = VerificationState.verified,
    bool flagsBekannt = true,
    String? emailAusstehend,
    _Anmeldung? registrierungAusstehend,
    MfaStatus mfa = const MfaStatus.initial(),
  }) async {
    server.aktiv = emailUnbestaetigt;
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');

    final speicher = TestSpeicher();
    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(speicher),
        secureProfileStoreProvider.overrideWithValue(TestKeystore()),
        settingsProvider.overrideWith((ref) => TestEinstellungen(ref)),
        profileProvider.overrideWith((ref) => TestProfil()),
        schnelleAuth(),
      ],
    );
    addTearDown(container.dispose);
    // DER ANBIETER WIRD JETZT SCHON GEBAUT: die Wiederherstellung
    // läuft im Hintergrund - der Test wartet sie ab, damit sie nicht
    // später an einem abgebauten Container scheitert.
    container.read(authProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    return _Testfall(
      container: container,
      speicher: speicher,
      settings: settings ?? fertig(),
      verifikation: verifikation,
      flagsBekannt: flagsBekannt,
      emailBestaetigt: emailBestaetigt,
      emailAusstehend: emailAusstehend,
      registrierungAusstehend: registrierungAusstehend,
      mfa: mfa,
    );
  }

  group('Das E-Mail-Gate mit eigener Sitzung', () {
    test('Bug-Report und Verifikationsseite bleiben erreichbar', () async {
      final fall = await baueTestfall(emailUnbestaetigt: true);

      expect(
        await fall.ziel(AppRoutes.bugReport),
        isNull,
        reason:
            'Ein Fehlerbericht muss auch ohne bestätigte E-Mail '
            'möglich sein - sonst kann der Nutzer nichts melden.',
      );
      expect(await fall.ziel(AppRoutes.emailVerification), isNull);
    });

    test('mit Sitzung und unbekanntem Stand bleibt der Lade-Screen', () async {
      final fall = await baueTestfall(emailUnbestaetigt: true);

      expect(
        await fall.ziel(AppRoutes.home),
        AppRoutes.loading,
        reason:
            'Die Sitzung ist da, der Bestätigungsstatus noch nicht - '
            'kurz auf Laden statt auf den Verifikations-Screen zu '
            'blitzen.',
      );
      expect(
        await fall.ziel(AppRoutes.loading),
        isNull,
        reason: 'Der Lade-Screen selbst bleibt, wo er ist.',
      );
      expect(await fall.ziel(AppRoutes.profile), AppRoutes.loading);
    });

    test('mit bekanntem, ungültigem Stand geht es zur Verifizierung', () async {
      final fall = await baueTestfall(
        emailUnbestaetigt: true,
        emailBestaetigt: false,
      );

      expect(
        await fall.ziel(AppRoutes.home),
        AppRoutes.emailVerification,
        reason:
            'Wer weiß, dass die E-Mail fehlt, bekommt die '
            'Bestätigungsseite - nicht den Lade-Screen.',
      );
      expect(await fall.ziel(AppRoutes.emailVerification), isNull);
    });
  });

  group('Die gesperrte Verifikation', () {
    test(
      'die drei Routen laufen auf die Startseite oder bleiben offen',
      () async {
        final fall = await baueTestfall();

        for (final pfad in <String>[
          AppRoutes.verificationVideo,
          AppRoutes.verificationComplete,
          AppRoutes.verificationInfo,
        ]) {
          final ziel = await fall.ziel(pfad);
          if (AppConstants.verificationEnabled) {
            expect(
              ziel,
              isNull,
              reason:
                  'Mit aktivierter Verifikation bleiben die Seiten '
                  'erreichbar (der Schalter ist Teil des Builds).',
            );
          } else {
            expect(
              ziel,
              AppRoutes.home,
              reason:
                  'Ohne Verifikation sind die Routen gesperrt - der '
                  'Nutzer landet auf der Startseite.',
            );
          }
        }
      },
    );
  });

  group('Das Gate "Was ist neu"', () {
    test('bei gestiegenem Build geht es einmal zum Hinweis', () async {
      final fall = await baueTestfall();
      setzeBuild('56');

      expect(
        await fall.ziel(AppRoutes.home),
        AppRoutes.whatsNew,
        reason:
            'Nach einem Update soll der Nutzer die Änderungen sehen - '
            'genau das ist der Zweck des Gates.',
      );
      expect(
        await fall.speicher.getInt(WhatsNewService.shownBuildKey),
        56,
        reason:
            'Der Build wird BEIM ANZEIGEN markiert (Kill-Schutz) - '
            'sonst erscheint der Hinweis bei jedem Start wieder.',
      );

      expect(
        await fall.ziel(AppRoutes.home),
        isNull,
        reason: 'Beim zweiten Mal gibt es keinen Hinweis mehr.',
      );
    });
  });

  group('Die Dating-Hour-Erklärseiten', () {
    test('die Erklärseite bleibt erreichbar, wenn Regeln offen sind', () async {
      final fall = await baueTestfall(
        settings: fertig().copyWith(datingHourIntroSeen: false),
      );

      expect(
        await fall.ziel(AppRoutes.datingHourHowItWorks),
        isNull,
        reason:
            'Die Erklärung "so funktioniert es" ist Information, keine '
            'Begegnung - sie darf nicht umgeleitet werden.',
      );
      expect(
        await fall.ziel(AppRoutes.datingHourEvent),
        AppRoutes.datingHourRules,
        reason: 'Die Veranstaltung selbst zeigt zuerst die Regeln.',
      );
    });
  });

  group('Der echte Router', () {
    late ProviderContainer behaelter;

    /// Baut den Router aus dem Anbieter und zeigt ihn.
    Future<GoRouter> baueRouter(WidgetTester tester) async {
      // HOCH GENUG: Der Interessen-Reiter ist länger als ein
      // Bildschirm - sonst läuft das Layout über (und der Test scheitert
      // an einer Render-Fehlermeldung, nicht am Inhalt).
      await tester.binding.setSurfaceSize(const Size(390, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      behaelter = ProviderContainer(
        overrides: <Override>[
          // DER SPEICHER UNTERDRÜCKT DIE MELDUNG "GELADEN": Der
          // Einstellungs-Anbieter (Standard-Anbieter, liest HIER aus
          // dem überschriebenen Speicher) hängt beim ersten Schlüssel -
          // und die Umleitung sagt bis zum Ende "keine Entscheidung".
          localStorageProvider.overrideWithValue(_HaltenderSpeicher()),
          secureProfileStoreProvider.overrideWithValue(TestKeystore()),
          profileProvider.overrideWith((ref) => TestProfil()),
          schnelleAuth(),
          findYourMatchServiceProvider.overrideWithValue(_LeererDienst()),
        ],
      );
      addTearDown(behaelter.dispose);

      final router = behaelter.read(routerProvider);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: behaelter,
          child: MaterialApp.router(
            theme: ThemeData(useMaterial3: true),
            routerConfig: router,
          ),
        ),
      );
      // Die Wiederherstellung der Anmeldung läuft durch (20 ms) - das
      // Ergebnis ist ohne Folgen, solange die Einstellungen "offen"
      // bleiben (siehe [_HaltenderSpeicher]).
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
      return router;
    }

    /// DER AUFRÄUMER: die Anbieter des Routers (Polling der
    /// E-Mail-Bestätigung) dürfen am Ende nicht stehen bleiben.
    Future<void> raeumeAuf(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('baut sich auf dem Lade-Screen', (tester) async {
      await baueRouter(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.byType(LoadingScreen),
        findsOneWidget,
        reason:
            'Solange Auth und Einstellungen laden, bleibt die App auf '
            'dem neutralen Lade-Screen.',
      );
      await raeumeAuf(tester);
    });

    testWidgets('ein unbekannter Pfad zeigt die Fehlerseite', (tester) async {
      final router = await baueRouter(tester);

      router.go('/gibts-es-nicht');
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(tester.takeException(), isNull);
      expect(
        find.byType(ErrorScreen),
        findsOneWidget,
        reason:
            'Ein Tippfehler im Pfad darf nicht in einer weißen Seite '
            'enden - der Nutzer braucht einen Weg zurück.',
      );
      await raeumeAuf(tester);
    });

    testWidgets('der alte Pfad /matches führt zu den Interessen', (
      tester,
    ) async {
      final router = await baueRouter(tester);

      // DER LEGACY-PFAD: Aus dem alten "Matches"-Reiter wird der
      // Interessen-Reiter. Erst läuft die Umleitung des Routers durch,
      // danach greift die Umleitung der Route selbst.
      router.go('/matches');
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(tester.takeException(), isNull);
      expect(
        find.byType(InteressenScreen),
        findsOneWidget,
        reason:
            'Der alte Pfad darf nicht im Leeren enden - er führt auf '
            'den Interessen-Reiter.',
      );
      await raeumeAuf(tester);
    });
  });
}
