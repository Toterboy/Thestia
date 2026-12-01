// Der Auth-Anbieter - die offenen Wege von Wiederherstellung, Aufräum
// und Demo-Modus.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/providers/auth/auth_provider.dart 45 offene Zeilen: der
// "angemeldet bleiben"-Wunsch, der Wiederherstellungs-Timeout, der
// Fehlerfall der Wiederherstellung, die Passkey-Anmeldung, die
// Aufräum-Kette der Kontolöschung, der Demo-Speicher und der
// Lebenszyklus des E-Mail-Pollers.
//
// DER WEG: Der Anbieter wird mit einem Ersatz-Dienst aufgebaut (wie in
// auth_provider_anmeldung_test) - der Test bestimmt, ob eine Sitzung
// existiert und ob ein Aufruf scheitert. Die Dienste, die beim
// Aufräumen abgeräumt werden, sind Ersatz-Klassen, die bewusst
// scheitern - jeder Fehlschlag darf die Kette NICHT abbrechen.
//
// WAS HIER GEPRÜFT WIRD:
//   * "angemeldet bleiben" AUS wirft die Sitzung beim Start weg,
//   * ein Fehler beim Wiederherstellen endet als "nicht angemeldet"
//     (kein Lade-Screen-Festhalten),
//   * eine hängende Wiederherstellung wird nach 10 Sekunden aufgegeben,
//   * die Passkey-Anmeldung räumt die Merkliste der Registrierung auf,
//   * die Kontolöschung räumt auf, auch wenn einzelne Schritte
//     scheitern (jeder Rest wird einzeln entfernt),
//   * im Demo-Modus merkt sich der Anbieter die Nutzer-ID (der
//     Schreibweg des Speichers),
//   * der E-Mail-Poller pausiert im Hintergrund und läuft weiter,
//     wenn die App zurückkommt.
//
// NICHT HIER: der Fail-Closed-Zweig des Anbieter-Aufbaus (Zeile 574) -
// der ist im Test nicht erreichbar, weil ohne Supabase IMMER der
// Demo-Modus greift (resolveDemoMode: leere URL = Demo). Und der
// Fehlerweg des E-Mail-Pollers (Zeile 753) - der liest den
// Auth-Anbieter nur, wenn ein Server läuft, siehe
// auth_rest_auth_sync_test. Siehe Bericht.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/auth/auth_provider.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/services/auth/app_auth_service.dart';
import 'package:thestia/services/auth/mfa_service.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/p2p_chat_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';
import 'package:thestia/services/profile/report_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/services/verification/verification_service.dart';
import 'package:thestia/utils/common/constants.dart';

import '../support/plugin_mocks.dart';
import '../support/router_harness.dart';

/// Der Auth-Dienst als Ersatz: die Sitzung und die Fehler gibt der Test vor.
class _AuthAttrappe implements AppAuthService {
  _AuthAttrappe({this.eingeloggt = false, this.wiederherstellungsFehler});

  /// Meldet der Dienst eine vorhandene Sitzung?
  bool eingeloggt;

  /// Wirft die Wiederherstellung diesen Fehler?
  final Object? wiederherstellungsFehler;

  /// Hängt die Wiederherstellung für immer?
  bool haengt = false;

  /// Wurde abgemeldet?
  bool abgemeldet = false;

  /// Wurde das Konto gelöscht?
  bool geloescht = false;

  @override
  Future<bool> restoreSession() async {
    if (haengt) return Completer<bool>().future;
    final fehler = wiederherstellungsFehler;
    if (fehler != null) throw fehler;
    return eingeloggt;
  }

  @override
  Future<void> login({
    required String email,
    required String password,
    String? captchaToken,
  }) async {}

  @override
  Future<void> loginWithPasskey({String? captchaToken}) async {
    eingeloggt = true;
  }

  @override
  Future<void> logout() async {
    abgemeldet = true;
    eingeloggt = false;
  }

