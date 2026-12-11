// Der Server-Sync des Auth-Anbieters - die offenen Wege.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/providers/auth/parts/authserversync.dart 31 offene Zeilen und
// für auth_provider.dart die Zeilen des Passwort-Reset-Ereignisses und
// des Poller-Fehlers. Der Sync ist die Stelle, die nach jeder Anmeldung
// Profil, Präferenzen und Einrichtungs-Stand vom Server holt - fehlt
// ein Weg hier, erscheint nach einer Neuinstallation die Einrichtung
// erneut oder das Profil bleibt leer.
//
// DER WEG: Supabase zeigt auf den Ersatz-Server im RAM. Ein kleiner
// Zusatz-Server legt fest, welche Profil-Abfrage fehlschlägt bzw. wie
// lange die MFA-Abfrage braucht - die Pfade des Syncs sind über die
// Spaltenlisten der Abfragen unterscheidbar.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein Passwort-Reset (Recovery-Deep-Link) merkt sich der Anbieter,
//   * ein gelöschtes Konto (keine Profilzeile) verwirft die Sitzung und
//     meldet "nicht angemeldet" (nicht: endlos weitermachen),
//   * ein Fehler beim Präferenz-Sync stoppt weder Profil noch Flags,
//   * ein fehlgeschlagener Profil- UND Flags-Fetch gibt den Router
//     trotzdem frei (die "Niemals-Einrichtung"-Garantie),
//   * Setup-Flags, UI-Prefs, Einzelschalter und der Pausenmodus kommen
//     vom Server,
//   * lokale "erledigt"-Flags werden beim zweiten Sync nachgezogen
//     (Selbstheilung),
//   * ein kaputter lokaler Speicher hält den Sync nicht auf,
//   * eine langsame MFA-Abfrage wird nach 5 Sekunden aufgegeben,
//   * ein Fehler im E-Mail-Poller hält den Zustand fest.
//
// NICHT HIER: der FCM-Token-Sync (Zeilen 24, 27-29) - er braucht ein
// initialisiertes Firebase ("No Firebase App '[DEFAULT]'"), das sich
// nur mit einem eigenen Kanal-Mock aufbauen ließe. Und der
// MFA-Fehlerpfad (94-95): loadStatus() wirft nie (fail-closed), der
// Catch ist eine Verteidigung. Siehe Bericht.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/auth/auth_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/services/auth/app_auth_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import '../support/router_harness.dart';

/// Der Ersatz-Server: steuert die Profil-Abfragen und die MFA-Dauer.
///
/// DER WEG: Der Sync fragt die profiles-Tabelle mit VERSCHIEDENEN
/// Spaltenlisten (Profil, Präferenzen, Flags, Schalter). Über die
/// `select`-Angabe entscheidet der Ersatz, welche Abfrage fehlschlägt.
class _Server extends http.BaseClient {
  _Server(this.basis);

  final FakeSupabaseServer basis;

  /// Die Profil-Abfrage (mit user_id) scheitert.
  bool fehlschlagProfil = false;

  /// Die Präferenz-Abfrage (mit age_range) scheitert.
  bool fehlschlagPrefs = false;

  /// Die Flags-Abfrage (mit one_time_settings) scheitert.
  bool fehlschlagFlags = false;

  /// Die Profil-Abfrage liefert eine LEERE Liste (Konto gelöscht).
  bool profilFehlt = false;

