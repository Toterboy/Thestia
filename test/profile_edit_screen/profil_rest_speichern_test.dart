// Die offenen Wege beim Speichern im Profil-Editor.
//
// ANLASS: Die Coverage-Messung zeigte für
// lib/screens/profile/parts/profileditspeichern.dart und Teile von
// profileditaufbau.dart offene Zeilen - die Zurück-Wege mit der
// "Speichern?"-Nachfrage und die Werte, die beim Speichern an den
// Server gehen.
//
// DER WEG: Der Editor hängt an einem Router mit Stapel (Startseite
// dahinter) - nur so sind die Zurück-Wege überhaupt erreichbar, die
// zwischen "poppen" und "zum Start" unterscheiden. Der Server ist der
// Fake-Server: er zeichnet auf, WAS geschrieben wurde - damit lässt
// sich prüfen, dass die Änderungen WIRKLICH ankommen.
//
// WAS HIER GEPRÜFT WIRD:
//   * "Abbrechen" in der Nachfrage behält die Änderungen und bleibt,
//   * "Speichern" aus der Nachfrage speichert und verlässt den Editor,
//   * "Verwerfen" verlässt, ohne zu speichern,
//   * ohne Änderungen führt der Zurück-Knopf direkt zurück,
//   * beim Speichern landen Bundesland, Vorstellung (Text UND
//     Audio-Löschung), Lieblingssong und -band beim Server,
//   * ein fehlgeschlagener Präferenz-Sync wird dem Nutzer gemeldet
//     (auch wenn der Dienst dabei wirft).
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

/// Die Präferenzen als Attrappe - sie kann antworten oder werfen.
///
/// DER GRUND: Der Präferenz-Sync verschluckt seine Fehler intern.
/// Nur eine Attrappe, die GEZIELT scheitert, macht die Meldung an den
/// Nutzer prüfbar - und die Meldung ist der einzige Weg, auf den ein
/// fehlgeschlagener Sync aufmerksam macht.
///
/// WICHTIG: Der Entprell-Timer ruft dieselbe Methode unbeaufsichtigt
/// auf. Ein WERFEN dort wäre ein unbehandelter Fehler - deshalb wirft
/// die Attrappe nur beim ERSTEN Aufruf (dem des Speicherns).
class _KippPraeferenzen extends UserPreferencesNotifier {
  _KippPraeferenzen(super.storage, super.prefs);

  /// Soll der Sync fehlschlagen (false = gemeldet)?
  bool schlaegtFeil = false;

  /// Soll der Sync beim nächsten Aufruf werfen?
  bool wirft = false;

  @override
  Future<bool> savePreferencesToServer({
    int? ageRangeMin,
    int? ageRangeMax,
    String? stateStr,
  }) async {
    if (wirft) {
      wirft = false;
      throw StateError('Puff im System');
    }
    return !schlaegtFeil;
  }
}

