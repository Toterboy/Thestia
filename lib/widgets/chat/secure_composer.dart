import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/settings/tastatur_einstellungen.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/utils/common/best_effort.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/widgets/chat/secure_keyboard.dart';

/// Eingabeleiste für private Nachrichten - mit der eigenen Tastatur der
/// App (v0.10.1).
///
/// **Der Kern:** Das Textfeld steht auf `readOnly`. Auf Android und iOS
/// entsteht bei einem `readOnly`-Feld keine Eingabeverbindung zur
/// Systemtastatur - es gibt also nichts, was sie sehen kännte. Die
/// Zeichen kommen stattdessen aus der eigenen Tastatur
/// ([SecureKeyboard]) und gehen direkt in den Controller.
///
/// **Was sonst noch passiert:**
/// * Die eigene Tastatur öffnet sich, wenn man das Feld antippt (und
///   sie ist über eine Taste auch wieder zuklappbar).
/// * Eine **Hardwaretastatur** (Tablet mit Tastaturhülle) funktioniert
///   weiterhin: die Tastenereignisse werden hier abgefangen und
///   eingefügt. Auch dabei läuft nichts über die Systemtastatur.
/// * **Einfügen** aus der Zwischenablage gibt es als eigene Taste -
///   mit `readOnly` wäre es sonst deaktiviert.
/// Text-Eingaben für Felder mit eigener Tastatur.
///
/// DER WEG: Die Logik (Cursor, Auswahl, Grapheme, Längenbremse) lebt
/// an EINER Stelle - der Composer und die Dialoge benutzen dieselben
/// Wege. Eine Kopie wäre irgendwann eine zweite, leicht andere Logik
/// (und die Längenbremse B1 müsste doppelt gepflegt werden).
class TextfeldEingabe {
  TextfeldEingabe._();

  /// Fügt [text] an der Cursor-Position ein (ersetzt eine Auswahl).
  ///
  /// SECURITY-AUDIT (B1): hart auf [AppConstants.maxMessageLength]
  /// begrenzt. Die maxLength-Bremse des Feldes greift nur bei Eingaben
  /// über die System-Verbindung - hier wird controller.value direkt
  /// gesetzt. Ohne diese Grenze wurde die Nachricht zu lang, der
  /// Versand scheiterte still (B1: "Absender sah 'gesendet', der
  /// Partner nie etwas").
  static void fuegeEin(TextEditingController ziel, String text) {
    final value = ziel.value;
    var start = value.selection.start;
    var end = value.selection.end;
    if (!value.selection.isValid || start < 0 || end < 0) {
      // Kein Cursor (z. B. direkt nach `clear()`) - dann wird angehängt.
      start = value.text.length;
      end = value.text.length;
    }
    if (start > end) {
      final tausch = start;
      start = end;
      end = tausch;
    }
    var neu = text;
    final erlaubt =
        AppConstants.maxMessageLength - (value.text.length - (end - start));
    if (erlaubt <= 0) return;
    if (neu.length > erlaubt) {
      // Graphem-sicher kürzen: ein Schnitt mitten durch ein Emoji
      // hinterließe eine Surrogate-Hälfte (wie B4).
      final rest = StringBuffer();
      for (final zeichen in neu.characters) {
        if (rest.length + zeichen.length > erlaubt) break;
        rest.write(zeichen);
      }
      if (rest.isEmpty) return;
      neu = rest.toString();
    }
    ziel.value = value.copyWith(
      text: value.text.replaceRange(start, end, neu),
      selection: TextSelection.collapsed(offset: start + neu.length),
      composing: TextRange.empty,
    );
  }

  /// Das Zeichen vor dem Cursor löschen.
  ///
  /// QUALITÄTS-BOGEN (08.12.2026, B4): ein Emoji besteht aus zwei
  /// UTF-16-Einheiten - "minus 1" hinterließe eine Surrogate-Hälfte.
  /// Wie bei der Systemtastatur wird ein ganzes Graphem gelöscht.
  static void loesche(TextEditingController ziel) {
    final value = ziel.value;
    if (value.text.isEmpty) return;
    var start = value.selection.start;
    var end = value.selection.end;
    if (!value.selection.isValid || start < 0 || end < 0) {
      start = value.text.length - value.text.characters.last.length;
      end = value.text.length;
    }
    if (start == end) {
      if (start == 0) return;
      final davor = value.text.substring(0, start);
      start -= davor.isEmpty ? 1 : davor.characters.last.length;
    }
    ziel.value = value.copyWith(
      text: value.text.replaceRange(start, end, ''),
      selection: TextSelection.collapsed(offset: start),
      composing: TextRange.empty,
    );
  }
}