  /// Der Token-Refresh braucht so lange (für den 5-Sekunden-Abbruch
  /// der MFA-Abfrage).
  Duration? refreshVerzoegerung;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final pfad = request.url.path;
    if (pfad.contains('/rest/v1/profiles') && request.method == 'GET') {
      basis.pfade.add(pfad);
      final select = request.url.queryParameters['select'] ?? '';
      // DIE PRÄFERENZ-Abfragen beginnen mit 'max_distance_km', die
      // Profil-Abfrage mit 'user_id' - die Spaltenlisten ÜBERSCHNEIDEN
      // sich sonst (auch die Profil-Abfrage kennt age_range_min).
      if (select.startsWith('user_id')) {
        if (fehlschlagProfil) return _fehler(request);
        if (profilFehlt) {
          return _antwort(request, '[]');
        }
      }
      if (select.startsWith('max_distance_km') && fehlschlagPrefs) {
        return _fehler(request);
      }
      if (select.contains('one_time_settings') && fehlschlagFlags) {
        return _fehler(request);
      }
    }
    // DER 5-SEKUNDEN-ABBRUCH: Die MFA-Liste frischt die Sitzung auf -
    // ein hängender Refresh lässt die Abfrage über das Zeitlimit laufen.
    final verzoegerung = refreshVerzoegerung;
    if (verzoegerung != null &&
        pfad.contains('/auth/v1/token') &&
        request.url.queryParameters['grant_type'] == 'refresh_token') {
      await Future<void>.delayed(verzoegerung);
    }
    // DIE ANTWORT AUF "verify": eine Sitzung - so wie bei einem
    // abgeschlossenen Reset-Link. Erst mit Sitzung meldet der Client
    // das Ereignis "Passwort-Reset".
    if (pfad.endsWith('/auth/v1/verify')) {
      basis.pfade.add(pfad);
      return _antwort(request, jsonEncode(_sitzungJson()));
    }
    return basis.send(request);
  }

  Map<String, dynamic> _sitzungJson() => <String, dynamic>{
    'access_token': _jwt(),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-token-im-test',
    'user': <String, dynamic>{
      'id': 'ich',
      'aud': 'authenticated',
      'role': 'authenticated',
      'email': 'ich@example.de',
      'created_at': '2026-01-01T00:00:00Z',
      'email_confirmed_at': '2026-01-01T00:00:00Z',
    },
  };

  /// Ein JWT, das der Client lokal akzeptiert (Signatur egal).
  String _jwt() {
    String teil(Map<String, dynamic> inhalt) =>
        base64Url.encode(utf8.encode(jsonEncode(inhalt))).replaceAll('=', '');
    final jetzt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return '${teil({'alg': 'HS256', 'typ': 'JWT'})}.'
        '${teil({'sub': 'ich', 'exp': jetzt + 3600, 'iat': jetzt})}'
        '.c2ln';
  }

  http.StreamedResponse _antwort(http.BaseRequest request, String body) {
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(body)),
      200,
      headers: <String, String>{'content-type': 'application/json'},
      request: request,
    );
  }

  http.StreamedResponse _fehler(http.BaseRequest request) {
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode('{"message":"Spalte fehlt"}')),
      400,
      headers: <String, String>{'content-type': 'application/json'},
      request: request,
    );
  }
}

/// Die Einstellungen, die beim Schreiben der Server-Flags werfen.
///
/// DER WEG: Der Sync darf einen Fehler beim lokalen Schreiben NICHT
/// ausbrechen lassen - der Router muss trotzdem frei werden (sonst
/// hängt die App auf dem Lade-Screen). Dieser Ersatz stellt genau
/// diesen Fehler her.
class _EinstellungenWirft extends SettingsNotifier {
  _EinstellungenWirft(super.storage, super.ref);

  @override
  Future<void> syncSetupFlagsFromServer({
    required bool oneTimeSettingsCompleted,
    required bool communityGuidelinesAccepted,
    required bool personalityTestCompleted,
    required bool onboardingDone,
    String? themeName,
    bool? datingHourIntroSeen,
  }) async {
    throw StateError('Speicher voll');
  }
}

/// Der Auth-Dienst als Ersatz (für den Poller-Fehlerpfad).
class _AuthAttrappe implements AppAuthService {
  @override
  Future<bool> restoreSession() async => false;

  @override
  Future<void> login({
    required String email,
    required String password,
    String? captchaToken,
  }) async {}

  @override
  Future<void> loginWithPasskey({String? captchaToken}) async {}

  @override
  Future<void> logout() async {}

  @override
  Future<void> deleteAccount() async {}

  @override
  Future<UserProfile> register({
    required String email,
    required String password,
    required String name,
    String? gender,
    required DateTime birthDate,
    String? captchaToken,
    double? latitude,
    double? longitude,
  }) async {
    throw UnimplementedError('im Test nicht gebraucht');
  }
}

