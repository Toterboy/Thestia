// Die offenen Wege des eigenen Profil-Bildschirms.
//
// ANLASS: Die Coverage-Messung zeigte für
// lib/screens/profile/profile_screen.dart immer noch offene Zeilen -
// obwohl es schon Tests gibt. Es fehlten genau die Wege, die der
// Nutzer ZUM ERSTEN MAL geht: die Knöpfe der Kopfzeile, das
// Profil-Menü, die beiden Vorschauen und das Abzeichen für neue
// Konten.
//
// DER WEG: Der Screen wird mit einem eigenen Profil aufgebaut (das
// Profil bestimmt, welche Zweige sichtbar sind). Der Supabase-Client
// zeigt auf den Fake-Server, der Bild-Dienst ist eine Attrappe, die
// mitzeichnet, WELCHE Bilder geladen werden - so ist der Weg "echtes
// Profilbild in der Vorschau" beweisbar und nicht nur "kein Absturz".
//
// WAS HIER GEPRÜFT WIRD:
//   * die Knöpfe der Kopfzeile navigieren (QR-Code, Einstellungen,
//     Fehlerbericht),
//   * "Profil bearbeiten" öffnet den Editor,
//   * die Vorstellungsvorschau zeigt den Text der Vorstellung,
//   * die Profilvorschau lädt WIRKLICH das Profilbild (nicht nur den
//     Platzhalter) und zeigt Geschlecht, Typ und die leere Bio,
//   * ein unbekanntes Geschlecht macht die Vorschau nicht kaputt,
//   * bei einem jungen Konto steht das Konto-Abzeichen da,
//   * das eigene Profilbild wird entschlüsselt geladen.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/profile/profile_screen.dart';
import 'package:thestia/services/server/supabase_storage_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/widgets/profile/new_account_badge.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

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

/// Der Bild-Dienst, der mitzeichnet, welche Bilder geladen werden.
///
/// DER GRUND: Die Vorschau soll das ECHTE Profilbild zeigen (v0.8.1
/// stand dort nur der Platzhalter). Ohne Mitzeichnung könnte ein Test
/// nur sagen "kein Absturz" - nicht "das richtige Bild wurde geholt".
class _AufzeichnenderSpeicher extends SupabaseStorageService {
  _AufzeichnenderSpeicher() : super(supabase.Supabase.instance.client);

  /// Die angefragten Bild-Referenzen in der Reihenfolge.
  final List<String> geladenePfade = <String>[];

  @override
  Future<Uint8List?> loadAvatarBytes(String ref) async {
    geladenePfade.add(ref);
    return null;
  }
}

/// Das eigene Profil im Test (alle Angaben wählbar).
UserProfile _profil({
  String name = 'Lena',
  String bio = 'Hallo aus Hamburg',
  String? gender = 'female',
  String? personalityType,
  List<String> photos = const <String>[],
  String introText = '',
  DateTime? createdAt,
}) {
  return UserProfile(
    id: 'ich',
    name: name,
    bio: bio,
    birthDate: DateTime.now().subtract(const Duration(days: 30 * 365)),
    gender: gender,
    personalityType: personalityType,
    photos: photos,
    introText: introText,
    createdAt: createdAt,
  );
}

/// Ein Platzhalter-Bildschirm für ein Navigationsziel.
Widget _ziel(String text) => Scaffold(body: Center(child: Text(text)));

