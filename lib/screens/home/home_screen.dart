import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/models/settings/app_settings.dart';
import 'package:thestia/models/chat/match.dart' as match_model;
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/dating_hour/find_your_match_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/interests/interessen_screen.dart'
    show interessenInitialTabProvider;
import 'package:thestia/services/chat/seen_service.dart';
import 'package:thestia/utils/location/age_safety_rules.dart';
import 'package:thestia/widgets/common/calm_loading.dart';
import 'package:thestia/widgets/home/profil_fortschritt_karte.dart';
import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/utils/common/best_effort.dart';

// Die Teile: die drei Abschnitte mit ihren Karten. Die Hauptdatei
// war sonst zu lang (> 1000 Zeilen) - siehe
// test/code_datei_groessen_test.dart.
part 'parts/home_abschnitte.dart';

/// Hat der Nutzer schon wirklich jemanden angeschrieben?
///
/// NUTZERWUNSCH (27.10.2026): der Einstie in "Leute entdecken" soll
/// auf Aktuelles so lange stehen, bis der Nutzer einen Modus wirklich
/// BENUTZT hat - und damit gemeint ist nicht "angefasst", sondern
/// "mit jemandem geschrieben".
///
/// Die Definition im Auftrag war: "bis man eine der modi einmal genutzt
/// hat und dabei auch so richtig, also mit jemandem geschrieben hat".
///
/// Zwei Signale, und beide zählen:
///
///   * Es gibt einen **Funke** (Match). Dann hat der Nutzer die App
///     benutzt - das ist der ausdrücklich genannte Fall ("Funke ->
///     der Button geht weg").
///   * In einem Chat liegt eine **von mir gesendete** Nachricht. Dann
///     war es kein blosses Anschauen, sondern ein Gespräch.
///
/// Gesendet wird über [Message.senderId] verglichen - ungelesene
/// Nachrichten zählen NICHT, sonst wäre der Button schon nach dem
/// ersten erhaltenen Funke weg, obwohl nie geschrieben wurde.
final hatJemandenAngeschriebenProvider = Provider<bool>((ref) {
  final meineId = ref.watch(profileProvider).id;
  if (meineId.isEmpty) return false;

  // 1) Funke? Dann ist die App benutzt.
  final funken = ref.watch(serverMatchesProvider).valueOrNull;
  if (funken != null && funken.isNotEmpty) return true;

  // 2) Selbst geschrieben? Dann gab es ein echtes Gespräch.
  final matches = ref.watch(chatProvider);
  if (matches.isEmpty) return false;
  final notifier = ref.read(chatProvider.notifier);
  for (final m in matches) {
    for (final nachricht in notifier.messagesFor(m.id)) {
      if (nachricht.senderId == meineId) return true;
    }
  }
  return false;
});

/// Der Einstieg in die Begegnungs-Modi (NUTZERWUNSCH, 27.10.2026).
///
/// Bewusst eine Karte und kein PrimaryButton: die Karte kann Erklärung
/// und Icon aufnehmen und sitzt dabei in derselben Spalte wie die
/// Abschnitte darunter - der bisherige Button am Seitenende sah aus wie
/// ein Anhang.
///
/// Der Einstieg verschwindet, sobald der Nutzer wirklich jemanden
/// angeschrieben hat (siehe [hatJemandenAngeschriebenProvider]).
class _EntdeckeCard extends StatelessWidget {
  const _EntdeckeCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.primaryContainer,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: scheme.onPrimaryContainer.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.favorite, color: scheme.onPrimaryContainer),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      L10n.t(context, 'home.discover'),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: scheme.onPrimaryContainer,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      L10n.t(context, 'home.discoverSub'),
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: scheme.onPrimaryContainer),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: scheme.onPrimaryContainer),
            ],
          ),
        ),
      ),
    );
  }
}

/// Öffnet Interessen auf dem passenden Tab per Push (v0.9.1): Likes ->
/// Erhalten (1), Funken/Nachrichten -> Funken (2). Zurück landet wieder
/// auf Aktuelles.
void _goToInteressenTab(BuildContext context, int tab) {
  bestEffortSync('containerOf.read', () {
    ProviderScope.containerOf(context)
            .read(interessenInitialTabProvider.notifier)
            .state =
        tab;
  });
  context.push(AppRoutes.interessen);
}

