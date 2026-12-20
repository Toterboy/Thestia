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
//     importierten, mit "Entladen"; Rolle: die drei Rollen mit ihren
//     Erläuterungen). Während die KI schreibt, ist der Modellwechsel
//     gesperrt (mit klarem Hinweis).
//   * DAS MODELL WIRD NICHT VORGELADEN: es lädt AUTOMATISCH beim
//     Senden der ersten Nachricht (sichtbar als "Modell wird geladen").
//     Der Lade-Merker ("Trotzdem versuchen") gilt weiter - gegen eine
//     Endlosschleife nach einem Absturz.
//   * DIE GLÜHBIRNE neben der Eingabe schaltet die Denkstufe um (AN =
//     das Modell überlegt sichtbar, AUS = direkte Antwort). Sie
//     erscheint nur bei Modellen, die Reasoning unterstützen (LFM3-
//     Familie). Der Gedankengang läuft als aufklappbares Element im
//     Gespräch, die Blasen tragen nur die Antwort.
//   * DER ABSENDER: jede Modell-Antwort zeigt das Modell als Person
//     ("Gemma 4 E2B" über der Blase), die eigene Seite bleibt "Du".
//   * INKOGNITO OBEN RECHTS: die Vorgabe ist "wird nicht gespeichert"
//     (Datenschutz-Vorgabe vom 19.12.2026) - ein Druck schaltet auf
//     "wird gespeichert" und zurück (zweizuständiges Symbol mit klarem
//     Hinweis im Kopfbereich).
//   * DIE FUSSZEILE ist eine knappe Zeile ("KI kann Fehler machen …"),
//     wie bei üblichen Chatbots.
//
// DER REST BLEIBT: die Krisen-Erkennung bei jedem Tastendruck UND auf
// der Antwort des Modells, der Knopf mit den Notfallkontakten in der
// Kopfzeile, die gespeicherten Gespräche ("Deine Gespräche") samt
// Verlauf-Wiederherstellung.
//
// STABILITÄT: das Eingabefeld wohnt weiter im SecureComposer (eigene
// Tastatur der App, Senden-Taste rechts im Feld) - die Glühbirne und
// der künftige Bild-Anhang liegen als eigene Tasten davor.
import 'dart:async';

