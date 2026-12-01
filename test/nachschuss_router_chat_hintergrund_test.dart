// Die Chat-Hintergründe: eigenes Bild und Muster.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/utils/chat/chat_backgrounds.dart 14 offene Zeilen - der ganze
// Zweig des EIGENEN HINTERGRUNDS war ungetestet.
//
// DER GRUND: Ein Hintergrundbild kommt aus den Einstellungen, die sich
// importieren lassen. Läuft dort ein beliebiger Dateipfad ein, würde
// die App eine fremde Datei (z. B. einen Screenshot) im Chat zeigen.
// Genau davor schützt die Prüfung "liegt die Datei DIREKT im
// App-Verzeichnis und heißt sie genau richtig?".
//
// WAS HIER GEPRÜFT WIRD:
//   * ein fremder Pfad zeigt gar nichts (kein fremdes Bild),
//   * der eigene Pfad zeigt das Bild mit Überlagerung,
//   * der Pfad darf nicht mit ".." aus dem Verzeichnis ausbrechen,
//   * "ohne Hintergrund" und eigene Auswahl ohne Datei bleiben leer.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/utils/chat/chat_backgrounds.dart';

/// Ein echtes, winziges PNG (1x1 Pixel) - der Bilddekoder liest es
/// fehlerfrei, egal wie die Datei heißt.
final List<int> _kleinesPng = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
  0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
  0x89, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9c, 0x63, 0xf8, 0xcf, 0xc0, 0xf0,
  0x1f, 0x00, 0x05, 0x00, 0x01, 0xff, 0x89, 0x99,
  0x3d, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e,
  0x44, 0xae, 0x42, 0x60, 0x82,
];

