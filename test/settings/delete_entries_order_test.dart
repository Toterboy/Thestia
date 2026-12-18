import 'package:flutter_test/flutter_test.dart';

import '../support/quelltext.dart';

/// Test für die Reihenfolge der Lösch-Punkte.
///
/// BETREIBER (06.11.2026): "Konto löschen und Daten löschen sollen
/// die untersten Punkte sein."
///
/// NUTZERWUNSCH (19.12.2026): "Die Gefahrenzone haben wir zweimal. Die
/// Gefahrenzone aus den normalen Einstellungen raus - 'Abmelden' ist
/// der letzte Button, darunter nur noch die Version. Die Gefahrenzone
/// kommt unter Datenschutz -> Account."
///
/// Der Test liest den Quelltext (bewusst so, wie die anderen
/// Reihenfolge-Prüfer in diesem Projekt): Die Reihenfolge ergibt sich
/// aus dem Aufbau des Widgets, nicht aus einer Liste, die man
/// umsortieren könnte.
void main() {
  group('Die Reihenfolge der Loesch-Punkte', () {
    late String settings;
    late String privacy;

    setUp(() {
      settings = liesQuelltext('lib/screens/settings/settings_screen.dart');
      privacy = liesQuelltext('lib/screens/privacy/privacy_screen.dart');
    });

    test('in den Einstellungen ist die Gefahrenzone raus', () {
      // NUTZERWUNSCH (19.12.2026): "Die Gefahrenzone aus den normalen
      // Einstellungen raus - 'Abmelden' ist der letzte Button, darunter
      // nur noch die Version."
      expect(
        settings.contains("'privacy.dangerZone'"),
        isFalse,
        reason:
            'die Gefahrenzone lebt nur noch unter Datenschutz -> '
            'Account - nicht zweimal',
      );
      expect(
        settings.contains("'settings.deleteData'"),
        isFalse,
        reason: '"Daten löschen" gehört in die eine Gefahrenzone',
      );
      expect(
        settings.contains("'privacy.deleteAccount'"),
        isFalse,
        reason: '"Konto löschen" gehört in die eine Gefahrenzone',
      );
      // "Abmelden" bleibt der letzte Knopf der Einstellungen.
      expect(settings.contains("'settings.logout'"), isTrue);
    });

    test('im Datenschutz-Bereich steht die Gefahrenzone unter Account', () {
      final konto = privacy.indexOf("'privacy.accountSection'");
      final gefahr = privacy.indexOf("'privacy.dangerZone'");
      expect(gefahr, greaterThan(0));
      expect(
        gefahr,
        greaterThan(konto),
        reason:
            'NUTZERWUNSCH 19.12.2026: "Die Gefahrenzone kommt unter '
            'Datenschutz -> Account"',
      );
    });

    test('"Daten löschen" steht in der Gefahrenzone, nicht davor', () {
      final gefahr = privacy.indexOf("'privacy.dangerZone'");
      final daten = privacy.indexOf("'settings.deleteData'");
      final konto = privacy.indexOf("'privacy.deleteAccount'");
      expect(
        daten,
        greaterThan(gefahr),
        reason:
            'im Datenschutz-Bereich gehören "Daten löschen" und "Konto '
            'löschen" zusammen in die Gefahrenzone',
      );
      expect(konto, greaterThan(gefahr));
    });

    test('der Lösch-Ablauf wird nur einmal implementiert', () {
      // Der Ablauf (MFA-Step-up, Bestätigung, Löschung) liegt in
      // delete_account_action.dart - beide Bildschirme nutzen ihn. Sonst
      // gibt es zwei Varianten, und nur eine wird gepflegt.
      final action = liesQuelltext(
        'lib/screens/privacy/delete_account_action.dart',
      );
      expect(action.contains('deleteAccountWithConfirmation'), isTrue);
      expect(
        action.contains('promptTotpCode'),
        isTrue,
        reason:
            'das MFA-Step-up gehört zum Ablauf - es darf nicht nur an '
            'einer Stelle stehen',
      );
    });
  });
}