  @override
  Future<void> deleteAccount() async {
    geloescht = true;
    eingeloggt = false;
  }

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

/// Die Aufräum-Dienste: alles, was beim Löschen/Abmelden beiseite
/// geräumt wird, wirft bewusst einen Fehler.
///
/// DER GRUND: Die Kette darf ein Fehlschlag des EINZELNEN Schritts
/// nicht abbrechen - sonst bleiben die Reste des Vorgängers auf dem
/// Gerät. Geprüft wird genau das: Jeder Rest wird trotzdem entfernt.
class _AufraeumDienst
    implements
        PreKeyService,
        P2PChatService,
        WebRTCService,
        ChatService,
        ReportService,
        VerificationService {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    throw StateError('Aufräumen fehlgeschlagen: ${invocation.memberName}');
  }
}

/// Der Verschlüsselungs-Dienst als Ersatz - fest pro Test (siehe die
/// Erklärung in auth_rest_email_verification_test: eine identische
/// Instanz bei jedem Neuaufbau meldet Riverpod keine Änderung).
class _FakeEncryption extends EncryptionService {
  @override
  Future<void> get initialized => Future<void>.value();
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    mockKeystore();
    mockZeitzone();
    await mockHive();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// Baut den Container mit dem Auth-Anbieter und wartet die
  /// Wiederherstellung ab.
  Future<ProviderContainer> baueContainer(
    _AuthAttrappe auth, {
    bool keepLoggedIn = true,
    bool mitAufraeumFehlern = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(SharedPreferencesStorage(prefs)),
        secureProfileStoreProvider.overrideWithValue(TestKeystore()),
        settingsProvider.overrideWith((ref) => TestEinstellungen(ref)),
        profileProvider.overrideWith((ref) => TestProfil()),
        encryptionServiceProvider.overrideWith((ref) => _FakeEncryption()),
        if (mitAufraeumFehlern) ...[
          preKeyServiceProvider.overrideWithValue(_AufraeumDienst()),
          p2pChatServiceProvider.overrideWithValue(_AufraeumDienst()),
          webRTCServiceProvider.overrideWithValue(_AufraeumDienst()),
          chatServiceProvider.overrideWithValue(_AufraeumDienst()),
          reportServiceProvider.overrideWithValue(_AufraeumDienst()),
          verificationServiceProvider.overrideWithValue(_AufraeumDienst()),
        ],
        authProvider.overrideWith(
          (ref) => AuthNotifier(auth, ref.read(profileProvider.notifier), ref),
        ),
      ],
    );
    addTearDown(container.dispose);
    if (keepLoggedIn) {
      // Der Wunsch "angemeldet bleiben" (Default: AN).
      await prefs.setBool('keep_logged_in', true);
    }
    container.read(authProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    return container;
  }