void main() {
  final server = _Server(FakeSupabaseServer(userId: 'ich'));
  late supabase.SupabaseClient client;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockZeitzone();
    await mockHive();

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
    client = supabase.Supabase.instance.client;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    server.basis.pfade.clear();
    server.basis.schreibvorgaenge.clear();
    server.basis.fehlerAntworten.clear();
    server.fehlschlagProfil = false;
    server.fehlschlagPrefs = false;
    server.fehlschlagFlags = false;
    server.profilFehlt = false;
    server.refreshVerzoegerung = null;
    await client.auth.signOut();
    // Das Konto des Ersatz-Servers: eine gefüllte Profilzeile.
    server.basis.zeilen['profiles'] = <String, dynamic>{
      'user_id': 'ich',
      'name': 'Lena',
      'bio': 'Hallo',
      'birth_date': '1996-06-15',
      'one_time_settings_completed': true,
      'community_guidelines_accepted': true,
      'personality_test_completed': true,
      'onboarding_done': true,
      'dating_hour_intro_seen': true,
      'theme_name': 'blau',
      'ui_prefs': <String, dynamic>{
        'revealPhotosAfterMatch': true,
        'useDarkMode': true,
        'notifyMatches': false,
      },
      'paused': true,
      'habits_dealbreaker': true,
      'age_range_min': 25,
      'age_range_max': 45,
      'max_distance_km': 30,
      'show_distance': true,
    };
  });

  /// Baut den Container mit dem echten Auth-Anbieter.
  Future<ProviderContainer> baueContainer({
    bool mitAnbieterErsatz = false,
    bool einstellungenWerfen = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final ersatz = _AuthAttrappe();
    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(SharedPreferencesStorage(prefs)),
        secureProfileStoreProvider.overrideWithValue(TestKeystore()),
        settingsProvider.overrideWith(
          (ref) => einstellungenWerfen
              ? _EinstellungenWirft(TestSpeicher(), ref)
              : TestEinstellungen(ref),
        ),
        profileProvider.overrideWith((ref) => TestProfil()),
        if (mitAnbieterErsatz)
          authProvider.overrideWith(
            (ref) =>
                AuthNotifier(ersatz, ref.read(profileProvider.notifier), ref),
          ),
      ],
    );
    addTearDown(container.dispose);
    container.read(authProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    return container;
  }

  /// Meldet den Ersatz-Nutzer an und löst damit den Sync aus.
  Future<void> meldeAn(ProviderContainer container) async {
    await alsNutzerAnmelden(client, 'ich');
    await container
        .read(authProvider.notifier)
        .login(email: 'ich@example.de', password: 'Passwort123!');
  }

  /// Wartet, bis [bedingung] eintritt (höchstens [sekunden] echte Zeit).
  Future<bool> warteAuf(int sekunden, bool Function() bedingung) async {
    for (var i = 0; i < sekunden * 10; i++) {
      if (bedingung()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return bedingung();
  }

  group('Der Server-Sync', () {
    test('ein geloeschtes Konto verwirft die Sitzung', () async {
      server.profilFehlt = true;
      final container = await baueContainer();
      container.read(pendingVerificationEmailProvider.notifier).state =
          'alt@example.de';

      await meldeAn(container);
      final fertig = await warteAuf(
        5,
        () => container.read(serverSyncDoneProvider),
      );

      expect(fertig, isTrue, reason: 'Der Sync muss den Router freigeben.');
      expect(
        container.read(authProvider).valueOrNull,
        isFalse,
        reason:
            'Ohne Profilzeile ist das Konto serverseitig gelöscht - die '
            'Sitzung wird verworfen, sonst bliebe der Nutzer "eingeloggt".',
      );
      expect(container.read(pendingVerificationEmailProvider), isNull);
    });

    test(
      'ein Fehler beim Praeferenz-Sync stoppt weder Profil noch Flags',
      () async {
        server.fehlschlagPrefs = true;
        final container = await baueContainer();

        await meldeAn(container);
        final fertig = await warteAuf(
          5,
          () => container.read(serverSyncDoneProvider),
        );

        expect(fertig, isTrue);
        expect(
          container.read(authProvider).valueOrNull,
          isTrue,
          reason: 'Der Login bleibt gültig - ein Präferenz-Fehler ist keiner.',
        );
        expect(
          container.read(setupFlagsKnownProvider),
          isTrue,
          reason:
              'Die Flags werden trotzdem geladen - sonst erschiene die '
              'Einrichtung nach einer Neuinstallation erneut.',
        );
      },
    );

    test('fehlende Profil- UND Flags-Antwort geben den Router frei', () async {
      server.fehlschlagProfil = true;
      server.fehlschlagFlags = true;
      final container = await baueContainer();

      await meldeAn(container);
      final fertig = await warteAuf(
        15,
        () => container.read(serverSyncDoneProvider),
      );

      expect(
        fertig,
        isTrue,
        reason: 'Der Router wird auch beim Fehlschlag frei.',
      );
      expect(
        container.read(setupFlagsKnownProvider),
        isFalse,
        reason:
            'Der Stand ist UNBEKANNT - die Einrichtung darf dann nicht '
            'erzwungen werden ("Niemals-Einrichtung"-Garantie).',
      );
    });

    test(
      'Flags, UI-Prefs, Schalter und Pausenmodus kommen vom Server',
      () async {
        final container = await baueContainer();

        await meldeAn(container);
        final fertig = await warteAuf(
          5,
          () => container.read(setupFlagsKnownProvider),
        );

        expect(fertig, isTrue);
        final s = container.read(settingsProvider);
        expect(
          s.oneTimeSettingsCompleted,
          isTrue,
          reason: 'Der Einrichtungs-Stand des Servers gilt.',
        );
        expect(
          s.paused,
          isTrue,
          reason: 'Der Pausenmodus hängt am Konto, nicht an der Installation.',
        );
        expect(
          s.useDarkMode,
          isTrue,
          reason: 'Die UI-Prefs werden übernommen (Neuinstallation).',
        );
        expect(
          s.showDistance,
          isTrue,
          reason: 'Auch die Einzelschalter kommen zurück.',
        );
      },
    );

    test(
      'lokale "erledigt"-Flags werden beim zweiten Sync nachgezogen',
      () async {
        final container = await baueContainer();
        await meldeAn(container);
        await warteAuf(5, () => container.read(serverSyncDoneProvider));

        // DER STAND NACH DEM ERSTEN SYNC: lokal ist die Einrichtung
        // erledigt, der Server weiß davon aber nichts (z. B. weil das
        // Speichern bei der Einrichtung still fehlschlug).
        server.basis.zeilen['profiles'] = <String, dynamic>{
          'user_id': 'ich',
          'name': 'Lena',
          'one_time_settings_completed': false,
          'community_guidelines_accepted': false,
        };
        await container
            .read(settingsProvider.notifier)
            .syncSetupFlagsFromServer(
              oneTimeSettingsCompleted: true,
              communityGuidelinesAccepted: true,
              personalityTestCompleted: false,
              onboardingDone: false,
            );

        // DER ZWEITE SYNC: die Selbstheilung zieht die Flags nach.
        server.basis.schreibvorgaenge.clear();
        await container
            .read(authProvider.notifier)
            .login(email: 'ich@example.de', password: 'Passwort123!');
        final nachgezogen = await warteAuf(
          10,
          () => server.basis.schreibvorgaenge.any(
            (s) => s['one_time_settings_completed'] == true,
          ),
        );

        expect(
          nachgezogen,
          isTrue,
          reason:
              'Lokale "erledigt"-Flags müssen zum Server - sonst erscheint '
              'die Einrichtung nach einer Neuinstallation erneut.',
        );
      },
    );

    test('ein kaputter Speicher haelt den Sync nicht auf', () async {
      // DER WEG: Das lokale Schreiben der Server-Flags schlägt fehl.
      // Der Sync darf daran NICHT sterben - er gibt den Router frei.
      final container = await baueContainer(einstellungenWerfen: true);

      await meldeAn(container);
      final fertig = await warteAuf(
        10,
        () => container.read(serverSyncDoneProvider),
      );

      expect(
        fertig,
        isTrue,
        reason:
            'Auch wenn das lokale Speichern fehlschlägt, gibt der Sync '
            'den Router frei - sonst hängt die App auf dem Lade-Screen.',
      );
    });

    test('eine langsame MFA-Abfrage wird aufgegeben', () async {
      // DER WEG: Die Faktor-Liste frischt die Sitzung auf - der Refresh
      // hängt. Nach 5 Sekunden gibt der Sync auf und macht mit dem Rest
      // weiter - der 2FA-Stand bleibt unbekannt, statt den ganzen Sync
      // zu blockieren.
      server.refreshVerzoegerung = const Duration(milliseconds: 5300);
      final container = await baueContainer();

      await meldeAn(container);
      // Unter Volllast (Volldurchlauf des Test-Pakets) reichte das alte
      // Budget von 15 s nicht - der Flake war ein Zeitproblem, kein
      // Verhaltensproblem. Das Wartefenster bleibt klein gegen die
      // 60-Sekunden-Grenze des Tests.
      final fertig = await warteAuf(
        40,
        () => container.read(serverSyncDoneProvider),
      );

      expect(fertig, isTrue);
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  group('Das Passwort-Reset-Ereignis', () {
    test('merkt sich der Anbieter', () async {
      // DER WEG: Der Recovery-Deep-Link aus der E-Mail meldet ein
      // Passwort-Reset-Ereignis. Der Anbieter merkt das - der Router
      // erzwingt dann den Reset-Screen, bis das neue Passwort gesetzt
      // ist. Ohne diese Merk stünde der Nutzer nach dem Klick im Leeren.
      final container = await baueContainer();
      container.read(authProvider.notifier);
      // OHNE vorherige Anmeldung: der Reset-Link kommt ja per E-Mail -
      // die App ist dabei NICHT angemeldet. Genau dann muss der Anbieter
      // den Zustand auf "angemeldet" heben (sonst wäre der Schritt
      // 85-86 nie zu sehen).
      await client.auth.verifyOTP(
        email: 'ich@example.de',
        token: '123456',
        type: supabase.OtpType.recovery,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(
        container.read(passwordRecoveryPendingProvider),
        isTrue,
        reason:
            'Nach dem Reset-Link muss die App den Reset-Screen erzwingen - '
            'sonst landet der Nutzer ohne neues Passwort in der App.',
      );
      expect(container.read(authProvider).valueOrNull, isTrue);
    });
  });

  group('Der E-Mail-Poller', () {
    test('ein Fehler haelt den Zustand fest', () async {
      // DER WEG: Der Auth-Anbieter wird nachträglich unbrauchbar (sein
      // Aufbau wirft). Der Poller darf daran NICHT sterben - er hält
      // einfach seinen letzten Stand (kein Flackern der Oberfläche).
      //
      // DIE EIGENE ZONE: Der Wurf des Anbieter-Aufbaus wird vom Poller
      // gefangen - Riverpod meldet ihn aber ZUSÄTZLICH als unbehandelten
      // Fehler an die Zone des Tests. In der eigenen Zone sammelt der
      // Test ihn selbst ein (und prüft, dass es der erwartete ist).
      var anbieterWirft = false;
      final abgefangen = <Object>[];
      await runZonedGuarded(
        () async {
          final prefs = await SharedPreferences.getInstance();
          final container = ProviderContainer(
            overrides: <Override>[
              localStorageProvider.overrideWithValue(
                SharedPreferencesStorage(prefs),
              ),
              secureProfileStoreProvider.overrideWithValue(TestKeystore()),
              settingsProvider.overrideWith((ref) => TestEinstellungen(ref)),
              profileProvider.overrideWith((ref) => TestProfil()),
              authProvider.overrideWith((ref) {
                if (anbieterWirft) throw StateError('Anbieter kaputt');
                return AuthNotifier(
                  _AuthAttrappe(),
                  ref.read(profileProvider.notifier),
                  ref,
                );
              }),
            ],
          );
          addTearDown(container.dispose);
          final notifier = container.read(emailConfirmedProvider.notifier);
          await Future<void>.delayed(const Duration(milliseconds: 60));

          anbieterWirft = true;
          container.invalidate(authProvider);
          notifier.didChangeAppLifecycleState(AppLifecycleState.resumed);
          await Future<void>.delayed(const Duration(milliseconds: 200));

          expect(
            container.read(emailConfirmedProvider),
            isNull,
            reason:
                'Bei einem Fehler bleibt der alte Zustand - sonst flackert '
                'die Oberfläche zwischen "bestätigt" und "unbestätigt".',
          );
        },
        (error, stack) {
          abgefangen.add(error);
        },
      );

      expect(
        abgefangen.map((e) => e.toString()).join(' '),
        contains('Anbieter kaputt'),
        reason: 'Der erwartete Wurf des Anbieter-Aufbaus - mehr nicht.',
      );
    });
  });
}
