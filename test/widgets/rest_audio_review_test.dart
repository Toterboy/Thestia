// Das Blatt zum Anhören einer Aufnahme (vor dem Senden).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/widgets/common/audio_review_sheet.dart offene Zeilen - und zwar
// fast alles um den Player herum: die drei Ströme (Dauer, Position,
// Zustand), der Abschluss der Wiedergabe, der Fehlerfall und der
// Knopf "Neu aufnehmen".
//
// DER GRUND: Das Blatt ist die letzte Hürde vor dem Senden einer
// Sprachaufnahme. Zeigt es die Dauer nicht an, weiß der Nutzer nicht,
// was er verschickt. Bleibt der Knopf nach dem Ende der Wiedergabe auf
// "Pause" stehen, wirkt die Aufnahme kaputt. Und "Neu aufnehmen" ist
// der einzige Weg zurück, wenn die Aufnahme zu kurz war.
//
// DER WEG: `just_audio` hat eine austauschbare Plattform-Schnittstelle.
// Der Test schiebt eine Attrappe darüber, die die Ströme selbst
// speist - so werden die Hörer im Blatt WIRKLICH ausgelöst (Dauer,
// Position, Abschluss), ohne dass Audio abgespielt wird.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Dauer der Aufnahme steht im Blatt (nicht 0:00),
//   * der Knopf schaltet zwischen Anhören und Pause um,
//   * das Ende der Wiedergabe setzt den Knopf zurück,
//   * ein nicht abspielbares Stück meldet das und sperrt den Knopf,
//   * zu kurze Aufnahmen bieten "Neu aufnehmen" und liefern false,
//   * "Senden" liefert true, "Verwerfen" false.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/widgets/common/audio_review_sheet.dart';

/// Die Plattform als Ersatz: eine Warteschlange für Ereignisse.
class _EreignisPlattform extends JustAudioPlatform {
  _EreignisPlattform({this.ladefehler = false});

  /// Schlägt das Laden der Datei fehl?
  final bool ladefehler;

  /// Die Ereignisse des Players (Dauer, Abschluss, ...).
  final StreamController<PlaybackEventMessage> ereignisse =
      StreamController<PlaybackEventMessage>.broadcast();

  /// Ein Ereignis in den Strom schieben (wie das echte Plugin).
  void melde(
    ProcessingStateMessage zustand, {
    Duration? dauer,
    Duration? position,
  }) {
    ereignisse.add(
      PlaybackEventMessage(
        processingState: zustand,
        updateTime: DateTime.now(),
        updatePosition: position ?? Duration.zero,
        bufferedPosition: Duration.zero,
        duration: dauer,
        icyMetadata: null,
        currentIndex: null,
        androidAudioSessionId: null,
      ),
    );
  }

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) async => DisposeAllPlayersResponse();

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      _EreignisPlayer(this);
}

class _EreignisPlayer extends AudioPlayerPlatform {
  _EreignisPlayer(this._plattform) : super('ereignis-player');

  final _EreignisPlattform _plattform;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream =>
      _plattform.ereignisse.stream;

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    if (_plattform.ladefehler) {
      throw Exception('Die Datei ist nicht abspielbar.');
    }
    return LoadResponse(duration: const Duration(seconds: 5));
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async => SetSkipSilenceResponse();

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse();

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async => SetShuffleModeResponse();

  @override
  Future<PlayResponse> play(PlayRequest request) async => PlayResponse();

  @override
  Future<PauseResponse> pause(PauseRequest request) async => PauseResponse();
}