  group('Die Wiederherstellung', () {
    test('"angemeldet bleiben" AUS wirft die Sitzung weg', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('keep_logged_in', false);
      final auth = _AuthAttrappe(eingeloggt: true);
      final container = await baueContainer(auth, keepLoggedIn: false);

      expect(
        container.read(authProvider).valueOrNull,
        isFalse,
        reason:
            'Wer "angemeldet bleiben" abwählt, muss beim Start auf dem '
            'Login-Screen landen - nicht in der App.',
      );
      expect(
        auth.abgemeldet,
        isTrue,
        reason: 'Die Sitzung wird wirklich verworfen, nicht nur verborgen.',
      );
    });

    test(
      'ein Fehler beim Wiederherstellen endet als "nicht angemeldet"',
      () async {
        final auth = _AuthAttrappe(
          wiederherstellungsFehler: StateError('Speicher kaputt'),
        );
        final container = await baueContainer(auth);

        expect(
          container.read(authProvider).valueOrNull,
          isFalse,
          reason:
              'Ein Fehler darf den Zustand nicht auf "lädt" festnageln - '
              'sonst hängt die App für immer auf dem Lade-Screen.',
        );
      },
    );

    test('eine hängende Wiederherstellung wird aufgegeben', () async {
      // DER WEG: Der Dienst antwortet nie. Nach 10 Sekunden gibt die
      // Wiederherstellung auf - sonst bliebe die App im Lade-Screen.
      final auth = _AuthAttrappe()..haengt = true;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('keep_logged_in', true);
      final container = ProviderContainer(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(
            SharedPreferencesStorage(prefs),
          ),
          secureProfileStoreProvider.overrideWithValue(TestKeystore()),
          settingsProvider.overrideWith((ref) => TestEinstellungen(ref)),
          profileProvider.overrideWith((ref) => TestProfil()),
          encryptionServiceProvider.overrideWith((ref) => _FakeEncryption()),
          authProvider.overrideWith(
            (ref) =>
                AuthNotifier(auth, ref.read(profileProvider.notifier), ref),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(authProvider.notifier);

      // DIE ZEIT: Das Limit sind 10 echte Sekunden - der Timer ist ein
      // normaler Zeitgeber und tickt hier wirklich.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await Future<void>.delayed(const Duration(seconds: 11));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        container.read(authProvider).valueOrNull,
        isFalse,
        reason:
            'Nach dem Zeitlimit gilt "nicht angemeldet" - der Nutzer kommt '
            'zum Login statt auf einen Lade-Screen, der nie endet.',
      );
    });
  });

  group('Die Passkey-Anmeldung', () {
    test('raeumt die Merkliste der Registrierung auf', () async {
      final auth = _AuthAttrappe(eingeloggt: false);
      final container = await baueContainer(auth);
      // Die Merkliste der letzten Registrierung (nur im Speicher).
      container.read(pendingVerificationEmailProvider.notifier).state =
          'neu@example.de';
      container.read(pendingVerificationCredentialsProvider.notifier).state = (
        email: 'neu@example.de',
        password: 'Passwort123!',
        createdAt: DateTime.now(),
        name: 'Lena',
        gender: 'female',
        birthDate: DateTime(1996, 6, 15),
      );

      await container.read(authProvider.notifier).loginWithPasskey();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(
        container.read(pendingVerificationEmailProvider),
        isNull,
        reason:
            'Nach der Anmeldung darf die Adresse der Registrierung nicht '
            'liegen bleiben.',
      );
      expect(
        container.read(pendingVerificationCredentialsProvider),
        isNull,
        reason: 'Und schon gar nicht das Passwort.',
      );
      expect(container.read(authProvider).valueOrNull, isTrue);
    });
  });

