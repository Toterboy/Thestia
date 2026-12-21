// Die Modell-Namen: kürzen und umbenennen (NUTZERWUNSCH 21.12.2026).
//
// DER NUTZERWUNSCH: "Lange Dateinamen KÜRZEN - für ALLE importierten
// Modelle: 'LFM3-VL-2B-Q4_K_M.bin.gguf' -> 'LFM3-VL-2B' (Quantisierung,
// Dateienden, Unterstriche-Punkte raus). Gemma 4 E2B zeigt sich schon
// richtig - das Verfahren muss für alle Modelle gelten … Auch im
// Chat-Absender (Blasen) und in der Auswahl nutzen. Minus-Zeichen im
// Namen dürfen bleiben (nicht zu sehr modifizieren)." Und: "MODELL
// UMBENENNEN: kleines STIFT-SYMBOL in der Modelauswahl … Tippen
// öffnen Eingabe-Dialog (L10n DE+EN) - der eigene Name ersetzt den
// Dateinamen in der Anzeige (und bleibt gespeichert, pro
// Modell/Datei). Der ursprüngliche Dateiname darf als kleine
// Zusatzzeile sichtbar bleiben."
//
// WAS HIER GEPRÜFT WIRD:
//   * die KÜRZUNGSREGEL an echten Beispielnamen (die Liste unten),
//   * die REIHENFOLGE der Anzeige: eigener Name, dann Katalog-Name,
//     dann gekürzter Dateiname,
//   * das UMBENENNEN über das Stift-Symbol mit seinem Eingabe-Dialog,
//   * die PERSISTENZ: der eigene Name bleibt pro Modell/Datei
//     gespeichert und überlebt das Neuladen der Liste.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_auswahl_sheet.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_umbenennen.dart';

import 'ki_chat_test_helfer.dart';