void main() {
  late FakeSupabaseServer server;
  late _AufzeichnenderSpeicher bilder;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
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
  });

  setUp(() {
    mockKeystore();
    server.antwortetMitFehler = false;
    server.zeilen.clear();
    server.pfade.clear();
    bilder = _AufzeichnenderSpeicher();
  });

  /// Baut den Profil-Bildschirm und liefert den Router zurück.
  Future<GoRouter> zeigeScreen(
    WidgetTester tester, {
    required UserProfile profil,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: AppRoutes.profile,
      routes: [
        GoRoute(
          path: AppRoutes.profile,
          builder: (context, state) => const ProfileScreen(),
        ),
        GoRoute(
          path: AppRoutes.qrProfile,
          builder: (context, state) => _ziel('Ziel: QR-Code'),
        ),
        GoRoute(
          path: AppRoutes.settings,
          builder: (context, state) => _ziel('Ziel: Einstellungen'),
        ),
        GoRoute(
          path: AppRoutes.bugReport,
          builder: (context, state) => _ziel('Ziel: Fehlerbericht'),
        ),
        GoRoute(
          path: AppRoutes.profileEdit,
          builder: (context, state) => _ziel('Ziel: Profil bearbeiten'),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(_Speicher()),
          secureProfileStoreProvider.overrideWithValue(_Keystore()),
          supabaseStorageServiceProvider.overrideWithValue(bilder),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(_Speicher(), _Keystore());
            notifier.setProfile(profil);
            return notifier;
          }),
        ],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    return router;
  }

  /// Öffnet das Profil-Menü (der Knopf unten auf dem Bildschirm).
  Future<void> oeffneProfilMenu(WidgetTester tester) async {
    final knopf = find.text(L10n.tWithoutContext('profile.profileBtn'));
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('Die Knöpfe des Profil-Bildschirms', () {
    testWidgets('der QR-Knopf öffnet den QR-Code', (tester) async {
      await zeigeScreen(tester, profil: _profil());

      await tester.tap(find.byIcon(Icons.qr_code_2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Ziel: QR-Code'),
        findsOneWidget,
        reason:
            'Der QR-Knopf muss den QR-Code des eigenen Profils '
            'öffnen - darüber teilt man sein Profil.',
      );
    });

    testWidgets('der Einstellungen-Knopf öffnet die Einstellungen', (
      tester,
    ) async {
      await zeigeScreen(tester, profil: _profil());

      await tester.tap(find.byIcon(Icons.settings));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Ziel: Einstellungen'),
        findsOneWidget,
        reason:
            'Ohne Weg zu den Einstellungen findet niemand die '
            'Profileinstellungen wieder.',
      );
    });

    testWidgets('der Fehlerbericht-Knopf öffnet den Bericht', (tester) async {
      await zeigeScreen(tester, profil: _profil());

      final knopf = find.text(L10n.tWithoutContext('profile.bugReportBtn'));
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Ziel: Fehlerbericht'),
        findsOneWidget,
        reason:
            'Der Fehlerbericht ist der einzige Weg, einen Fehler '
            'dem Team zu melden - er muss gehen.',
      );
    });

    testWidgets('das Menü öffnet "Profil bearbeiten"', (tester) async {
      await zeigeScreen(tester, profil: _profil());

      await oeffneProfilMenu(tester);
      expect(
        find.text(L10n.tWithoutContext('profile.menu.edit')),
        findsOneWidget,
        reason: 'Das Menü muss die drei Wege anbieten.',
      );

      await tester.tap(find.text(L10n.tWithoutContext('profile.menu.edit')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Ziel: Profil bearbeiten'),
        findsOneWidget,
        reason:
            'Nach "Profil bearbeiten" muss der Editor aufgehen - '
            'sonst kommt der Nutzer nicht an seine Angaben.',
      );
    });
  });

  group('Die Vorschauen', () {
    testWidgets('die Vorstellungsvorschau zeigt den Text', (tester) async {
      await zeigeScreen(
        tester,
        profil: _profil(introText: 'Ich wandere gern am Sonntag.'),
      );

      await oeffneProfilMenu(tester);
      await tester.tap(
        find.text(L10n.tWithoutContext('profile.menu.introPreview')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('Ich wandere gern am Sonntag.'),
        findsOneWidget,
        reason:
            'Wer eine Vorstellung geschrieben hat, muss sie in der '
            'Vorschau wiederfinden - sie ist das, was andere sehen.',
      );
    });

    testWidgets('die Profilvorschau lädt das echte Profilbild', (tester) async {
      await zeigeScreen(
        tester,
        profil: _profil(photos: <String>['ich/avatar.jpg|schluessel|iv']),
      );

      await oeffneProfilMenu(tester);
      await tester.tap(find.text(L10n.tWithoutContext('profile.menu.preview')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('profile.preview.title')),
        findsOneWidget,
        reason: 'Die Vorschau muss aufgehen.',
      );
      expect(
        bilder.geladenePfade,
        contains('ich/avatar.jpg|schluessel|iv'),
        reason:
            'Die Vorschau soll das ECHTE Profilbild zeigen - vor '
            'dem v0.8.1-Fix stand dort immer nur der Platzhalter.',
      );
    });

    testWidgets('die Vorschau zeigt Geschlecht, Typ und die leere Bio', (
      tester,
    ) async {
      await zeigeScreen(
        tester,
        profil: _profil(
          gender: 'female',
          personalityType: 'Romantiker',
          bio: '',
        ),
      );

      await oeffneProfilMenu(tester);
      await tester.tap(find.text(L10n.tWithoutContext('profile.menu.preview')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Das Blatt der Vorschau (darin steht alles, was andere sehen).
      final blatt = find.byType(DraggableScrollableSheet);

      expect(
        find.descendant(
          of: blatt,
          matching: find.textContaining(L10n.tWithoutContext('gender.female')),
        ),
        findsOneWidget,
        reason:
            'Das Geschlecht gehört in die Vorschau - es steht '
            'genau so auch im fremden Profil.',
      );
      expect(
        find.descendant(of: blatt, matching: find.textContaining('Romantiker')),
        findsOneWidget,
        reason: 'Der Persönlichkeitstyp wird als Chip gezeigt.',
      );
      expect(
        find.descendant(
          of: blatt,
          matching: find.text(L10n.tWithoutContext('profile.preview.noBio')),
        ),
        findsOneWidget,
        reason:
            'Ohne Bio steht dort ein klarer Hinweis - nicht eine '
            'leere Fläche.',
      );
    });

    testWidgets('ein unbekanntes Geschlecht wird verständlich ersetzt', (
      tester,
    ) async {
      await zeigeScreen(tester, profil: _profil(gender: 'unbekanntXYZ'));

      await oeffneProfilMenu(tester);
      await tester.tap(find.text(L10n.tWithoutContext('profile.menu.preview')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Ein unbekannter Schlüssel fällt auf "Eigenes / Anderes" zurück
      // (Gender.fromValue kennt einen Ersatz) - die Zeile darf dabei
      // nicht leer werden oder abstürzen.
      expect(
        find.descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.textContaining(L10n.tWithoutContext('gender.other')),
        ),
        findsOneWidget,
        reason:
            'Ein unbekannter Geschlechtswert muss in der Vorschau '
            'einen lesbaren Ersatz bekommen - nicht eine kaputte Zeile.',
      );
    });
  });

  group('Die Abzeichen und das eigene Bild', () {
    testWidgets('bei einem jungen Konto steht das Konto-Abzeichen', (
      tester,
    ) async {
      await zeigeScreen(
        tester,
        profil: _profil(createdAt: DateTime.now().toUtc()),
      );

      expect(
        find.byType(NewAccountBadge),
        findsAtLeastNWidgets(1),
        reason:
            'Der Hinweis "neues Konto" schützt vor frisch '
            'angelegten Missbrauchs-Konten - auf dem eigenen Profil '
            'sieht man, wie man bei anderen wirkt. Die zweite Kopie '
            'gehört zur Mittig-Platzierung des Namens.',
      );
    });

    testWidgets('das eigene Profilbild wird geladen', (tester) async {
      await zeigeScreen(
        tester,
        profil: _profil(photos: <String>['ich/avatar.jpg|k|i']),
      );

      expect(
        bilder.geladenePfade,
        contains('ich/avatar.jpg|k|i'),
        reason:
            'Der eigene Avatar wird entschlüsselt geladen - ohne '
            'diesen Weg blieb das eigene Profilbild leer.',
      );
    });
  });
}
