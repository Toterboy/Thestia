// Geist und Rahmen des Inkognito-Modus (NUTZERWUNSCH 21.12.2026).
//
// DER NUTZERWUNSCH: "Das Inkognito-Symbol 'Auge' weg -> GEIST. ZWEI
// Zustände, DEUTLICH unterscheidbar: gefüllter Geist = Inkognito an
// (wird nicht gespeichert), nur Kontur/leicht = normal (wird
// gespeichert)." Und: "wenn Inkognito aktiv, soll ein RAHMEN um den
// ganzen Bildschirm erscheinen (abgerundet, Akzentfarbe, dezent) -
// man erkennt: das ist ein vorübergehender Chat. Ohne Inkognito KEIN
// Rahmen. Der Rahmen darf die Bedienung nicht stören (nicht
// abschneiden, nicht überlappen - auf Tastatur/Eingabe achten,
// layout_stabilitaet_test muss grün bleiben!)."
//
// WAS HIER GEPRÜFT WIRD:
//   * der Geist hat zwei ZUSTÄNDE (gefüllt = Inkognito an, Kontur =
//     normal) und schaltet auf Druck um und zurück,
//   * der RAHMEN ist nur bei aktivem Inkognito da und verschwindet
//     sonst,
//   * der Rahmen verschiebt NICHTS: eine Messung der Lagen von Kopf,
//     Eingabe und Senden-Taste mit und ohne Rahmen findet keinen
//     Unterschied (er wird nur gemalt, siehe
//     SanctuaryInkognitoRahmen),
//   * die Bedienung geht durch den Rahmen hindurch (er fängt keine
//     Berührung ab - ein Druck auf die Senden-Taste klappt trotzdem).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/widgets/sanctuary/sanctuary_inkognito.dart';

import '../widgets/layout_stabilitaet_test.dart';
import 'ki_chat_test_helfer.dart';

void main() {
  /// Ist der Geist gefüllt (Inkognito an)?
  bool geistGefuellt(WidgetTester tester) => tester
      .widget<SanctuaryGeistSymbol>(find.byType(SanctuaryGeistSymbol))
      .gefuellt;

  /// Ist der Rahmen aktiv (Inkognito an)?
  bool rahmenAktiv(WidgetTester tester) => tester
      .widget<SanctuaryInkognitoRahmen>(find.byType(SanctuaryInkognitoRahmen))
      .aktiv;

  group('Der Geist hat zwei deutlich unterscheidbare Zustände', () {
    testWidgets('gefüllt = Inkognito an, Kontur = normal - und zurück', (
      tester,
    ) async {
      await baueKiChat(tester);

      // DIE VORGABE IST INKOGNITO (Datenschutz-Vorgabe vom 19.12.2026):
      // der Geist ist gefüllt.
      expect(geistGefuellt(tester), isTrue);

      // EIN DRUCK: normal (Kontur) - das Gespräch wird gespeichert.
      await tester.tap(find.byType(SanctuaryInkognitoKnopf));
      await tester.pump();
      expect(geistGefuellt(tester), isFalse);

      // ZURÜCK: wieder gefüllt.
      await tester.tap(find.byType(SanctuaryInkognitoKnopf));
      await tester.pump();
      expect(geistGefuellt(tester), isTrue);
    });
  });

  group('Der Rahmen', () {
    testWidgets('ist nur bei aktivem Inkognito da', (tester) async {
      await baueKiChat(tester);

      // INKOGNITO AKTIV (die Vorgabe): der Rahmen rahmt den
      // Bildschirm ein.
      expect(rahmenAktiv(tester), isTrue);

      // OHNE INKOGNITO: kein Rahmen.
      await tester.tap(find.byType(SanctuaryInkognitoKnopf));
      await tester.pump();
      expect(rahmenAktiv(tester), isFalse);

      // UND WIEDER: der Rahmen ist zurück.
      await tester.tap(find.byType(SanctuaryInkognitoKnopf));
      await tester.pump();
      expect(rahmenAktiv(tester), isTrue);
    });

    testWidgets('verschiebt nichts (Messung der Lagen mit und ohne)', (
      tester,
    ) async {
      // DIE MESSUNG: Kopfzeile, Eingabe und Senden-Taste werden vor
      // und nach dem Abschalten des Rahmens gemessen - ein Sprung
      // wäre ein "Geruckel" (oder ein Rahmen, der in die Bedienung
      // hineinregiert). Es gibt keinen.
      await baueKiChat(tester);
      final ziele = <String, Finder>{
        'Kopfzeile': find.byType(AppBar),
        'Eingabe': find.byType(TextField),
        'Senden-Taste': find.byIcon(Icons.send),
        'Plus in der Blase': find.byIcon(Icons.add),
      };
      final mitRahmen = await missStabil(tester, ziele);

      await tester.tap(find.byType(SanctuaryInkognitoKnopf));
      final ohneRahmen = await missStabil(tester, ziele);
      erwarteGleicheLage(
        mitRahmen,
        ohneRahmen,
        anlass: 'beim Abschalten des Inkognito-Rahmens',
      );

      await tester.tap(find.byType(SanctuaryInkognitoKnopf));
      erwarteGleicheLage(
        ohneRahmen,
        await missStabil(tester, ziele),
        anlass: 'beim Wiedereinschalten des Inkognito-Rahmens',
      );
    });

    testWidgets('steht der Bedienung nicht im Weg', (tester) async {
      // DER RAHMEN FÄNGT KEINE BERÜHRUNG AB: obwohl er (bei aktivem
      // Inkognito) über allem liegt, tippt der Druck durch - hier am
      // Plus-Knopf in der Textblase getestet (nahe am Rand liegt
      // nichts, aber der Beweis soll geführt sein).
      await baueKiChat(tester);
      expect(rahmenAktiv(tester), isTrue);

      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      // Das Plus-Menü ist offen - der Druck kam durch.
      expect(find.text('Nachdenken: aus'), findsOneWidget);
    });
  });
}