void main() {
  group('Die Kürzungsregel', () {
    test('echte Beispielnamen werden gekürzt (Beispielliste)', () {
      // DER WEG (siehe sanctuaryKurzName): Dateienden weg, ab der
      // ersten Quantisierungs-Marke abschneiden, übrige Trennzeichen
      // freundlich vereinheitlichen (der Punkt zwischen Ziffern und
      // die Minus-Zeichen bleiben).
      const liste = <(String, String)>[
        // Der Beispielfall aus dem Nutzerwunsch.
        ('LFM3-VL-2B-Q4_K_M.bin.gguf', 'LFM3-VL-2B'),
        // Quantisierung als große oder kleine Schreibweise.
        ('LFM3-VL-2B-q4_k_m.gguf', 'LFM3-VL-2B'),
        ('LFM3-VL-2B-Q8_0.GGUF', 'LFM3-VL-2B'),
        // Unterstriche im Namen werden zu Bindestrichen.
        ('LFM3_VL_2B_IQ3_XXS.gguf', 'LFM3-VL-2B'),
        // Unsortierte Ausgaben (UD-Präfix) und andere Marken.
        ('LFM-3-VL-2B-UD-Q4_K_XL.gguf', 'LFM-3-VL-2B'),
        ('phi-4-mini-f16.gguf', 'phi-4-mini'),
        ('phi-4-mini-BF16.gguf', 'phi-4-mini'),
        // Minus-Zeichen UND Punkte zwischen Ziffern bleiben.
        ('Llama-3.2-1B-Q8_0.gguf', 'Llama-3.2-1B'),
        ('Qwen3.5-4B-Instruct-Q5_K_M.gguf', 'Qwen3.5-4B-Instruct'),
        ('spark-x2.5-1.7b-q4_k_m.gguf', 'spark-x2.5-1.7b'),
        (
          'DeepSeek-R1-Distill-Qwen-7B-Q3_K_S.bin.gguf',
          'DeepSeek-R1-Distill-Qwen-7B',
        ),
        // Punkte und Unterstriche im Namen werden zu Bindestrichen.
        ('mein_modell.v2.gguf', 'mein-modell-v2'),
        // Nur eine Quantisierung in der Datei: der Notfall behält den
        // Namen ohne Endung.
        ('Q4_K_M.gguf', 'Q4_K_M'),
      ];
      for (final (datei, erwartet) in liste) {
        expect(sanctuaryKurzName(datei), erwartet, reason: 'Beispiel "$datei"');
      }
    });

    test('die Anzeige folgt der Reihenfolge: eigen, Katalog, gekürzt', () {
      // 1. DER EIGENE NAME gewinnt.
      final eigen = testModell('gemma-4-e2b-it-q4_k_m.gguf')
          .mitName('Mein Schatz');
      expect(eigen.anzeigeName, 'Mein Schatz');

      // 2. DER KATALOG-NAME (wiedererkannte Empfehlung).
      final katalog = testModell('gemma-4-e2b-it-q4_k_m.gguf');
      expect(katalog.anzeigeName, 'Gemma 4 E2B');

      // 3. DER GEKÜRZTE DATEINAME für alles andere.
      final fremd = testModell('LFM3-VL-2B-Q4_K_M.bin.gguf');
      expect(
        fremd.anzeigeName,
        sanctuaryKurzName('LFM3-VL-2B-Q4_K_M.bin.gguf'),
      );
      expect(fremd.anzeigeName, 'LFM3-VL-2B');

      // EIN LEERER eigener Name zählt nicht (die gewöhnliche Anzeige
      // bleibt).
      expect(testModell('zwei.gguf').mitName('  ').anzeigeName, 'zwei');
    });
  });

  group('Das Umbenennen', () {
    testWidgets('das Stift-Symbol öffnet den Eingabe-Dialog', (tester) async {
      await baueKiChat(tester);
      // DAS BLATT AUS DER KOPFZEILE (Modell und Rolle).
      await tester.tap(find.byTooltip('Modell oder Rolle wechseln'));
      await tester.pumpAndSettle();
      expect(find.byType(SanctuaryAuswahlSheet), findsOneWidget);

      // DAS STIFT-SYMBOL (NUTZERWUNSCH 21.12.2026).
      expect(find.byTooltip('Modell umbenennen'), findsOneWidget);
      await tester.tap(find.byTooltip('Modell umbenennen'));
      await tester.pumpAndSettle();

      // DER DIALOG: Eingabefeld, der Dateiname als Zusatzzeile, zwei
      // Wege heraus (L10n DE+EN, siehe check_parity).
      expect(find.byType(SanctuaryUmbenennenDialog), findsOneWidget);
      expect(find.text('Modell umbenennen'), findsWidgets);
      expect(find.text('Eigener Name'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SanctuaryUmbenennenDialog),
          matching: find.text('Datei: gemma-4-e2b-it-q4_k_m.gguf'),
        ),
        findsOneWidget,
        reason: 'Der Dateiname bleibt als kleine Zusatzzeile sichtbar.',
      );
      expect(find.text('Abbrechen'), findsOneWidget);
      expect(find.text('Speichern'), findsOneWidget);
    });

    testWidgets('der eigene Name ersetzt den Dateinamen - und bleibt '
        'gespeichert', (tester) async {
      final speicher = TestSpeicher();
      final container = await baueKiChat(
        tester,
        modelle: <SanctuaryModell>[testModell('gemma-4-e2b-it-q4_k_m.gguf')],
        speicher: speicher,
      );

      await tester.tap(find.byTooltip('Modell oder Rolle wechseln'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Modell umbenennen'));
      await tester.pumpAndSettle();

      // TIPPEN UND SPEICHERN (das Feld des Dialogs - im Chat liegt
      // noch das Eingabefeld).
      await tester.enterText(
        find.descendant(
          of: find.byType(SanctuaryUmbenennenDialog),
          matching: find.byType(TextField),
        ),
        'Mein Schatz',
      );
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      // DIE ANZEIGE: der eigene Name steht in der Zeile, die Datei
      // bleibt als kleine Zusatzzeile sichtbar (Hilfe beim
      // Wiedererkennen).
      expect(find.text('Mein Schatz'), findsOneWidget);
      expect(find.text('Datei: gemma-4-e2b-it-q4_k_m.gguf'), findsOneWidget);

      // GESPEICHERT (pro Modell/Datei): der Schlüssel hängt am
      // Dateinamen.
      expect(
        speicher.daten['sanctuary.modellName.gemma-4-e2b-it-q4_k_m.gguf'],
        'Mein Schatz',
      );

      // UND BLEIBT: das Neuladen der Liste holt den Namen wieder.
      final merker = container.read(sanctuaryModelleProvider.notifier);
      await merker.laden();
      await tester.pump();
      expect(
        container.read(sanctuaryModelleProvider).single.anzeigeName,
        'Mein Schatz',
      );
    });

    testWidgets('ein leerer Name setzt zurück auf die gewöhnliche Anzeige', (
      tester,
    ) async {
      final speicher = TestSpeicher();
      speicher.daten['sanctuary.modellName.gemma-4-e2b-it-q4_k_m.gguf'] =
          'Alter Name';
      await baueKiChat(
        tester,
        modelle: <SanctuaryModell>[testModell('gemma-4-e2b-it-q4_k_m.gguf')],
        speicher: speicher,
      );

      await tester.tap(find.byTooltip('Modell oder Rolle wechseln'));
      await tester.pumpAndSettle();
      expect(find.text('Alter Name'), findsOneWidget);
      await tester.tap(find.byTooltip('Modell umbenennen'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(
          of: find.byType(SanctuaryUmbenennenDialog),
          matching: find.byType(TextField),
        ),
        '',
      );
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      // ZURÜCK auf den Katalog-Namen, der eigene Name ist weg.
      expect(find.text('Alter Name'), findsNothing);
      expect(find.text('Gemma 4 E2B'), findsWidgets);
      expect(
        speicher.daten.containsKey(
          'sanctuary.modellName.gemma-4-e2b-it-q4_k_m.gguf',
        ),
        isFalse,
      );
    });
  });
}