class SecureComposer extends ConsumerStatefulWidget {
  const SecureComposer({
    required this.controller,
    required this.onSend,
    this.hintText,
    this.leading = const <Widget>[],
    this.knopfInBubble,
    this.sendIcon = Icons.send,
    this.sendEnabled = true,
    this.showSendSpinner = false,
    this.maxLines = 5,
    // BETREIBERWUNSCH (07.12.2026): "diese Zeile, wo dann die
    // Nachricht drinnen steht, ist noch zu klein" - das Feld beginnt
    // jetzt zweizeilig und wächst weiter.
    this.minLines = 2,
    this.enterSends = false,
    this.padding = const EdgeInsets.all(12),
    this.innenabstand,
    this.hinweisMaxZeilen,
    this.layout,
    this.stil,
    this.farbe,
    this.footer,
    this.sendTooltip,
    this.systemRandUnten,
    super.key,
  });

  /// Die Belegung der eigenen Tastatur (0.11.0).
  ///
  /// Null bedeutet "wie die App" - dann folgt die Belegung der Sprache
  /// der App. Gesetzt zwingt sie eine Belegung (QWERTZ oder QWERTY).
  final TastaturBelegung? layout;

  /// Der Farbstil der eigenen Tastatur (0.11.0).
  ///
  /// Null bedeutet "wie die App" - dann kommen die Farben aus dem
  /// App-Thema.
  final TastaturStil? stil;

  /// Die eigene Farbe der Tastatur (0.11.0) als ARGB-Zahl.
  final int? farbe;

  /// Der Controller des Aufrufers (der Screen besitzt ihn, damit er
  /// senden und leeren kann).
  final TextEditingController controller;

  /// Nachricht absenden.
  final VoidCallback onSend;

  /// Platzhalter im Eingabefeld.
  final String? hintText;

  /// Tasten vor dem Eingabefeld (Bild, Mikrofon, ...).
  final List<Widget> leading;

  /// Ein Knopf LINKS IN der Textblase (NUTZERWUNSCH 21.12.2026).
  ///
  /// "NEU gibt es einen PLUS-KNOPF LINKS IN DER TEXTBUBBLE
  /// (design-mäßig integriert, der Text läuft NICHT darüber)." Er
  /// sitzt als Präfix des Feldes - der Text beginnt rechts daneben
  /// und läuft nicht darüber. Null = keiner (die anderen Chats mit
  /// dieser Eingabeleiste bleiben unverändert).
  final Widget? knopfInBubble;

  /// Der Innenabstand des Eingabefeldes.
  ///
  /// NUTZERWUNSCH (21.12.2026): "SOLL: standardmäßig 1 ZEILE" - der
  /// Reflexions-Chat gibt einen knapperen Abstand, damit das leere
  /// Feld nur so hoch wie eine Zeile ist und beim Schreiben bis
  /// [maxLines] wächst. Null = der alte, großzügigere Abstand.
  final EdgeInsets? innenabstand;

  /// Wie viele Zeilen der Platzhalter-Hinweis einnehmen darf.
  ///
  /// NUTZERWUNSCH (21.12.2026): "Die Eingabe ist aktuell 3 Zeilen
  /// hoch - SOLL: standardmässig 1 ZEILE." Die Ursache war der
  /// PLATZHALTER-TEXT: er bricht bei großer Schrift auf zwei bis drei
  /// Zeilen um und macht das leere Feld so hoch. Ein Wert wie 1 hält
  /// den Hinweis auf EINE Zeile (mit Auslassungspunkten) - das Feld
  /// bleibt einzeilig, egal wie groß die Schrift des Geräts ist.
  /// Null = der Hinweis bricht um, wie bisher.
  final int? hinweisMaxZeilen;

  /// Symbol der Senden-Taste.
  final IconData sendIcon;

  /// Ist die Senden-Taste aktiv?
  final bool sendEnabled;

  /// Ladekreis statt der Senden-Taste (während ein Bild hochlädt).
  final bool showSendSpinner;

  /// Mehrzeilig wachsend (wie WhatsApp/Telegram).
  final int maxLines;

  /// Mindestzahl der Zeilen.
  final int minLines;

  /// Enter sendet (statt einen Umbruch einzufügen).
  final bool enterSends;

  /// Innenabstand der Leiste.
  final EdgeInsets padding;

