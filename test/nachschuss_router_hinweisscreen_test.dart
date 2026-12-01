// Der "Neu in dieser Version"-Bildschirm: Anzeige, Auswahl, Abschluss.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/core/whats_new_screen.dart 13 offene Zeilen - der ganze
// Abschluss (Speichern des Geburtstags-Stils, Server-Sync, Weg zur
// Startseite) war ungetestet; nur das Gate war geprüft.
//
// DER GRUND: Der Bildschirm markiert den neuen Build VOR der Anzeige.
// Schlägt danach das Speichern fehl, sieht der Nutzer die Änderungen
// und bekommt beim nächsten Start doch wieder den Hinweis - und sein
// gewählter Geburtstags-Stil ist weg.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Bildschirm zeigt die Punkte der neuen Version,
//   * die neue Angabe (Geburtstags-Stil) lässt sich wählen,
//   * der Knopf speichert den Stil lokal UND beim Server,
//   * danach geht es zur Startseite.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/routing/app_routes.dart';
import 'package:thestia/screens/core/whats_new_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/widgets/common/birthday_style.dart';

import 'support/fake_supabase_server.dart';
import 'support/plugin_mocks.dart';

/// Der Speicher im RAM (der Bildschirm merkt sich den gezeigten Build).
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

void main() {
  late FakeSupabaseServer server;
  late _Speicher speicher;
  late ProviderContainer container;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockZeitzone();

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
    // DIE VERSION IM TEST: Build 56 hat Inhalt - der Bildschirm zeigt
    // die Punkte und die neue Angabe.
    mockPackageInfo(build: '56');
    speicher = _Speicher();
    server.schreibvorgaenge.clear();
    server.zeilen.clear();
  });

  tearDown(() {
    container.dispose();
  });

  /// Zeigt den Bildschirm mit echtem Router.
  Future<void> zeige(WidgetTester tester) async {
    // HOCH GENUG: Der Hinweis ist länger als ein Bildschirm - Knopf
    // und Auswahl müssen ohne Scrollen erreichbar sein.
    await tester.binding.setSurfaceSize(const Size(390, 1700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: AppRoutes.whatsNew,
      routes: [
        GoRoute(
          path: AppRoutes.whatsNew,
          builder: (context, state) => const WhatsNewScreen(),
        ),
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Startseite'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(speicher),
        profileProvider.overrideWith((ref) {
          final notifier = ProfileNotifier(speicher, _Keystore());
          notifier.setProfile(
            const UserProfile(id: 'ich', name: 'Lena', bio: ''),
          );
          return notifier;
        }),
      ],
    );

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
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('Der Hinweis auf die neue Version', () {
    testWidgets('zeigt die Punkte der neuen Version an', (tester) async {
      await zeige(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('whatsnew.title')),
        findsOneWidget,
        reason: 'Der Titel gehört zu der Ankündigung.',
      );
      expect(
        find.text(L10n.tWithoutContext('whatsnew.v1020.safetyOffer')),
        findsOneWidget,
        reason:
            'Build 56 hat Inhalt - ohne den Punkt sieht der Nutzer eine '
            'leere Seite.',
      );
      expect(find.text(L10n.tWithoutContext('whatsnew.cta')), findsOneWidget);
      // Die neue Angabe steht darunter.
      expect(find.byType(BirthdayStylePicker), findsOneWidget);
    });

    testWidgets('der neue Geburtstags-Stil lässt sich wählen', (tester) async {
      await zeige(tester);
      expect(find.byType(BirthdayStylePicker), findsOneWidget);

      final auswahl = find.text(L10n.tWithoutContext('birthday.style.rose'));
      expect(auswahl, findsOneWidget);
      await tester.ensureVisible(auswahl);
      await tester.pump();
      await tester.tap(auswahl);
      await tester.pump();

      expect(tester.takeException(), isNull);
      // DER SICHTBARE BEWEIS: Die getippte Kachel bekommt den Rahmen -
      // der Stil ist also wirklich übernommen worden.
      final gewaehlt = tester
          .widgetList<BirthdayStylePreview>(find.byType(BirthdayStylePreview))
          .where((vorschau) => vorschau.selected)
          .toList();
      expect(gewaehlt, hasLength(1));
      expect(
        gewaehlt.single.style,
        'rose',
        reason: 'Die getippte Kachel muss als gewählt dastehen.',
      );
    });

    testWidgets('der Knopf speichert lokal und beim Server', (tester) async {
      await zeige(tester);

      final auswahl = find.text(L10n.tWithoutContext('birthday.style.rose'));
      await tester.ensureVisible(auswahl);
      await tester.pump();
      await tester.tap(auswahl);
      await tester.pump();

      final knopf = find.widgetWithText(
        FilledButton,
        L10n.tWithoutContext('whatsnew.cta'),
      );
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(tester.takeException(), isNull);
      final profil = container.read(profileProvider);
      expect(
        profil.birthdayStyle,
        'rose',
        reason:
            'Der gewählte Stil muss im Profil stehen - sonst wählt der '
            'Nutzer ihn jedes Mal neu aus.',
      );
      final beimServer = server.schreibvorgaenge.where(
        (s) => s['tabelle'] == 'profiles' && s.containsKey('birthday_style'),
      );
      expect(
        beimServer,
        isNotEmpty,
        reason:
            'Der Stil gehört auf den Server - ein zweites Gerät müsste '
            'ihn sonst nicht kennen.',
      );
      expect(
        find.text('Startseite'),
        findsOneWidget,
        reason:
            'Nach dem Hinweis geht es weiter - der Bildschirm darf die '
            'App nicht festhalten.',
      );
    });
  });
}
