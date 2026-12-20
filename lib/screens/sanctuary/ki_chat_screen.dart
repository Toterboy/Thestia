// Der KI-Reflexions-Chat des Sanctuary - ein eigener Bildschirm.
//
// NUTZERWUNSCH (18.12.2026): "Außerdem soll der KI-Chat ein eigenes
// Fenster/Screen sein." Und: "Baue jetzt aber noch ein Entladen-Button
// vom KI-Modell ein, damit man über Laden und Entladen Kontrolle hat."
//
// NUTZERWUNSCH (18.12.2026, zweiter Wunsch): "Der Screen mit dem Chat
// sieht nicht so cool aus. Der Chat soll mehr wie der Chat mit anderen
// echten Personen aufgebaut sein." Und: "Vielleicht könnte man mehrere
// kurze Systemprompts machen ... und dann kann man auswählen zwischen
// z. B. Unterhalten, Unterstützung und co."
//
// DER WEG: Der Bildschirm ist jetzt ein GESPRÄCH wie der Personen-Chat:
// oben der Verlauf als Blasen (eigene Nachrichten rechts und dunkel,
// die der KI links und hell), während etwas läuft eine "KI schreibt"-
// Blase, unten die Antwort-Karte mit der jüngsten Antwort und das
// Eingabefeld fest am unteren Rand. WER spricht, sagt die gewählte
// Rolle als kleiner Hinweis in der Kopfzeile: jede Rolle ist ein kurzer
// System-Prompt, alle mit derselben Sicherheits-Präambel
// (lib/services/sanctuary/sanctuary_prompt.dart).
//
// NUTZERWUNSCH (18.12.2026): "Der eigentliche Chat mit der KI soll
// nicht auf dem selben Screen sein wie die Einstellungen mit der
// Rolle." Seitdem zeigt DIESES Fenster NUR noch das Gespräch - die
// Rollen-Auswahl (mit ihren Erläuterungen), die Modell-Auswahl und das
// Laden/Entladen leben in ki_vorbereitung_screen.dart. Die gewählte
// Rolle darf dezent als Hinweis erscheinen (die Kopfzeile), aber ohne
// Auswahl-UI.
//
// Was BLEIBT, ist die Schutzschicht unter dem Modell:
//
//   * das Pflichtbanner (KIs machen Fehler, das ersetzt keine Therapie),
//   * die Krisen-Erkennung läuft bei jedem Tastendruck UND auf der
//     Antwort des Modells (Plan 0.11.0: unter dem Modell, nicht nur am
//     Eingabefeld),
//   * der Knopf mit den Notfallkontakten bleibt in der Kopfzeile.
//
// NUTZERWUNSCH (19.12.2026): "Unten, wo man die Nachricht reinschreibt,
// soll dieser Bereich ein bisschen kleiner sein, rechts ein Stück
// abgeschnitten, dass da der Senden-Button ist wie im normalen Chat.
// 'Reflexion starten' unten - der soll nicht mehr da sein." Und:
// "Außerdem sehe ich auch die Tastatur, die eingebaute aus der App
// nicht." Seitdem tippt dieser Bildschirm über den SecureComposer
// (lib/widgets/chat/secure_composer.dart) - dieselbe Eingabe wie im
// Personen-Chat: Textfeld mit der Senden-Taste rechts darin und die
// EIGENE Tastatur der App darunter. Der Senden-Knopf startet die
// Reflexion (während sie läuft, wird er zum Abbruch-Knopf).
//
// NUTZERWUNSCH (19.12.2026, Hinweise): "Dieser Hinweis mit 'KI kann
// Fehler machen', wenn man im Reflexionschat selbst ist, kleiner
// irgendwo anzeigen. Und dieses 'Was beschäftigt dich ...' kann
// theoretisch auch weg." Das Pflichtbanner steht deshalb als kleine
// Fußzeile unter der Eingabe, die Zeile "Was beschäftigt dich?" ist
// verschwunden.
//
// NUTZERWUNSCH (19.12.2026, Gespräche): "Wenn ich ein Gespräch starte,
// soll es entweder nach dem Rausgehen gelöscht werden ... oder es bleibt
// auf dem Gerät, bis man es selbst löscht." Die Wahl dazu ("Dieses
// Gespräch auf dem Gerät behalten") steht seit dem Wunsch "...das soll
// bevor man auf 'Gespräch starten' drückt, einstellbar sein und dann
// halt auch individuell für den Chat" auf der VORBEREITUNG
// (ki_vorbereitung_screen.dart) und wird beim Start übergeben. Wer ein
// gespeichertes Gespräch tippt, kommt hier mit seinem Verlauf zurück
// (Parameter [gespraechId]).
//
// NUTZERWUNSCH (19.12.2026, Kennzeichnung): "Dieses On-Device KI
// Badging. Das muss nicht unbedingt auf dem Screen sein." Und:
// "außerdem haben wir jetzt Wiederholungen auf der Seite." Das Badge
// und die Hinweiszeile "Dein Text bleibt auf diesem Gerät" sind deshalb
// weg - beides sagte dasselbe wie das Pflichtbanner unten und wie die
// Kennzeichnung auf der Vorbereitung. Übrig bleibt pro Bildschirm JEDE
// Information EINMAL.
//
// DIE LADEN-/ENTLAGEN-KONTROLLE (NUTZERWUNSCH 18.12.2026) lebt seit
// dem Wunsch nach getrennten Bildschirmen in der Vorbereitung
// (ki_vorbereitung_screen.dart) - dorthin gehört alles, was das
// Gespräch VORBEREITET, nicht das Gespräch selbst.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/sanctuary/sanctuary_gespraeche_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/services/sanctuary/sanctuary_krise.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/widgets/chat/secure_composer.dart';
import 'package:thestia/widgets/common/buttons.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_chat_blase.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_hinweise.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_krise_banner.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_rollen.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_trotzdem_dialog.dart';

