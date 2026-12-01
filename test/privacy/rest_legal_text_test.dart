// Der Rechtstext-Bildschirm (Datenschutz, Nutzungsbedingungen).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/privacy/legal_text_screen.dart offene Zeilen - und zwar
// genau die Bausteine, die nicht in jedem Text vorkommen: die
// Überschrift dritten Grades und die Tabellen der
// Datenschutzerklärung (wer, was, Zweck, Dauer).
//
// DER GRUND: Die Tabellen sind DSGVO-Inhalt - sie nennen Zweck und
// Speicherdauer je Datensatz. Der Bildschirm zeigt jede Zeile als
// Karte mit beschrifteten Feldern. Fällt die Beschriftung aus (oder
// wird eine Zeile mit fremder Kopfzeile verschmolzen), steht im
// schlimmsten Fall eine Dauer ohne Angabe, WOFÜR sie gilt - genau der
// Text, den die Erklärung liefern muss.
//
// DER WEG: Der Bildschirm bekommt die Blöcke direkt übergeben (so
// wie ihn die Datenschutz- und die Bedingungs-Seite benutzen). Der
// Test baut die Blöcke selbst - damit sind Tabellen MIT und OHNE
// Kopfzeile steuerbar, was die echten Texte nicht hergeben.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Überschriften (h1 bis h3) werden ohne Markdown-Zeichen
//     angezeigt,
//   * eine Tabellenzeile zeigt ihren Titel und die Felder mit
//     Spaltenbeschriftung ("Zweck: ..."),
//   * fehlt die Beschriftung, steht der Wert allein da (ohne
//     leere ":-Klammern"),
//   * eine leere Tabelle stört nicht.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/generated/privacy_policy_blocks.dart';
import 'package:thestia/screens/privacy/legal_text_screen.dart';

/// Findet gerichteten Text (die Absätze sind `Text.rich`).
Finder satz(String teilstueck) => find.byWidgetPredicate(
  (widget) =>
      widget is RichText && widget.text.toPlainText().contains(teilstueck),
);

void main() {
  /// Baut den Bildschirm mit den Blöcken.
  Future<void> zeigeText(
    WidgetTester tester,
    List<PrivacyBlock> bloecke,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LegalTextScreen(
          title: 'Prüftext',
          blocks: bloecke,
          footer: const SizedBox(height: 8, child: Text('Fußzeile')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  group('Die Überschriften', () {
    testWidgets('stehen ohne Markdown-Zeichen da', (tester) async {
      await zeigeText(tester, const [
        PrivacyBlock('h1', '**Erster Abschnitt**'),
        PrivacyBlock('h2', '**Zweiter Abschnitt**'),
        PrivacyBlock('h3', '**Dritter Abschnitt**'),
        PrivacyBlock('li', 'Ein Punkt in der Liste'),
        PrivacyBlock('p', 'Ein gewöhnlicher Absatz.'),
      ]);

      expect(tester.takeException(), isNull);
      // Die Sterne sind Auszeichnung, kein Text - sie dürfen nicht
      // sichtbar sein.
      expect(find.text('Erster Abschnitt'), findsOneWidget);
      expect(find.text('Zweiter Abschnitt'), findsOneWidget);
      expect(find.text('Dritter Abschnitt'), findsOneWidget);
      expect(find.textContaining('**'), findsNothing);

      // Und die Blöcke darunter.
      expect(satz('Ein Punkt in der Liste'), findsOneWidget);
      expect(satz('Ein gewöhnlicher Absatz.'), findsOneWidget);
    });
  });

  group('Die Tabellen', () {
    testWidgets('eine Zeile zeigt Titel und beschriftete Felder', (
      tester,
    ) async {
      await zeigeText(tester, const [
        PrivacyBlock(
          'table_head',
          '',
          cells: ['Daten', 'Zweck', 'Grundlage', 'Dauer'],
        ),
        PrivacyBlock(
          'table',
          '',
          cells: [
            'E-Mail-Adresse',
            'Kontoverwaltung',
            'Art. 6 Abs. 1 lit. b',
            '24 Monate',
          ],
        ),
      ]);

      expect(tester.takeException(), isNull);
      // DER TITEL: Die erste Spalte ist die Überschrift der Karte.
      expect(find.text('E-Mail-Adresse'), findsOneWidget);
      // DIE FELDER: Jede weitere Spalte trägt den Namen ihrer Spalte -
      // sonst stünde eine Dauer ohne Angabe, wofür sie gilt.
      expect(satz('Zweck: Kontoverwaltung'), findsOneWidget);
      expect(satz('Grundlage: Art. 6 Abs. 1 lit. b'), findsOneWidget);
      expect(satz('Dauer: 24 Monate'), findsOneWidget);
    });

    testWidgets('ohne Beschriftung steht der Wert allein da', (tester) async {
      await zeigeText(tester, const [
        PrivacyBlock('table_head', '', cells: ['Daten', '', '']),
        PrivacyBlock('table', '', cells: ['Anrede', 'Nur der Wert']),
      ]);

      expect(tester.takeException(), isNull);
      expect(find.text('Anrede'), findsOneWidget);
      expect(
        satz('Nur der Wert'),
        findsOneWidget,
        reason:
            'Ohne Spaltenname muss der Wert allein stehen - ein '
            'leeres ":" vor dem Wert wäre Unsinn.',
      );
      expect(satz(': Nur der Wert'), findsNothing);
    });

    testWidgets('eine leere Tabelle stört nicht', (tester) async {
      await zeigeText(tester, const [
        PrivacyBlock('table_head', '', cells: ['Daten']),
        PrivacyBlock('table', ''),
      ]);

      expect(tester.takeException(), isNull);
      expect(find.text('Prüftext'), findsOneWidget);
    });
  });
}
