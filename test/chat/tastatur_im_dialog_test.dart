// Die Tastatur im Dialog "Nachricht überdenken" (A1, 22.12.2026).
//
// BEFUND (Sparsamkeits-Prüfung 22.12.2026): "Die Tastatur wird auf
// BILDSCHIRM-Breite gebaut, nicht auf die ihres Platzes." Im Dialog
// ragten die äußeren Tasten 38 Pixel über den Dialog hinaus (gemessen
// bei 390x844: Kasten 2..388, Dialog-Karte 40..350). Taps auf die
// äußeren Tasten verfehlten sie, trafen die Dialog-Barriere und
// SCHLOSSEN den Dialog - hinter dem Betreiberbefund "Der
// Nachricht-überdenken-Button funktioniert nicht" steckte genau das.
//
// WAS HIER GEPRÜFT WIRD (Mess-Tests, ZAHLEN statt "sieht gut aus"):
//   (a) kein Tasten- und kein Inhaltsteil ragt über den Rahmen des
//       Dialogs hinaus - die x/y-Grenzen JEDES Teils werden gemessen,
//   (b) die äußersten Tasten sind antippbar: der Tap TRIFFT die Taste
//       ([WidgetController.hitTestWarningShouldBeFatal] macht jeden
//       verfehlten Tap tödlich) und das Zeichen landet im Feld,
//   (c) die Barriere wird von diesen Rand-Taps NICHT getroffen - der
//       Dialog bleibt offen,
//   (d) die Höhe: die Tastatur überschreitet die Dialogfläche nicht.
//
// Geprüft wird auf BEIDEN Flächen: dem Telefon (390x844, wie im Ernst-
// fall) und 800x600 (die Testfläche, auf der die alten tap()-Warnungen
// auffielen). Die Tastatur steht fest im Dialog - nur der Text darüber
// rollt (siehe lib/widgets/chat/nachricht_ueberdenken.dart).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/chat/nachricht_ueberdenken.dart';
import 'package:thestia/widgets/chat/secure_keyboard.dart';

