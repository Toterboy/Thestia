// Die ziehbare Tastatur und ihre Nützlichkeits-Features (0.11.0).
//
// ANLASS: Der Betreiber wünschte die Tastatur "wie die von Android,
// bloß datenschutzfreundlich", "ziehbar, mehr Bildschirmplatz" und
// "Nützlichkeitsfeatures".
//
// WAS HIER GEPRÜFT WIRD:
//   * die Höhe folgt den Einstellungen (kleiner = mehr Bildschirmplatz),
//   * der Griff in der Werkzeugleiste zieht die Tasten größer und
//     kleiner und meldet die neue Höhe zum Speichern (seit dem
//     Nutzerbefund 19.12.2026 gedämpft: 24 Pixel Fingerweg = 4 Pixel
//     Höhe - den genauen Mess-Test trägt
//     test/chat/tastatur_anordnung_test.dart),
//   * doppelt tippen auf den Griff setzt zurück auf den Standard,
//   * der Langdruck zeigt die Alternativ-Zeichen (ä, é, ß) und tippt sie,
//   * Halten auf der Löschen-Taste löscht im Takt weiter,
//   * die Höhe übersteht eine Neuinstallation (Einstellungen-Roundtrip).
//
// Datenschutz: Es wird nichts neu eingelesen. Die Alternativen sind eine
// feste Liste in der Tastatur-Datei, die Höhe ist eine Zahl in den
// Einstellungen - kein Text, kein Nachschlagewerk, kein Netz.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/settings/app_settings.dart';
import 'package:thestia/models/settings/tastatur_einstellungen.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/chat/secure_keyboard.dart';