void main() {
  late Directory ordner;
  late Directory ordnerOhneBild;

  setUpAll(() async {
    // DER APP-ORDNER IM TEST: der Dienst bindet ihn beim Start ein -
    // hier stellt der Test ihn bereit.
    ordner = await Directory.systemTemp.createTemp('thesia_chatbg');
    ChatBackgrounds.bindAppDocsDir(ordner.path);
    final datei = File(
      '${ordner.path}${Platform.pathSeparator}chat_bg_custom.jpg',
    );
    await datei.writeAsBytes(_kleinesPng);
    // DER LEERE ORDNER: Die Datei fehlt dort - der Bildleser meldet
    // einen Fehler, und der Rückfall der Leiste wird sichtbar.
    ordnerOhneBild = await Directory.systemTemp.createTemp(
      'thesia_chatbg_leer',
    );
  });

  tearDownAll(() async {
    for (final ordner in <Directory>[ordner, ordnerOhneBild]) {
      try {
        if (ordner.existsSync()) {
          await ordner.delete(recursive: true);
        }
      } catch (e) {
        // DER SPUR: Ein lesender Prozess hält die Datei noch - der
        // Temp-Ordner wird ohnehin vom System irgendwann geräumt.
        debugPrint('[ChatHintergrund] Temp-Ordner blieb liegen: $e');
      }
    }
    ChatBackgrounds.bindAppDocsDir(ordner.path);
  });

  /// Zeigt den Hintergrund im Test.
  Future<void> zeige(
    WidgetTester tester, {
    required String id,
    String? pfad,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatBackgroundView(backgroundId: id, customPath: pfad),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  }

  group('Das eigene Hintergrundbild', () {
    testWidgets('liegt im App-Ordner und wird angezeigt', (tester) async {
      await zeige(
        tester,
        id: ChatBackgrounds.custom,
        pfad: '${ordner.path}${Platform.pathSeparator}chat_bg_custom.jpg',
      );

      final bilder = find.descendant(
        of: find.byType(ChatBackgroundView),
        matching: find.byType(Image),
      );
      expect(
        bilder,
        findsOneWidget,
        reason:
            'Das eigene Bild muss erscheinen - sonst bleibt der '
            'Hintergrund leer, obwohl der Nutzer einen gewählt hat.',
      );
      final bild = tester.widget<Image>(bilder);
      // DER RÜCKBAU: cacheWidth wickelt das FileImage in ein
      // ResizeImage ein - darunter muss die Datei stehen.
      expect(bild.image, isA<ResizeImage>());
      final dateiBild = (bild.image as ResizeImage).imageProvider;
      expect(dateiBild, isA<FileImage>());
      expect(
        (dateiBild as FileImage).file.path,
        contains('chat_bg_custom.jpg'),
      );
      // Die Überlagerung für die Lesbarkeit steht darüber.
      expect(
        find.descendant(
          of: find.byType(ChatBackgroundView),
          matching: find.byType(Stack),
        ),
        findsOneWidget,
      );
    });

    testWidgets('ein fremder Ordner bleibt leer', (tester) async {
      await zeige(
        tester,
        id: ChatBackgrounds.custom,
        pfad:
            '${ordner.path}${Platform.pathSeparator}fremd${Platform.pathSeparator}chat_bg_custom.jpg',
      );

      expect(
        find.byType(Image),
        findsNothing,
        reason:
            'Eine fremde Datei darf nicht als Hintergrund erscheinen - '
            'davor schützt die Pfadprüfung.',
      );
      expect(
        find.descendant(
          of: find.byType(ChatBackgroundView),
          matching: find.byType(SizedBox),
        ),
        findsOneWidget,
        reason: 'Der Bildschirm bleibt leer statt ein Bild zu zeigen.',
      );
    });

    testWidgets('ein Ausbruch mit .. wird nicht durchgelassen', (tester) async {
      // DER WEG: Der Pfad steigt aus dem App-Ordner aus und landet in
      // einem fremden Verzeichnis - die Normalisierung löst ".." auf,
      // damit der Vergleich das erkennt.
      await zeige(
        tester,
        id: ChatBackgrounds.custom,
        pfad:
            '${ordner.path}${Platform.pathSeparator}..${Platform.pathSeparator}fremd${Platform.pathSeparator}chat_bg_custom.jpg',
      );

      expect(
        find.byType(Image),
        findsNothing,
        reason:
            'Ein Pfad mit ".." darf das Verzeichnis nicht verlassen - '
            'sonst lädt ein importierter Einstellungs-Wert fremde Dateien.',
      );
    });

    testWidgets('ein .. INNERHALB des Ordners wird aufgelöst', (tester) async {
      // DER WEG: "fremd/.." führt wieder in den App-Ordner zurück -
      // die Auflösung erkennt, dass es dieselbe Datei ist. Ohne die
      // Auflösung wäre der Ordnervergleich eine Zeichenkette und der
      // Ordner "fremd" würde fälschlich zählen.
      await zeige(
        tester,
        id: ChatBackgrounds.custom,
        pfad:
            '${ordner.path}${Platform.pathSeparator}fremd${Platform.pathSeparator}..${Platform.pathSeparator}chat_bg_custom.jpg',
      );

      expect(
        find.byType(Image),
        findsOneWidget,
        reason:
            'Der aufgelöste Pfad zeigt wieder auf die eigene Datei - '
            'die muss erscheinen.',
      );
    });

    testWidgets('ein eigener Unterordner reicht nicht', (tester) async {
      await zeige(
        tester,
        id: ChatBackgrounds.custom,
        pfad:
            '${ordner.path}${Platform.pathSeparator}notizen${Platform.pathSeparator}chat_bg_custom.jpg',
      );

      expect(
        find.byType(Image),
        findsNothing,
        reason:
            'Nur die Datei DIREKT im App-Ordner zählt - sonst könnte '
            'jeder Unterordner dieselbe Datei einschleusen.',
      );
    });
    testWidgets('eine fehlende Datei zeigt nichts statt eines Absturzes', (
      tester,
    ) async {
      // DER FEHLERFALL: Der Pfad zeigt auf eine Datei, die es nicht
      // gibt - der Bildleser meldet einen Fehler und der Rückfall der
      // Leiste greift (sonst färbt sich der ganze Chat-Screen rot).
      final kaputterPfad =
          '${ordnerOhneBild.path}${Platform.pathSeparator}chat_bg_custom.jpg';
      ChatBackgrounds.bindAppDocsDir(ordnerOhneBild.path);
      try {
        await zeige(tester, id: ChatBackgrounds.custom, pfad: kaputterPfad);

        // DER ECHTZEIT-TEIL: Das Lesen der Datei läuft außerhalb der
        // Test-Uhr - nur mit echter Luft darf der Fehler eintreffen.
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 60)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }

        expect(
          tester.takeException(),
          isNull,
          reason:
              'Ein fehlendes Bild darf niemals einen Absturz auslösen - '
              'genau dafür ist der Rückfall da.',
        );
        expect(
          find.byType(Image),
          findsOneWidget,
          reason: 'Das Widget bleibt stehen - nur sein Inhalt fällt aus.',
        );
      } finally {
        ChatBackgrounds.bindAppDocsDir(ordner.path);
      }
    });
  });

  group('Die anderen Kennungen', () {
    testWidgets('ohne Hintergrund bleibt der Bildschirm leer', (tester) async {
      await zeige(tester, id: ChatBackgrounds.none);

      expect(find.byType(Image), findsNothing);
      expect(
        find.descendant(
          of: find.byType(ChatBackgroundView),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
        reason: 'Ohne Hintergrund wird nichts gezeichnet.',
      );
    });

    testWidgets('eigene Auswahl ohne Datei bleibt leer', (tester) async {
      await zeige(tester, id: ChatBackgrounds.custom, pfad: null);

      expect(
        find.byType(Image),
        findsNothing,
        reason: 'Ohne Pfad gibt es nichts zu zeigen.',
      );
    });

    testWidgets('ein Muster wird als Zeichnung angezeigt', (tester) async {
      await zeige(tester, id: ChatBackgrounds.dots);

      expect(
        find.descendant(
          of: find.byType(ChatBackgroundView),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
        reason: 'Die Muster laufen über den eigenen Zeichner.',
      );
      expect(
        find.byType(RepaintBoundary),
        findsWidgets,
        reason:
            'Das Muster liegt in einer eigenen Ebene - sonst rastert '
            'die Oberfläche bei jedem Scrollen neu.',
      );
    });
  });
}