void main() {
  /// Der Router des laufenden Tests (für die System-Navigation).
  late GoRouter router;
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

  /// Baut den Editor im Stapel (Startseite dahinter).
  ///
  /// `praeferenzen` (der Parameter) ersetzt den Präferenz-Notifier
  /// für die Fehler-Wege des Präferenz-Syncs.
  Future<ProviderContainer> zeigeEditor(
    WidgetTester tester, {
    required UserProfile profil,
    UserPreferencesNotifier? praeferenzen,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    // Der IntroEditor erzeugt einen Recorder - der Kanal wird gemockt.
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
        if (praeferenzen != null)
          userPreferencesProvider.overrideWith((ref) => praeferenzen),
        profileProvider.overrideWith((ref) {
          final notifier = ProfileNotifier(storage, secure);
          unawaited(notifier.setProfile(profil));
          return notifier;
        }),
      ],
    );
    addTearDown(container.dispose);

    router = GoRouter(
      initialLocation: AppRoutes.home,
      routes: [
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => context.push(AppRoutes.profileEdit),
                child: const Text('Editor öffnen'),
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
    await tester.tap(find.text('Editor öffnen'));
    await pumpFrames(tester);
    return container;
  }

  /// Tippt den Zurück-Knopf der Kopfzeile.
  Future<void> zurueckTippen(WidgetTester tester) async {
    final knopf = find.byIcon(Icons.arrow_back);
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Findet Text im "Speichern?"-Dialog.
  ///
  /// DER GRUND: "Speichern" steht im Dialog UND am Formular - ohne
  /// die Eingrenzung findet der Griff beide Knöpfe.
  Finder imDialog(String text) =>
      find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

  /// Tippt den Speichern-Knopf (über die "Speichern?"-Nachfrage).
  ///
  /// DER WEG: Der Knopf am Formularende ist in Tests schwer zu
  /// treffen (die Sichtweite hängt von der Tastatur ab). Der
  /// gesicherte Weg ist die Nachfrage beim Verlassen - sie hat
  /// denselben Speichern-Knopf und denselben Effekt.
  Future<void> speichernTippen(WidgetTester tester) async {
    await Navigator.of(tester.element(find.byType(ProfileEditScreen)))
        .maybePop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(imDialog(L10n.tWithoutContext('common.save')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    });
    await tester.pump(const Duration(milliseconds: 150));
  }

  /// Tippt einen Knopf mit Symbol/Tooltip (sichtbar gemacht).
  Future<void> symbolTippen(WidgetTester tester, String tooltip) async {
    final knopf = find.byTooltip(tooltip);
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Schreibt in ein Feld mit passender Beschriftung.
  ///
  /// Auch die TextFormFields des Formulars werden über ihr
  /// Eingabefeld gefunden - das trägt dieselbe Beschriftung.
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

  /// Die Server-Schreibvorgänge auf die Tabelle 'profiles'.
  Iterable<Map<String, dynamic>> profileSchreibvorgaenge() =>
      server.schreibvorgaenge.where((s) => s['tabelle'] == 'profiles');

  /// Das Profil im Test: erwachsen, mit Bundesland und Vorstellung.
  UserProfile editorProfil({
    String name = 'Lena',
    String bio = 'Hallo aus Hamburg',
    String? state = 'Hamburg',
    String? introAudioPath,
  }) => UserProfile(
    id: 'ich',
    name: name,
    bio: bio,
    state: state,
    birthDate: DateTime(1998, 6, 15),
    introAudioPath: introAudioPath,
  );

  group('Die Nachfrage beim Zurück', () {
    testWidgets('Abbrechen behält die Änderungen', (tester) async {
      await zeigeEditor(tester, profil: editorProfil());

      await tippeText(
        tester,
        L10n.tWithoutContext('profile.edit.name'),
        'Neuer Name',
      );
      await zurueckTippen(tester);
      expect(
        find.text(L10n.tWithoutContext('profile.edit.unsavedTitle')),
        findsOneWidget,
        reason: 'Beim Zurück mit Änderungen fragt die App nach.',
      );

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Editor öffnen'),
        findsNothing,
        reason: 'Nach "Abbrechen" bleibt der Nutzer im Editor.',
      );
      expect(
        find.text('Neuer Name'),
        findsOneWidget,
        reason:
            'Die Änderung ist noch da - abgebrochen wurde nur '
            'das Verlassen.',
      );
      await aufraeumen(tester);
    });

    testWidgets('Verwerfen verlässt ohne zu speichern', (tester) async {
      await zeigeEditor(tester, profil: editorProfil());

      await tippeText(
        tester,
        L10n.tWithoutContext('profile.edit.name'),
        'Neuer Name',
      );
      await zurueckTippen(tester);
      await tester.tap(
        find.widgetWithText(
          TextButton,
          L10n.tWithoutContext('profile.edit.unsavedDiscard'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Ziel: Profil'),
        findsOneWidget,
        reason:
            'Verwerfen verlässt den Editor - der Zurück-Knopf '
            'führt zurück an den Ort, von dem man kam.',
      );
      expect(
        profileSchreibvorgaenge().where((s) => s['name'] == 'Neuer Name'),
        isEmpty,
        reason: 'Verworfen heißt: nichts geht an den Server.',
      );
      await aufraeumen(tester);
    });

    testWidgets('ohne Änderungen geht es direkt zurück', (tester) async {
      await zeigeEditor(tester, profil: editorProfil());

      await zurueckTippen(tester);

      expect(
        find.text('Editor öffnen'),
        findsOneWidget,
        reason: 'Wer nichts geändert hat, wird nicht gefragt.',
      );
      expect(
        find.text(L10n.tWithoutContext('profile.edit.unsavedTitle')),
        findsNothing,
      );
      await aufraeumen(tester);
    });

    testWidgets('Speichern aus der Nachfrage speichert und verlässt', (
      tester,
    ) async {
      await zeigeEditor(tester, profil: editorProfil());

      await tippeText(
        tester,
        L10n.tWithoutContext('profile.edit.name'),
        'Neuer Name',
      );
      // DIE SYSTEM-NAVIGATION (zurück per Geste): sie wird vom
      // Schutz abgefangen und fragt nach.
      await Navigator.of(tester.element(find.byType(ProfileEditScreen)))
          .maybePop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(L10n.tWithoutContext('profile.edit.unsavedTitle')),
        findsOneWidget,
        reason: 'Beim Zurück mit Änderungen fragt die App nach.',
      );
      await tester.tap(imDialog(L10n.tWithoutContext('common.save')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }

      expect(
        find.text('Editor öffnen'),
        findsOneWidget,
        reason: 'Nach dem Speichern verlässt der Editor sich selbst.',
      );
      expect(
        profileSchreibvorgaenge().where((s) => s['name'] == 'Neuer Name'),
        isNotEmpty,
        reason: 'Der neue Name muss beim Server landen.',
      );
      await aufraeumen(tester);
    });

    testWidgets('Verwerfen bei der System-Navigation verlässt', (tester) async {
      await zeigeEditor(tester, profil: editorProfil());

      await tippeText(
        tester,
        L10n.tWithoutContext('profile.edit.name'),
        'Neuer Name',
      );
      await Navigator.of(tester.element(find.byType(ProfileEditScreen)))
          .maybePop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.widgetWithText(
          TextButton,
          L10n.tWithoutContext('profile.edit.unsavedDiscard'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Editor öffnen'),
        findsOneWidget,
        reason:
            'Wer verwirft, kommt am Ziel an - der Bildschirm '
            'darf einen nicht festhalten.',
      );
      await aufraeumen(tester);
    });
  });

  group('Die Werte beim Speichern', () {
    testWidgets('Bundesland, Vorstellung und Musik gehen an den Server', (
      tester,
    ) async {
      await zeigeEditor(
        tester,
        profil: editorProfil(introAudioPath: 'ich/intro.m4a'),
      );

      // Die Vorstellung: der Text kommt dazu, die alte Aufnahme geht
      // weg - beides muss beim Speichern mit.
      await tippeText(
        tester,
        L10n.tWithoutContext('intro.textRequired'),
        'Ich wandere gern.',
      );
      await symbolTippen(tester, L10n.tWithoutContext('intro.deleteTooltip'));
      await tester.tap(
        find.widgetWithText(FilledButton, L10n.tWithoutContext('intro.delete')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tippeText(
        tester,
        L10n.tWithoutContext('profile.edit.favoriteSong'),
        'Nur mir',
      );
      await tippeText(
        tester,
        L10n.tWithoutContext('profile.edit.favoriteBand'),
        'Die Ärzte',
      );
      await speichernTippen(tester);

      final schreibvorgaenge = profileSchreibvorgaenge().toList();
      final mitAllem = schreibvorgaenge.where(
        (s) => s.containsKey('intro_text'),
      );
      expect(
        mitAllem,
        isNotEmpty,
        reason:
            'Die Vorstellung geht beim Speichern mit - sonst ist '
            'sie nach dem nächsten Start weg.',
      );
      final schreiben = mitAllem.last;
      expect(schreiben['intro_text'], 'Ich wandere gern.');
      expect(
        schreiben.containsKey('intro_audio_path'),
        isTrue,
        reason:
            'Auch die GELÖSCHTE Aufnahme muss gemeldet werden - '
            'sonst bleibt sie am Server hängen.',
      );
      expect(schreiben['state'], 'Hamburg');
      expect(schreiben['favorite_song'], 'Nur mir');
      expect(schreiben['favorite_band'], 'Die Ärzte');
      // KURZ-SETUP (11.12.2026): Gewohnheiten, Dealbreaker,
      // Geburtstags-Stil und Land werden nicht mehr in der Einrichtung
      // abgefragt - beim Speichern MÜSSEN sie deshalb hier mitgehen,
      // sonst sind sie nirgends mehr erreichbar.
      expect(
        schreiben.containsKey('smoking'),
        isTrue,
        reason: 'Die Gewohnheiten müssen beim Speichern mit.',
      );
      expect(schreiben.containsKey('alcohol'), isTrue);
      expect(schreiben.containsKey('drugs'), isTrue);
      expect(
        schreiben.containsKey('habits_dealbreaker'),
        isTrue,
        reason: 'Der Dealbreaker-Schalter muss mitgeschrieben werden.',
      );
      expect(
        schreiben.containsKey('birthday_style'),
        isTrue,
        reason: 'Der Geburtstags-Stil muss mitgeschrieben werden.',
      );
      expect(
        schreiben['country'],
        isNotNull,
        reason: 'Das Land muss mitgeschrieben werden.',
      );
      // Die Meldung kann in der Warteschlange stehen (vorher ging
      // schon eine Meldung über das Löschen raus) - gewartet wird.
      await warteAuf(
        tester,
        find.text(L10n.tWithoutContext('profile.edit.saved')),
      );
      expect(
        find.text(L10n.tWithoutContext('profile.edit.saved')),
        findsOneWidget,
        reason: 'Der Nutzer sieht: gespeichert.',
      );
      await aufraeumen(tester);
    });
  });

  group('Der Präferenz-Sync', () {
    testWidgets('ein Fehlschlag wird dem Nutzer gemeldet', (tester) async {
      final praeferenzen = _KippPraeferenzen(FakeSecurePrefs(), null)
        ..schlaegtFeil = true;
      await zeigeEditor(
        tester,
        profil: editorProfil(),
        praeferenzen: praeferenzen,
      );

      // Eine Änderung - sonst gibt es beim Speichern nichts zu tun.
      await tippeText(
        tester,
        L10n.tWithoutContext('profile.edit.name'),
        'Lena Neu',
      );
      await speichernTippen(tester);

      expect(
        find.textContaining(L10n.tWithoutContext('profile.edit.savedNoSync')),
        findsOneWidget,
        reason:
            'Ein fehlgeschlagener Präferenz-Sync darf nicht '
            'still daneben stehen - der Nutzer muss es wissen.',
      );
      expect(
        find.textContaining('Präferenz-Sync'),
        findsOneWidget,
        reason: 'Die Meldung nennt den Grund.',
      );
      await aufraeumen(tester);
    });

    testWidgets('ein Fehler im Sync wird ebenfalls gemeldet', (tester) async {
      final praeferenzen = _KippPraeferenzen(FakeSecurePrefs(), null)
        ..wirft = true;
      await zeigeEditor(
        tester,
        profil: editorProfil(),
        praeferenzen: praeferenzen,
      );

      // Eine Änderung - sonst gibt es beim Speichern nichts zu tun.
      await tippeText(
        tester,
        L10n.tWithoutContext('profile.edit.name'),
        'Lena Neu',
      );
      await speichernTippen(tester);

      expect(
        find.textContaining('Präferenz-Sync fehlgeschlagen'),
        findsOneWidget,
        reason:
            'Auch ein unerwarteter Fehler beim Sync wird gemeldet - aber '
            'mit dem festen Ersatztext, nicht mit dem Rohfehler '
            '(Security-Audit L-22).',
      );
      expect(
        find.textContaining('Puff im System'),
        findsNothing,
        reason: 'Der Rohfehler gehört ins Log, nicht auf den Bildschirm.',
      );
      await aufraeumen(tester);
    });
  });
}
