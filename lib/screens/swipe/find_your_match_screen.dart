import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/dating_hour/find_your_match_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/services/server/supabase_database_service.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/services/dating_hour/find_your_match_service.dart';
import 'package:thestia/theme/app_theme.dart';
import 'package:thestia/widgets/common/calm_loading.dart';
import 'package:thestia/widgets/profile/intro_audio_player.dart';
import 'package:thestia/widgets/profile/profile_widgets.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/widgets/profile/intro_editor.dart';
import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/utils/common/app_log.dart';

/// "Find your Match": Kennenlernen über die Vorstellung (Text oder Audio)
/// statt über Fotos.
///
/// Ablauf: Eigene Vorstellung hinterlegen (Text ist Pflicht, die
/// Aufnahme freiwillig) -> Vorstellung anhören/lesen -> Liken oder
/// überspringen. Ein Like landet als
/// gerichteter Like bei der anderen Person (Reiter "Interessen" ->
/// "Erhaltene Likes"), die dort über Match oder Ablehnung entscheidet.
class FindYourMatchScreen extends ConsumerStatefulWidget {
  const FindYourMatchScreen({super.key});

  @override
  ConsumerState<FindYourMatchScreen> createState() =>
      _FindYourMatchScreenState();
}

class _FindYourMatchScreenState extends ConsumerState<FindYourMatchScreen> {
  bool _liking = false;
  bool _showIntroSetup = false;

  /// Die Auswahl: Zufallsvorstellung oder nach Kategorie.
  ///
  /// BEFUND (09.11.2026, Betreiber): "dann entweder Zufallsvorstellung
  /// oder Vorstellungen anderer nach Kategorien ansehen."
  ///
  /// Die Auswahl kommt **nach** der Vorstellungs-Prüfung: erst die
  /// eigene Vorstellung, dann die Wahl, wie es weitergeht. Und die
  /// Vorstellungs-Prüfung darf nicht doppelt fragen: `_showIntroSetup`
  /// ist genau dann true, wenn es noch keine gibt.
  bool _showChoice = false;

  String _introText = '';
  String? _introAudioPath;

  /// Der Stand, als der Vorstellungs-Editor geöffnet wurde (Punkt 10
  /// der Betreiber-Liste: "Generell"-Popup wie im Profil-Editor).
  ///
  /// Nur IM offenen Editor gibt es etwas zu verlieren - das Tippen
  /// darin ist die Arbeit, die sonst still verloren geht, wenn der
  /// Zurück-Pfeil den Editor schließt.
  String _anfangText = '';
  String? _anfangAudio;

  @override
  void initState() {
    super.initState();
    final profile = ref.read(profileProvider);
    _introText = profile.introText;
    _introAudioPath = profile.introAudioPath;
    _anfangText = profile.introText;
    _anfangAudio = profile.introAudioPath;
    _showIntroSetup = !IntroEditor.isValid(
      text: _introText,
      audioPath: _introAudioPath,
    );
    // Die Wahl kommt erst NACH der Vorstellung. Wer schon eine hat,
    // sieht sie nicht noch einmal - wer keine hat, wird zuerst
    // hingehalten.
    _showChoice = !_showIntroSetup;
    if (!_showIntroSetup) {
      Future.microtask(() => ref.read(findYourMatchProvider.notifier).load());
    }
  }

