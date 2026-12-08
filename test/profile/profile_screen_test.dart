// Das eigene Profil (bisher kaum getestet).
//
// ANLASS (14.11.2026): Die Coverage-Messung zeigte für
// lib/screens/profile/profile_screen.dart 309 offene Zeilen.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Bildschirm baut sich mit dem eigenen Profil (kein Absturz,
//     kein Render-Overflow),
//   * der Name steht da, das Verifiziert-Abzeichen auch,
//   * die beiden Knöpfe in der Kopfzeile (QR-Code, Einstellungen).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/screens/profile/profile_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/widgets/common/birthday_style.dart';
import 'package:thestia/widgets/profile/ai_badge.dart';

import '../support/plugin_mocks.dart';

/// Der Speicher im RAM (die App liest die Einstellungen daraus).
class _FakeLocalStorage implements LocalStorage {
  final Map<String, String> _daten = {};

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

/// Der Keystore ohne Plugin (das Profil wird nicht gesichert).
class _FakeSecureProfileStore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

/// Das eigene Profil im Test.
UserProfile _profil() => UserProfile(
  id: 'ich',
  name: 'Lena',
  bio: 'Hallo aus Hamburg',
  birthDate: DateTime.now().subtract(const Duration(days: 24 * 365)),
  isVerified: true,
  interests: const <String>['wandern', 'klettern'],
);

void main() {
  setUpAll(() async {
    // DER SPEICHER DES GERÄTS: der Auth-Client holt sich daraus die
    // Sitzung - ohne den Mock schlägt der Aufbau fehl.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    // Der Supabase-Client wird genau einmal für die ganze Datei
    // aufgesetzt: die Stimmungskarte des Profils liest ihn. Ohne die
    // drei Optionen (kein Timer, kein Speicher, kein Deeplink-Observer)
    // scheitert der Aufbau auf dem CI-Runner.
    await mockPfadProvider();
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // DER KEYSTORE: die Einstellungen kommen aus dem verschlüsselten
    // Speicher - ohne den Mock ruft der Test auf dem CI-Runner das
    // echte Plugin (das findet dort keine libsecret-Sitzung).
    mockKeystore();
  });

  Future<ProviderContainer> zeigeScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final storage = _FakeLocalStorage();
    final secure = _FakeSecureProfileStore();
    final container = ProviderContainer(
      overrides: [
        localStorageProvider.overrideWithValue(storage),
        secureProfileStoreProvider.overrideWithValue(secure),
        profileProvider.overrideWith((ref) {
          final notifier = ProfileNotifier(storage, secure);
          notifier.setProfile(_profil());
          return notifier;
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(storage),
          secureProfileStoreProvider.overrideWithValue(secure),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(storage, secure);
            notifier.setProfile(_profil());
            return notifier;
          }),
        ],
        child: const MaterialApp(home: ProfileScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return container;
  }

  testWidgets('der Bildschirm baut sich ohne Absturz', (tester) async {
    await zeigeScreen(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(ProfileScreen), findsOneWidget);
  });

  testWidgets('der eigene Name steht da', (tester) async {
    await zeigeScreen(tester);

    expect(find.text('Lena'), findsWidgets);
  });

  testWidgets('das Verifiziert-Abzeichen steht neben dem Namen', (
    tester,
  ) async {
    await zeigeScreen(tester);

    expect(
      find.byIcon(Icons.verified),
      findsWidgets,
      reason:
          'Ein verifiziertes Profil traegt das Abzeichen - das sieht der '
          'Nutzer auch bei anderen (es ist Absicht, kein Leaken).',
    );
  });

  testWidgets('die Knoepfe in der Kopfzeile stehen da', (tester) async {
    await zeigeScreen(tester);

    expect(find.byIcon(Icons.qr_code_2), findsOneWidget);
    expect(find.byIcon(Icons.settings), findsOneWidget);
  });

  // Der Umschalter der Profil-Vorschau (NUTZERWUNSCH 28.10.2026):
  // Zwei Pillen statt eines Schalters - der Geburtstags-Zustand ist ein
  // ZWEITER Zustand, kein An-Aus.
  group('Der Umschalter der Profil-Vorschau', () {
    testWidgets('die beiden Pillen stehen da', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final geburtstag = ValueNotifier<bool>(false);
      addTearDown(geburtstag.dispose);
      var aufruf = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfilVorschauUmschalter(
              geburtstag: geburtstag,
              onChanged: (wert) => aufruf = wert,
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('profile.preview.modeNormal')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('profile.preview.modeBirthday')),
        findsOneWidget,
      );
      expect(aufruf, isFalse);
    });

    testWidgets('der Wechsel wird gemeldet', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final geburtstag = ValueNotifier<bool>(false);
      addTearDown(geburtstag.dispose);
      bool? aufruf;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfilVorschauUmschalter(
              geburtstag: geburtstag,
              onChanged: (wert) {
                aufruf = wert;
                geburtstag.value = wert;
              },
            ),
          ),
        ),
      );

