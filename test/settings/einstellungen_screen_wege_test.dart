// Die Wege im Einstellungs-Bildschirm: Ruhemodus, Abmelden, Wiederherstellen.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/settings/settings_screen.dart 37 offene Zeilen - der
// Ruhemodus, das Abmelden, der Weg zum Sanctuary, die Wiederherstellung
// der Ende-zu-Ende-Identität und das Zwei-Faktor-Step-up der
// Passkey-Erstellung.
//
// DER WEG: Der Bildschirm steht in einem Router (die Knöpfe navigieren),
// die Dienste sind Attrappen mit aufgezeichneten Aufrufen. Das Step-up
// braucht einen Server, der einen verifizierten Faktor meldet - sonst
// fragt die App gar nicht erst nach dem Code.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Ruhemodus wird angezeigt und lässt sich beenden,
//   * das Abmelden führt zum Login,
//   * der Sanctuary-Eintrag fehlt in den Einstellungen (er steht seit
//     02.12.2026 im Profil-Menü),
//   * die beiden neuen Untermenüs ("Was andere über mich sehen" und
//     Tastatur) öffnen sich von den Einstellungen,
//   * die Wiederherstellung fragt nach, stellt her und meldet den
//     Erfolg - ein Scheitern wird ebenfalls gemeldet,
//   * die Passkey-Erstellung verlangt erst den Code - und ein
//     falscher Code wird gemeldet.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive/hive.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/auth/auth_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/settings/public_profile_screen.dart';
import 'package:thestia/screens/settings/settings_screen.dart';
import 'package:thestia/screens/settings/tastatur_screen.dart';
import 'package:thestia/widgets/settings/tastatur_einstellungen.dart';
import 'package:thestia/services/auth/mfa_service.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import '../support/router_harness.dart';

/// Der Auth-Notifer mit kurzem Abmelden.
///
/// DER GRUND: Die Aufräumkette des echten Abmeldens (Verlauf, PreKeys,
/// WebRTC, Crash-Journal) wartet in der Test-Umgebung auf Dienste, die
/// dort nie fertig werden - der Bildschirmwechsel käme nie an. Geprüft
/// wird hier der WEG des Knopfs: abmelden, dann zum Login. Die
/// Aufräumkette selbst hat ihre eigenen Tests.
class _SchnellAbmelden extends AuthNotifier {
  _SchnellAbmelden(super.auth, super.profil, super.ref);

  bool abgemeldet = false;

  @override
  Future<void> logout() async {
    abgemeldet = true;
    state = const AsyncValue.data(false);
  }
}

/// Der Verschlüsselungs-Dienst für den Test.
///
/// DER GRUND: Der echte Dienst braucht die gesicherten Hive-Boxen. Für
/// die Oberfläche zählt: wird die Wiederherstellung wirklich versucht -
/// und was passiert, wenn sie scheitert?
class _FakeVerschluesselung extends EncryptionService {
  String? code;
  String? passwort;
  bool scheitert = false;

  @override
  Future<void> restoreFromBackup(String backupBase64, String password) async {
    code = backupBase64;
    passwort = password;
    if (scheitert) throw Exception('Das Backup ist unlesbar.');
  }
}

/// Der PreKey-Dienst für den Test.
///
/// DER GRUND: Nach der Wiederherstellung veröffentlicht die App frische
/// PreKeys - sonst könnten Partner keine Sessions mehr aufbauen. Ob das
/// passiert, zeichnet dieser Ersatz auf.
class _FakePreKeys extends PreKeyService {
  _FakePreKeys() : super(EncryptionService());

  bool veroeffentlicht = false;