  Future<void> _saveIntro() async {
    if (!IntroEditor.isValid(text: _introText, audioPath: _introAudioPath)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'match.required')),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    await ref
        .read(profileProvider.notifier)
        .update(
          introText: _introText.trim(),
          introAudioPath: _introAudioPath,
          clearIntroAudio: _introAudioPath == null,
        );
    try {
      if (SupabaseService.isInitialized) {
        await SupabaseDatabaseService(SupabaseService.client).updateOwnProfile({
          'intro_text': _introText.trim(),
          'intro_audio_path': _introAudioPath,
        });
      }
    } catch (e) {
      appLog('[FindYourMatch] Intro-Server-Sync fehlgeschlagen: $e');
    }
    if (!mounted) return;
    setState(() {
      _showIntroSetup = false;
      _showChoice = true;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(L10n.t(context, 'fym.introSaved')),
        behavior: SnackBarBehavior.floating,
      ),
    );
    await ref.read(findYourMatchProvider.notifier).load();
  }

  /// Öffnet den Vorstellungs-Editor und merkt sich den Stand, mit dem
  /// er geöffnet wurde - erst DAVON kann man abweichen (Dirty-Flag).
  void _oeffneEditor() {
    setState(() {
      _showIntroSetup = true;
      _anfangText = _introText;
      _anfangAudio = _introAudioPath;
    });
  }

  /// Die Eingaben weichen vom Stand beim Öffnen ab?
  ///
  /// Reaktiv: Der Editor meldet jede Änderung über [IntroEditor]s
  /// onChanged - das setState löst den Rebuild aus, sonst wäre
  /// [PopScope.canPop] beim Zurücktippen veraltet (Befund 03.12.2026,
  /// "Mit anderen verbinden": ohne Rebuild wird die Änderung still
  /// verworfen).
  bool _istDreckig() =>
      _showIntroSetup &&
      (_introText != _anfangText || _introAudioPath != _anfangAudio);

  /// Fragt, was mit der ungespeicherten Vorstellung passieren soll -
  /// dieselben drei Wege wie im Profil-Editor.
  Future<String?> _frageUngespeicherteVorstellung() {
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L10n.t(ctx, 'profile.edit.unsavedTitle')),
        content: Text(L10n.t(ctx, 'fym.introUnsavedBody')),
        // NUTZERWUNSCH (14.12.2026): Buttons mittig statt rechts.
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('cancel'),
            child: Text(L10n.t(ctx, 'common.cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('discard'),
            child: Text(L10n.t(ctx, 'profile.edit.unsavedDiscard')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('save'),
            child: Text(L10n.t(ctx, 'common.save')),
          ),
        ],
      ),
    );
  }

  Future<void> _like(UserProfile profile) async {
    if (_liking) return;
    setState(() => _liking = true);
    final ergebnis = await ref.read(findYourMatchProvider.notifier).like();
    if (!mounted) return;
    setState(() => _liking = false);
    // BEFUND (07.11.2026, Betreiber): "Wenn beide sich liken entsteht
    // kein Funke." Das stimmt jetzt auf dem Server - und die App SAGT
    // es auch, statt nur "geliked" anzuzeigen. Ebenso bei einem
    // bereits bestehenden Funke ("Ihr habt schon einen Funken").
    final text = !ergebnis.ok
        ? L10n.t(context, 'match.likeFailed')
        : ergebnis.isMatch
        ? L10n.tf(context, 'match.likeMutual', {'name': profile.name})
        : ergebnis.alreadyMatched
        ? L10n.tf(context, 'match.likeAlreadyMatched', {'name': profile.name})
        : ergebnis.matchEnded
        ? L10n.tf(context, 'match.likeMatchEnded', {'name': profile.name})
        : L10n.tf(context, 'match.liked', {'name': profile.name});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
        // UX-BEFUND (08.12.2026): "Skip ohne Undo, ein Tap" - analog
        // auch für den Like: ein Fehl-Tap lässt sich hier zurücknehmen
        // (der Like wird beim Server gelöscht, die Gegenseite bekommt
        // nichts mit). Bei einem Funke gibt es kein Zurück - dort ist
        // mehr passiert als ein einzelner Like.
        action:
            (ergebnis.ok &&
                !ergebnis.isMatch &&
                !ergebnis.alreadyMatched &&
                !ergebnis.matchEnded)
            ? SnackBarAction(
                label: L10n.t(context, 'common.undo'),
                onPressed: () async {
                  final notifier = ref.read(findYourMatchProvider.notifier);
                  await ref
                      .read(findYourMatchServiceProvider)
                      .withdrawLike(profile.id);
                  notifier.restore(profile);
                },
              )
            : null,
      ),
    );
  }

  /// Überspringen mit "Zurück".
  ///
  /// UX-BEFUND (08.12.2026): "Skip im Deck ohne Undo, ein Tap" - ein
  /// Fehl-Tap löschte die Person ohne Rückfrage.
  void _skipMitUndo() {
    final notifier = ref.read(findYourMatchProvider.notifier);
    notifier.skip();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(L10n.t(context, 'match.skipped')),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: L10n.t(context, 'common.undo'),
          onPressed: () => notifier.undoSkip(),
        ),
      ),
    );
  }

  /// Die Wahl: Zufallsvorstellung oder nach Kategorie stöbern.
  Widget _wahl(BuildContext context) {
    final thema = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // INTERESSEN-HINWEIS (Kurz-Setup 11.12.2026): ohne eigene
          // Interessen fehlt die Basis fürs Paaren (Scoring) und die
          // Kategorien-Ansicht findet nichts. Kontextbezogen nachziehen -
          // nicht in der Einrichtung abfragen.
          if (ref.watch(profileProvider).interests.isEmpty) ...[
            Card(
              child: ListTile(
                leading: Icon(
                  Icons.interests_outlined,
                  color: thema.colorScheme.primary,
                ),
                title: Text(L10n.t(context, 'fymb.interestsHintTitle')),
                subtitle: Text(L10n.t(context, 'fymb.interestsHintBody')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(AppRoutes.profileEdit),
              ),
            ),
            const SizedBox(height: 12),
          ],
          // DER GEPFLEGTE KOPF (NUTZERWUNSCH 21.12.2026, K.6): "oben
          // wirkt es ein bisschen halbfertig -> polieren
          // (Abstände/Rahmen)." Die Überschrift sitzt jetzt in einem
          // abgerundeten, angetönten Kasten mit sichtbarer Berandung -
          // wie die Karten darunter - und die Abstände sind überall
          // gleich (12/16).
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: thema.colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: thema.colorScheme.primary.withValues(alpha: 0.30),
                width: 1.5,
              ),
            ),
            child: Text(
              L10n.t(context, 'fymb.choiceTitle'),
              style: thema.textTheme.titleLarge?.copyWith(
                color: thema.colorScheme.onSecondaryContainer,
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 16),
          _WahlKarte(
            icon: Icons.shuffle,
            titel: L10n.t(context, 'fymb.choiceRandom'),
            text: L10n.t(context, 'fymb.choiceRandomDesc'),
            onTap: () => setState(() => _showChoice = false),
          ),
          const SizedBox(height: 12),
          _WahlKarte(
            icon: Icons.category_outlined,
            titel: L10n.t(context, 'fymb.choiceCategory'),
            text: L10n.t(context, 'fymb.choiceCategoryDesc'),
            onTap: () => context.push(AppRoutes.findYourMatchCategory),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final candidates = ref.watch(findYourMatchProvider);
    final notifier = ref.read(findYourMatchProvider.notifier);
    final current = candidates.isEmpty ? null : candidates.first;

    // Interessen-Abgleich: gemeinsame Interessen mit dem eigenen Profil
    // hervorheben ("beide mögen Pop").
    final meinProfil = ref.watch(profileProvider);
    final eigeneInteressen = meinProfil.interests;
    final alleInteressen = current?.interests ?? const <String>[];
    final gemeinsameInteressen = alleInteressen
        .where(eigeneInteressen.contains)
        .toList();
    final andereInteressen = alleInteressen
        .where((i) => !eigeneInteressen.contains(i))
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t(context, 'match.title')),
        actions: [
          if (!_showIntroSetup)
            IconButton(
              icon: const Icon(Icons.record_voice_over),
              tooltip: L10n.t(context, 'match.editIntro'),
              onPressed: _oeffneEditor,
            ),
          // BEFUND (07.12.2026, Betreiber): "Der Button mit den beiden
          // Pfeilen rechts weg." Der Wechsel-Knopf (swap_horiz) ist
          // damit raus - der Zurück-Pfeil links geht eine Ebene zurück
          // (Deck -> Wahl) und übernimmt seine Aufgabe.
        ],
      ),
      // DER ZURÜCK-WEG (BEFUND 09.11.2026, Betreiber): "Der
      // Vorstellungsbutton daneben geht, aber wenn ich dort zurück
      // drücke komme ich nicht auf Find your Spark sondern auf
      // Entdecken."
      //
      // DER GRUND: Der Vorstellungs-Editor ist kein eigener Screen,
      // sondern ein Zustand dieses Screens. Ein Pop lief deshalb durch
      // den ganzen Screen hindurch - bis "Entdecken".
      //
      // JETZT: Solange der Editor offen ist, fängt der Screen den
      // Pop ab und schließt nur den Editor. Der Screen selbst bleibt
      // stehen; erst der nächste Zurück geht eine Ebene weiter.
      body: PopScope(
        // ZURÜCK IN EBENEN (07.12.2026, Betreiber: "der Pfeil links soll
        // nur einen statt zwei Screens zurück gehen"):
        //   * Editor offen -> der Pop schließt den Editor,
        //   * Deck offen -> der Pop geht ZURÜCK IN DIE WAHL,
        //   * Wahl sichtbar -> der Pop verlässt den Screen.
        canPop: _showChoice && !_showIntroSetup,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          if (!_showIntroSetup) {
            // Deck -> Wahl: eine Ebene zurück.
            setState(() => _showChoice = true);
            return;
          }
          if (!_istDreckig()) {
            setState(() => _showIntroSetup = false);
            return;
          }
          final wahl = await _frageUngespeicherteVorstellung();
          if (!context.mounted) return;
          if (wahl == 'save') {
            // _saveIntro prüft selbst, ob die Vorstellung vollständig
            // ist, und schließt den Editor bei Erfolg - unvollständig
            // bleibt der Screen offen (die Meldung kommt von dort).
            await _saveIntro();
            if (!mounted) return;
          } else if (wahl == 'discard') {
            // Verwerfen: der Editor zu, die alte Vorstellung bleibt.
            setState(() {
              _showIntroSetup = false;
              _introText = _anfangText;
              _introAudioPath = _anfangAudio;
            });
          }
        },
        child: _showIntroSetup
            ? SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.headphones, size: 64, color: Colors.grey),
                    const SizedBox(height: 12),
                    Text(
                      L10n.t(context, 'match.createFirst'),
                      style: Theme.of(context).textTheme.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      L10n.t(context, 'match.createSub'),
                      style: Theme.of(context).textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    IntroEditor(
                      initialText: _introText,
                      initialAudioPath: _introAudioPath,
                      onChanged: (text, audioPath) => setState(() {
                        _introText = text;
                        _introAudioPath = audioPath;
                      }),
                    ),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: _saveIntro,
                      icon: const Icon(Icons.check),
                      label: Text(L10n.t(context, 'match.saveContinue')),
                    ),
                  ],
                ),
              )
            : _showChoice
            ? _wahl(context)
            : current == null
            // LADEZUSTAND (08.12.2026, UX-Befund): Während des Ladens
            // stand "keine neuen Vorstellungen" da - der Bildschirm
            // wirkte leer, obwohl noch geladen wurde.
            ? (notifier.loading
                  ? const Center(child: CalmLoading())
                  : Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.headphones,
                              size: 64,
                              color: Colors.grey,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              L10n.t(context, 'match.empty'),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              // GRUNDE STATT RATSELEI (08.12.2026, Betreiber:
                              // "die Vorstellungen von anderen laden nicht" und
                              // "ich habe noch immer keine Vorstellungen von
                              // anderen"):
                              //
                              // Die Messung auf der Datenbank (Filter-Trichter)
                              // zeigte zwei Gründe, warum die Liste leer bleibt:
                              // Ohne bestandene Altersprüfung liefert der Server
                              // bewusst keine Vorschläge (Migration 156: beide
                              // Seiten müssen geprüft sein), und bereits
                              // gelikte oder gematchte Konten kommen nicht noch
                              // einmal (wie überall in der Entdeckung). Beides
                              // steht jetzt hier, statt dass die Liste still
                              // leer bleibt.
                              meinProfil.verificationState !=
                                      VerificationState.verified
                                  ? L10n.t(context, 'match.emptyUnverified')
                                  : IntroEditor.isValid(
                                      text: meinProfil.introText,
                                      audioPath: meinProfil.introAudioPath,
                                    )
                                  ? L10n.t(context, 'match.emptyBekannt')
                                  : L10n.t(context, 'match.emptyTip'),
                              style: const TextStyle(color: Colors.grey),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 24),
                            OutlinedButton.icon(
                              onPressed: notifier.loading
                                  ? null
                                  : notifier.load,
                              icon: const Icon(Icons.refresh),
                              label: Text(L10n.t(context, 'match.reload')),
                            ),
                          ],
                        ),
                      ),
                    ))
            : Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Expanded(
                      child: Card(
                        clipBehavior: Clip.antiAlias,
                        elevation: 8,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(
                                    radius: 28,
                                    backgroundColor: Theme.of(context)
                                        .colorScheme
                                        .primaryContainer,
                                    child: const Icon(
                                      Icons.visibility_off,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${current.name}${current.age != null ? ', ${current.age}' : ''}',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleLarge
                                              ?.copyWith(
                                                fontWeight: FontWeight.bold,
                                              ),
                                        ),
                                        // Verbindungs-Score (0-100):
                                        // Distanz + gemeinsame Interessen +
                                        // Musik (serverseitig berechnet).
                                        if (current.matchScore != null)
                                          Text(
                                            'Match: ${current.matchScore} %',
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelLarge
                                                ?.copyWith(
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .primary,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                          ),
                                        // v0.10.0: Der Ortsname ist
                                        // entfallen. Stattdessen das
                                        // Bundesland - die grobe
                                        // Angabe, die ohnehin für
                                        // andere sichtbar ist.
                                        if ((current.state ?? '').isNotEmpty)
                                          Text(
                                            current.state!,
                                            style: const TextStyle(
                                              color: Colors.grey,
                                            ),
                                          ),
                                        // Distanz als 10-km-Stufe (v0.10.0),
                                        // serverseitig berechnet. Ohne
                                        // Freigabe der anderen Person
                                        // kommt der Wert nicht an.
                                        if (current.distanceKm > 0)
                                          Text(
                                            current.distanceLabel(
                                              (key) => L10n.t(context, key),
                                            ),
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall
                                                ?.copyWith(
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .primary,
                                                ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  const Icon(
                                    Icons.photo_size_select_small,
                                    color: Colors.grey,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Ohne Foto: Diese Person stellt sich mit '
                                'Worten vor. Hör rein oder lies ihre '
                                'Vorstellung.',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: Colors.grey),
                              ),
                              const SizedBox(height: 16),
                              if (current.introAudioPath != null) ...[
                                IntroAudioPlayer(targetUserId: current.id),
                                const SizedBox(height: 12),
                              ],
                              if (current.introText.isNotEmpty) ...[
                                Text(
                                  L10n.t(context, 'match.introTitle'),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  current.introText,
                                  style: Theme.of(context).textTheme.bodyLarge,
                                ),
                              ],
                              if (current.introAudioPath == null &&
                                  current.introText.isEmpty)
                                Text(
                                  L10n.t(context, 'match.noIntro'),
                                  style: const TextStyle(color: Colors.grey),
                                ),
                              const SizedBox(height: 16),
                              if (alleInteressen.isNotEmpty) ...[
                                Text(
                                  L10n.t(context, 'match.interestsTitle'),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                if (gemeinsameInteressen.isNotEmpty) ...[
                                  Row(
                                    children: [
                                      Icon(
                                        Icons.favorite,
                                        size: 16,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        L10n.t(
                                          context,
                                          'profile.detail.commonWithYou',
                                        ),
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelLarge
                                            ?.copyWith(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .primary,
                                            ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  InterestChips(
                                    interests: gemeinsameInteressen,
                                    highlighted: true,
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                if (andereInteressen.isNotEmpty)
                                  InterestChips(interests: andereInteressen),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton.filledTonal(
                          iconSize: 32,
                          // BARRIEREFREIHEIT (08.12.2026, UX-Befund):
                          // Tooltip und Semantics - rot allein erklärt
                          // die Aktion nicht.
                          tooltip: L10n.t(context, 'common.skip'),
                          onPressed: _liking ? null : _skipMitUndo,
                          icon: const Icon(Icons.close),
                          style: IconButton.styleFrom(
                            backgroundColor: AppColors.nope,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(72, 72),
                          ),
                        ),
                        const SizedBox(width: 32),
                        IconButton.filled(
                          iconSize: 32,
                          tooltip: L10n.t(context, 'common.like'),
                          onPressed: _liking ? null : () => _like(current),
                          icon: _liking
                              ? const SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.favorite),
                          style: IconButton.styleFrom(
                            backgroundColor: AppColors.like,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(72, 72),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Eine Auswahl-Karte (Zufall oder Kategorie).
class _WahlKarte extends StatelessWidget {
  const _WahlKarte({
    required this.icon,
    required this.titel,
    required this.text,
    required this.onTap,
  });

  final IconData icon;
  final String titel;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: scheme.primaryContainer,
                child: Icon(icon, color: scheme.onPrimaryContainer),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      titel,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(text, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}