import 'package:flutter/material.dart';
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
import 'package:thestia/widgets/chat/secure_composer.dart';
import 'package:thestia/widgets/common/buttons.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_auswahl_sheet.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_chat_blase.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_gedankengang.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_hinweise.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_inkognito.dart';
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
    // DER WEG: Der Stand wird vorher gemerkt (Lesen schadet nicht) und
    // erst NACH dem Ablösen des Elements abgeschlossen - ein
    // Zustands-Schreiben im dispose selbst läuft auf ein totes Element
    // (Audit 4, H1). Danach beginnt der nächste Besuch mit einem neuen
    // Gespräch. Die Denkstufe bleibt pro Gespräch gespeichert
    // (NUTZERWUNSCH 20.12.2026).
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

  /// Verwirft die Antwort (der Weg zurück zum leeren Feld).
  ///
  /// DER WEG: Wie bisher gibt das Verwerfen auch das Modell frei. Das
  /// GESPRÄCH bleibt als Verlauf erhalten (verworfen wird die Antwort,
  /// wie der Knopf sagt).
  Future<void> _verwerfen() async {
    await ref.read(sanctuaryInferenzProvider.notifier).zuruecksetzen();
    if (mounted) {
      ref.read(sanctuaryKriseProvider.notifier).pruefe(_feld.text);
    }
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

    // DIE GLÜHBIRNE (NUTZERWUNSCH 20.12.2026): NUR anzeigen bei
    // Modellen, die Reasoning unterstützen (LFM3-Familie) - Gemma 4
    // E2B kann es z. B. nicht, dort bleibt die Glühbirne weg.
    final denkstufeMoeglich = gewaehlt?.kannDenken ?? false;

    // DER KOPF (NUTZERWUNSCH 20.12.2026): Modell UND Rolle, antippbar
    // zur Auswahl - dazu der kurze Hinweis zum Inkognito-Zustand.
    final kopfName =
        gewaehlt?.anzeigeName ?? L10n.t(context, 'sanctuary.kiChatTitel');

    return Scaffold(
      appBar: AppBar(
        title: Semantics(
          button: true,
          child: Tooltip(
            message: L10n.t(context, 'sanctuary.kopfOeffnen'),
            child: InkWell(
              onTap: _oeffneAuswahl,
              borderRadius: BorderRadius.circular(12),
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
                    L10n.tf(context, 'sanctuary.rolleAktiv', {
                      'rolle': sanctuaryRolleName(context, inferenz.rolle),
                    }),
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                  // DER KURZE HINWEIS IM KOPFBEREICH (NUTZERWUNSCH
                  // 20.12.2026): der Modus muss grafisch sichtbar sein -
                  // hier als klare Zeile, dazu der Symbol-Zustand rechts.
                  Text(
                    sanctuaryInkognitoText(context, _behalten),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: _behalten
                          ? Theme.of(context).colorScheme.onSurfaceVariant
                          : Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          // INKOGNITO OBEN RECHTS (NUTZERWUNSCH 20.12.2026): ersetzt
          // den Schalter "Dieses Gespräch auf dem Gerät behalten".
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
                    ),
                  ],
                  // DIE ANTWORT-KARTE: die jüngste Antwort - links wie
                  // eine Blase der KI, mit ihrem Absender (dem Modell)
                  // und dem Weg zurück ("Antwort verwerfen"). Der
                  // KRISENHINWEIS bleibt: wird in der Antwort eine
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
                                // DER ABSENDER UND DIE BLASE - wie der
                                // Absendername im Personen-Chat
                                // (NUTZERWUNSCH 20.12.2026: "das MODELL
                                // ALS ABSENDER"). FÜR SCREENREADER:
                                // der Name ist der Absender, klar
                                // vorlesbar ("Gemma 4 E2B schreibt: …").
                                Semantics(
                                  // EIGENER KNOTEN (container): die
                                  // Beschriftung bleibt genau dieser
                                  // Blase zugeordnet.
                                  container: true,
                                  label:
                                      '${inferenz.absender?.trim().isNotEmpty ?? false ? inferenz.absender! : L10n.t(context, 'sanctuary.kiAbsender')} '
                                      '${L10n.t(context, 'sanctuary.absenderSchreibt')}: ${inferenz.antwort}',
                                  child: ExcludeSemantics(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          inferenz.absender
                                                      ?.trim()
                                                      .isNotEmpty ??
                                                  false
                                              ? inferenz.absender!
                                              : L10n.t(
                                                  context,
                                                  'sanctuary.kiAbsender',
                                                ),
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelSmall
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
                                      ],
                                    ),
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
                      // nur noch ein Rest.
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                      // DIE GLÜHBIRNE UND DER BILD-ANHANG: eigene
                      // Tasten auf der Ebene des Chatfelds, neben der
                      // Eingabe (NUTZERWUNSCH 20.12.2026).
                      leading: [
                        if (denkstufeMoeglich)
                          Semantics(
                            // EIGENER KNOTEN (container): der Zustand
                            // bleibt genau diesem Knopf zugeordnet.
                            container: true,
                            button: true,
                            toggled: inferenz.denkstufe,
                            label: L10n.t(
                              context,
                              inferenz.denkstufe
                                  ? 'sanctuary.denkstufeAn'
                                  : 'sanctuary.denkstufeAus',
                            ),
                            child: ExcludeSemantics(
                              child: IconButton(
                                icon: Icon(
                                  inferenz.denkstufe
                                      ? Icons.lightbulb
                                      : Icons.lightbulb_outline,
                                ),
                                // AN = leuchtet (Primärfarbe), AUS =
                                // nicht leuchtet (neutral).
                                color: inferenz.denkstufe
                                    ? Theme.of(context).colorScheme.primary
                                    : null,
                                tooltip: L10n.t(
                                  context,
                                  inferenz.denkstufe
                                      ? 'sanctuary.denkstufeAn'
                                      : 'sanctuary.denkstufeAus',
                                ),
                                onPressed: _denkstufeWechseln,
                              ),
                            ),
                          ),
                        // DER BILD-ANHANG (v0.12): nur sichtbar bei
                        // multimodalen Modellen - die Halterung ist
                        // fertig, solche Modelle gibt es noch nicht.
                        if (gewaehlt?.multimodal ?? false)
                          IconButton(
                            icon: const Icon(
                              Icons.add_photo_alternate_outlined,
                            ),
                            tooltip: L10n.t(context, 'sanctuary.bildAnhaengen'),
                            onPressed: _bildAnhaengen,
                          ),
                      ],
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
