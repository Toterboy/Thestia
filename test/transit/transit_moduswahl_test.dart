// Die Modus-Auswahl ("Entdecken") - die Rest-Wege.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/swipe/swipe_mode_selection_screen.dart 32 offene Zeilen:
// die Knöpfe der Modi Dating Hour, Zufallschat und QR-Scan, der
// Pausen-Dialog (inkl. seiner beiden Knöpfe), die Knöpfe des
// Alters-Dialogs und der Zweig "wird gerade geprüft" des
// Verifizierungs-Dialogs.
//
// DER GRUND: Das sind alles ENTSCHEIDUNGS-Knöpfe. "Zu den
// Einstellungen" aus dem Pausen- oder Alters-Dialog muss wirklich in
// die Einstellungen führen - sonst tappt der Nutzer zweimal und
// landet, wo er war. Und wer "wird gerade geprüft", braucht einen
// anderen Hinweis als "nicht geprüft" - der eine wartet, der andere
// muss erst etwas tun.
//
// WAS HIER GEPRÜFT WIRD:
//   * Dating Hour, Zufallschat und QR-Scan öffnen ihre Modi,
//   * im Pausenmodus blockt ein Dialog - "Abbrechen" bleibt,
//     "Zu den Einstellungen" führt dorthin,
//   * unter 18 blockt der Alters-Dialog - ebenfalls mit beiden
//     Knöpfen,
//   * bei "wird gerade geprüft" sagt der Dialog genau das (und sein
//     "Schließen" schließt),
//   * der NEU-Badge existiert nicht mehr (er wird nirgends angezeigt).
//
// OHNE SERVER: Der Bildschirm zeigt nur Wege - geprüft wird, dass die
// Wege aufgehen. Die Ziele sind Platzhalter-Routen.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/swipe/swipe_mode_selection_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

/// Der Speicher im RAM - die Einstellungen kommen daraus.
class _FakeLocalStorage implements LocalStorage {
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

/// Der Keystore ohne Plugin (das Profil liegt nur im RAM).
class _FakeSecureProfileStore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// Baut den Bildschirm.
  ///
  /// [zustand] setzt die Verifizierung, [geburtsdatum] das Alter und
  /// [pausiert] den Pausenmodus.
  Future<void> zeigeScreen(
    WidgetTester tester, {
    VerificationState zustand = VerificationState.verified,
    DateTime? geburtsdatum,
    bool pausiert = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/entdecken',
      routes: <RouteBase>[
        GoRoute(
          path: '/entdecken',
          builder: (context, state) => const SwipeModeSelectionScreen(),
        ),
        GoRoute(
          path: AppRoutes.datingHourEvent,
          builder: (_, _) => const Scaffold(body: Text('Ziel Dating Hour')),
        ),
        GoRoute(
          path: AppRoutes.randomChat,
          builder: (_, _) => const Scaffold(body: Text('Ziel Zufallschat')),
        ),
        GoRoute(
          path: AppRoutes.qrScan,
          builder: (_, _) => const Scaffold(body: Text('Ziel QR-Scan')),
        ),
        GoRoute(
          path: AppRoutes.settings,
          builder: (_, _) => const Scaffold(body: Text('Ziel Einstellungen')),
        ),
      ],
    );
    addTearDown(router.dispose);

    final storage = _FakeLocalStorage();
    final profil = ProfileNotifier(storage, _FakeSecureProfileStore());
    profil.setProfile(
      UserProfile(
        id: 'ich',
        name: 'Lena',
        bio: '',
        birthDate: geburtsdatum ?? DateTime(DateTime.now().year - 30, 5, 4),
        verificationState: zustand,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        localStorageProvider.overrideWithValue(storage),
        secureProfileStoreProvider.overrideWithValue(_FakeSecureProfileStore()),
        profileProvider.overrideWith((ref) => profil),
      ],
    );
    addTearDown(container.dispose);
    await container.read(settingsProvider.notifier).whenLoaded();
    if (pausiert) {
      await container.read(settingsProvider.notifier).setPaused(true);
    }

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

  group('Die Modus-Knoepfe', () {
    testWidgets('Dating Hour laesst sich oeffnen', (tester) async {
      await zeigeScreen(tester);

      await tester.tap(find.byKey(const ValueKey('mode-tile-datingHour')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.text('Ziel Dating Hour'), findsOneWidget);
    });

    testWidgets('der Zufallschat laesst sich oeffnen', (tester) async {
      await zeigeScreen(tester);

      await tester.tap(find.byKey(const ValueKey('mode-tile-randomChat')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.text('Ziel Zufallschat'), findsOneWidget);
    });

    testWidgets('der QR-Scan laesst sich oeffnen', (tester) async {
      await zeigeScreen(tester);

      await tester.tap(find.byKey(const ValueKey('mode-tile-qrScan')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.text('Ziel QR-Scan'), findsOneWidget);
    });
  });

  group('Der Pausenmodus', () {
    testWidgets('ein Dialog blockt die Auswahl', (tester) async {
      await zeigeScreen(tester, pausiert: true);

      await tester.tap(find.byKey(const ValueKey('mode-tile-randomChat')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('paused.popupTitle')),
        findsOneWidget,
        reason: 'Ohne Rückfrage würde die Auswahl einfach ins Leere gehen.',
      );
      expect(find.text('Ziel Zufallschat'), findsNothing);

      // "Abbrechen" bleibt.
      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Ziel Zufallschat'), findsNothing);
    });

    testWidgets('"Zu den Einstellungen" fuehrt dorthin', (tester) async {
      await zeigeScreen(tester, pausiert: true);

      await tester.tap(find.byKey(const ValueKey('mode-tile-randomChat')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('paused.toSettings'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text('Ziel Einstellungen'),
        findsOneWidget,
        reason:
            'Der Weg zum Entpausieren muss aufgehen - sonst tappt '
            'der Nutzer im Kreis.',
      );
    });
  });

  group('Die Alterssperre', () {
    testWidgets('der Dialog erklaert es und "OK" schliesst', (tester) async {
      await zeigeScreen(
        tester,
        geburtsdatum: DateTime(DateTime.now().year - 16, 5, 4),
      );

      await tester.tap(find.byKey(const ValueKey('mode-tile-transitSpark')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('transit.adultOnly.title')),
        findsOneWidget,
      );
      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.ok')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('aus dem Alters-Dialog fuehrt der Weg in die '
        'Einstellungen', (tester) async {
      await zeigeScreen(
        tester,
        geburtsdatum: DateTime(DateTime.now().year - 16, 5, 4),
      );

      await tester.tap(find.byKey(const ValueKey('mode-tile-transitSpark')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('paused.toSettings'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text('Ziel Einstellungen'),
        findsOneWidget,
        reason: 'Wer das Geburtsdatum nachtragen will, braucht den Weg.',
      );
    });
  });

  group('Die Verifizierung', () {
    testWidgets('wer geprueft wird, sieht den passenden Hinweis', (
      tester,
    ) async {
      await zeigeScreen(tester, zustand: VerificationState.underReview);

      await tester.tap(find.byKey(const ValueKey('mode-tile-findMatch')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('dm.lockedBodyReview')),
        findsOneWidget,
        reason:
            '"Wird geprüft" ist ein laufender Vorgang, kein Mangel - '
            'der Hinweis muss das sagen.',
      );

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.close')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
    });
  });

  group('Der NEU-Badge', () {
    test('er existiert nicht mehr', () {
      // ignore: deprecated_member_use, deprecated_member_use_from_same_package
      expect(DiscoveryMode.qrScan.isNew, isFalse);
    });
  });
}
