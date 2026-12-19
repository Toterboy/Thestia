// Die Einstellungen (bisher kaum getestet).
//
// ANLASS (14.11.2026): Die Coverage-Messung zeigte für
// lib/screens/settings/settings_screen.dart 449 offene Zeilen.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Bildschirm baut sich (kein Absturz, kein Render-Overflow),
//   * die Abschnitte stehen da (Sicherheit, Benachrichtigungen,
//     Darstellung, Datenschutz & Account),
//   * ein Schalter lässt sich umstellen und der Stand wird gespeichert.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/screens/settings/settings_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/plugin_mocks.dart';

/// Der Speicher im RAM - die Einstellungen werden daraus gelesen.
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

/// Der Keystore ohne Plugin.
class _FakeSecureProfileStore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

void main() {
  late _FakeLocalStorage storage;
  late ProviderContainer container;

  setUpAll(() async {
    // DER SPEICHER DES GERÄTS: der Auth-Client holt sich daraus die
    // Sitzung - ohne den Mock schlägt der Aufbau fehl.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    // Der Supabase-Client: die Eltern-Aufsicht liest ihn. Ohne die drei
    // Optionen (kein Timer, kein Speicher, kein Deeplink-Observer)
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
    // HIVE: der Abschnitt "Ende-zu-Ende-Verschlüsselung" liest die
    // gesicherten Schlüssel aus einer Hive-Box. Ohne einen
    // initialisierten Hive scheitert der Aufbau.
    final tempDir = await Directory.systemTemp.createTemp('thesia_settings');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    storage = _FakeLocalStorage();
    // DER KEYSTORE: die Einstellungen liegen im verschlüsselten
    // Speicher - ohne den Mock ruft der Test auf dem CI-Runner das
    // echte Plugin (das findet dort keine libsecret-Sitzung).
    mockKeystore();
  });

  tearDown(() {
    container.dispose();
  });

  Future<void> zeigeScreen(WidgetTester tester, {double hoehe = 844}) async {
    await tester.binding.setSurfaceSize(Size(390, hoehe));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final secure = _FakeSecureProfileStore();
    container = ProviderContainer(
      overrides: [
        localStorageProvider.overrideWithValue(storage),
        secureProfileStoreProvider.overrideWithValue(secure),
        profileProvider.overrideWith((ref) {
          final notifier = ProfileNotifier(storage, secure);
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
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Pumpt eine feste Zahl von Frames.
  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Scrollt zu einem Text (der Bildschirm ist eine lange Liste).
  ///
  /// DER HINWEIS: Die Liste baut nur die sichtbaren Einträge - der Text
  /// muss also erst herangescrollt werden. Es wird NICHT danach noch
  /// "sichtbar gemacht": Das würde die Liste weiter verschieben und die
  /// Tests stören, die mehrere Abschnitte gleichzeitig sehen wollen.
  Future<void> scrolleZu(WidgetTester tester, String text) async {
    final ziel = find.text(text);
    // Der Bildschirm ist sehr lang (die Liste baut nur die sichtbaren
    // Einträge) - also wird in kleinen Schritten gescrollt, bis der
    // Text da ist.
    //
    // DER WEG: "timedDrag" statt "drag". Ein einfacher Zug kommt
    // erstaunlich wenig weiter (rund ein Drittel der Strecke) - bei
    // über 7000 Pixel Liste wäre der Eintrag am Ende nie erreicht
    // worden. Der langsame Zug folgt dem Finger genau.
    for (var i = 0; i < 60 && ziel.evaluate().isEmpty; i++) {
      await tester.timedDrag(
        find.byType(Scrollable).first,
        const Offset(0, -300),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  testWidgets('der Bildschirm baut sich ohne Absturz', (tester) async {
    await zeigeScreen(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets('die Abschnitte stehen da', (tester) async {
    await zeigeScreen(tester);

    for (final abschnitt in [
      'settings.communitySafety',
      'settings.notifications',
      'settings.appearance',
    ]) {
      await scrolleZu(tester, L10n.tWithoutContext(abschnitt));
      expect(
        find.text(L10n.tWithoutContext(abschnitt)),
        findsWidgets,
        reason: 'Der Abschnitt $abschnitt muss stehen.',
      );
    }
  });

  testWidgets('der Schalter fuer unscharfe Bilder steht da', (tester) async {
    await zeigeScreen(tester);

    await scrolleZu(tester, L10n.tWithoutContext('settings.blur'));

    final schalter = find.ancestor(
      of: find.text(L10n.tWithoutContext('settings.blur')),
      matching: find.byType(SwitchListTile),
    );
    expect(
      schalter,
      findsOneWidget,
      reason:
          'Der Schalter fuer unscharfe Bilder muss erreichbar sein - er ist '
          'der Schutz, dass ein geteiltes Bild nicht unerklaerbar ist.',
    );
  });

  testWidgets('das Erscheinungsbild laesst sich umstellen', (tester) async {
    await zeigeScreen(tester);

    await scrolleZu(tester, L10n.tWithoutContext('appearance.dark'));

    // "Dunkel" wählen. ensureVisible: der Abschnitt liegt unterhalb
    // der Falz - ohne das landet der Tipp ins Leere.
    final dunkel = find.text(L10n.tWithoutContext('appearance.dark'));
    await tester.ensureVisible(dunkel);
    await pumpFrames(tester);
    await tester.tap(dunkel);
    await pumpFrames(tester);
    // Der Server-Sync ist entprellt (1,5 s) - der Timer muss abgelaufen
    // sein, sonst meldet der Test am Ende "Timer is still pending".
    await tester.pump(const Duration(milliseconds: 2000));
    await pumpFrames(tester);

    expect(tester.takeException(), isNull);
    expect(
      container.read(settingsProvider).useDarkMode,
      isTrue,
      reason: 'Der Nutzer hat "Dunkel" gewaehlt - das muss gespeichert sein.',
    );
  });

  group('Die Benachrichtigungen', () {
    /// Tippt einen Schalter an (er kann unterhalb der Falz liegen).
    Future<void> schalterTippen(WidgetTester tester, String titel) async {
      await scrolleZu(tester, titel);
      final zeile = find.ancestor(
        of: find.text(titel),
        matching: find.byType(SwitchListTile),
      );
      expect(zeile, findsOneWidget, reason: 'Der Schalter "$titel" fehlt.');
      // DER TIPP: Auf den Schalter selbst (nicht auf die Zeile - deren
      // Mitte kann auf dem Untertitel liegen und der Tipp geht ins Leere).
      final schalter = find.descendant(
        of: zeile,
        matching: find.byType(Switch),
      );
      if (schalter.evaluate().isEmpty) {
        await tester.ensureVisible(zeile);
        await tester.tap(zeile);
      } else {
        // DER SCHALTER muss selbst im Bild sein - sonst geht der Tipp
        // unterhalb des Bildschirmrands ins Leere.
        await tester.ensureVisible(schalter);
        await tester.pump();
        await tester.tap(schalter);
      }
      await pumpFrames(tester);
      // Der Server-Sync ist entprellt (1,5 s) - der Timer muss
      // abgelaufen sein, sonst meldet der Test am Ende "Timer is still
      // pending".
      await tester.pump(const Duration(milliseconds: 2000));
      await pumpFrames(tester);
    }

    testWidgets('der Hauptschalter gibt die anderen frei', (tester) async {
      await zeigeScreen(tester);

      // DER HAUPTSCHALTER: Standardmässig sind die Benachrichtigungen
      // an. Schaltet der Nutzer sie aus, sind die einzelnen Schalter
      // gesperrt - sonst kännte er einstellen, dass er "bei neuen
      // Funken" benachrichtigt wird, obwohl alle Benachrichtigungen
      // aus sind.
      expect(container.read(settingsProvider).notificationsEnabled, isTrue);

      await schalterTippen(tester, L10n.tWithoutContext('settings.pushEnable'));

      expect(tester.takeException(), isNull);
      expect(
        container.read(settingsProvider).notificationsEnabled,
        isFalse,
        reason:
            'Der Nutzer hat die Benachrichtigungen ausgeschaltet - das '
            'muss gespeichert sein.',
      );
    });

    testWidgets('die einzelnen Schalter lassen sich umstellen', (tester) async {
      await zeigeScreen(tester);

      await schalterTippen(
        tester,
        L10n.tWithoutContext('settings.notifyFunken'),
      );

      expect(tester.takeException(), isNull);
      expect(
        container.read(settingsProvider).notifyMatches,
        isFalse,
        reason:
            'Der Nutzer will KEINE Benachrichtigung bei neuen Funken - '
            'das muss gespeichert sein.',
      );
    });

    testWidgets('ohne den Hauptschalter sind die anderen gesperrt', (
      tester,
    ) async {
      await zeigeScreen(tester);
      // Erst die Benachrichtigungen aus (der Hauptschalter).
      await schalterTippen(tester, L10n.tWithoutContext('settings.pushEnable'));

      await scrolleZu(tester, L10n.tWithoutContext('settings.notifyFunken'));
      final schalter = find.ancestor(
        of: find.text(L10n.tWithoutContext('settings.notifyFunken')),
        matching: find.byType(SwitchListTile),
      );
      expect(schalter, findsOneWidget);
      // DER GESPERRTE SCHALTER: onChanged ist null, wenn die
      // Benachrichtigungen aus sind.
      final widget = tester.widget<SwitchListTile>(schalter);
      expect(
        widget.onChanged,
        isNull,
        reason:
            'Ohne Benachrichtigungen nuetzt der einzelne Schalter nichts - '
            'er darf deshalb nicht schaltbar sein.',
      );
    });
  });

  testWidgets('"System" heisst: die App folgt dem Geraet', (tester) async {
    await zeigeScreen(tester);

    await scrolleZu(tester, L10n.tWithoutContext('appearance.system'));

    final system = find.text(L10n.tWithoutContext('appearance.system'));
    await tester.ensureVisible(system);
    await pumpFrames(tester);
    await tester.tap(system);
    await pumpFrames(tester);
    // Der Server-Sync ist entprellt (1,5 s) - der Timer muss abgelaufen
    // sein, sonst meldet der Test am Ende "Timer is still pending".
    await tester.pump(const Duration(milliseconds: 2000));
    await pumpFrames(tester);

    expect(tester.takeException(), isNull);
    // null heißt: "es entscheidet das Gerät" - true/false wäre eine
    // feste Entscheidung und damit etwas anderes.
    expect(container.read(settingsProvider).useDarkMode, isNull);
  });

  group('Der lokal gespeicherte Chat-Verlauf', () {
    testWidgets('die Auswahl steht da und wird gespeichert', (tester) async {
      // GROSSER Bildschirm: der Dialog mit den drei Auswahlmöglichkeiten
      // braucht Platz (sonst liegt die dritte Auswahl außerhalb des
      // Fensters - und der Tipp ginge ins Leere).
      await zeigeScreen(tester, hoehe: 3000);

      // Der Eintrag steht weit unten in der Liste.
      await scrolleZu(tester, L10n.tWithoutContext('chathist.tileTitle'));
      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('chathist.tileTitle')),
      );
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(find.text(L10n.tWithoutContext('chathist.tileTitle')));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      // Die drei Möglichkeiten stehen da.
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('chathist.off.title')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('chathist.cap200.title')),
        findsOneWidget,
      );
      expect(
        find.text(L10n.tWithoutContext('chathist.all.title')),
        findsOneWidget,
      );

      // "Gar nichts" wählen - der Verlauf soll nicht mehr gespeichert
      // werden.
      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('chathist.off.title')),
      );
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(find.text(L10n.tWithoutContext('chathist.off.title')));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      // Der Entscheid ist gespeichert - sonst wäre er nach dem
      // Neustart wieder weg.
      expect(await storage.getBool('chat_history_local'), isFalse);
      expect(await storage.getBool('chat_history_all'), isFalse);
    });

    testWidgets('"200 Nachrichten pro Chat" speichert begrenzt', (
      tester,
    ) async {
      await zeigeScreen(tester, hoehe: 3000);

      await scrolleZu(tester, L10n.tWithoutContext('chathist.tileTitle'));
      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('chathist.tileTitle')),
      );
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(find.text(L10n.tWithoutContext('chathist.tileTitle')));
      await pumpFrames(tester);

      // Die Auswahl kann tiefer im Dialog liegen - erst dorthin scrollen,
      // sonst trifft der Tipp ins Leere.
      //
      // DER HINWEIS: "Kompletter Verlauf" ist die VORGABE - da wäre
      // nichts geändert worden (und nichts gespeichert). Der Test
      // nimmt deshalb die begrenzte Variante.
      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('chathist.cap200.title')),
      );
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(
        find.text(L10n.tWithoutContext('chathist.cap200.title')),
      );
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      // Der Verlauf wird gespeichert - aber nicht komplett.
      expect(await storage.getBool('chat_history_local'), isTrue);
      expect(await storage.getBool('chat_history_all'), isFalse);
    });
  });
}