/// Der schnelle Zwischenspeicher für die Einstellungen.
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

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
  });

  /// Die Tastatur im Test. Die Listen sammeln die getippten Zeichen,
  /// die gemeldeten Höhen und die gezählten Löschtasten.
  Widget hause({
    double hoehe = SecureKeyboard.standardTasteHoehe,
    List<String>? zeichen,
    List<double>? hoehen,
    VoidCallback? loeschen,
    VoidCallback? onHide,
  }) => MaterialApp(
    theme: ThemeData(useMaterial3: true),
    home: Scaffold(
      body: SecureKeyboard(
        layout: TastaturBelegung.deutsch,
        hoehe: hoehe,
        onCharacter: (c) => zeichen?.add(c),
        onBackspace: loeschen ?? () {},
        onResize: (h) => hoehen?.add(h),
        onHide: onHide,
      ),
    ),
  );

  /// Der Griff über der Tastatur.
  Finder griff() => find.byWidgetPredicate(
    (w) =>
        w is Semantics &&
        w.properties.label == L10n.tWithoutContext('keyboard.resize'),
  );

  /// Die Höhe einer Buchstabentaste.
  double tastenHoehe(WidgetTester tester) => tester
      .getSize(
        find
            .ancestor(of: find.text('q'), matching: find.byType(Material))
            .first,
      )
      .height;

  group('Die ziehbare Höhe', () {
    testWidgets('die Höhe folgt den Einstellungen', (tester) async {
      // Die Zahl liegt über der Untergrenze (44, seit dem
      // Touch-Ziel-Befund 08.12.2026) - kleiner geht nur per Griff.
      await tester.pumpWidget(hause(hoehe: 50));
      await tester.pump();

      expect(
        tastenHoehe(tester),
        50,
        reason:
            'Kleinere Tasten bedeuten mehr Bildschirmplatz für den '
            'Chat - die Zahl kommt aus den Einstellungen.',
      );
    });

    testWidgets('der Griff zieht die Tasten und meldet die Höhe', (
      tester,
    ) async {
      final hoehen = <double>[];
      await tester.pumpWidget(hause(hoehen: hoehen));
      await tester.pump();

      // EMPFINDLICHKEIT (NUTZERBEFUND 19.12.2026): "Das ist zu
      // sensitiv eingestellt" - der Fingerweg zählt jetzt in Stufen
      // (24 Pixel Fingerweg = 4 Pixel Höhe, Faktor 6). Deshalb muss der
      // Zug hier deutlich länger sein als früher: 96 Pixel Fingerweg
      // sind vier Stufen = 16 Pixel, damit rutscht 46 auf die
      // Untergrenze. Dass ein KURZER Zug nichts bewegt, misst
      // test/chat/tastatur_anordnung_test.dart.

      // Runterziehen = kleiner (bis zur Untergrenze).
      await tester.drag(griff(), const Offset(0, 96));
      await tester.pump();
      expect(
        tastenHoehe(tester),
        SecureKeyboard.minTasteHoehe,
        reason: 'Runterziehen macht die Tasten kleiner - mehr Platz im Chat.',
      );
      expect(
        hoehen,
        <double>[SecureKeyboard.minTasteHoehe],
        reason:
            'Beim Loslassen wird die Höhe gemeldet - erst dann wird sie '
            'gespeichert, nicht bei jedem Millimeter.',
      );

      // Hochziehen = größer (bis zur Obergrenze).
      await tester.drag(griff(), const Offset(0, -130));
      await tester.pump();
      expect(tastenHoehe(tester), SecureKeyboard.maxTasteHoehe);
      expect(hoehen, <double>[
        SecureKeyboard.minTasteHoehe,
        SecureKeyboard.maxTasteHoehe,
      ]);

      // Die Doppeltipp-Erkennung des Griffs hat nach jedem Zug noch
      // einen kurzen Timer - der muss verstreichen, sonst meckert der
      // Testabschluss.
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('doppelt tippen setzt zurück auf den Standard', (tester) async {
      final hoehen = <double>[];
      await tester.pumpWidget(hause(hoehen: hoehen));
      await tester.pump();
      // Erst wirklich verstellen (24 Pixel Fingerweg = 4 Pixel Höhe).
      await tester.drag(griff(), const Offset(0, -96));
      await tester.pump();
      expect(
        tastenHoehe(tester),
        isNot(SecureKeyboard.standardTasteHoehe),
        reason: 'Vor dem Zurücksetzen muss die Höhe erst einmal abweichen.',
      );

      await tester.tap(griff());
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(griff());
      // Die Erkennung des Doppeltipps hat noch einen laufenden Timer -
      // der muss verstreichen, sonst meckert der Testabschluss.
      await tester.pump(const Duration(seconds: 1));

      expect(
        tastenHoehe(tester),
        SecureKeyboard.standardTasteHoehe,
        reason: 'Doppelt tippen auf den Griff kehrt zum Standard zurück.',
      );
      expect(hoehen.last, SecureKeyboard.standardTasteHoehe);
    });
  });

  group('Die Nützlichkeits-Features wie beim System', () {
    testWidgets('der Langdruck zeigt die Alternativ-Zeichen und tippt sie', (
      tester,
    ) async {
      final zeichen = <String>[];
      await tester.pumpWidget(hause(zeichen: zeichen));
      await tester.pump();

      // "e" ist gut zu greifen: seine Alternative "é" ist KEINE
      // eigene Taste (das "ä" wäre es bei QWERTZ).
      await tester.longPress(find.text('e'));
      await tester.pump();

      expect(
        find.text('é'),
        findsOneWidget,
        reason:
            'Lange auf "e" gedrückt zeigt "é" - wie bei der '
            'Systemtastatur. Die Liste liegt lokal in der App.',
      );

      await tester.tap(find.text('é'));
      await tester.pump();

      expect(zeichen, <String>['é'], reason: 'Das Zeichen wird getippt.');
      expect(
        find.text('é'),
        findsNothing,
        reason: 'Nach dem Tippen schließt sich die Auswahl wieder.',
      );
    });

    testWidgets('der Langdruck kennt auch die Striche', (tester) async {
      final zeichen = <String>[];
      await tester.pumpWidget(hause(zeichen: zeichen));
      await tester.pump();

      // Auf die Zahlen- und Zeichenebene wechseln - dort liegt der Bindestrich.
      // DER EBENEN-UMSCHALTER (20.12.2026): "#/ABC" sitzt unten in der
      // untersten Reihe.
      await tester.tap(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label == L10n.tWithoutContext('keyboard.symbols'),
        ),
      );
      await tester.pump();

      await tester.longPress(find.text('-'));
      await tester.pump();

      expect(
        find.text('–'),
        findsOneWidget,
        reason: 'Lange auf "-" gedrückt zeigt den Geviertstrich.',
      );
    });

    testWidgets('Halten auf der Löschen-Taste löscht im Takt weiter', (
      tester,
    ) async {
      var zaehler = 0;
      await tester.pumpWidget(hause(loeschen: () => zaehler++));
      await tester.pump();

      final finger = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.backspace_outlined)),
      );
      // Erst nach der Anfangsverzögerung geht es los - ein kurzer
      // Tipp darf nichts doppelt löschen.
      await tester.pump(const Duration(milliseconds: 350));
      expect(zaehler, 0, reason: 'Kurzes Halten löscht noch nichts.');

      await tester.pump(const Duration(milliseconds: 350));
      await finger.up();
      await tester.pump();

      expect(
        zaehler,
        greaterThan(1),
        reason:
            'Halten löscht wie beim System im Takt weiter - ohne '
            'immer wieder tippen zu müssen.',
      );
      expect(
        zaehler,
        lessThan(15),
        reason: 'Die Wiederholung bleibt im menschlichen Tempo.',
      );
    });

    testWidgets('Griff und Ausblenden-Knopf haben 48 Pixel Trefferfläche', (
      tester,
    ) async {
      // AUDIT 4 (#11): Touch-Ziele wie empfohlen (48 dp) - vorher war
      // der Griff nur 30 hoch, der Knopf darin gedrängt auf 30.
      await tester.pumpWidget(hause(onHide: () {}));
      await tester.pump();

      expect(
        tester.getSize(griff()).height,
        greaterThanOrEqualTo(48),
        reason: 'Der Griff ist auch der Ausblenden-Knopf - beide 48.',
      );
      final groesse = tester.getSize(
        find.widgetWithIcon(IconButton, Icons.keyboard_hide_outlined),
      );
      expect(groesse.width, greaterThanOrEqualTo(48));
      expect(groesse.height, greaterThanOrEqualTo(48));
    });

    testWidgets('die Emoji-Kacheln sind 48 hoch', (tester) async {
      // AUDIT 4 (#11): die Zellen der Emoji-Auswahl sind die Tasten
      // dieser Seite - 48 wie empfohlen (vorher 40).
      await tester.pumpWidget(hause());
      await tester.pump();
      await tester.tap(find.byIcon(Icons.emoji_emotions_outlined));
      await tester.pump();

      final kachel = find
          .descendant(of: find.byType(GridView), matching: find.byType(InkWell))
          .first;
      expect(
        tester.getSize(kachel).height,
        greaterThanOrEqualTo(48),
        reason: 'Eine Emoji-Kachel ist eine Taste.',
      );
    });
  });

  group('Die Höhe in den Einstellungen', () {
    test('roundtet über das gespeicherte JSON', () {
      final stand = AppSettings.fromJson(<String, dynamic>{
        'tastaturHoehe': 52,
      });
      expect(stand.tastaturHoehe, 52);
      expect(AppSettings.fromJson(stand.toJson()).tastaturHoehe, 52);
    });

    test('zurücksetzen kehrt zum Standard zurück', () async {
      final container = ProviderContainer(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(_Speicher()),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(settingsProvider.notifier);

      await notifier.setTastaturHoehe(38);
      expect(container.read(settingsProvider).tastaturHoehe, 38);

      await notifier.setTastaturHoehe(null);
      expect(
        container.read(settingsProvider).tastaturHoehe,
        isNull,
        reason: 'Ohne Wert gilt wieder der Standard (46 Pixel).',
      );
    });

    test(
      'der Server gibt sie zurück (Neuinstallation, zweites Gerät)',
      () async {
        final container = ProviderContainer(
          overrides: <Override>[
            localStorageProvider.overrideWithValue(_Speicher()),
          ],
        );
        addTearDown(container.dispose);
        final notifier = container.read(settingsProvider.notifier);

        await notifier.applyServerUiPrefs(<String, dynamic>{
          'tastaturHoehe': 60,
        });

        expect(
          container.read(settingsProvider).tastaturHoehe,
          60,
          reason:
              'Die Höhe steht in ui_prefs und übersteht damit eine '
              'Neuinstallation - wie die Belegung und die Farbe.',
        );
      },
    );
  });
}
