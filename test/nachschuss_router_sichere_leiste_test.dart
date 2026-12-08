// Die sichere Eingabeleiste: Eingabe ohne Cursor, Zwischenablage und
// Hardwaretastatur.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/widgets/chat/secure_composer.dart 12 offene Zeilen. Es sind die
// Fälle, in denen der Nutzer KEINEN Cursor hat (direkt nach dem
// Leeren), das Einfügen aus der Zwischenablage und die beiden
// Hardwaretasten "Rücktaste" und "Enter".
//
// DER GRUND: Die Leiste ist bewusst readOnly - die Zeichen kommen aus
// der eigenen Tastatur oder als Tastenereignis. Fällt einer dieser
// Wege aus, schreibt der Nutzer etwas und es passiert nichts - ohne
// dass eine Fehlermeldung kommt.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein Zeichen wird auch OHNE Cursor an den Text angehängt,
//   * das Löschen ohne Markierung nimmt das letzte Zeichen,
//   * die Zwischenablage wird gelesen und eingefügt,
//   * die Rücktaste der Hardwaretastatur löscht,
//   * Enter der Hardwaretastatur führt einen Umbruch ein.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/chat/secure_composer.dart';
import 'package:thestia/widgets/chat/secure_keyboard.dart';

/// Der Speicher im RAM (der Composer liest die Einstellungen daraus).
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

/// Die Leiste im Test.
Widget hause(TextEditingController controller, {bool enterSends = false}) {
  return ProviderScope(
    overrides: <Override>[localStorageProvider.overrideWithValue(_Speicher())],
    child: MaterialApp(
      home: Scaffold(
        body: SecureComposer(
          controller: controller,
          onSend: () {},
          enterSends: enterSends,
        ),
      ),
    ),
  );
}

void main() {
  /// Meldet der Test eine Zwischenablage mit [text]?
  void meldeZwischenablage(String? text) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (anfrage) async {
          if (anfrage.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': text};
          }
          if (anfrage.method == 'Clipboard.hasData') {
            return <String, dynamic>{'text': text != null};
          }
          return null;
        });
  }

  tearDown(() {
    // DER AUFRÄUMER: die Kanal-Antwort gehört nicht in den nächsten Test.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  group('Die Eingabe der eigenen Tastatur', () {
    testWidgets('Rücktaste löscht ein Emoji als Ganzes (B4)', (tester) async {
      final controller = TextEditingController();
      await tester.pumpWidget(hause(controller));
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();

      // Ein Emoji sind ZWEI UTF-16-Einheiten (Surrogate-Paar).
      controller.text = 'Hi\u{1F600}';
      controller.selection = TextSelection.collapsed(
        offset: controller.text.length,
      );
      await tester.pump();

      await tester.tap(find.byIcon(Icons.backspace_outlined));
      await tester.pump();

      expect(
        controller.text,
        'Hi',
        reason:
            'QUALITÄTS-BOGEN (08.12.2026, B4): Eine einzelne UTF-16-'
            'Einheit zu löschen hinterließ eine Surrogate-Hälfte - das '
            'Feld zeigt "?" und beim Senden entsteht ein Ersatzzeichen.',
      );
    });

    testWidgets('ein Zeichen ohne Cursor wird angehängt', (tester) async {
      final controller = TextEditingController();
      await tester.pumpWidget(hause(controller));

      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(find.byType(SecureKeyboard), findsOneWidget);

      // DER OHNE-CURSOR-FALL: die Tastatur ist offen, das Feld hat
      // aber keinen Fokus mehr - dann setzt das Framework keine
      // Markierung nach, und genau diesen Zustand prüft die Leiste.
      // (Der kurze Weg `controller.clear()` setzt den Cursor selbst
      // auf 0 - deshalb wird hier der Wert ohne Markierung gesetzt.)
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      controller.value = const TextEditingValue();
      await tester.pump();
      expect(
        controller.value.selection.isValid,
        isFalse,
        reason: 'Ohne Fokus bleibt die ungültige Markierung stehen.',
      );

      await tester.tap(find.text('h'));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        controller.text,
        'h',
        reason:
            'Ohne Cursor muss das Zeichen hinten angehängt werden - '
            'sonst tippt der Nutzer und der Text bleibt leer.',
      );
      controller.dispose();
    });

    testWidgets('Löschen ohne Markierung nimmt das letzte Zeichen', (
      tester,
    ) async {
      final controller = TextEditingController();
      await tester.pumpWidget(hause(controller));

      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();

      // Text OHNE Markierung - genau dieser Fall war unbedeckt. Mit
      // Fokus würde das Framework den Cursor nachlegen; ohne Fokus
      // bleibt die Markierung ungültig.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      controller.value = const TextEditingValue(text: 'Hall');
      await tester.pump();
      expect(
        controller.value.selection.isValid,
        isFalse,
        reason: 'Ohne Fokus bleibt die ungültige Markierung stehen.',
      );

      await tester.tap(find.byIcon(Icons.backspace_outlined));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        controller.text,
        'Hal',
        reason:
            'Ohne Markierung muss das LETZTE Zeichen weg - sonst bleibt '
            'die Rücktaste wirkungslos.',
      );
      controller.dispose();
    });

    testWidgets('die Zwischenablage wird eingefügt', (tester) async {
      meldeZwischenablage('Aus der Zwischenablage');
      final controller = TextEditingController(text: 'Vorher: ');
      await tester.pumpWidget(hause(controller));

      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.content_paste_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(
        controller.text,
        'Vorher: Aus der Zwischenablage',
        reason:
            'Das Einfügen ist die einzige Möglichkeit, Text zu '
            'übernehmen - das Feld ist sonst read-only.',
      );
      controller.dispose();
    });
  });

  group('Die Hardwaretastatur', () {
    testWidgets('die Rücktaste löscht das letzte Zeichen', (tester) async {
      final controller = TextEditingController();
      await tester.pumpWidget(hause(controller));

      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();

      controller.value = const TextEditingValue(
        text: 'Hall',
        selection: TextSelection.collapsed(offset: 4),
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        controller.text,
        'Hal',
        reason:
            'Eine Tastatur am Gerät muss weiterhin funktionieren - '
            'das Feld ist read-only, die Tasten laufen hier über.',
      );
      controller.dispose();
    });

    testWidgets('Enter führt einen Umbruch ein', (tester) async {
      final controller = TextEditingController();
      await tester.pumpWidget(hause(controller));

      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();

      controller.value = const TextEditingValue(
        text: 'Zeile eins',
        selection: TextSelection.collapsed(offset: 10),
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        controller.text,
        'Zeile eins\n',
        reason:
            'Enter muss einen Umbruch einfügen - mit "Enter sendet" '
            'würde derselbe Knopf die Nachricht abschicken.',
      );
      controller.dispose();
    });
  });
}
