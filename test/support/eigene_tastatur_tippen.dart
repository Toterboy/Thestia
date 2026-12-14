// Tippen über die EIGENE Tastatur der App (die Tastenkappen antippen).
//
// DER WEG (Audit 4, #6): Felder mit eigener Tastatur sind readOnly -
// `tester.enterText` kann sie nicht füllen (die Eingabe wird verworfen,
// denn die Systemtastatur darf hier nichts sehen). Getippt wird
// deshalb wie ein Mensch: auf die Tasten der eigenen Tastatur.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tippt [text] auf der eigenen Tastatur im Bereich [bereich].
///
/// [bereich] schränkt die Tasten ein (z. B. ein Dialog) - sonst täfe
/// der Tipp die Tastatur des Bildschirms DARUNTER. Großbuchstaben
/// laufen über die Umschalt-Taste. Gemieden werden Zeichen ohne eigene
/// Taste (Leerzeichen, ß) - die Tests brauchen sie nicht.
Future<void> tippeMitEigenerTastatur(
  WidgetTester tester,
  Finder bereich,
  String text,
) async {
  for (final zeichen in text.split('')) {
    if (zeichen != zeichen.toLowerCase()) {
      await tester.tap(
        find.descendant(of: bereich, matching: find.byIcon(Icons.arrow_upward)),
      );
      await tester.pump();
    }
    await tester.tap(
      find
          .descendant(of: bereich, matching: find.text(zeichen.toLowerCase()))
          .first,
    );
    await tester.pump();
  }
}
