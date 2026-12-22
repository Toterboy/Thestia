// Der KI-Reflexions-Chat des Sanctuary - ein eigener Bildschirm.
//
// NUTZERWUNSCH (20.12.2026, REDESIGN): "Das Design des Sanctuary-
// Bereichs müssen wir überarbeiten. Die Idee ist gut, aber es muss
// einfacher werden für Leute, die nicht im Thema sind." Und: "der
// 'Gespräch vorbereiten'-Screen ENTFÄLLT komplett!" Seitdem ist DIESER
// Bildschirm das ganze Gespräch - alles, was es braucht, steckt hier:
//
//   * DIE KOPFZEILE zeigt das gewählte Modell und die Rolle und ist
//     ANTIPPBAR - ein Blatt zum Wechseln beider (Modell: alle
//     importierten, mit "Entladen" und einem Stift zum Umbenennen;
//     Rolle: die drei Rollen mit ihren Erläuterungen). Sie sitzt in
//     einem abgerundeten Rahmen im App-Design (NUTZERWUNSCH
//     21.12.2026). AM ANFANG, solange kein Modell gewählt und kein
//     Gespräch offen ist, steht dort der Platzhalter "Modell und Rolle
//     wählen" - erst nach der Auswahl stehen die Werte dort.
//   * DAS MODELL WIRD NICHT VORGELADEN: es lädt AUTOMATISCH beim
//     Senden der ersten Nachricht (sichtbar als "Modell wird geladen").
//     Der Lade-Merker ("Trotzdem versuchen") gilt weiter - gegen eine
//     Endlosschleife nach einem Absturz.
//   * DAS PLUS LINKS IN DER TEXTBLASE (NUTZERWUNSCH 21.12.2026)
//     öffnet ein kleines Menü: "Nachdenken an/aus" (Zustand sichtbar)
//     und "Bild anhängen" (nur bei multimodalen Modellen). Die alte
//     Glühbirne-Leiste ist damit weg - die Eingabe beginnt einzeilig
//     und wächst beim Schreiben bis vier Zeilen.
//   * DER GEDANKENGANG steht getrennt von der Antwort: die Blase
//     trägt NUR die Antwort, darüber das aufklappbare Element ("Denkt
//     nach …" während des Laufs, danach "Nachgedacht für X Sekunden",
//     siehe sanctuary_gedankengang.dart).
//   * DER ABSENDER: jede Modell-Antwort zeigt das Modell als Person
//     ("Gemma 4 E2B" über der Blase), die eigene Seite bleibt "Du".
//     Unten links an der Antwort stehen die kleinen Aktionen
//     Kopieren, Neu generieren und Löschen (NUTZERWUNSCH 21.12.2026).
//   * INKOGNITO OBEN RECHTS: ein GEIST, zweizuständig - gefüllt =
//     "wird nicht gespeichert" (die Vorgabe, Datenschutz-Vorgabe vom
//     19.12.2026), nur Kontur = "wird gespeichert". Solange Inkognito
//     aktiv ist, rahmt ein dezent, abgerundeter Rand den ganzen
//     Bildschirm ein ("das ist ein vorübergehender Chat") - er wird
//     nur gemalt und stört die Bedienung nicht.
//   * DIE FUSSZEILE ist eine knappe Zeile ("KI kann Fehler machen …"),
//     wie bei üblichen Chatbots.
//
// DER REST BLEIBT: die Krisen-Erkennung bei jedem Tastendruck UND auf
// der Antwort des Modells, der Knopf mit den Notfallkontakten in der
// Kopfzeile, die gespeicherten Gespräche ("Deine Gespräche") samt
// Verlauf-Wiederherstellung.
//
// STABILITÄT: das Eingabefeld wohnt weiter im SecureComposer (eigene
// Tastatur der App, Senden-Taste rechts im Feld) - das Plus-Menü sitzt
// links IN der Textblase, der künftige Bild-Anhang steckt darin.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/sanctuary/sanctuary_gespraeche_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_inferenz_provider.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/services/sanctuary/sanctuary_krise.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/utils/common/best_effort.dart';
import 'package:thestia/widgets/chat/secure_composer.dart';
import 'package:thestia/widgets/common/buttons.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_antwort_karte.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_auswahl_sheet.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_chat_blase.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_gedankengang.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_hinweise.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_inkognito.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_krise_banner.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_plus_menue.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_rollen.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_trotzdem_dialog.dart';
import 'package:thestia/utils/common/app_log.dart';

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

  /// Der Inferenz-Notifier (für das Aufräumen beim Verlassen).
  late final SanctuaryInferenzNotifier _inferenz;

  /// Wird dieses Gespräch auf dem Gerät behalten?
  ///
  /// NUTZERWUNSCH (20.12.2026): "VORGABE IST 'NICHT SPEICHERN' … der
  /// Nutzer schaltet aktiv auf 'behalten'." Die Vorgabe ist deshalb
  /// FALSCH (Inkognito an, oben rechts sichtbar) - ein geöffnetes
  /// gespeichertes Gespräch bleibt selbstverständlich gespeichert.
  bool _behalten = false;

  /// Das Modell, mit dem reflektiert wird (das gewählte, sonst das
  /// erste der Liste).
  ///
  /// AUDIT 4 (H2): eine Auswahl, die es nicht mehr gibt (gelöscht),
  /// wird ignoriert - sonst hieß es weiter "Für diese Reflexion: X"
  /// und der Start lief gegen eine gelöschte Datei.
  SanctuaryModell? _modellFuer(List<SanctuaryModell> modelle) {
    return sanctuaryModellFuer(modelle, ref.read(gewaehltesModellProvider));
  }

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
    // löscht." Die Wahl steckt im Inkognito-Symbol (NUTZERWUNSCH
    // 20.12.2026, Vorgabe "nicht speichern").
    //
    // DER WEG: Der Stand wird vorher gemerkt (Lesen) und erst NACH
    // dem Ablösen des Elements abgeschlossen - ein Zustands-Schreiben
    // im dispose selbst läuft auf ein totes Element (Audit 4, H1).
    // Danach beginnt der nächste Besuch mit einem neuen Gespräch. Die
    // Denkstufe bleibt pro Gespräch gespeichert (NUTZERWUNSCH
    // 20.12.2026).
    //
    // DER ZUGRIFF DARF NICHT WERFEN (21.12.2026, im Test gesehen:
    // "Tried to use SanctuaryInferenzNotifier after dispose"): ist
    // der Container schon abgebaut (das Ende des Tests), bleibt das
    // Gespräch ungeschrieben - der Bildschirm geht trotzdem sauber
    // weg. Der Grund wird gemeldet, nicht verschluckt.
    try {
      final stand = _inferenz.verlaufFuerGespraech;
      final rolle = _inferenz.rolleFuerGespraech;
      final denkstufe = _inferenz.denkstufeFuerGespraech;
      scheduleMicrotask(() async {
        await _gespraeche.gespraechBeenden(
          nachrichten: stand,
          rolle: rolle,
          denkstufe: denkstufe,
        );
        _inferenz.gespraechLeeren();
      });
    } on StateError catch (fehler) {
      appLog('[KiChatScreen] Gesprächsstand nicht lesbar: $fehler');
    }
    // AUDIT 4 (H1): ein geladenes Modell belegt 1-3 GB RAM. Der
    // Bildschirm gibt es hier frei - OHNE Zustands-Schreiben: beim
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
    // Gespräch, nicht als Vorgabe für künftige. Deshalb zeigt das
    // Inkognito-Symbol oben rechts hier "wird gespeichert".
    setState(() => _behalten = true);
    _inferenz.gespraechLaden(
      gespraech.nachrichten,
      rolle: gespraech.rolle,
      denkstufe: gespraech.denkstufe,
    );
    _nachUnten();
  }

  /// Der letzte Stand der Bedingung "es ist Text da".
  ///
  /// ÜBERGABE DES TASTATUR-ARBEITSGANGS (21.12.2026): "die
  /// Chat-Oberfläche baut pro Textänderung um" - ab jetzt wird nur
  /// noch gebaut, wenn sich WIRKLICH etwas ändert. Die Eingabe selbst
  /// zählt ihre Zeilen und Zeichen selbst (sie hängt am Controller),
  /// und der Senden-Knopf fragt nur "ist Text da?" - leer oder nicht
  /// leer. Ein zweites, drittes Zeichen löst also keinen Umbau mehr
  /// aus; die Krisen-Prüfung bei jedem Tastendruck bleibt unverändert
  /// (sie schreibt ihren eigenen Zustand und meldet sich nur bei
  /// einer Änderung).
  bool _textDa = false;

  /// Prüft den Text und merkt sich das Ergebnis (in der Oberfläche).
  void _pruefe() {
    ref.read(sanctuaryKriseProvider.notifier).pruefe(_feld.text);
    if (!mounted) return;
    final textDa = _feld.text.trim().isNotEmpty;
    if (textDa == _textDa) return;
    _textDa = textDa;
    setState(() {});
  }

  /// Startet die Reflexion (das Modell antwortet).
  ///
  /// AUTO-LADEN (NUTZERWUNSCH 20.12.2026): "es lädt AUTOMATISCH beim
  /// Senden der ersten Nachricht (sichtbarer Lade-Zustand 'Modell wird
  /// geladen …')." Das Modell wird über das SENDEN geladen - ein
  /// eigener "Modell laden"-Knopf ist nicht mehr nötig. Der Lade-Merker
  /// bleibt der Sperre gegen eine Endlosschleife (Ausweg: "Trotzdem
  /// versuchen").
  Future<void> _starten() async {
    final modell = _modellFuer(ref.read(sanctuaryModelleProvider));
    if (modell == null) return;
    // DAS FELD WIRD LEER: die Nachricht gehört ab jetzt zum Gespräch
    // (wie in jedem Chat) - der Weg zurück ist "Antwort verwerfen".
    // Ein gescheiterter Lauf meldet sich im Feld-Block über der
    // Eingabe, und "Trotzdem versuchen" arbeitet mit der Nachricht aus
    // dem Gespräch weiter (sie wird nicht ein zweites Mal eingehängt).
    final text = _feld.text;
    _feld.clear();
    final notifier = ref.read(sanctuaryInferenzProvider.notifier);
    await notifier.starte(
      text,
      modellPfad: modell.pfad,
      modellGroesse: modell.groesseBytes,
      // DER ABSENDER (NUTZERWUNSCH 20.12.2026): "das MODELL ALS
      // ABSENDER" - die Antwort heißt dann "Gemma 4 E2B".
      modellName: modell.anzeigeName,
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

  /// Kopiert die Antwort in die Zwischenablage.
  ///
  /// NUTZERWUNSCH (21.12.2026): "KOPIEREN (Zwischenablage, kurze
  /// Meldung)" - nach dem Kopieren meldet sich eine kurze Zeile.
  ///
  /// DER WEG: Das Schreiben in die Zwischenablage läuft über
  /// [bestEffortOr] - ein Gerät, das sich dort querstellt, darf weder
  /// den Knopf noch die Meldung kaputt machen (gemeldet wird der
  /// Fehler ins Log).
  Future<void> _kopieren() async {
    final antwort = ref.read(sanctuaryInferenzProvider).antwort;
    if (antwort.trim().isEmpty) return;
    await bestEffortOr<bool>('sanctuary.kopieren', () async {
      await Clipboard.setData(ClipboardData(text: antwort));
      return true;
    }, false);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(L10n.t(context, 'sanctuary.kopiert')),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Lässt die Antwort auf die letzte Nachricht neu erzeugen.
  ///
  /// NUTZERWUNSCH (21.12.2026): "NEU GENERIEREN … lässt die Antwort
  /// neu erzeugen." Der Weg ist wie bei "Trotzdem versuchen" gelöst
  /// (keine doppelten Blasen): die Nutzernachricht steht schon im
  /// Gespräch, die alte Antwort wird verworfen und der Lauf startet
  /// mit demselben Verlauf neu (siehe
  /// [SanctuaryInferenzNotifier.neuGenerieren]).
  Future<void> _neuGenerieren() async {
    final modell = _modellFuer(ref.read(sanctuaryModelleProvider));
    if (modell == null) return;
    await ref
        .read(sanctuaryInferenzProvider.notifier)
        .neuGenerieren(
          modellPfad: modell.pfad,
          modellGroesse: modell.groesseBytes,
          modellName: modell.anzeigeName,
        );
  }

  /// Löscht die sichtbare Antwort (der Mülleimer an der Antwort).
  ///
  /// NUTZERWUNSCH (21.12.2026): "LöSCHEN (Mueleimer)" - die Antwort
  /// verschwindet, das Gespräch bleibt.
  void _loeschen() {
    ref.read(sanctuaryInferenzProvider.notifier).antwortLoeschen();
  }

  /// Der Knopf "Trotzdem versuchen" im Chat - einmalig gegen die
  /// Sperre des Lade-Merkers.
  ///
  /// DER WEG (20.12.2026, NUTZERBEFUND "Beim Laden, also ich gebe eine
  /// Nachricht ein, dann lädt ja das Modell"): Das Modell wird über
  /// das SENDEN geladen - der Ausweg aus der Sperre gehört deshalb
  /// HIERHER. Der Versuch wird nach der Bestätigung SOFORT erneut
  /// gestartet (siehe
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
          modellName: modell.anzeigeName,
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

  /// Öffnet die Auswahl aus der Kopfzeile (Modell und Rolle).
  ///
  /// NUTZERWUNSCH (20.12.2026): "Kopfzeile: … zeigt DAS GEWÄHLTE
  /// MODELL UND DIE ROLLE, und sie ist ANTIIPPBAR -> öffnet eine
  /// Auswahl."
  void _oeffneAuswahl() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => const SanctuaryAuswahlSheet(),
    );
  }

  /// Schaltet Inkognito um: "wird gespeichert" / "wird nicht
  /// gespeichert" (NUTZERWUNSCH 20.12.2026).
  void _inkognitoWechseln() {
    setState(() => _behalten = !_behalten);
    _gespraeche.aufbewahrenWaehlen(_behalten);
  }

  /// Schaltet die Denkstufe (die Glühbirne neben der Eingabe).
  ///
  /// NUTZERWUNSCH (20.12.2026): "AN = leuchtet, AUS = nicht leuchtet …
  /// Die Einstellung wirkt auf den nächsten Lade-/Antwortlauf und bleibt
  /// pro Gespräch gespeichert."
  void _denkstufeWechseln() {
    ref.read(sanctuaryInferenzProvider.notifier).denkstufeWechseln();
  }

  /// Der künftige Bild-Anhang (NUTZERWUNSCH 20.12.2026, v0.12).
  ///
  /// DIE HALTERUNG IST FERTIG: das Plus-Symbol neben dem Eingabefeld
  /// erscheint nur bei multimodalen Modellen - solche Modelle gibt es
  /// erst mit v0.12 (mmproj/Multimodal). Bis dahin sagt dieser Weg nur,
  /// was kommt: "Das Plus darf KEINE Funktion ohne Modell anbieten" -
  /// ohne multimodales Modell gibt es das Symbol gar nicht.
  void _bildAnhaengen() {
    final text = L10n.t(context, 'sanctuary.bildKommt');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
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
    // Antwort holen die Ansicht dorthin. Beim Denkstufe-Lauf zählt
    // auch der erste Gedankengang (er öffnet das aufklappbare Element).
    ref.listen(sanctuaryInferenzProvider, (vorher, jetzt) {
      if (vorher == null) return;
      final neueNachricht = jetzt.verlauf.length != vorher.verlauf.length;
      final ersteTokens = jetzt.antwort.isNotEmpty && vorher.antwort.isEmpty;
      final ersterGedanke =
          jetzt.gedankengang.isNotEmpty && vorher.gedankengang.isEmpty;
      final fertig =
          jetzt.phase == InferenzPhase.fertig &&
          vorher.phase != InferenzPhase.fertig;
      if (neueNachricht || ersteTokens || ersterGedanke || fertig) {
        _nachUnten();
      }
    });

    // Die KI-Zusatzfunktionen (0.11.0): nur die Extras hängen an diesem
    // Regler - die Sicherheitsprüfungen der App laufen unabhängig davon.
    final kiExtras = ref.watch(settingsProvider).kiExtrasEnabled;

    // Das gewählte Modell (in der Kopfzeile sichtbar, dort wechselbar).
    final gewaehlt = sanctuaryModellFuer(
      modelle,
      ref.watch(gewaehltesModellProvider),
    );
    final kannStarten =
        gewaehlt != null && _feld.text.trim().isNotEmpty && !inferenz.laeuft;

    // DER SCHREIB-/LADE-ZUSTAND: solange das Modell lädt oder die
    // ersten Worte noch fehlen, steht als Blase links, dass die KI
    // schreibt (beim Laden: "Modell wird geladen"). Sobald Worte kommen
    // (oder der Gedankengang), trägt das aufklappbare Element bzw. die
    // Antwort-Karte sie.
    final zeigtSchreibt =
        inferenz.laeuft &&
        inferenz.antwort.isEmpty &&
        inferenz.gedankengang.isEmpty;

    // DAS PLUS IN DER BLASE (NUTZERWUNSCH 21.12.2026): "Nachdenken
    // an/aus" und "Bild anhängen" (nur bei multimodalen Modellen) -
    // die alte Glühbirne-Leiste ist damit weg. Die Denkstufe bleibt
    // eine Gesprächs-Einstellung: sichtbar im Menü, wirksam auf den
    // nächsten Lauf bei Modellen, die nachdenken können.

    // DER KOPF (NUTZERWUNSCH 20.12.2026 und 21.12.2026): Modell UND
    // Rolle, antippbar zur Auswahl - in einem abgerundeten Rahmen im
    // App-Design (hervorgehoben). AM CHAT-ANFANG (solange kein Modell
    // gewählt und kein Gespräch offen ist) steht dort der Platzhalter
    // "Modell und Rolle wählen" - erst nach der Auswahl stehen die
    // Werte dort.
    final explizitGewaehlt = ref.watch(gewaehltesModellProvider) != null;
    final ohneWahl = !explizitGewaehlt && inferenz.verlauf.isEmpty;
    final kopfName = ohneWahl
        ? L10n.t(context, 'sanctuary.kopfPlatzhalter')
        : (gewaehlt?.anzeigeName ?? L10n.t(context, 'sanctuary.kiChatTitel'));
    final kopfUnter = ohneWahl
        ? L10n.t(context, 'sanctuary.kopfPlatzhalterUnter')
        : L10n.tf(context, 'sanctuary.rolleAktiv', {
            'rolle': sanctuaryRolleName(context, inferenz.rolle),
          });

    return SanctuaryInkognitoRahmen(
      // DER RAHMEN (NUTZERWUNSCH 21.12.2026): solange Inkognito aktiv
      // ist ("wird nicht gespeichert"), rahmt ein dezent, abgerundeter
      // Rand den ganzen Bildschirm ein - nur gemalt, ohne Einfluss auf
      // Layout und Bedienung (siehe SanctuaryInkognitoRahmen).
      aktiv: !_behalten,
      child: Scaffold(
        appBar: AppBar(
          title: Semantics(
            button: true,
            child: Tooltip(
              message: L10n.t(context, 'sanctuary.kopfOeffnen'),
              child: InkWell(
                onTap: _oeffneAuswahl,
                borderRadius: BorderRadius.circular(12),
                // DIE KOPFZEILE IM RAHMEN (NUTZERWUNSCH 21.12.2026):
                // "bekommt einen abgerundeten Rahmen im App-Design
                // (hervorgehoben, ansprechend)".
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              kopfName,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.bold),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.expand_more, size: 18),
                        ],
                      ),
                      Text(
                        kopfUnter,
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          actions: [
            // INKOGNITO OBEN RECHTS (NUTZERWUNSCH 21.12.2026): ein
            // GEIST - gefüllt = Inkognito an (wird nicht gespeichert),
            // nur Kontur = wird gespeichert. Die kurze Textzeile ist
            // dafür entfallen: der Knopf nennt seinen Zustand selbst
            // (Tooltip und Screenreader).
            SanctuaryInkognitoKnopf(
              wirdBehalten: _behalten,
              onToggle: _inkognitoWechseln,
            ),
            // DER KNOPF BLEIBT: Auch wenn der Hinweis weggetippt wurde,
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
            Expanded(
              child: ListView(
                controller: _liste,
                padding: const EdgeInsets.all(16),
                children: [
                  if (!kiExtras) ...[
                    // Der Regler in den Einstellungen ist zu: nur die
                    // Extras sind weg, das Pflichtbanner bleibt.
                    const SanctuaryKiAusHinweis(),
                    const SizedBox(height: 8),
                    // AUCH OHNE EXTRAS BLEIBT DER HINWEIS (Plan
                    // 0.11.0: "gehört zu jedem Blick auf den
                    // Sanctuary").
                    const SanctuaryPflichtbannerKompakt(),
                  ] else ...[
                    // OHNE MODELL: ein kurzer Hinweis mit dem Weg zu den
                    // Vorschlägen (NUTZERWUNSCH 20.12.2026, "einfacher
                    // werden für Leute, die nicht im Thema sind").
                    if (modelle.isEmpty) ...[
                      Text(
                        L10n.t(context, 'sanctuary.keinModell'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      SecondaryButton(
                        label: L10n.t(context, 'sanctuary.vorschlaegeOeffnen'),
                        onPressed: () =>
                            context.push(AppRoutes.sanctuaryVorschlaege),
                      ),
                    ],
                    // DER VERLAUF ALS BLASEN (NUTZERWUNSCH 18.12.2026):
                    // "Der Chat soll mehr wie der Chat mit anderen echten
                    // Personen aufgebaut sein." Eigene Nachrichten rechts
                    // und dunkel, die der KI links und hell - jede mit
                    // ihrem Absender (NUTZERWUNSCH 20.12.2026).
                    for (final nachricht in inferenz.verlauf)
                      SanctuaryChatBlase(
                        text: nachricht.text,
                        istNutzer: nachricht.istNutzer,
                        absender: nachricht.absender,
                        gedanke: nachricht.gedanke,
                        gedankeDauer: nachricht.gedankeDauer,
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
                              // DER TEXT BRICHT UM: die Zeile bleibt
                              // schmal (mainAxisSize min), ein zu langer
                              // Lade-Text darf aber umbrechen statt über
                              // den Rand zu laufen.
                              Flexible(
                                child: Text(
                                  inferenz.phase == InferenzPhase.laedt
                                      ? L10n.t(context, 'sanctuary.kiLaedt')
                                      : L10n.t(context, 'sanctuary.kiSchreibt'),
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    // DER GEDANKENGANG DER LAUFENDEN ANTWORT
                    // (NUTZERWUNSCH 20.12.2026): "als AUFKLAPPBARES
                    // Element ('Denkt nach…' während des Laufs)" - er
                    // wächst sichtbar mit, die Blase darunter bleibt die
                    // reine Antwort.
                    if (inferenz.gedankengang.isNotEmpty) ...[
                      SanctuaryGedankengang(
                        text: inferenz.gedankengang,
                        laeuft: inferenz.laeuft,
                        dauer: inferenz.gedankDauer,
                      ),
                    ],
                    // DIE ANTWORT-KARTE: die jüngste Antwort - links
                    // wie eine Blase der KI, mit ihrem Absender (dem
                    // Modell) und den kleinen AKTIONEN unten links:
                    // Kopieren, Neu generieren, Löschen (NUTZERWUNSCH
                    // 21.12.2026 - "Antwort verwerfen" ist damit weg,
                    // Daumen gibt es bewusst nicht). Der KRISENHINWEIS
                    // bleibt: wird in der Antwort eine Krise erkannt,
                    // erscheint das Banner (unter dem Modell, Plan
                    // 0.11.0) - sichtbar über dem Eingabefeld.
                    if (inferenz.antwort.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      SanctuaryAntwortKarte(
                        text: inferenz.antwort,
                        absender: inferenz.absender?.trim().isNotEmpty ?? false
                            ? inferenz.absender!
                            : L10n.t(context, 'sanctuary.kiAbsender'),
                        laeuft: inferenz.laeuft,
                        onKopieren: () => unawaited(_kopieren()),
                        onNeuGenerieren: () => unawaited(_neuGenerieren()),
                        onLoeschen: _loeschen,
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
            // ENGE EINBETTUNG (ÜBERGABE DES TASTATUR-ARBEITSGANGS
            // 21.12.2026): "die äußersten ~9 px der Randtasten nicht
            // direkt tippbar" - die Polsterung links/rechts um Tastatur
            // und Eingabe ist deshalb auf 4 px gesenkt (vorher 12), und
            // der eigene Streifen unter der Tastatur ist weg: die
            // Tastatur deckt den Systemrand inzwischen SELBST ab (ihr
            // Kasten reicht bis an den Bildschirmrand).
            if (kiExtras)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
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
                    // DER AUSWEG AUS DER SPERRE (20.12.2026): Das Modell
                    // wird über das SENDEN geladen - die Sperre nach
                    // einem Absturz braucht deshalb auch hier einen
                    // Ausweg. Der Knopf steht, wenn der Merker dieses
                    // Modell sperrt; die Zeile darüber (oder die
                    // Fehlermeldung) sagt, warum. OHNE Fehlermeldung
                    // steht die Warnzeile selbst hier.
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
                        // ENGER AN DER FUSSZEILE: statt des allseitigen
                        // Standard-Abstands bleibt unter der Eingabezeile
                        // nur noch ein Rest. Und KNAPPER INNEN (21.12.2026,
                        // "SOLL: standardmäßig 1 ZEILE"): das leere Feld
                        // ist nur so hoch wie eine Zeile und wächst beim
                        // Schreiben bis maxLines. Die Polsterung
                        // links/rechts ist zugunsten der Randtasten auf
                        // 4 px gesenkt (Übergabe des Tastatur-
                        // Arbeitsgangs) - die Blase wird dadurch breiter
                        // (NUTZERWUNSCH 21.12.2026).
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 2),
                        innenabstand: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        // EINZEILIG AUCH FÜR DEN PLATZHALTER: sein
                        // Umbruch war der Grund für das hohe Feld
                        // ("aktuell 3 Zeilen hoch", NUTZERWUNSCH
                        // 21.12.2026).
                        hinweisMaxZeilen: 1,
                        // DAS PLUS LINKS IN DER TEXTBLASE (NUTZERWUNSCH
                        // 21.12.2026): "design-mäßig integriert, der Text
                        // läuft NICHT darüber". Es öffnet ein kleines
                        // Menü - "Nachdenken an/aus" (Zustand sichtbar)
                        // und "Bild anhängen" (nur bei multimodalen
                        // Modellen, die Halterung ist fertig).
                        knopfInBubble: SanctuaryPlusKnopf(
                          denkstufe: inferenz.denkstufe,
                          multimodal: gewaehlt?.multimodal ?? false,
                          onDenkstufe: _denkstufeWechseln,
                          onBild: _bildAnhaengen,
                        ),
                        // Die Senden-Taste rechts im Feld - während etwas
                        // läuft, wird sie zum Abbruch-Knopf.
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
                        // DIE KURZE FUSSZEILE (NUTZERWUNSCH 20.12.2026):
                        // "KI kann Fehler machen" + kurzer Zusatz als
                        // EINE knappe Zeile, wie bei üblichen Chatbots.
                        footer: const SanctuaryPflichtbannerKompakt(),
                        // DER SYSTEMRAND UNTEN (ÜBERGABE DES TASTATUR-
                        // ARBEITSGANGS 21.12.2026): der Streifen unter
                        // der Tastatur ist weg - die Fußzeile bekommt
                        // ihren Abstand zur System-Leiste stattdessen
                        // hier (außerhalb der Umhüllung, die ihn
                        // verbirgt), und nur, solange keine Tastatur
                        // offen ist.
                        systemRandUnten: MediaQuery.viewPaddingOf(context)
                            .bottom,
                      ),
                    ),
                    // DER STREIFEN FÜR DIE SYSTEM-LEISTE IST WEG
                    // (ÜBERGABE DES TASTATUR-ARBEITSGANGS 21.12.2026):
                    // "ein eigener Streifen unter der Tastatur" war
                    // Teil der gemeldeten Luft - die Tastatur deckt den
                    // Systemrand inzwischen SELBST ab (ihr Kasten reicht
                    // bis an den Bildschirmrand).
                  ],
                ),
              ),
          ],
        ),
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