/// Der KI-Reflexions-Chat.
class KiChatScreen extends ConsumerStatefulWidget {
  const KiChatScreen({this.gespraechId, super.key});

  /// Ein gespeichertes Gespräch, das geöffnet wird (sonst ein neues).
  ///
  /// NUTZERWUNSCH (19.12.2026): "Wo man dann unter 'Chats' die Chats
  /// sehen kann." - ein Tippen auf einen Eintrag öffnet den Chat mit
  /// seinem Verlauf (siehe sanctuary_gespraeche_provider.dart).
  final String? gespraechId;

  @override
  ConsumerState<KiChatScreen> createState() => _KiChatScreenState();
}

class _KiChatScreenState extends ConsumerState<KiChatScreen> {
  /// Der Text im Reflexionsfeld.
  final TextEditingController _feld = TextEditingController();

  /// Die Liste mit dem Verlauf (für das Scrollen ans Ende).
  ///
  /// NUTZERWUNSCH (18.12.2026): ein Chat zeigt das GESPRÄCH - die neue
  /// Nachricht ist unten. Ohne diesen Antrieb bliebe der Bildschirm
  /// oben stehen, wo die Bedienung sitzt.
  final ScrollController _liste = ScrollController();

  /// Die gespeicherten Gespräche (der Abschluss beim Verlassen hängt
  /// daran, NUTZERWUNSCH 19.12.2026).
  late final SanctuaryGespraecheNotifier _gespraeche;

  /// Das Modell, mit dem reflektiert wird (das gewählte, sonst das
  /// erste der Liste).
  ///
  /// NUTZERWUNSCH (18.12.2026): die AUSWAHL liegt jetzt auf der
  /// Vorbereitung (ki_vorbereitung_screen.dart) - hier wird sie nur
  /// noch gelesen (siehe [gewaehltesModellProvider]).
  ///
  /// AUDIT 4 (H2): eine Auswahl, die es nicht mehr gibt (gelöscht),
  /// wird ignoriert - sonst hieß es weiter "Für diese Reflexion: X"
  /// und der Start lief gegen eine gelöschte Datei.
  SanctuaryModell? _modellFuer(List<SanctuaryModell> modelle) {
    return sanctuaryModellFuer(modelle, ref.read(gewaehltesModellProvider));
  }

  /// Der Inferenz-Notifier (für das Aufräumen beim Verlassen).
  late final SanctuaryInferenzNotifier _inferenz;