  /// Kleine Fußzeile unter der Eingabe (über der eigenen Tastatur).
  ///
  /// NUTZERWUNSCH (19.12.2026): der Hinweis "KIs machen Fehler" soll im
  /// Reflexions-Chat "kleiner irgendwo" stehen. Die Fußzeile sitzt
  /// zwischen Eingabezeile und Tastatur - sie bleibt also sichtbar,
  /// auch wenn die eigene Tastatur aufgeklappt ist.
  final Widget? footer;

  /// Beschreibung der Senden-Taste (für Screenreader und Tooltip).
  ///
  /// NUTZERWUNSCH (19.12.2026): die Senden-Taste ersetzt im
  /// Reflexions-Chat den Knopf "Reflexion starten" - ohne Namen wäre
  /// sie für blinde Nutzer nur "Knopf".
  final String? sendTooltip;

  /// Die Höhe der System-Leiste unten (für die Fußzeile).
  ///
  /// ÜBERGABE DES TASTATUR-ARBEITSGANGS (21.12.2026): der frühere
  /// Streifen unter der Tastatur ist weg - die Tastatur deckt den
  /// Systemrand selbst ab. Die FUSSZEILE hält ihren Abstand zur
  /// System-Leiste aber, solange keine Tastatur offen ist. Der Wert
  /// kommt von AUSSERHALB (dort ist der Systemrand noch sichtbar -
  /// die Umhüllung mit `MediaQuery.removePadding` verbirgt ihn hier).
  /// Null = kein Abstand (wie bisher bei allen anderen Nutzern dieser
  /// Eingabeleiste).
  final double? systemRandUnten;

  @override
  ConsumerState<SecureComposer> createState() => _SecureComposerState();
}

class _SecureComposerState extends ConsumerState<SecureComposer> {
  final FocusNode _focus = FocusNode();
  bool _keyboardOpen = false;

  /// Die System-Tastatur statt der eigenen benutzen?
  ///
  /// NUTZERWUNSCH (27.11.2026): "Außerdem soll man zwischen der system
  /// und app tastatur auch wechseln können."
  ///
  /// DER WEG: Die eigene Tastatur ist der Default - sie sieht keinen
  /// einzigen Buchstaben der Systemtastatur. Wer trotzdem die
  /// Systemtastatur will (etwa für die Autokorrektur des Systems),
  /// tippt auf den kleinen Knopf neben dem Eingabefeld.
  bool _systemTastatur = false;