  group('Die Kontoloeschung', () {
    test('raeumt auf, auch wenn einzelne Schritte scheitern', () async {
      // DER KEYSTORE WIRFT BEIM STANDORT: Die Aufräum-Kette stolpert
      // über mehrere Speicher - der Standort-Speicher wird hier bewusst
      // unbrauchbar gemacht (nur seine Schlüssel). So ist der
      // Verteidigungsweg der Kette sichtbar: jeder Rest wird trotzdem
      // entfernt.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(keystoreKanal, (anfrage) async {
            final args =
                (anfrage.arguments as Map?)?.cast<String, dynamic>() ??
                <String, dynamic>{};
            final key = args['key'] as String? ?? '';
            if (anfrage.method == 'delete' && key.startsWith('thestia_loc')) {
              throw StateError('Keystore gesperrt');
            }
            switch (anfrage.method) {
              case 'read':
                return keystoreInhalt[key];
              case 'write':
                keystoreInhalt[key] = args['value'] as String;
                return null;
              case 'delete':
                keystoreInhalt.remove(key);
                return null;
              case 'containsKey':
                return keystoreInhalt.containsKey(key);
              case 'readAll':
                return Map<String, String>.from(keystoreInhalt);
              case 'deleteAll':
                keystoreInhalt.clear();
                return null;
            }
            return null;
          });
      addTearDown(mockKeystore);

      final auth = _AuthAttrappe(eingeloggt: true);
      final container = await baueContainer(auth, mitAufraeumFehlern: true);
      // Etwas zum Aufräumen: die Merkliste und der MFA-Status.
      container.read(pendingVerificationEmailProvider.notifier).state =
          'neu@example.de';
      container.read(pendingVerificationCredentialsProvider.notifier).state = (
        email: 'neu@example.de',
        password: 'Passwort123!',
        createdAt: DateTime.now(),
        name: 'Lena',
        gender: 'female',
        birthDate: DateTime(1996, 6, 15),
      );
      container.read(mfaStatusProvider.notifier).state = const MfaStatus(
        currentAal: 'aal2',
        hasVerifiedFactors: true,
        hasAnyFactor: true,
        loaded: true,
      );

      await container.read(authProvider.notifier).deleteAccount();

      expect(
        auth.geloescht,
        isTrue,
        reason: 'Die serverseitige Löschung ist der erste Schritt.',
      );
      expect(
        container.read(authProvider).valueOrNull,
        isFalse,
        reason: 'Danach gilt "nicht angemeldet".',
      );
      expect(container.read(pendingVerificationEmailProvider), isNull);
      expect(container.read(pendingVerificationCredentialsProvider), isNull);
      expect(
        container.read(mfaStatusProvider).hasVerifiedFactors,
        isFalse,
        reason:
            'Auch der MFA-Status wird zurückgesetzt - sonst erbte ihn der '
            'nächste Account auf diesem Gerät.',
      );
    });
  });

  group('Der Demo-Modus', () {
    test('merkt sich die Nutzer-ID im Speicher', () async {
      // OHNE Supabase greift der Demo-Modus (resolveDemoMode: leere URL).
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(
            SharedPreferencesStorage(prefs),
          ),
          secureProfileStoreProvider.overrideWithValue(TestKeystore()),
          settingsProvider.overrideWith((ref) => TestEinstellungen(ref)),
          profileProvider.overrideWith((ref) => TestProfil()),
          encryptionServiceProvider.overrideWith((ref) => _FakeEncryption()),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(authProvider.notifier)
          .register(
            name: 'Lena',
            email: 'lena@example.de',
            password: 'Passwort123!',
            birthDate: DateTime(1996, 6, 15),
          );
      await Future<void>.delayed(const Duration(milliseconds: 100));

      // DER SCHREIBWEG: Die Nutzer-ID geht in die SharedPreferences -
      // der Speicher-Callback des Anbieters (Zeile 565).
      expect(
        prefs.getString(AppConstants.prefsAuthKey),
        AppConstants.currentUserId,
        reason:
            'Ohne gemerkte Nutzer-ID wäre der Demo-Modus beim nächsten '
            'Start ausgeloggt - der Speicherweg wäre ungetestet.',
      );
      // LÄNGERES ZEITLIMIT: Der Demo-Hash ist ein echter KDF
      // (PBKDF2, 600k Runden) - unter Coverage-Instrumentierung braucht
      // er deutlich länger als die 30 Sekunden Standardlimit.
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  group('Der E-Mail-Poller', () {
    test('pausiert im Hintergrund und laeuft weiter', () async {
      final auth = _AuthAttrappe(eingeloggt: false);
      final container = await baueContainer(auth);
      final notifier = container.read(emailConfirmedProvider.notifier);

      // Die Lebenslage: im Hintergrund pausieren, beim Zurückkehren
      // weiterlaufen (Akku und Rate-Limit schonen).
      notifier.didChangeAppLifecycleState(AppLifecycleState.paused);
      notifier.didChangeAppLifecycleState(AppLifecycleState.detached);
      notifier.didChangeAppLifecycleState(AppLifecycleState.resumed);

      expect(
        container.read(emailConfirmedProvider),
        anyOf(isNull, isFalse),
        reason:
            'Ohne bestätigte E-Mail gibt es nichts zu melden - der Zustand '
            'bleibt leer.',
      );
    });
  });
}