  @override
  void initState() {
    super.initState();
    // DIE PRÜFUNG LÄUFT BEI JEDEM TASTENDRUCK: Deshalb wird sie hier
    // angestoßen und nicht erst beim Senden - die Hilfe soll da sein,
    // solange jemand schreibt.
    _feld.addListener(_pruefe);
    // AUDIT 4 (H1): gemerkt für das Aufräumen beim Verlassen. ref.read
    // DARF im dispose nicht mehr benutzt werden (Riverpod 2.6: "Cannot
    // use ref after the widget was disposed") - der Notifier selbst
    // lebt im Container weiter und ist hier erreichbar.
    _inferenz = ref.read(sanctuaryInferenzProvider.notifier);
    _gespraeche = ref.read(sanctuaryGespraecheProvider.notifier);
    // EIN GESPEICHERTES GESPRÄCH WIRD WEITERGEFÜHRT (NUTZERWUNSCH
    // 19.12.2026): "Tippen öffnet den Chat mit dem Verlauf."
    if (widget.gespraechId != null) {
      unawaited(_gespeichertOeffnen(widget.gespraechId!));
    }
    // DER ABGLEICH DES LADE-STATUSES: Beim Verlassen gibt
    // modellFreigeben das Modell frei, schreibt aber bewusst nicht in
    // den Zustand (H1). Beim Wiederkommen holt dieser Abgleich die
    // Anzeige auf den Stand der Engine - ERST nach dem Frame, weil
    // initState mitten im Bauen läuft und ein Zustands-Schreiben dort
    // "markNeedsBuild during build" auslösen würde.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _inferenz.statusAbgleichen();
    });
  }

  @override
  void dispose() {
    _feld
      ..removeListener(_pruefe)
      ..dispose();
    _liste.dispose();
    // DAS GESPRÄCH ENDET MIT DEM BILDSCHIRM (NUTZERWUNSCH 19.12.2026):
    // "Wenn ich ein Gespräch starte, soll es entweder nach dem Rausgehen
    // gelöscht werden ... oder es bleibt auf dem Gerät, bis man es selbst
    // löscht." Die Wahl dazu kam beim Start mit (sie steht auf der
    // Vorbereitung, NUTZERWUNSCH 19.12.2026: "...bevor man auf
    // 'Gespräch starten' drückt, einstellbar sein").
    //
    // DER WEG: Der Stand wird vorher gemerkt (Lesen schadet nicht) und
    // erst NACH dem Ablösen des Elements abgeschlossen - ein
    // Zustands-Schreiben im dispose selbst läuft auf ein totes Element
    // (Audit 4, H1). Danach beginnt der nächste Besuch mit einem neuen
    // Gespräch.
    final stand = _inferenz.verlaufFuerGespraech;
    final rolle = _inferenz.rolleFuerGespraech;
    scheduleMicrotask(() async {
      await _gespraeche.gespraechBeenden(nachrichten: stand, rolle: rolle);
      _inferenz.gespraechLeeren();
    });
    // AUDIT 4 (H1): ein geladenes Modell belegt 1-3 GB RAM. Der
    // Bildschirm gibt ihn hier frei - OHNE Zustands-Schreiben: beim
    // Weggehen ist das Element schon abgebaut (siehe modellFreigeben).
    unawaited(_inferenz.modellFreigeben());
    super.dispose();
  }

  /// Öffnet ein gespeichertes Gespräch mit seinem Verlauf.
  ///
  /// NUTZERWUNSCH (19.12.2026): "Wo man dann unter 'Chats' die Chats
  /// sehen kann." Ein getippter Eintrag kommt hier zurück - sein
  /// Verlauf wird in den Zustand geholt und weitergeschrieben.
  Future<void> _gespeichertOeffnen(String id) async {
    final gespraech = await _gespraeche.oeffnen(id);
    if (!mounted) return;
    if (gespraech == null) {
      // Gelöscht oder nicht mehr lesbar - dann beginnt ein neues
      // Gespräch, still und ohne Meldung.
      return;
    }
    // EIN GESPEICHERTES GESPRÄCH BLEIBT GESPEICHERT: die Wahl
    // "behalten" hat der Notifier beim Öffnen selbst gesetzt
    // (`SanctuaryGespraecheNotifier.oeffnen`) - sie gilt für dieses
    // Gespräch, nicht als Vorgabe für künftige.
    _inferenz.gespraechLaden(gespraech.nachrichten, rolle: gespraech.rolle);
    _nachUnten();
  }

  /// Prüft den Text und merkt sich das Ergebnis (in der Oberfläche).
  void _pruefe() {
    ref.read(sanctuaryKriseProvider.notifier).pruefe(_feld.text);
    // DER WEG: Der Knopf richtet sich danach, ob ein Text da ist
    // (ohne Text startet keine Reflexion). Ohne dieses setState bliebe
    // der Knopf stehen, bis sich etwas anderes änderte.
    if (mounted) setState(() {});
  }

  /// Startet die Reflexion (das Modell antwortet).
  ///
  /// DER WEG: Das Modell muss schon importiert sein - die App lädt
  /// keines herunter. Fehlt es, sagt der Knopf das (er ist dann
  /// ausgegraut).
  Future<void> _starten() async {
    final modell = _modellFuer(ref.read(sanctuaryModelleProvider));
    if (modell == null) return;
    final notifier = ref.read(sanctuaryInferenzProvider.notifier);
    await notifier.starte(
      _feld.text,
      modellPfad: modell.pfad,
      modellGroesse: modell.groesseBytes,
    );
    // DIE ZWEITE PRÜFUNG: Die Antwort des Modells wird genauso
    // geprüft wie der Text des Menschen - die Erkennung liegt unter
    // dem Modell (Plan 0.11.0).
    if (!mounted) return;
    final antwort = ref.read(sanctuaryInferenzProvider).antwort;
    final krise = sanctuaryPruefeKrise(antwort);
    if (krise != null) {
      ref.read(sanctuaryKriseProvider.notifier).pruefe(antwort);
    }
  }

  /// Bricht die laufende Reflexion ab.
  void _abbrechen() {
    ref.read(sanctuaryInferenzProvider.notifier).abbrechen();
  }

  /// Verwirft die Antwort (der Weg zurück zum leeren Feld).
  ///
  /// DER WEG: Wie bisher gibt das Verwerfen auch das Modell frei -
  /// die Statuszeile sagt das jetzt sichtbar ("Modell: entladen").
  /// Das GESPRÄCH bleibt als Verlauf erhalten (verworfen wird die
  /// Antwort, wie der Knopf sagt).
  Future<void> _verwerfen() async {
    await ref.read(sanctuaryInferenzProvider.notifier).zuruecksetzen();
    if (mounted) {
      ref.read(sanctuaryKriseProvider.notifier).pruefe(_feld.text);
    }
  }

  /// Entlädt das Modell (die Lade-Kontrolle in der Statuszeile).
  ///
  /// NUTZERBEFUND (20.12.2026): "Ich habe btw den Entladen Button
  /// nicht gesehen." - er stand nur auf der Vorbereitung. Die
  /// Steuerung liegt jetzt dort, wo der Nutzer ist: im Chat.
  Future<void> _entladen() async {
    await ref.read(sanctuaryInferenzProvider.notifier).entladen();
  }

  /// Der Knopf "Trotzdem versuchen" im Chat - einmalig gegen die
  /// Sperre des Lade-Merkers.
  ///
  /// DER WEG (20.12.2026, NUTZERBEFUND "Beim Laden, also ich gebe eine
  /// Nachricht ein, dann lädt ja das Modell"): Das Modell wird über
  /// das SENDEN geladen - der Ausweg aus der Sperre gehört deshalb
  /// HIERHER und nicht nur auf die Vorbereitung. Der Versuch wird
  /// nach der Bestätigung SOFORT erneut gestartet (siehe
  /// [SanctuaryInferenzNotifier.versuchWiederholen]) - ein zweites
  /// Senden würde die Nachricht ein zweites Mal ins Gespräch hängen.
  Future<void> _trotzdemVersuchen() async {
    final modell = _modellFuer(ref.read(sanctuaryModelleProvider));
    if (modell == null) return;
    if (!await zeigtTrotzdemBestaetigung(context)) return;
    if (!mounted) return;
    await ref
        .read(sanctuaryInferenzProvider.notifier)
        .versuchWiederholen(
          modellPfad: modell.pfad,
          modellGroesse: modell.groesseBytes,
        );
  }

  /// Zeigt die Notfallkontakte (der Knopf in der Kopfzeile).
  void _zeigeHilfe(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => const _HilfeSheet(),
    );
  }

  /// Scrollt an das Ende des Gesprächs (die neue Nachricht ist unten).
  void _nachUnten() {
    // ERST NACH DEM FRAME: das Scrollen fragt die Größe der Liste ab,
    // und mitten im Bauen gibt es die noch nicht.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_liste.hasClients) return;
      _liste.animateTo(
        _liste.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final krise = ref.watch(sanctuaryKriseProvider);
    final notifier = ref.read(sanctuaryKriseProvider.notifier);
    final modelle = ref.watch(sanctuaryModelleProvider);
    final inferenz = ref.watch(sanctuaryInferenzProvider);

    // DAS AUTO-SCROLLEN (NUTZERWUNSCH 18.12.2026): ein Gespräch lebt
    // unten - gesendete Nachricht, die ersten Tokens und die fertige
    // Antwort holen die Ansicht dorthin.
    ref.listen(sanctuaryInferenzProvider, (vorher, jetzt) {
      if (vorher == null) return;
      final neueNachricht = jetzt.verlauf.length != vorher.verlauf.length;
      final ersteTokens = jetzt.antwort.isNotEmpty && vorher.antwort.isEmpty;
      final fertig =
          jetzt.phase == InferenzPhase.fertig &&
          vorher.phase != InferenzPhase.fertig;
      if (neueNachricht || ersteTokens || fertig) _nachUnten();
    });

    // Die KI-Zusatzfunktionen (0.11.0): nur die Extras hängen an diesem
    // Regler - die Sicherheitsprüfungen der App laufen unabhängig davon.
    final kiExtras = ref.watch(settingsProvider).kiExtrasEnabled;

    // Das gewählte Modell (das gewählte aus der Vorbereitung, sonst
    // das erste - NUTZERWUNSCH 18.12.2026: die Auswahl lebt auf der
    // Vorbereitung).
    final gewaehlt = sanctuaryModellFuer(
      modelle,
      ref.watch(gewaehltesModellProvider),
    );
    final kannStarten =
        gewaehlt != null && _feld.text.trim().isNotEmpty && !inferenz.laeuft;

    // DER SCHREIB-/LADE-ZUSTAND (NUTZERWUNSCH 18.12.2026): solange das
    // Modell lädt oder die ersten Worte noch fehlen, steht als Blase
    // links, dass die KI schreibt - wie in einem echten Chat. Sobald
    // Worte kommen, trägt die Antwort-Karte sie.
    final zeigtSchreibt = inferenz.laeuft && inferenz.antwort.isEmpty;

    return Scaffold(
      appBar: AppBar(
        // NUTZERWUNSCH (18.12.2026): die gewählte Rolle darf "dezent
        // als Hinweis erscheinen, aber ohne Auswahl-UI" - sie steht
        // deshalb klein unter dem Titel. Die Auswahl selbst lebt auf
        // der Vorbereitung (ki_vorbereitung_screen.dart).
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(L10n.t(context, 'sanctuary.kiChatTitel')),
            Text(
              L10n.tf(context, 'sanctuary.rolleAktiv', {
                'rolle': sanctuaryRolleName(context, inferenz.rolle),
              }),
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
        actions: [
          // DER KNÖPF BLEIBT: Auch wenn der Hinweis weggetippt wurde,
          // ist die Hilfe einen Fingertipp entfernt.
          // NUTZERWUNSCH (14.12.2026): "komme ich nicht unbedingt
          // darauf, dass mir das Herz helfen kann" - ein nacktes
          // Herz-Symbol wird nicht als Hilfe gelesen. Jetzt mit
          // sichtbarem Text.
          if (krise == null)
            TextButton.icon(
              icon: const Icon(Icons.favorite_outline),
              label: Text(L10n.t(context, 'sanctuary.kriseHilfeKnopf')),
              onPressed: () => _zeigeHilfe(context),
            ),
        ],
      ),
      body: Column(
        children: [
          // DIE LADE-KONTROLLE IM CHAT (20.12.2026, NUTZERBEFUND "Ich
          // habe btw den Entladen Button nicht gesehen."): Der Nutzer
          // ist im CHAT - dort steht jetzt dezent, ob das Modell
          // geladen ist, und "Modell entladen" liegt direkt daneben.
          // KLEIN GEHALTEN: eine Zeile, ein Knopf - die Modell-AUSWAHL
          // bleibt auf der Vorbereitung. Während etwas läuft, ist der
          // Knopf weg (der Weg heißt "erst abbrechen", siehe die
          // Stopp-Taste im Feld).
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    inferenz.modellGeladen
                        ? L10n.tf(context, 'sanctuary.modellGeladen', {
                            'modell':
                                inferenz.modellPfad
                                    ?.split(RegExp(r'[/\\]'))
                                    .last ??
                                '',
                          })
                        : L10n.t(context, 'sanctuary.modellNichtGeladen'),
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (inferenz.modellGeladen && !inferenz.laeuft)
                  TextButton(
                    onPressed: _entladen,
                    child: Text(L10n.t(context, 'sanctuary.modellEntladen')),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              controller: _liste,
              padding: const EdgeInsets.all(16),
              children: [
                // NUTZERWUNSCH (19.12.2026): "Dieses On-Device KI
                // Badging. Das muss nicht unbedingt auf dem Screen
                // sein." Und: "außerdem haben wir jetzt Wiederholungen
                // auf der Seite." Früher stand hier die Kennzeichnung
                // (AiBadge) NEBST der Zeile "Dein Text bleibt auf
                // diesem Gerät" - beides sagte dasselbe wie das
                // Pflichtbanner unter der Eingabe. Die Zeile ist samt
                // Badge raus: die KI-Kennzeichnung steht auf der
                // Vorbereitung (ki_vorbereitung_screen.dart), und die
                // Zusage "bleibt auf diesem Gerät" steht EINMAL im
                // Pflichtbanner.
                if (!kiExtras) ...[
                  // Der Regler in den Einstellungen ist zu: nur die
                  // Extras sind weg, das Pflichtbanner bleibt.
                  const SanctuaryKiAusHinweis(),
                  const SizedBox(height: 8),
                  // AUCH OHNE EXTRAS BLEIBT DER HINWEIS (Plan
                  // 0.11.0: "gehört zu jedem Blick auf den
                  // Sanctuary") - nur die Fußzeile der Eingabe gibt es
                  // dann nicht, weil es keine Eingabe gibt.
                  const SanctuaryPflichtbannerKompakt(),
                ] else ...[
                  // NUTZERWUNSCH (19.12.2026): "Und dieses 'Was
                  // beschäftigt dich ...' kann theoretisch auch weg."
                  // Die alte Überschrift über dem Gespräch ist raus -
                  // der Chat beginnt gleich mit dem Verlauf.
                  // NUTZERWUNSCH (18.12.2026): "Der eigentliche Chat
                  // mit der KI soll nicht auf dem selben Screen sein
                  // wie die Einstellungen mit der Rolle." Das Gespräch
                  // zeigt deshalb nur noch das Gespräch - die
                  // Rollen-Auswahl (mit ihren Erläuterungen), die
                  // Modell-Auswahl und das Laden/Entladen leben auf der
                  // Vorbereitung (ki_vorbereitung_screen.dart). Ohne
                  // Modell sagt ein kurzer Hinweis, was fehlt.
                  if (modelle.isEmpty) ...[
                    Text(
                      L10n.t(context, 'sanctuary.keinModell'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  // DER VERLAUF ALS BLASEN (NUTZERWUNSCH 18.12.2026):
                  // "Der Chat soll mehr wie der Chat mit anderen echten
                  // Personen aufgebaut sein." Eigene Nachrichten rechts
                  // und dunkel, die der KI links und hell - wie im
                  // Personen-Chat (eigene Blasen-Datei, siehe
                  // SanctuaryChatBlase).
                  for (final nachricht in inferenz.verlauf)
                    SanctuaryChatBlase(
                      text: nachricht.text,
                      istNutzer: nachricht.istNutzer,
                    ),
                  if (zeigtSchreibt) ...[
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              inferenz.phase == InferenzPhase.laedt
                                  ? L10n.t(context, 'sanctuary.kiLaedt')
                                  : L10n.t(context, 'sanctuary.kiSchreibt'),
                              style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  // DIE ANTWORT-KARTE: die jüngste Antwort - links wie
                  // eine Blase der KI, aber mit ihrem Namen ("Die
                  // Antwort") und dem Weg zurück ("Antwort verwerfen").
                  // Der KRISENHINWEIS bleibt: wird in der Antwort eine
                  // Krise erkannt, erscheint das Banner (unter dem
                  // Modell, Plan 0.11.0) - sichtbar über dem
                  // Eingabefeld.
                  if (inferenz.antwort.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.sizeOf(context).width * 0.78,
                        ),
                        child: Card(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Der Name über der Blase - wie der
                                // Absendername im Personen-Chat.
                                Text(
                                  L10n.t(context, 'sanctuary.antwort'),
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        fontWeight: FontWeight.bold,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  inferenz.antwort,
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                                ),
                                // Während die Antwort noch kommt, gibt
                                // es nichts zu verwerfen - der Weg
                                // heißt dann "Abbrechen".
                                if (!inferenz.laeuft)
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                      onPressed: _verwerfen,
                                      child: Text(
                                        L10n.t(context, 'sanctuary.verwerfen'),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                ],
              ],
            ),
          ),
          // DAS EINGABEFELD BLEIBT UNTEN (NUTZERWUNSCH 18.12.2026):
          // wie in einem echten Chat steht das Schreiben fest am
          // unteren Rand - der Verlauf darüber ist das Gespräch.
          //
          // NUTZERWUNSCH (19.12.2026): "Unten, wo man die Nachricht
          // reinschreibt, soll dieser Bereich ein bisschen kleiner sein,
          // rechts ein Stück abgeschnitten, dass da der Senden-Button
          // ist wie im normalen Chat. 'Reflexion starten' unten - der
          // soll nicht mehr da sein." Seitdem tippt der Chat über den
          // SecureComposer: das Feld endet rechts vor der Senden-Taste
          // (wie im Personen-Chat), die Senden-Taste startet die
          // Reflexion - und bringt die EIGENE Tastatur der App mit.
          if (kiExtras)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // DER KRISENHINWEIS: er gehört beim Schreiben SOFORT
                  // ins Auge - deshalb steht er hier über dem Feld und
                  // nicht im scrollenden Verlauf.
                  if (krise != null) ...[
                    SanctuaryKriseBanner(
                      krise: krise,
                      aufGedrueckt: notifier.verbergen,
                    ),
                    const SizedBox(height: 8),
                  ],
                  // DIE WAHL "BEHALTEN" IST UMGEZOGEN (NUTZERWUNSCH
                  // 19.12.2026): "das soll bevor man auf 'Gespräch
                  // starten' drückt, einstellbar sein und dann halt
                  // auch individuell für den Chat." Der Schalter steht
                  // deshalb auf der Vorbereitung, nicht mehr hier über
                  // der Eingabe.
                  // Ein gescheiterter Lauf wird hier gemeldet - knapp
                  // über der Eingabe, nicht im Verlauf.
                  if (inferenz.fehler != null) ...[
                    Text(
                      inferenz.fehler!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  // DER AUSWEG AUS DER SPERRE (20.12.2026, NUTZERBEFUND
                  // "Beim Laden, also ich gebe eine Nachricht ein, dann
                  // lädt ja das Modell"): Das Modell wird über das SENDEN
                  // geladen - die Sperre nach einem Absturz braucht
                  // deshalb auch hier einen Ausweg. Der Knopf steht, wenn
                  // der Merker dieses Modell sperrt; die Zeile darüber
                  // (oder die Fehlermeldung) sagt, warum. OHNE Fehler-
                  // meldung steht die Warnzeile selbst hier.
                  if (gewaehlt != null &&
                      inferenz.ladeUnfallFuer(gewaehlt.pfad) &&
                      !inferenz.laeuft) ...[
                    if (inferenz.fehler == null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          L10n.tf(context, 'sanctuary.ladeUnfall', {
                            'modell': gewaehlt.pfad
                                .split(RegExp(r'[/\\]'))
                                .last,
                          }),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.error,
                              ),
                        ),
                      ),
                    SecondaryButton(
                      label: L10n.t(context, 'sanctuary.trotzdemVersuchen'),
                      onPressed: _trotzdemVersuchen,
                    ),
                    const SizedBox(height: 8),
                  ],
                  // DIE FUSSZEILE DIREKT AN DER EINGABE (NUTZERBEFUND
                  // 19.12.2026): "Ganz unten der Hinweis, dass KI Fehler
                  // machen kann ... ein kleines bisschen weiter nach
                  // oben, weil es ein bisschen zu niedrig ist. Also
                  // zwischen der Sprechblase wo man reinschreiben kann
                  // und darunter ist noch ein bisschen Luft."
                  //
                  // DER GRUND DER LUFT: Die Eingabeleiste des
                  // SecureComposer hebt die System-Leiste am unteren
                  // Rand (SafeArea) zwischen Eingabezeile und Fußzeile
                  // ab - auf dem Gerät war das die sichtbare Lücke, und
                  // die Fußzeile selbst lag IN der System-Leiste (zu
                  // unten). Der Abstand wird deshalb hier weggenommen
                  // (removePadding) und stattdessen UNTER der Leiste
                  // wieder angehängt: die Fußzeile rückt dicht an die
                  // Eingabe heran und bleibt klar über der
                  // System-Leiste.
                  MediaQuery.removePadding(
                    context: context,
                    removeBottom: true,
                    child: SecureComposer(
                      controller: _feld,
                      hintText: L10n.t(context, 'sanctuary.reflexionFeld'),
                      // KLEINER ANFANG (NUTZERWUNSCH 19.12.2026): "dieser
                      // Bereich ein bisschen kleiner" - das Feld beginnt
                      // einzeilig und wächst nur mit dem Text.
                      minLines: 1,
                      maxLines: 4,
                      // ENGER AN DER FUSSZEILE (NUTZERBEFUND 19.12.2026):
                      // statt des allseitigen Standard-Abstands bleibt
                      // unter der Eingabezeile nur noch ein Rest.
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                      // Die Senden-Taste rechts im Feld ersetzt den Knopf
                      // "Reflexion starten" - während etwas läuft, wird
                      // sie zum Abbruch-Knopf.
                      onSend: inferenz.laeuft
                          ? _abbrechen
                          : () => unawaited(_starten()),
                      sendIcon: inferenz.laeuft ? Icons.stop : Icons.send,
                      sendEnabled: kannStarten || inferenz.laeuft,
                      sendTooltip: L10n.t(
                        context,
                        inferenz.laeuft
                            ? 'sanctuary.abbrechen'
                            : 'sanctuary.starten',
                      ),
                      // DER KLEINE HINWEIS (NUTZERWUNSCH 19.12.2026):
                      // "Dieser Hinweis mit 'KI kann Fehler machen' ...
                      // kleiner irgendwo anzeigen." Als Fußzeile bleibt er
                      // sichtbar - auch über der eigenen Tastatur.
                      footer: const SanctuaryPflichtbannerKompakt(),
                    ),
                  ),
                  // DER RAUM FÜR DIE SYSTEM-LEISTE: er gehört UNTER die
                  // Eingabeleiste (siehe oben) - die Fußzeile bleibt
                  // darüber.
                  SizedBox(height: MediaQuery.paddingOf(context).bottom),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Das Blatt mit den Notfallkontakten (der Knopf in der Kopfzeile).
class _HilfeSheet extends StatelessWidget {
  const _HilfeSheet();

  @override
  Widget build(BuildContext context) {
    const krise = SanctuaryKrise(stufe: KriseStufe.hoch, treffer: 'manuell');
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: SanctuaryKriseBanner(
          krise: krise,
          zeigeHinweis: false,
          aufGedrueckt: () => Navigator.of(context).maybePop(),
        ),
      ),
    );
  }
}
