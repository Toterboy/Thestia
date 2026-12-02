// Die Nachricht überdenken (NUTZERWUNSCH 26.11.2026).
//
// DER WEG: Der Nutzer stellt im Drei-Punkte-Menü des Chats ein, WANN
// die App vor dem Senden nachfragt und FÜR WEN. Das Ergebnis steht in
// den App-Einstellungen (global) und in den Ausnahmen je Kontakt.
//
// Die Datei ist ein eigener Teil, weil die Hauptdatei des Chats sonst
// über die Grenze von 1000 Zeilen käme (test/code_datei_groessen_test.dart).

part of '../chat_detail_screen.dart';

extension _ChatNachrichtPruefung on _ChatDetailScreenState {
  /// Der Eintrag "Nachricht überdenken" im Drei-Punkte-Menü.
  ///
  /// DER WEG: Er steht in der Gruppe "Gespräch" - es geht um das
  /// Senden, nicht um die Sicherheit.
  PopupMenuItem<String> _nachrichtPruefMenueEintrag() {
    return PopupMenuItem(
      value: 'nachrichtPruef',
      child: ListTile(
        leading: const Icon(Icons.psychology_alt_outlined),
        title: Text(L10n.t(context, 'chat.nachrichtPruefTitle')),
        contentPadding: EdgeInsets.zero,
      ),
    );
  }

  /// Öffnet die Einstellungen "Nachricht überdenken" für diesen Chat.
  Future<void> _zeigeNachrichtPruefEinstellungen() async {
    final match = _match;
    if (match == null) return;
    await zeigeNachrichtPruefEinstellungen(
      context,
      ref,
      kontaktId: match.partner.id,
      kontaktName: match.partner.name,
    );
  }

  /// Der Extra-Knopf im Eingabefeld - IMMER sichtbar, mit Zustand.
  ///
  /// NUTZERWUNSCH (02.12.2026, Betreiber): "Wenn der Knopf für
  /// Nachricht überdenken hinzugefügt wird, sieht man nicht, ob er
  /// aktiv oder nicht aktiv ist."
  ///
  /// VORHER: Der Knopf blendete sich je nach Modus ein/aus - weg hieß
  /// "aus", da hieß "an", und im Modus "immer" fehlte er ganz, obwohl
  /// dort am MEISTEN geprüft wird. Kein Zustand war ablesbar.
  ///
  /// JETZT: Er steht immer da (nur ohne Match gar nicht) und zeigt
  /// seinen Zustand im Symbol: gefülltes Symbol in der Akzentfarbe,
  /// wenn für diesen Kontakt automatisch geprüft wird ("immer" oder
  /// "ab Zeichen"), andernfalls offen und gedeckt. Tippen prüft wie
  /// gehabt die Nachricht von Hand; die Einstellung öffnet das
  /// Drei-Punkte-Menü.
  List<Widget> _nachrichtPruefKnopf() {
    final match = _match;
    if (match == null) return const <Widget>[];
    final einstellung = ref.read(settingsProvider).nachrichtPruef;
    final modus = einstellung.modusFuer(match.partner.id);
    final aktiv =
        modus == NachrichtPruefModus.immer ||
        modus == NachrichtPruefModus.abZeichen;
    return <Widget>[
      IconButton(
        icon: Icon(aktiv ? Icons.psychology : Icons.psychology_alt_outlined),
        color: aktiv ? Theme.of(context).colorScheme.primary : null,
        tooltip: L10n.t(context, 'chat.nachrichtPruefKnopf'),
        onPressed: _pruefeVonHand,
      ),
    ];
  }
}
