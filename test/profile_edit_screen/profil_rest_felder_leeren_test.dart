// Das Leeren von Feldern im Profil (BEFUND 20.12.2026).
//
// DER FEHLER: Wer Lieblingssong, Lieblingsband oder Bundesland im
// Profil-Editor LEERTE, bekam den Altwert zurück - sobald der Editor
// die Felder wieder aus dem Profil befuellte (also beim nächsten
// Öffnen, teils schon während derselben Sitzung). Die Ursache war
// die Kombination aus zwei Gewohnheiten:
//   * der Editor übersetzte eine leere Eingabe in "null",
//   * und UserProfile.copyOf... - pardon, copyWith - las "null" als
//     "unverändert".
// Ein bewusstes Löschen war damit lokal UNMÖGLICH - nur der Server
// bekam die Löschung mit (dort ging '' raus). Lokal blieb der
// Stale-Wert stehen, der Editor blieb dauerhaft "dreckig" (die
// "Ungespeichert"-Nachfrage erschien ohne echte Änderung) und die
// Kopfzeile zeigte weiter den alten Song.
//
// WAS HIER GEPRÜFT WIRD:
//   * im Modell: '' löscht, null lässt unverändert, ein Wert setzt,
//   * im Editor: geleerte Felder bleiben leer (lokal),
//   * der Server bekommt die Löschung mit (leerer String),
//   * nach dem Speichern ist der Editor sauber (keine Dreck-Nachfrage).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
// Das Plattform-Interface wird von permission_handler exportiert, aber
// nicht weitergereicht - der Test setzt die Attrappe darüber.
// ignore: depend_on_referenced_packages
import 'package:permission_handler_platform_interface/permission_handler_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/user_preferences_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/profile/profile_edit_screen.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/services/profile/location_check_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'hilfen.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    server = FakeSupabaseServer(userId: 'ich');
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
      authOptions: const supabase.FlutterAuthClientOptions(
        detectSessionInUri: false,
      ),
    );
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    server.antwortetMitFehler = false;
    server.rpcAntworten.clear();
    server.zeilen.clear();
    server.schreibvorgaenge.clear();
    server.pfade.clear();
    PermissionHandlerPlatform.instance = ProfileEditScreenBerechtigungen();
  });

  group('Das Modell: leeren heisst loeschen', () {
    test('ein leerer String loescht das Feld', () {
      const profil = UserProfile(
        id: 'ich',
        name: 'Lena',
        bio: 'Hallo',
        state: 'Hamburg',
        favoriteSong: 'Nur mir',
        favoriteBand: 'Die Aerzte',
        introText: 'Ich wandere gern.',
      );
      final geleert = profil.copyWith(
        state: '',
        favoriteSong: '',
        favoriteBand: '',
        introText: '',
      );
      expect(geleert.state, isNull, reason: 'Bundesland muss weg sein.');
      expect(geleert.favoriteSong, isNull, reason: 'Der Song muss weg sein.');
      expect(geleert.favoriteBand, isNull, reason: 'Das Band muss weg sein.');
      expect(
        geleert.introText,
        isEmpty,
        reason: 'Die Vorstellung muss weg sein (Feld ist nicht-nullable).',
      );
    });

    test('null laesst das Feld unveraendert', () {
      const profil = UserProfile(
        id: 'ich',
        name: 'Lena',
        bio: 'Hallo',
        state: 'Hamburg',
        favoriteSong: 'Nur mir',
      );
      final gleich = profil.copyWith(name: 'Leni');
      expect(gleich.state, 'Hamburg', reason: 'null heisst: unveraendert.');
      expect(gleich.favoriteSong, 'Nur mir');
      expect(gleich.name, 'Leni');
    });

    test('ein Wert wird normal gesetzt', () {
      const profil = UserProfile(id: 'ich', name: 'Lena', bio: 'Hallo');
      final neu = profil.copyWith(state: 'Berlin', favoriteSong: 'Neuer Song');
      expect(neu.state, 'Berlin');
      expect(neu.favoriteSong, 'Neuer Song');
    });
  });

  group('Der Editor', () {
    /// Baut den Editor im Stapel (Startseite dahinter) und gibt
    /// Router + Container zurück.
    Future<({GoRouter router, ProviderContainer container})> zeigeEditor(
      WidgetTester tester, {
      required UserProfile profil,
    }) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      const recordChannel = MethodChannel('com.llfbandit.record/messages');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        recordChannel,
        (call) async => null,
      );
      final storage = FakeLocalStorage();
      final secure = FakeSecureProfileStore();
      final sicherePrefs = FakeSecurePrefs();
      final container = ProviderContainer(
        overrides: [
          localStorageProvider.overrideWithValue(storage),
          secureProfileStoreProvider.overrideWithValue(secure),
          securePrefsProvider.overrideWithValue(sicherePrefs),
          sharedPrefsProvider.overrideWithValue(prefs),
          locationCheckServiceProvider.overrideWith(
            (ref) => FakeStandortPruefung(SupabaseService.client),
          ),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(storage, secure);
            unawaited(notifier.setProfile(profil));
            return notifier;
          }),
        ],
      );
      addTearDown(container.dispose);

      final router = GoRouter(
        initialLocation: AppRoutes.home,
        routes: [
          GoRoute(
            path: AppRoutes.home,
            builder: (context, state) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => context.push(AppRoutes.profileEdit),
                  child: const Text('Editor oeffnen'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: AppRoutes.profileEdit,
            builder: (context, state) => const ProfileEditScreen(),
          ),
          GoRoute(
            path: AppRoutes.profile,
            builder: (context, state) =>
                const Scaffold(body: Center(child: Text('Ziel: Profil'))),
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
      await pumpFrames(tester);
      await tester.tap(find.text('Editor oeffnen'));
      await pumpFrames(tester);
      return (router: router, container: container);
    }

    /// Schreibt in ein Feld mit passender Beschriftung.
    Future<void> tippeText(
      WidgetTester tester,
      String beschriftung,
      String text,
    ) async {
      final feld = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == beschriftung,
      );
      await tester.ensureVisible(feld);
      await tester.pump();
      await tester.enterText(feld, text);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    }

    /// Speichert über die "Speichern?"-Nachfrage beim Verlassen.
    Future<void> speichernTippen(WidgetTester tester) async {
      await Navigator.of(tester.element(find.byType(ProfileEditScreen)))
          .maybePop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(L10n.tWithoutContext('common.save')),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pump(const Duration(milliseconds: 150));
    }

    /// Das Profil mit allen löschbaren Feldern gefüllt.
    UserProfile vollProfil() => UserProfile(
      id: 'ich',
      name: 'Lena',
      bio: 'Hallo aus Hamburg',
      state: 'Hamburg',
      birthDate: DateTime(1998, 6, 15),
      favoriteSong: 'Nur mir',
      favoriteBand: 'Die Aerzte',
      introText: 'Ich wandere gern.',
    );

    testWidgets('geleerte Felder bleiben geleert', (tester) async {
      final h = await zeigeEditor(tester, profil: vollProfil());

      await tippeText(
        tester,
        L10n.tWithoutContext('profile.edit.favoriteSong'),
        '',
      );
      await tippeText(
        tester,
        L10n.tWithoutContext('profile.edit.favoriteBand'),
        '',
      );
      await tippeText(tester, L10n.tWithoutContext('intro.textRequired'), '');
      await speichernTippen(tester);

      final profil = h.container.read(profileProvider);
      expect(
        profil.favoriteSong,
        isNull,
        reason:
            'BEFUND 20.12.2026: der Altwert ueberlebte jedes Loeschen - '
            'ein leeres Feld muss LEER bleiben.',
      );
      expect(profil.favoriteBand, isNull);
      expect(
        profil.introText,
        isEmpty,
        reason: 'Die Vorstellung ist geloescht (nicht-nullable = leer).',
      );
      await aufraeumen(tester);
    });

    testWidgets('der Server bekommt die Loeschung mit', (tester) async {
      await zeigeEditor(tester, profil: vollProfil());

      await tippeText(
        tester,
        L10n.tWithoutContext('profile.edit.favoriteSong'),
        '',
      );
      await tippeText(
        tester,
        L10n.tWithoutContext('profile.edit.favoriteBand'),
        '',
      );
      await tippeText(tester, L10n.tWithoutContext('intro.textRequired'), '');
      await speichernTippen(tester);

      final schreibvorgaenge = server.schreibvorgaenge
          .where((s) => s['tabelle'] == 'profiles')
          .toList();
      final mitAllem = schreibvorgaenge.where(
        (s) => s.containsKey('intro_text'),
      );
      expect(
        mitAllem,
        isNotEmpty,
        reason: 'Die Loeschung muss gemeldet werden.',
      );
      final schreiben = mitAllem.last;
      expect(schreiben['favorite_song'], '');
      expect(schreiben['favorite_band'], '');
      expect(
        schreiben['intro_text'],
        '',
        reason: 'Auch die geleerte Vorstellung geht als leerer Wert raus.',
      );
      await aufraeumen(tester);
    });

    testWidgets('nach dem Loeschen ist der Editor sauber', (tester) async {
      final h = await zeigeEditor(tester, profil: vollProfil());

      await tippeText(
        tester,
        L10n.tWithoutContext('profile.edit.favoriteSong'),
        '',
      );
      await tippeText(
        tester,
        L10n.tWithoutContext('profile.edit.favoriteBand'),
        '',
      );
      await speichernTippen(tester);

      // NEU ÖFFNEN: die Felder müssen leer sein (kein Stale-Wert) und
      // der Editor darf NICHT als "dreckig" gelten - sonst fragt der
      // Zurück-Knopf ohne echte Änderung nach dem Speichern.
      h.router.push(AppRoutes.profileEdit);
      await pumpFrames(tester);

      final songFeld = tester.widget<TextField>(
        find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              w.decoration?.labelText ==
                  L10n.tWithoutContext('profile.edit.favoriteSong'),
        ),
      );
      expect(
        songFeld.controller?.text ?? '',
        isEmpty,
        reason:
            'Der Song ist geloescht - das Feld darf nicht den Altwert zeigen.',
      );
      expect(
        find.text('Nur mir'),
        findsNothing,
        reason: 'Der alte Song darf nach dem Loeschen nicht mehr auftauchen.',
      );

      await Navigator.of(tester.element(find.byType(ProfileEditScreen)))
          .maybePop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(L10n.tWithoutContext('profile.edit.unsavedTitle')),
        findsNothing,
        reason:
            'Ohne echte Aenderung gibt es keine "Ungespeichert"-Nachfrage '
            '(BEFUND 20.12.2026: der dreckige Zustand klebte dauerhaft).',
      );
      await aufraeumen(tester);
    });
  });
}