      await tester.tap(
        find.text(L10n.tWithoutContext('profile.preview.modeBirthday')),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        aufruf,
        isTrue,
        reason:
            'Der Wechsel auf die Geburtstags-Vorschau muss gemeldet werden - '
            'sonst aendert sich nichts.',
      );
      expect(geburtstag.value, isTrue);
    });
  });
  group('Das Profil-Menue', () {
    /// Öffnet das Profil-Menü (der Knopf mit dem Personensymbol).
    Future<void> oeffneMenue(WidgetTester tester) async {
      await zeigeScreen(tester);

      final knopf = find.widgetWithText(
        FilledButton,
        L10n.tWithoutContext('profile.profileBtn'),
      );
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('das Menue bietet alle Wege', (tester) async {
      await oeffneMenue(tester);

      expect(tester.takeException(), isNull);
      // Bearbeiten, Vorschau und die Vorstellung.
      expect(
        find.text(L10n.tWithoutContext('profile.menu.edit')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('profile.menu.preview')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('profile.menu.introPreview')),
        findsOneWidget,
      );
      // SANCTUARY (08.12.2026, Betreiber): "Sanctuary nicht doppelt."
      // Die Kachel liegt EINMAL sichtbar auf dem Profil-Körper (in der
      // Gruppe "Safety Center und Sanctuary") - im Menü ist sie raus.
      expect(
        find.text(L10n.tWithoutContext('sanctuary.eintrag')),
        findsOneWidget,
        reason:
            'Einmal direkt auf dem Profil - nicht zusätzlich im Menü und '
            'nicht in den Einstellungen.',
      );
    });

    testWidgets('der Sanctuary-Eintrag steht SICHTBAR auf dem Profil', (
      tester,
    ) async {
      await zeigeScreen(tester);

      // OHNE geöffnetes Menü: die Kachel liegt im Profil-Körper.
      expect(
        find.text(L10n.tWithoutContext('sanctuary.eintrag')),
        findsOneWidget,
        reason: 'Der Sanctuary muss auf dem Profil-Screen sichtbar sein.',
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('die Vorstellungs-Vorschau zeigt den Text', (tester) async {
      await oeffneMenue(tester);

      await tester.tap(
        find.text(L10n.tWithoutContext('profile.menu.introPreview')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      // Das eigene Profil mit der Vorstellung steht in der Vorschau.
      expect(find.text('Lena'), findsWidgets);
    });

    testWidgets('die Profil-Vorschau schaltet auf Geburtstag und schliesst', (
      tester,
    ) async {
      await oeffneMenue(tester);

      await tester.tap(find.text(L10n.tWithoutContext('profile.menu.preview')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      // Der Titel der Vorschau und beide Modi stehen da.
      expect(
        find.text(L10n.tWithoutContext('profile.preview.title')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('profile.preview.modeNormal')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('profile.preview.modeBirthday')),
        findsOneWidget,
      );

      // Umstellen auf Geburtstag: der Stil-Wechsel darf nicht abstürzen
      // (der Chip mit dem aktiven Stil wird eingeblendet).
      await tester.tap(
        find.text(L10n.tWithoutContext('profile.preview.modeBirthday')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);

      // DER CHIP UND DER STIL-NAME (02.12.2026, Betreiber: "Sieht
      // nicht so aus wie bei der Auswahl"): Im Geburtstags-Modus erscheint
      // der Stil-Chip UND der Stil-Name steht da wie in der Auswahl.
      expect(
        find.byType(BirthdayChip),
        findsOneWidget,
        reason: 'Der Gratulations-Chip gehört in die Geburtstags-Vorschau.',
      );
      expect(
        find.text(L10n.tWithoutContext('birthday.style.classic')),
        findsOneWidget,
        reason:
            'Der Stil-Name muss stehen wie in der Auswahl - das Fixture '
            'trägt den Stil Klassisch.',
      );

      // Das Schließen-Icon bringt die Vorschau wieder weg.
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(L10n.tWithoutContext('profile.preview.title')),
        findsNothing,
      );
    });

    // BEFUND (27.11.2026, Betreiber): "Der Hintergrund der
    // Profilvorschau ist unsichtbar. Ich kann auf meinen Profilscreen
    // dahinter schauen."
    //
    // DER GRUND: Das Blatt war durchsichtig, und der Theme-Hintergrund
    // wird nur im Geburtstags-Fall gemalt - in der normalen Vorschau
    // sah man deshalb durch das Blatt auf den Profil-Screen dahinter.
    testWidgets('die Profil-Vorschau hat einen Hintergrund', (tester) async {
      await oeffneMenue(tester);

      await tester.tap(find.text(L10n.tWithoutContext('profile.menu.preview')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      final blaetter = find.byType(BottomSheet);
      expect(blaetter, findsWidgets);
      final blatt = tester.widget<BottomSheet>(blaetter.last);
      expect(
        blatt.backgroundColor,
        isNotNull,
        reason: 'Die Vorschau braucht einen Hintergrund.',
      );
      expect(
        blatt.backgroundColor,
        isNot(Colors.transparent),
        reason:
            'Ein durchsichtiges Blatt lässt den Profil-Screen durchscheinen '
            '- der Befund vom 27.11.2026.',
      );
    });
  });

  group('Die Gruppe Safety Center und Sanctuary', () {
    testWidgets('sie zeigt beide Funktionen und kennzeichnet die KI', (
      tester,
    ) async {
      await zeigeScreen(tester);

      // BETREIBERWUNSCH (07.12.2026): "bei Mein Profil dann sowas wie
      // Sanctuary und Safety Center ... und da drunter dann die beiden
      // einzeln." Die Gruppe ist erkennbar: Überschrift, darunter die
      // beiden Funktionen.
      expect(
        find.text(L10n.tWithoutContext('profile.sanctuarySafety')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('sanctuary.eintrag')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('settings.safetyCenter')),
        findsOneWidget,
      );

      // UND: "Bei dem Feld Sanctuary bei Mein Profil soll dort auch
      // schon ein KI Label sein."
      expect(find.byType(AiBadge), findsOneWidget);
    });
  });
}
