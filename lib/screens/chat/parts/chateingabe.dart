// Die Symbol-Leiste links im Eingabefeld (Teil des Chats).
//
// ANLASS (02.12.2026): Die Hauptdatei `chatdetailaufbau.dart` stand
// nach dem umbauten Eingabefeld bei 1037 Zeilen - über der Grenze von
// 1000 (`test/code_datei_groessen_test.dart`). Die Leiste ist ein
// eigenes Thema (Eingabe/Anhänge) und wandert deshalb in diesen Teil.
//
// DER WEG: Die Datei ist ein `part` der Hauptdatei - so bleiben die
// privaten Felder (`_recording`, `_uploadingImage`) und die Methoden
// (`_pickImage`, `_toggleRecord`, `_cancelRecording`)
// unverändert erreichbar.
//
// WAS DIE LEISTE ZEIGT:
//   * die Tastatur-Umschaltung (App-Tastatur/Systemtastatur) - immer,
//     weil jede(r) jederzeit wechseln können muss,
//   * Foto UND Sprachnachricht zusammen hinter EINEM "+"-Menü
//     (Betreiber: "4 Symbole - der Bereich für die eigentliche
//     Nachricht ist viel zu klein"), während der Aufnahme stattdessen
//     Stoppen und Abbrechen.
part of '../chat_detail_screen.dart';

extension _ChatEingabe on _ChatDetailScreenState {
  /// Die Symbol-Leiste links neben dem Textfeld.
  List<Widget> _eingabeLeading() => <Widget>[
    // BEFUND (08.12.2026, Betreiber): "Nachricht überdenken Knopf weg -
    // Platz fürs Schreibfeld." Der Extra-Knopf ist raus, das Textfeld
    // gewinnt die Breite. Geblieben ist die Prüfung VOR dem Senden
    // (Einstellung im Drei-Punkte-Menü) - nur der manuelle Knopf und
    // damit der Modus "nur über den Knopf" sind mit ihm verschwunden.
    // PLATZSPARMENDES EINGABE-DESIGN (02.12.2026, Betreiber: "4
    // Symbole - der Bereich für die eigentliche Nachricht ist viel zu
    // klein ... die Buttons müssen irgendwie anders schlau gelöst
    // werden").
    //
    // VORHER standen Bild UND Mikrofon einzeln neben Knopf,
    // Psychologie und Tastatur - zusammen vier Symbole vor dem
    // Textfeld. JETZT: Foto und Sprachnachricht stecken zusammen in
    // EINEM "+"-Menü (dieselben Handgriffe wie überall sonst in
    // Messenger-Apps), und während der Aufnahme zeigen nur noch
    // Stoppen und Abbrechen. Das Textfeld gewinnt rund eine Ikone
    // Breite zurück.
    if (_recording) ...[
      IconButton(
        icon: const Icon(Icons.stop),
        tooltip: L10n.t(context, 'chat.voiceStopSend'),
        color: Colors.red,
        onPressed: _toggleRecord,
      ),
      // Separater "X"-Abbrechen-Button während der Aufnahme.
      IconButton(
        icon: const Icon(Icons.close),
        tooltip: L10n.t(context, 'chat.voiceCancel'),
        color: Colors.red,
        onPressed: _cancelRecording,
      ),
    ] else
      PopupMenuButton<String>(
        icon: const Icon(Icons.add_circle_outline),
        tooltip: L10n.t(context, 'chat.attach'),
        onSelected: (wert) {
          if (wert == 'bild') {
            if (!_uploadingImage) _pickImage();
          } else if (wert == 'sprache') {
            _toggleRecord();
          }
        },
        itemBuilder: (ctx) => [
          PopupMenuItem(
            value: 'bild',
            enabled: !_uploadingImage,
            child: ListTile(
              leading: const Icon(Icons.image),
              title: Text(L10n.t(context, 'chat.imageSend')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
          PopupMenuItem(
            value: 'sprache',
            child: ListTile(
              leading: const Icon(Icons.mic),
              title: Text(L10n.t(context, 'chat.voiceTooltip')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ],
      ),
  ];
}