  /// Zwischen der eigenen und der System-Tastatur wechseln.
  void _wechseleTastatur() {
    setState(() {
      _systemTastatur = !_systemTastatur;
      if (_systemTastatur) {
        // Die eigene Tastatur verschwindet, die System-Tastatur kommt.
        _keyboardOpen = false;
        _focus.requestFocus();
      } else {
        // Zurück zur eigenen Tastatur: das Feld verliert kurz den
        // Fokus (das schließt die System-Tastatur) und bekommt ihn
        // wieder - ohne Eingabeverbindung gibt es keine Systemtastatur.
        _focus.unfocus();
        _focus.requestFocus();
        _openKeyboard();
      }
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// Zeichen an der Cursor-Position einfügen (ersetzt eine Auswahl).
  ///
  /// Die Logik liegt in [TextfeldEingabe] - geteilt mit den Dialogen.
  void _insert(String text) {
    TextfeldEingabe.fuegeEin(widget.controller, text);
  }

  /// Das Zeichen vor dem Cursor löschen.
  void _backspace() {
    TextfeldEingabe.loesche(widget.controller);
  }

  /// Text aus der Zwischenablage einfügen.
  ///
  /// Die Zwischenablage wird direkt gelesen - die Systemtastatur ist
  /// daran nicht beteiligt und sieht nichts.
  Future<void> _paste() async {
    final text = await bestEffortOr<String?>('Zwischenablage lesen', () async {
      final daten = await Clipboard.getData(Clipboard.kTextPlain);
      return daten?.text;
    }, null);
    // Ist die Zwischenablage nicht lesbar (seltener Sonderfall auf
    // Android), tippt der Nutzer den Text eben von Hand.
    if (text == null || text.isEmpty || !mounted) return;
    _insert(text);
  }

  /// Enter: senden oder Umbruch.
  void _enter() {
    if (widget.enterSends) {
      widget.onSend();
    } else {
      _insert('\n');
    }
  }

  /// Hardwaretastatur: die Zeichen kommen als Tastenereignis an, nicht
  /// über die Systemtastatur. Deshalb werden sie hier eingefügt.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.backspace) {
      _backspace();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _enter();
      return KeyEventResult.handled;
    }
    final zeichen = event.character;
    if (zeichen != null && zeichen.length == 1) {
      final code = zeichen.codeUnitAt(0);
      // Steuerzeichen (Steuerung, Escape, ...) sind keine Eingabe.
      if (code >= 32 && code != 127) {
        _insert(zeichen);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _openKeyboard() {
    if (_keyboardOpen) return;
    setState(() => _keyboardOpen = true);
  }

  void _closeKeyboard() {
    if (!_keyboardOpen) return;
    setState(() => _keyboardOpen = false);
    _focus.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final sendetaste = widget.showSendSpinner
        ? const Padding(
            padding: EdgeInsets.all(8),
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        : IconButton.filled(
            onPressed: widget.sendEnabled ? widget.onSend : null,
            icon: Icon(widget.sendIcon),
            tooltip: widget.sendTooltip,
          );

    // DIE EINSTELLUNGEN DER TASTATUR (0.11.0).
    //
    // BEFUND (27.11.2026, Betreiber): "Die eigene Tastatur wird nicht
    // überall angewendet." Ursache: Die drei Werte (Belegung, Stil,
    // Farbe) mussten an jeder Stelle durchgereicht werden - im
    // Dating-Hour-Chat fehlten sie, dort galt immer der Standard.
    //
    // DER WEG: Der Composer holt sie selbst. Damit kann keine neue
    // Stelle sie vergessen - und wer sie doch einmal anders will,
    // gibt sie als Parameter mit (der Parameter hat Vorrang).
    final settings = ref.watch(settingsProvider);
    final layout =
        widget.layout ??
        TastaturBelegungWert.ausWert(settings.tastaturBelegung);
    final stil = widget.stil ?? TastaturStilWert.ausWert(settings.tastaturStil);
    final farbe = widget.farbe ?? settings.tastaturFarbe;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SafeArea(
          child: Padding(
            padding: widget.padding,
            child: Row(
              children: <Widget>[
                // DER KNOPF FÜR DIE TASTATUR (27.11.2026): Er steht
                // immer da - die eigene Tastatur ist der Default, aber
                // wer die Systemtastatur will, muss jederzeit dorthin
                // wechseln können.
                IconButton(
                  // Das Ziel: die gefüllte Taste steht für die eigene
                  // Tastatur der App, die offene für die des Systems.
                  icon: Icon(
                    _systemTastatur ? Icons.keyboard : Icons.keyboard_outlined,
                  ),
                  tooltip: L10n.t(
                    context,
                    _systemTastatur
                        ? 'chat.keyboardToApp'
                        : 'chat.keyboardToSystem',
                  ),
                  onPressed: _wechseleTastatur,
                ),
                ...widget.leading,
                Expanded(
                  child: Focus(
                    onKeyEvent: _onKey,
                    child: TextField(
                      controller: widget.controller,
                      focusNode: _focus,
                      // DIE entscheidende Zeile: ein `readOnly`-Feld
                      // erzeugt auf Android und iOS keine
                      // Eingabeverbindung - die Systemtastatur sieht
                      // damit nichts. `TextInputType.none` ist die
                      // zweite Sicherung für die Plattformen, auf
                      // denen es eine Verbindung gibt.
                      //
                      // AUSNAHME (27.11.2026): Wer ausdrücklich auf die
                      // System-Tastatur umschaltet, braucht eine
                      // Eingabeverbindung - dann ist das Feld normal
                      // beschreibbar.
                      readOnly: !_systemTastatur,
                      // `multiline` passt zum Feld (es wächst mit) und
                      // zur Enter-Taste (sie setzt einen Umbruch).
                      keyboardType: _systemTastatur
                          ? TextInputType.multiline
                          : TextInputType.none,
                      enableIMEPersonalizedLearning: false,
                      autocorrect: false,
                      enableSuggestions: false,
                      showCursor: true,
                      maxLines: widget.maxLines,
                      minLines: widget.minLines,
                      // SECURITY-AUDIT 08.12.2026 (B1): Längenbremse -
                      // deckt Einfügen und die Systemtastatur ab (die
                      // eigene Tastatur tippt direkt in den Controller,
                      // dort prüft vor dem Senden noch einmal _sende).
                      maxLength: AppConstants.maxMessageLength,
                      textInputAction: TextInputAction.newline,
                      decoration: InputDecoration(
                        hintText: widget.hintText,
                        // DER PLATZHALTER BLEIBT EINZEILIG (NUTZERWUNSCH
                        // 21.12.2026): sonst macht sein Umbruch das
                        // leere Feld zwei bis drei Zeilen hoch.
                        hintMaxLines: widget.hinweisMaxZeilen,
                        counterText: '',
                        // DER KNOPF IN DER BLASE (NUTZERWUNSCH
                        // 21.12.2026): als Präfix sitzt er INNERHALB
                        // des Rahmens, der Text beginnt neben ihm.
                        prefixIcon: widget.knopfInBubble,
                        prefixIconConstraints: widget.knopfInBubble == null
                            ? null
                            : const BoxConstraints(
                                minWidth: 40,
                                maxWidth: 52,
                                minHeight: 0,
                              ),
                        border: const OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(24)),
                        ),
                        contentPadding:
                            widget.innenabstand ??
                            const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                      ),
                      onTap: () {
                        _focus.requestFocus();
                        // In der System-Tastatur ist die eigene zu.
                        if (!_systemTastatur) _openKeyboard();
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                sendetaste,
              ],
            ),
          ),
        ),
        // DIE FUSSZEILE (NUTZERWUNSCH 19.12.2026): ein kleiner Hinweis
        // unter der Eingabe - sichtbar über der eigenen Tastatur, weil
        // sie VOR ihr steht und nicht darunter.
        if (widget.footer != null)
          Padding(
            // DIE SYSTEM-LEISTE (ÜBERGABE DES TASTATUR-ARBEITSGANGS
            // 21.12.2026): der frühere Streifen GANZ unten ist weg -
            // die Tastatur deckt den Systemrand selbst ab. Die
            // Fußzeile hält ihren Abstand zur System-Leiste aber,
            // solange KEINE Tastatur offen ist (sonst läge sie darin).
            // Ist eine Tastatur da (die eigene oder die des Systems),
            // sitzt sie direkt darüber - ohne Luft.
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              8 +
                  ((_keyboardOpen ||
                          MediaQuery.viewInsetsOf(context).bottom > 0)
                      ? 0
                      : (widget.systemRandUnten ?? 0)),
            ),
            child: widget.footer,
          ),
        // DIE EINFUG-ANIMATION (27.11.2026): Die Tastatur fährt von
        // unten ein, statt einfach da zu sein. Das ist einer der
        // Unterschiede zur Systemtastatur - die fährt ebenfalls auf.
        //
        // DER ZUSTAND BLEIBT (Audit 4, #17): die Tastatur wird beim
        // Verstecken und beim Wechsel zur Systemtastatur NICHT entfernt,
        // sondern nur abseits gestellt (Offstage). Sonst wären
        // Umschaltung, Ziffern- und Emoji-Seite beim Zurückkehren
        // verloren - jetzt erinnert sich die Tastatur wie das System.
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.bottomCenter,
          child: Offstage(
            offstage: !_keyboardOpen || _systemTastatur,
            child: SecureKeyboard(
              layout: layout,
              stil: stil,
              farbe: farbe,
              // "BIS ZUM RAND" ALS OPTION (A1, 22.12.2026): hier endet
              // der Platz der Tastatur am Bildschirmrand - sie füllt
              // ihn von Rand zu Rand aus (NUTZERWUNSCH 21.12.2026:
              // "die Tastatur soll die Breite besser nutzen (bis fast
              // an den Rand)"). Im Dialog "Nachricht überdenken" bleibt
              // der Schalter aus: dort zählt der Platz des Dialogs.
              randZuRand: true,
              // Die Tastenhöhe (0.11.0): ziehbar über den Griff,
              // gespeichert in den Einstellungen.
              hoehe:
                  (settings.tastaturHoehe ?? SecureKeyboard.standardTasteHoehe)
                      .toDouble(),
              onResize: (h) => ref
                  .read(settingsProvider.notifier)
                  .setTastaturHoehe(h.round()),
              // Die Großschreibung kennt den Textstand VOR dem
              // Cursor (für "nach Punkt + Leerzeichen groß") -
              // Audit 4 (#8): nicht das Textende zählt.
              textVorCursor: () {
                final value = widget.controller.value;
                final ende =
                    value.selection.isValid && value.selection.start >= 0
                    ? value.selection.start
                    : value.text.length;
                return value.text.substring(0, ende);
              },
              onCharacter: _insert,
              onBackspace: _backspace,
              onEnter: _enter,
              onHide: _closeKeyboard,
              onPaste: _paste,
            ),
          ),
        ),
      ],
    );
  }
}