/// Start-/Dashboard-Screen ("Aktuelles") mit drei Bereichen:
/// - Neue Nachrichten (bis 5 Einträge mit Vorschau)
/// - Neue Likes (Anzahl + Navigation zu Likes-Screen)
/// - Neue Matches (Anzahl + Navigation zu Matches)
///
/// Badges verschwinden beim Ansehen (v0.9.1, Seen-Tracking) und die
/// Zähler laden neu bei Rückkehr (RouteObserver) und App-Resume.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with RouteAware, WidgetsBindingObserver {
  /// Sind die Server-Funken schon einmal angekommen?
  ///
  /// AUFBLITZEN (NUTZERBEFUND 19.12.2026): die Entdecken-Karte zeigt
  /// sich nur, wenn der Nutzer noch niemanden angeschrieben hat. Diese
  /// Frage ist aber erst beantwortbar, wenn die Funken vom Server da
  /// sind - vorher steht die Karte falsch da und verschwindet wieder
  /// ("ploppt immer noch kurz auf"). Der Merker wird beim ersten
  /// Ergebnis gesetzt und bleibt (siehe build).
  bool _funkenBekannt = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) {
      routeObserver.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    bestEffortSync('unsubscribe', () {
      routeObserver.unsubscribe(this);
    });
    super.dispose();
  }

  @override
  void didPopNext() {
    // Von gepushter Seite zurück (z. B. Chat/Interessen): Zähler neu.
    _refreshCounts();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Aus Hintergrund zurück: Funken/Likes könnten sich geändert haben
    // (anderes Gerät) - neu laden.
    if (state == AppLifecycleState.resumed && mounted) {
      _refreshCounts();
    }
  }

  void _refreshCounts() {
    bestEffortSync('invalidate', () {
      ref.invalidate(pendingLikesCountProvider);
      ref.invalidate(receivedLikesProvider);
      ref.invalidate(serverMatchesProvider);
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    // Verifikationsstatus für den Hinweis (v0.10.0).
    final verificationState = ref.watch(profileProvider).verificationState;
    final profile = ref.watch(profileProvider);
    final matches = ref.watch(chatProvider);
    // Seen-Version beobachten: Badges nach Ansehen neu berechnen.
    ref.watch(seenProvider);
    final seen = ref.read(seenProvider.notifier);

    // IST DAS PROFIL SCHON BEKANNT? (AUFBLITZEN, NUTZERBEFUND
    // 19.12.2026): "Das mit dem Vortschritt oder das andere bei
    // Aktuelles mit ersten Chat oder so, ploppt immer noch kurz auf und
    // verschwindet dann." Die Hinweise oben (Profil-Fortschritt,
    // Verifizierung, Entdecken) dürfen erst stehen, wenn ihre
    // Entscheidungs-Grundlage da ist - sonst zeigen sie im ersten Frame
    // den Platzhalter-Stand und verschwinden, sobald die echten Daten
    // kommen (siehe profilBekanntProvider).
    final profilBekannt = ref.watch(profilBekanntProvider);

    // Ungelesene Nachrichten über alle Matches
    final newMessages = matches.fold<int>(0, (sum, m) => sum + m.unreadCount);

    // Neue Likes = erhaltene, noch nicht angesehene (Fallback: Summe).
    //
    // LADEZUSTAND (08.12.2026, UX-Befund): während des Ladens stand
    // "Keine neuen Likes"/"Keine neuen Funken" da - der Bildschirm
    // wirkte leer, obwohl noch geladen wurde.
    final likesAsync = ref.watch(receivedLikesProvider);
    final received = likesAsync.valueOrNull;
    final likedCount = received == null
        ? (ref.watch(pendingLikesCountProvider).valueOrNull ?? 0)
        : received.where((l) => !seen.likeIds.contains(l.likeId)).length;
    final likesLaedt = received == null && likesAsync.isLoading;

    // Neue Funken = aktive Server-Funken, noch nicht angesehen, plus
    // QR-Kontakte mit ungelesenen Nachrichten (Fallback: lokale Anzahl).
    final matchesAsync = ref.watch(serverMatchesProvider);
    final serverMatches = matchesAsync.valueOrNull;
    final funkenLaedt = serverMatches == null && matchesAsync.isLoading;
    // DER AUFBLITZ-SCHUTZ FÜR DIE ENTDECKEN-KARTE (NUTZERBEFUND
    // 19.12.2026): solange die Funken noch nicht einmal da waren, ist
    // "hat der Nutzer schon geschrieben?" noch nicht entscheidbar. Der
    // Merker bleibt gesetzt, sobald die Antwort einmal vorlag - ein
    // späteres Nachladen (invalidate beim Zurückkehren) darf die Karte
    // nicht wieder verschwinden lassen.
    if (matchesAsync.hasValue || matchesAsync.hasError) {
      _funkenBekannt = true;
    }
    final int newMatches;
    if (serverMatches == null) {
      newMatches = matches.length;
    } else {
      final unseenServer = serverMatches
          .where(
            (m) => m.status == 'active' && !seen.matchIds.contains(m.matchId),
          )
          .length;
      final unseenQr = matches
          .where(
            (m) =>
                m.isQrContact &&
                m.unreadCount > 0 &&
                !seen.qrIds.contains(m.id),
          )
          .length;
      newMatches = unseenServer + unseenQr;
    }

    // Neueste 5 Matches mit ungelesenen Nachrichten für Vorschau
    final recentMatchesWithMessages =
        matches.where((m) => m.unreadCount > 0).toList()
          ..sort((a, b) => b.matchedAt.compareTo(a.matchedAt));
    final messagePreviews = recentMatchesWithMessages.take(5).toList();

    final name = profile.name.isNotEmpty
        ? profile.name
        : L10n.t(context, 'home.fallbackName');

    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t(context, 'home.title')),
        actions: [
          // NUTZERWUNSCH (30.10.2026): QR-Symbol direkt neben den
          // Einstellungen - der Weg zu "Connect to others" soll nicht
          // erst durch das Entdecken-Menü führen.
          IconButton(
            icon: const Icon(Icons.qr_code_2),
            tooltip: L10n.t(context, 'home.qrTooltip'),
            onPressed: () => context.push(AppRoutes.qrScan),
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: L10n.t(context, 'home.settingsTooltip'),
            // P: push() statt go(), damit "Zurück" in den Einstellungen
            // exakt zum aufrufenden Screen (Aktuelles) zurückkehrt.
            onPressed: () => context.push(AppRoutes.settings),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          // Likes/Match-Stand vom Server neu einlesen.
          ref.invalidate(pendingLikesCountProvider);
          ref.invalidate(receivedLikesProvider);
          ref.invalidate(serverMatchesProvider);
          ref.invalidate(chatProvider);
          await Future<void>.delayed(const Duration(milliseconds: 400));
        },
        child: CustomScrollView(
          slivers: [
            // PROFIL-FORTSCHRITT (Kurz-Setup 11.12.2026): die Einrichtung
            // fragt das Profil nicht mehr ab - dieser Hinweis zeigt, was
            // noch fehlt, und verschwindet von selbst, wenn alles
            // ausgefüllt ist.
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: ProfilFortschrittKarte(),
              ),
            ),
            // Verifikations-Hinweis (v0.10.0).
            //
            // Zwei Zustände, zwei Texte: wer noch gar nicht geprüft
            // hat, wird zur Verifizierung eingeladen; wer die Prüfung
            // schon beantragt hat, wartet - dafür gibt es nichts zu
            // tun, und das steht so da.
            //
            // Der Hinweis verschwindet, sobald freigegeben wurde. Er
            // steht bewusst OBEN, nicht in einer eigenen Sektion: er
            // betrifft den Vollzugang, und der ist die Voraussetzung
            // für die Modi.
            //
            // ER SCHEINT ERST NACH DEM LADEN (AUFBLITZEN, NUTZERBEFUND
            // 19.12.2026): vorher rechnet der Platzhalter-Stand mit
            // "nicht verifiziert" - für verifizierte Nutzer poppte die
            // Karte auf und verschwand wieder.
            if (profilBekannt &&
                verificationState != VerificationState.verified)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Card(
                    color: Theme.of(context).colorScheme.primaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              verificationState == VerificationState.underReview
                                  ? Icons.hourglass_top
                                  : Icons.verified_user_outlined,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onPrimaryContainer,
                            ),
                            title: Text(
                              L10n.t(
                                context,
                                verificationState ==
                                        VerificationState.underReview
                                    ? 'home.verifyHintReviewTitle'
                                    : 'home.verifyHintUnverifiedTitle',
                              ),
                              style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onPrimaryContainer,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            subtitle: Text(
                              L10n.t(
                                context,
                                verificationState ==
                                        VerificationState.underReview
                                    ? 'home.verifyHintReviewBody'
                                    : 'home.verifyHintUnverifiedBody',
                              ),
                              style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onPrimaryContainer,
                              ),
                            ),
                            trailing:
                                verificationState ==
                                    VerificationState.underReview
                                ? null
                                : Icon(
                                    Icons.chevron_right,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onPrimaryContainer,
                                  ),
                            onTap:
                                verificationState ==
                                    VerificationState.underReview
                                ? null
                                : () =>
                                      context.push(AppRoutes.verificationInfo),
                          ),
                          // DER KNOPF (15.11.2026): Ein Pfeil allein
                          // sagt dem Nutzer nicht, was er tun soll. Der
                          // Klick auf die Kachel war der einzige Weg zur
                          // Verifizierung - der jetzt sichtbare Knopf
                          // nennt das Ziel und ist ein Treffer für
                          // Screenreader.
                          if (verificationState !=
                              VerificationState.underReview) ...[
                            Align(
                              alignment: Alignment.centerRight,
                              child: FilledButton.icon(
                                icon: const Icon(
                                  Icons.verified_user_outlined,
                                  size: 18,
                                ),
                                label: Text(
                                  L10n.t(context, 'home.verifyHintAction'),
                                ),
                                onPressed: () =>
                                    context.push(AppRoutes.verificationInfo),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 40),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            // Pausiert-Hinweis (v0.9.1): Profil unsichtbar – mit Abkürzung
            // zu den Einstellungen zum Entpausieren.
            if (settings.paused)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Card(
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    child: ListTile(
                      leading: Icon(
                        Icons.pause_circle_outline,
                        color: Theme.of(context)
                            .colorScheme
                            .onSecondaryContainer,
                      ),
                      title: Text(
                        L10n.t(context, 'paused.homeTitle'),
                        style: TextStyle(
                          color: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      subtitle: Text(
                        L10n.t(context, 'paused.homeBody'),
                        style: TextStyle(
                          color: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push(AppRoutes.settings),
                    ),
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Hallo, $name! 🙂',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Finde Verbindungen, die mehr sehen als nur ein Foto.',
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ],
                ),
              ),
            ),

            // AKTIONS-BUTTON: Leute entdecken
            //
            // NUTZERWUNSCH (27.10.2026): die beiden Buttons am ENDE der
            // Seite ("Leute entdecken" und "Zufallschat starten") sollen
            // verschwinden. Der Einstieg gehört nach OBEN - direkt unter
            // die Begrüßung, wo er im Blick ist, bevor die Liste
            // beginnt. Früher stand die Karte am Seitenende; das war
            // genau die Stelle, von der sie weg sollte.
            //
            // Er bleibt stehen, bis der Nutzer wirklich jemanden
            // angeschrieben hat (siehe
            // [hatJemandenAngeschriebenProvider]). Wer nur empfängt,
            // hat die App noch nicht benutzt - da hilft der Einstieg noch.
            //
            // ER SCHEINT ERST, WENN DIE ENTSCHEIDUNG MÖGLICH IST
            // (AUFBLITZEN, NUTZERBEFUND 19.12.2026): "das andere bei
            // Aktuelles mit ersten Chat oder so, ploppt immer noch kurz
            // auf und verschwindet dann." Solange die Funken noch nicht
            // geladen sind, sieht "hat schon jemand geschrieben?" nach
            // "nein" aus - die Karte stand dann im ersten Frame da und
            // verschwand beim ersten Ergebnis. Sie erscheint deshalb
            // erst nach dem Laden (höchstens einmal) und bleibt dann.
            //
            // Der Zufallschat-BUTTON ist entfallen: er war eine zweite
            // Aktion auf derselben Fläche, ohne erkennbaren Grund -
            // "Zufallschat" ist ein Modus und lässt sich im Auswahl-
            // screen wählen, der ohnehin über "Leute entdecken" erreicht
            // wird.
            if (profilBekannt &&
                _funkenBekannt &&
                !ref.watch(hatJemandenAngeschriebenProvider))
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: _EntdeckeCard(
                    onTap: () => context.go(AppRoutes.swipeModeSelection),
                  ),
                ),
              ),

            // BEREICH 1: Neue Nachrichten
            _buildMessagesSection(
              context,
              ref,
              messagePreviews,
              newMessages,
              profile,
              settings,
            ),

            // BEREICH 2: Neue Likes
            _buildLikesSection(context, likedCount, profile, likesLaedt),

            // BEREICH 3: Neue Matches
            _buildMatchesSection(context, newMatches, profile, funkenLaedt),

            // Abstand unten für SafeArea
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  }
}