/// Der schnelle Zwischenspeicher (der Dialog holt die Tastatur-
/// Einstellungen selbst).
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
  /// Zeigt den Dialog über den Weg der App.
  ///
  /// [tester.view.physicalSize] wird gestellt, weil `MediaQuery.sizeOf`
  /// die Größe des VIEWS liest und nicht die der Testfläche - die
  /// Dialogfläche und die Bildschirmbreite müssen zusammenpassen.
  Future<void> zeigeDialog(WidgetTester tester, Size flaeche) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = flaeche;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.binding.setSurfaceSize(flaeche);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(_Speicher()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () =>
                    frageNachrichtNach(context, text: 'Das ist der Text.'),
                child: const Text('auf'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('auf'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byType(NachrichtPruefDialog),
      findsOneWidget,
      reason: 'Der Dialog ist offen - die Messung beginnt.',
    );
  }

  /// Die Karte des Dialogs: der Rahmen, über den nichts hinausragen
  /// darf (das erste Material des AlertDialogs).
  Rect dialogKarte(WidgetTester tester) => tester.getRect(
    find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Material),
        )
        .first,
  );

  /// Der Kasten der Tastatur: das Material, das alles umschließt.
  Rect kastenRect(WidgetTester tester) {
    final materialien = find.descendant(
      of: find.byType(SecureKeyboard),
      matching: find.byType(Material),
    );
    Rect? groesster;
    for (var i = 0; i < materialien.evaluate().length; i++) {
      final rect = tester.getRect(materialien.at(i));
      if (groesster == null ||
          rect.width * rect.height > groesster.width * groesster.height) {
        groesster = rect;
      }
    }
    return groesster!;
  }

  /// Alle Teile der Tastatur, die sichtbar sind: Kasten, Tastenfelder
  /// und Werkzeug-Knöpfe (jedes Material darin).
  List<Rect> tastenTeile(WidgetTester tester) {
    final materialien = find.descendant(
      of: find.byType(SecureKeyboard),
      matching: find.byType(Material),
    );
    return [
      for (var i = 0; i < materialien.evaluate().length; i++)
        tester.getRect(materialien.at(i)),
    ];
  }

  /// Prüft: jeder gemessene Teil liegt innerhalb des Dialog-Rahmens.
  void erwarteImDialog(List<Rect> teile, Rect karte, String flaeche) {
    for (final rect in teile) {
      expect(
        rect.left,
        greaterThanOrEqualTo(karte.left),
        reason:
            'A1: nichts ragt über den Dialog hinaus ($flaeche). Gemessen: '
            '$rect, Dialog-Karte: $karte.',
      );
      expect(
        rect.right,
        lessThanOrEqualTo(karte.right),
        reason: 'A1: rechts gilt dasselbe ($flaeche). Gemessen: $rect.',
      );
      expect(
        rect.top,
        greaterThanOrEqualTo(karte.top),
        reason:
            'A1: die Höhe überschreitet die Dialogfläche nicht ($flaeche). '
            'Gemessen: $rect.',
      );
      expect(
        rect.bottom,
        lessThanOrEqualTo(karte.bottom),
        reason:
            'A1: die Höhe überschreitet die Dialogfläche nicht ($flaeche). '
            'Gemessen: $rect.',
      );
    }
  }

  group('Die Tastatur im Dialog (390x844)', () {
    testWidgets('kein Teil ragt über den Dialog hinaus (x/y-Grenzen)', (
      tester,
    ) async {
      await zeigeDialog(tester, const Size(390, 844));
      final karte = dialogKarte(tester);
      erwarteImDialog(tastenTeile(tester), karte, '390x844');

      // DER RAHMEN IST DIE GRENZE (A1): die Tastatur zeichnet nichts
      // über die Box hinaus, die sie nach außen meldet.
      final box = tester.getRect(find.byType(SecureKeyboard));
      final kasten = kastenRect(tester);
      expect(kasten.left, greaterThanOrEqualTo(box.left));
      expect(kasten.right, lessThanOrEqualTo(box.right));
      expect(kasten.top, greaterThanOrEqualTo(box.top));
      expect(kasten.bottom, lessThanOrEqualTo(box.bottom));

      // Die feste Höhe bleibt (358 über alle Modi).
      expect(
        box.height,
        closeTo(358, 0.5),
        reason: 'NUTZERBEFUND 20.12.2026: die Höhe steht fest.',
      );
    });

    testWidgets('die äußersten Tasten sind antippbar - die Barriere nicht', (
      tester,
    ) async {
      await zeigeDialog(tester, const Size(390, 844));

      // Jeder verfehlte Tap lässt den Test SOFORT scheitern - genau
      // das war der Fehler von A1 (die äußersten Tasten lagen außerhalb
      // des Dialogs, warnIfMissed meldete, der Tap traf die Barriere).
      WidgetController.hitTestWarningShouldBeFatal = true;
      addTearDown(() {
        WidgetController.hitTestWarningShouldBeFatal = false;
      });

      // Die äußersten Tasten: links q/a/y, rechts ü/ä, dazu die erste
      // und die letzte Ziffer der Zahlenreihe.
      const reihe = <String>['1', 'q', 'a', 'y', 'ü', 'ä', '0'];
      for (final zeichen in reihe) {
        await tester.tap(
          find.descendant(
            of: find.byType(SecureKeyboard),
            matching: find.text(zeichen),
          ),
        );
        await tester.pump();
      }

      // DER TAP TRIFFT DIE TASTE: das Zeichen steht im Feld.
      final feld = tester.widget<TextField>(
        find.descendant(
          of: find.byType(NachrichtPruefDialog),
          matching: find.byType(TextField),
        ),
      );
      expect(
        feld.controller!.text,
        reihe.join(),
        reason:
            'Jeder Tap hat seine Taste getroffen - vorher verfehlten die '
            'Taps der äußeren Tasten sie und trafen die Barriere.',
      );

      // UND DIE BARRIERE BLEIBT UNBERÜHRT: der Dialog steht noch, kein
      // Rand-Tap hat ihn geschlossen.
      expect(
        find.byType(NachrichtPruefDialog),
        findsOneWidget,
        reason:
            'Die Rand-Taps dürfen die Dialog-Barriere nicht treffen - '
            'sonst verschwindet der Dialog mitten im Tippen.',
      );
    });
  });

  group('Die Tastatur im Dialog bei 800x600', () {
    // DIE FLÄCHE, AUF DER DIE ALTEN WARNUNGEN AUFFIELEN: der
    // Attrappen-Test test/settings/whats_new_und_pruefung_test.dart
    // lief ohne eigene Fläche auf 800x600 - hier ragten die Tasten
    // 38 Pixel über den Dialog (Karte 40..760, Kasten 2..798).
    testWidgets('kein Teil ragt über den Dialog hinaus (x/y-Grenzen)', (
      tester,
    ) async {
      await zeigeDialog(tester, const Size(800, 600));
      final karte = dialogKarte(tester);
      erwarteImDialog(tastenTeile(tester), karte, '800x600');

      final box = tester.getRect(find.byType(SecureKeyboard));
      final kasten = kastenRect(tester);
      expect(kasten.left, greaterThanOrEqualTo(box.left));
      expect(kasten.right, lessThanOrEqualTo(box.right));
      expect(kasten.top, greaterThanOrEqualTo(box.top));
      expect(kasten.bottom, lessThanOrEqualTo(box.bottom));
    });

    testWidgets('die äußersten Tasten sind antippbar - die Barriere nicht', (
      tester,
    ) async {
      await zeigeDialog(tester, const Size(800, 600));
      WidgetController.hitTestWarningShouldBeFatal = true;
      addTearDown(() {
        WidgetController.hitTestWarningShouldBeFatal = false;
      });

      const reihe = <String>['q', 'a', 'ü', 'ä'];
      for (final zeichen in reihe) {
        await tester.tap(
          find.descendant(
            of: find.byType(SecureKeyboard),
            matching: find.text(zeichen),
          ),
        );
        await tester.pump();
      }
      final feld = tester.widget<TextField>(
        find.descendant(
          of: find.byType(NachrichtPruefDialog),
          matching: find.byType(TextField),
        ),
      );
      expect(feld.controller!.text, reihe.join());
      expect(find.byType(NachrichtPruefDialog), findsOneWidget);
    });
  });
}