  @override
  Future<void> publishOwnPreKeysFromStore() async {
    veroeffentlicht = true;
  }
}

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Der Ersatz muss schon vor Supabase bereitstehen - der Client
    // legt seine Sitzung dort ab.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockPackageInfo(version: '0.10.2', build: '58');
    // DIE VERSIONSANGABE VORAB: der Bildschirm fragt sie einmalig beim
    // Aufbau - die Antwort käme sonst erst danach.
    await PackageInfo.fromPlatform();
    // HIVE: der Abschnitt "Ende-zu-Ende-Verschlüsselung" liest die
    // gesicherten Schlüssel aus einer Hive-Box.
    final tempDir = await Directory.systemTemp.createTemp('thesia_wege');
    Hive.init(tempDir.path);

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

  tearDownAll(() async {
    await Hive.close();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    server.fehlerAntworten.clear();
    server.rpcAufrufe.clear();
    // DER GRUNDSTAND DES KINDERSCHUTZES: ein gültiger Stand - sonst
    // plant der Elternbereich Wiederholungen, deren Timer am Ende des
    // Tests noch offen wären.
    server.rpcAntworten['get_my_guardian_status'] = <String, dynamic>{
      'consentState': 'none',
      'status': 'none',
      'age': 30,
      'loaded': true,
    };
  });

  /// Baut den Einstellungs-Bildschirm in einem Router.
  Future<ProviderContainer> zeigeScreen(
    WidgetTester tester, {
    _FakeVerschluesselung? verschluesselung,
    _FakePreKeys? preKeys,
    MfaStatus? mfa,
    DateTime? ruhemodusBis,
  }) async {
    // GROSSER Bildschirm: die Liste ist lang, so werden mehr Einträge
    // auf einmal gebaut.
    await tester.binding.setSurfaceSize(const Size(390, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final speicher = TestSpeicher();
    final secure = TestKeystore();
    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(speicher),
        secureProfileStoreProvider.overrideWithValue(secure),
        encryptionServiceProvider.overrideWithValue(
          verschluesselung ?? _FakeVerschluesselung(),
        ),
        preKeyServiceProvider.overrideWithValue(preKeys ?? _FakePreKeys()),
        if (mfa != null) mfaStatusProvider.overrideWith((ref) => mfa),
        profileProvider.overrideWith((ref) {
          final profil = TestProfil();
          profil.setProfile(
            UserProfile(
              id: 'ich',
              name: 'Lena',
              bio: '',
              birthDate: DateTime(1995, 6, 1),
            ),
          );
          return profil;
        }),
        authProvider.overrideWith(
          (ref) => _SchnellAbmelden(
            TestAuth(),
            ref.read(profileProvider.notifier),
            ref,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    // DER RUHEMODUS: wird vor dem Aufbau gesetzt, damit die Kachel
    // sichtbar ist (wie nach einem bestätigten Treffen).
    if (ruhemodusBis != null) {
      await container
          .read(settingsProvider.notifier)
          .setzeRuhemodus(ruhemodusBis);
    }

    final router = GoRouter(
      initialLocation: AppRoutes.settings,
      routes: [
        GoRoute(
          path: AppRoutes.settings,
          builder: (context, state) => const SettingsScreen(),
        ),
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Startseite'))),
        ),
        GoRoute(
          path: AppRoutes.login,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Login'))),
        ),
        GoRoute(
          path: AppRoutes.sanctuary,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Der stille Raum'))),
        ),
        // Die beiden Untermenüs (02.12.2026).
        GoRoute(
          path: AppRoutes.publicProfile,
          builder: (context, state) => const PublicProfileScreen(),
        ),
        GoRoute(
          path: AppRoutes.keyboardSettings,
          builder: (context, state) => const TastaturScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return container;
  }

  /// Scrollt zu einem Text (die Liste baut nur die sichtbaren Einträge).
  Future<void> scrolleZu(WidgetTester tester, String text) async {
    final ziel = find.text(text);
    for (var i = 0; i < 60 && ziel.evaluate().isEmpty; i++) {
      await tester.timedDrag(
        find.byType(Scrollable).first,
        const Offset(0, -300),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Räumt sichtbare Meldungen weg (sonst bleibt ein Timer übrig).
  Future<void> meldungWeg(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 500));
  }

  /// Eine Token-Antwort, die einen VERIFIZIERTEN TOTP-Faktor meldet.
  ///
  /// DER GRUND: Das Step-up fragt nur nach dem Code, wenn es wirklich
  /// einen zweiten Faktor gibt. Die Faktoren hängen an der Sitzung - der
  /// Test meldet sie über die Token-Antwort des Servers.
  String tokenAntwortMitFaktor() {
    return jsonEncode(<String, dynamic>{
      'access_token': _macheJwt('ich'),
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'refresh-token-im-test',
      'user': <String, dynamic>{
        'id': 'ich',
        'aud': 'authenticated',
        'role': 'authenticated',
        'email': 'ich@example.com',
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'identities': <dynamic>[],
        'is_anonymous': false,
        'factors': <dynamic>[
          <String, dynamic>{
            'id': 'faktor-1',
            'friendly_name': 'Telefon',
            'factor_type': 'totp',
            'status': 'verified',
            'created_at': '2026-01-01T00:00:00Z',
            'updated_at': '2026-01-01T00:00:00Z',
          },
        ],
      },
    });
  }

  group('Der Ruhemodus', () {
    testWidgets('er wird angezeigt und lässt sich beenden', (tester) async {
      final bis = DateTime.now().add(const Duration(hours: 3));
      final container = await zeigeScreen(tester, ruhemodusBis: bis);

      await scrolleZu(tester, L10n.tWithoutContext('meet.ruheTitle'));
      expect(
        find.text(L10n.tWithoutContext('meet.ruheTitle')),
        findsOneWidget,
        reason:
            'Nach einem Treffen schweigt die App - der Nutzer muss '
            'sehen, dass sie schweigt.',
      );
      // DIE ZEIT steht in der Zeile darunter (Tag, Monat, Stunde).
      final vorlage = L10n.tWithoutContext('meet.ruheAktiv');
      expect(find.textContaining(vorlage.split('{').first), findsOneWidget);

      final ende = find.text(L10n.tWithoutContext('meet.ruheEndBtn'));
      await tester.ensureVisible(ende);
      await tester.pump();
      await tester.tap(ende);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        container.read(settingsProvider).ruhemodusBis,
        isNull,
        reason: 'Der Knopf muss die App wieder laut machen.',
      );
    });
  });

  group('Die Wege', () {
    testWidgets('das Abmelden führt zum Login', (tester) async {
      final container = await zeigeScreen(tester);

      await scrolleZu(tester, L10n.tWithoutContext('settings.logout'));
      final knopf = find.text(L10n.tWithoutContext('settings.logout'));
      expect(knopf, findsOneWidget);
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        (container.read(authProvider.notifier) as _SchnellAbmelden).abgemeldet,
        isTrue,
        reason: 'Der Knopf muss wirklich abmelden - nicht nur wegnavigieren.',
      );
      expect(
        find.text('Login'),
        findsOneWidget,
        reason:
            'Nach dem Abmelden gehört der Nutzer auf den Login-Screen - '
            'sonst hängt er mit einer toten Sitzung in den Einstellungen.',
      );
    });

    // UMBau (02.12.2026, Betreiber): "Der Sanctuary Screen soll auf
    // dem Mein Profil Screen sein statt in den Einstellungen
    // versteckt." + "Was andere über mich sehen ... und die
    // Tastatureinstellungen sollen ein Untermenü haben."
    testWidgets('der Sanctuary-Eintrag fehlt in den Einstellungen', (
      tester,
    ) async {
      await zeigeScreen(tester);

      expect(
        find.text(L10n.tWithoutContext('sanctuary.eintrag')),
        findsNothing,
        reason:
            'Der Sanctuary liegt seit 02.12.2026 auf "Mein Profil" (in '
            'der Gruppe "Safety Center und Sanctuary") und nicht mehr in '
            'den Einstellungen.',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('der Eintrag "Was andere über mich sehen" führt ins '
        'Untermenü', (tester) async {
      await zeigeScreen(tester);

      await scrolleZu(
        tester,
        L10n.tWithoutContext('settings.publicProfileFields'),
      );
      final eintrag = find.text(
        L10n.tWithoutContext('settings.publicProfileFields'),
      );
      expect(
        eintrag,
        findsOneWidget,
        reason: 'Der Weg zum Untermenü muss in den Einstellungen stehen.',
      );
      await tester.ensureVisible(eintrag);
      await tester.pump();
      await tester.tap(eintrag);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('settings.showMusicLiked')),
        findsOneWidget,
        reason:
            'Im Untermenü stehen die sieben Schalter - dort, wo sie '
            'der Betreiber haben will (02.12.2026).',
      );
    });

    testWidgets('der Tastatur-Eintrag öffnet die Tastatur-Einstellungen', (
      tester,
    ) async {
      await zeigeScreen(tester);

      await scrolleZu(tester, L10n.tWithoutContext('settings.keyboard'));
      final eintrag = find.text(L10n.tWithoutContext('settings.keyboard'));
      expect(eintrag, findsOneWidget);
      await tester.ensureVisible(eintrag);
      await tester.pump();
      await tester.tap(eintrag);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.byType(TastaturEinstellungen),
        findsOneWidget,
        reason:
            'Der Untermenü-Screen bringt die Tastatur-Einstellungen '
            'mit (02.12.2026).',
      );
    });
  });

  group('Die Wiederherstellung', () {
    /// Öffnet den Wiederherstellen-Dialog und bestätigt die Rückfrage.
    Future<void> oeffneWiederherstellung(WidgetTester tester) async {
      await scrolleZu(tester, L10n.tWithoutContext('settings.keyBackup'));
      final knopf = find.byIcon(Icons.restore);
      expect(knopf, findsOneWidget);
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('common.continue'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(L10n.tWithoutContext('settings.restoreEnterTitle')),
        findsOneWidget,
      );
    }

    testWidgets('der zweite Dialog lässt sich abbrechen', (tester) async {
      final verschluesselung = _FakeVerschluesselung();
      final preKeys = _FakePreKeys();
      await zeigeScreen(
        tester,
        verschluesselung: verschluesselung,
        preKeys: preKeys,
      );
      await oeffneWiederherstellung(tester);

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(AlertDialog), findsNothing);
      expect(
        verschluesselung.code,
        isNull,
        reason:
            'Beim Abbruch darf die Identität NICHT überschrieben werden '
            '- sie ließe sich nicht zurückholen.',
      );
    });

    testWidgets('das Backup wird eingespielt und gemeldet', (tester) async {
      final verschluesselung = _FakeVerschluesselung();
      final preKeys = _FakePreKeys();
      await zeigeScreen(
        tester,
        verschluesselung: verschluesselung,
        preKeys: preKeys,
      );
      await oeffneWiederherstellung(tester);

      final felder = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(felder.first, 'TEST_BACKUP_CODE');
      await tester.enterText(felder.last, 'geheim');
      await tester.pump();
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('settings.restoreBtn'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(verschluesselung.code, 'TEST_BACKUP_CODE');
      expect(verschluesselung.passwort, 'geheim');
      expect(
        preKeys.veroeffentlicht,
        isTrue,
        reason:
            'Ohne frische PreKeys könnten Partner keine verschlüsselten '
            'Sessions mehr aufbauen.',
      );
      expect(
        find.text(L10n.tWithoutContext('settings.restored')),
        findsOneWidget,
        reason: 'Der Erfolg muss gemeldet werden.',
      );
      await meldungWeg(tester);
    });

    testWidgets('ein Scheitern wird gemeldet', (tester) async {
      final verschluesselung = _FakeVerschluesselung()..scheitert = true;
      final preKeys = _FakePreKeys();
      await zeigeScreen(
        tester,
        verschluesselung: verschluesselung,
        preKeys: preKeys,
      );
      await oeffneWiederherstellung(tester);

      final felder = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(felder.first, 'TEST_BACKUP_CODE');
      await tester.enterText(felder.last, 'geheim');
      await tester.pump();
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('settings.restoreBtn'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('settings.restoreFailed')),
        findsOneWidget,
        reason:
            'Ein stilles Scheitern wäre das Schlimmste - der Nutzer '
            'würde denken, seine Identität sei wieder da.',
      );
      expect(
        preKeys.veroeffentlicht,
        isFalse,
        reason: 'Bei einem Fehlschlag gibt es nichts zu veröffentlichen.',
      );
      await meldungWeg(tester);
    });
  });

  group('Das Step-up', () {
    /// Das MFA-Status-Bild: ein verifizierter Faktor, aber noch AAL1 -
    /// erst DANN fragt die App nach dem Code.
    const mfa = MfaStatus(
      currentAal: 'aal1',
      hasVerifiedFactors: true,
      hasAnyFactor: true,
      loaded: true,
    );

    testWidgets('der Code wird verlangt - und lässt sich abbrechen', (
      tester,
    ) async {
      server.fehlerAntworten['/auth/v1/token'] = (
        status: 200,
        body: tokenAntwortMitFaktor(),
      );
      await zeigeScreen(tester, mfa: mfa);

      await scrolleZu(tester, L10n.tWithoutContext('settings.passkeyCreate'));
      final kachel = find.text(L10n.tWithoutContext('settings.passkeyCreate'));
      expect(kachel, findsOneWidget);
      await tester.ensureVisible(kachel);
      await tester.pump();
      await tester.tap(kachel);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text(L10n.tWithoutContext('privacy.totpTitle')),
        findsOneWidget,
        reason:
            'Die Passkey-Erstellung ist eine sensible Aktion - sie '
            'verlangt erst das Zwei-Faktor-Step-up.',
      );

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('privacy.totpTitle')),
        findsNothing,
      );
    });

    testWidgets('ein falscher Code wird gemeldet', (tester) async {
      server.fehlerAntworten['/auth/v1/token'] = (
        status: 200,
        body: tokenAntwortMitFaktor(),
      );
      await zeigeScreen(tester, mfa: mfa);

      await scrolleZu(tester, L10n.tWithoutContext('settings.passkeyCreate'));
      final kachel = find.text(L10n.tWithoutContext('settings.passkeyCreate'));
      await tester.ensureVisible(kachel);
      await tester.pump();
      await tester.tap(kachel);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await tester.enterText(find.byType(TextField).first, '123456');
      await tester.pump();
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('privacy.totpConfirm'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text(L10n.tWithoutContext('settings.codeInvalid')),
        findsOneWidget,
        reason:
            'Ein abgelehnter Code muss gemeldet werden - sonst denkt '
            'der Nutzer, der Passkey sei angelegt.',
      );
      await meldungWeg(tester);
    });
  });
}

/// Ein JWT, das der Client lokal akzeptiert.
///
/// Die Signatur wird nicht geprüft - wichtig ist nur, dass der Payload
/// ein gültiges Ablaufdatum hat (sonst wirft der Parser des Clients).
String _macheJwt(String userId) {
  final jetzt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  String kodieren(Object wert) =>
      base64Url.encode(utf8.encode(jsonEncode(wert))).replaceAll('=', '');
  final kopf = kodieren(<String, dynamic>{'alg': 'HS256', 'typ': 'JWT'});
  final last = kodieren(<String, dynamic>{
    'sub': userId,
    'aud': 'authenticated',
    'role': 'authenticated',
    'iat': jetzt,
    'exp': jetzt + 3600,
  });
  return '$kopf.$last.test';
}
