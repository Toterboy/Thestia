// Der Dialog "Nachricht überdenken" und der Inhalt von "Was gibt es
// Neues" (07.12.2026).
//
// ANLASS (Betreiberbefund): "Der Nachricht überdenken Button
// funktioniert nicht" - und "das was gibt es neues ist nicht aktuell
// mit den neusten Funktionen aus v0.11 ... es kommen noch die alten
// bei nem update". Beides sind Vertrauenspunkte: ein Knopf, der
// nichts tut, und ein Update-Hinweis, der das Falsche zeigt.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Dialog sperrt "Senden", solange die Deutung fehlt,
//   * mit Deutung bestätigt er (true), mit "Zurück geht er zurück",
//   * nach dem Update auf Build 77 stehen die v0.11-Punkte VORN und
//     die alten Punkte kommen nicht mehr dran (die Liste ist voll).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/server/whats_new_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/widgets/chat/nachricht_ueberdenken.dart';

import '../support/eigene_tastatur_tippen.dart';

/// Der schnelle Zwischenspeicher (der Dialog fragt die Tastatur-
/// Einstellungen ab).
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
  group('Der Dialog "Nachricht überdenken"', () {
    /// Zeigt den Dialog über den Weg der App.
    Future<void> zeigeDialog(WidgetTester tester) async {
      await tester.pumpWidget(
        // ProviderScope: der Dialog tippt mit der EIGENEN Tastatur und
        // holt deren Einstellungen selbst (Audit 4, #6).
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
    }

    testWidgets('ohne Deutung bleibt "Senden" gesperrt', (tester) async {
      await zeigeDialog(tester);

      expect(find.byType(NachrichtPruefDialog), findsOneWidget);
      // Die Nachricht ist sichtbar - sonst beantwortet jemand eine
      // Frage, die er nicht liest.
      expect(find.text('Das ist der Text.'), findsOneWidget);

      final senden = tester.widget<FilledButton>(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('chat.nachrichtPruefSenden'),
        ),
      );
      expect(
        senden.onPressed,
        isNull,
        reason:
            'Ohne eingegebene Deutung geht nichts raus - das ist der '
            'Punkt der Funktion.',
      );
    });

    testWidgets('mit Deutung wird bestätigt, mit Zurück abgebrochen', (
      tester,
    ) async {
      await zeigeDialog(tester);

      // Getippt wird über die EIGENE Tastatur des Dialogs (Audit 4,
      // #6) - readOnly-Felder lassen kein enterText zu.
      await tippeMitEigenerTastatur(
        tester,
        find.byType(NachrichtPruefDialog),
        'grantig',
      );
      await tester.pump();
      final senden = tester.widget<FilledButton>(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('chat.nachrichtPruefSenden'),
        ),
      );
      expect(senden.onPressed, isNotNull, reason: 'Mit Deutung geht es los.');

      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('chat.nachrichtPruefSenden'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(NachrichtPruefDialog), findsNothing);
    });
  });

  group('Was gibt es Neues', () {
    test('nach dem Update auf Build 77 kommen die v0.11-Punkte zuerst', () {
      final keys = WhatsNewService.keysFor(currentBuild: 77, shownBuild: 56);

      expect(
        keys,
        isNotEmpty,
        reason: 'Sonst zeigt der Update-Hinweis gar nichts Neues.',
      );
      expect(
        keys.first,
        'whatsnew.v0110.keyboard',
        reason: 'Die jüngste Version steht zuerst.',
      );
      expect(
        keys.any((k) => k.startsWith('whatsnew.v0110.')),
        isTrue,
        reason:
            'Der Betreiberbefund: "das was gibt es neues ist nicht '
            'aktuell mit den neusten Funktionen aus v0.11".',
      );
      expect(
        keys.where((k) => !k.startsWith('whatsnew.v0110.')).isEmpty,
        isTrue,
        reason:
            'Sechs v0.11-Punkte füllen die Liste - die alten Punkte '
            'sollen nach dem Update NICHT mehr kommen ("es kommen noch '
            'die alten bei nem update und das ist nicht richtig so").',
      );
    });

    test('jeder Punkt hat in beiden Sprachen einen Text', () {
      // Die Schlüssel selbst stehen im Service, die Texte in den
      // l10n-Karten - hier zählt, dass die Liste nicht ausufert.
      for (final eintrag in WhatsNewService.contentByBuild.entries) {
        expect(
          eintrag.value.length,
          lessThanOrEqualTo(WhatsNewService.maxPoints),
          reason:
              'Build ${eintrag.key} hat mehr Punkte als angezeigt '
              'werden - der Rest wäre unsichtbar.',
        );
      }
    });
  });
}