void main() {
  late _EreignisPlattform plattform;

  setUp(() {
    plattform = _EreignisPlattform();
    JustAudioPlatform.instance = plattform;
  });

  tearDown(() {
    plattform.ereignisse.close();
  });

  /// Baut eine Seite mit einem Knopf, der das Blatt öffnet.
  ///
  /// [dauer] ist die Länge der Aufnahme, [mindestens] die Untergrenze.
  Future<void> zeigeBlatt(
    WidgetTester tester, {
    int dauer = 5,
    int mindestens = 1,
    required void Function(Future<bool?>) merke,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () {
                merke(
                  showAudioReviewSheet(
                    context: context,
                    path: '/tmp/aufnahme.m4a',
                    durationSeconds: dauer,
                    minimumSeconds: mindestens,
                  ),
                );
              },
              child: const Text('Blatt öffnen'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Blatt öffnen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Lässt die asynchrone Player-Arbeit laufen.
  Future<void> echteRunden(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump(const Duration(milliseconds: 80));
    }
  }

  group('Das Blatt zum Anhören', () {
    testWidgets('die Dauer steht da und der Knopf schaltet um', (tester) async {
      Future<bool?>? ergebnis;
      await zeigeBlatt(tester, merke: (f) => ergebnis = f);

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining(L10n.tWithoutContext('intro.review.title')),
        findsOneWidget,
      );

      // DIE DAUER: Zuerst kennt der Player noch nichts (0:00), nach
      // seinem Ereignis steht die echte Länge da.
      await echteRunden(tester);
      plattform.melde(
        ProcessingStateMessage.ready,
        dauer: const Duration(seconds: 5),
      );
      await echteRunden(tester);
      expect(
        find.text('0:05'),
        findsOneWidget,
        reason:
            'Die Länge der Aufnahme muss sichtbar sein - sonst weiß '
            'der Nutzer nicht, was er verschickt.',
      );

      // ANHÖREN: Der Knopf wird zur Pause - die Wiedergabe läuft.
      await tester.tap(
        find.byTooltip(L10n.tWithoutContext('intro.review.listen')),
      );
      await echteRunden(tester);
      expect(find.text('0:05'), findsOneWidget);
      expect(
        find.byTooltip(L10n.tWithoutContext('intro.review.pause')),
        findsOneWidget,
        reason: 'Während der Wiedergabe muss der Knopf anhalten können.',
      );

      // ANHALTEN: Zurück auf "Anhören".
      await tester.tap(
        find.byTooltip(L10n.tWithoutContext('intro.review.pause')),
      );
      await echteRunden(tester);
      expect(
        find.byTooltip(L10n.tWithoutContext('intro.review.listen')),
        findsOneWidget,
      );

      // DAS ENDE: Nach dem Abschluss steht der Knopf wieder auf
      // "Anhören" - sonst wirkt die Aufnahme kaputt.
      await tester.tap(
        find.byTooltip(L10n.tWithoutContext('intro.review.listen')),
      );
      await echteRunden(tester);
      plattform.melde(
        ProcessingStateMessage.completed,
        dauer: const Duration(seconds: 5),
        position: const Duration(seconds: 5),
      );
      await echteRunden(tester);
      expect(
        find.byTooltip(L10n.tWithoutContext('intro.review.listen')),
        findsOneWidget,
        reason: 'Nach dem Ende der Wiedergabe muss der Knopf zurück sein.',
      );

      // UND ABSCHICKEN: Das Blatt meldet "ja".
      await tester.tap(find.text(L10n.tWithoutContext('intro.review.send')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(await ergebnis, isTrue);
    });

    testWidgets('eine zu kurze Aufnahme bietet die Wiederholung an', (
      tester,
    ) async {
      Future<bool?>? ergebnis;
      await zeigeBlatt(
        tester,
        dauer: 0,
        mindestens: 1,
        merke: (f) => ergebnis = f,
      );

      expect(tester.takeException(), isNull);
      final kontext = tester.element(find.byType(BottomSheet));
      expect(
        find.textContaining(
          L10n.tf(kontext, 'intro.review.tooShort', {'min': '1'}),
        ),
        findsOneWidget,
        reason: 'Der Nutzer muss sehen, WARUM er nicht senden kann.',
      );

      await tester.tap(
        find.text(L10n.tWithoutContext('intro.review.rerecord')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        await ergebnis,
        isFalse,
        reason:
            'Die Wiederholung verwirft die Aufnahme - der Aufrufer '
            'darf nichts Senden.',
      );
    });

    testWidgets('ein nicht abspielbares Stück meldet den Fehler', (
      tester,
    ) async {
      plattform = _EreignisPlattform(ladefehler: true);
      JustAudioPlatform.instance = plattform;

      Future<bool?>? ergebnis;
      await zeigeBlatt(tester, merke: (f) => ergebnis = f);
      await echteRunden(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('intro.review.loadError')),
        findsOneWidget,
        reason:
            'Ohne abspielbare Datei muss das Blatt das sagen - ein '
            'stiller Fehler ließe den Nutzer ewig warten.',
      );
      // DER KNOPF IST GESPERRT: Ohne Ton ist Anhören sinnlos.
      final knopf = tester.widget<IconButton>(find.byType(IconButton));
      expect(knopf.onPressed, isNull);

      await tester.tap(find.text(L10n.tWithoutContext('intro.review.discard')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(await ergebnis, isFalse);
    });
  });
}
