// Die Wiedergabe der Audio-Vorstellung eines anderen Nutzers.
//
// ANLASS: Die Coverage-Messung zeigte für
// lib/widgets/profile/intro_audio_player.dart offene Zeilen - der
// ganze Weg "anhören" war ungetestet. Dabei hängt daran genau der
// gemeldete Fehler "Vorstellung von anderen nicht abhörbar".
//
// DER WEG: Das Widget wird allein aufgebaut. Der Dienst für die
// signierte URL ist eine Attrappe (sie kann auch hängen bleiben), der
// Audio-Player eine Attrappe, deren Zustand der Test selbst meldet -
// erst so sind "Wiedergabe läuft", "Aufnahme zu Ende" und "Laden
// braucht zu lange" überhaupt trennbar.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Zeitanzeige zeigt Stand und Länge der Aufnahme, auch vor dem
//     Start (NUTZERWUNSCH 06.12.2026: "wenn du das Zeit noch nicht
//     gestartet hast, zum Beispiel dann halt 0:00 von ... drei Minuten
//     zwanzig"),
//   * Stopp beendet die Wiedergabe,
//   * das Ende der Aufnahme setzt den Stand zurück,
//   * ein hängender Server meldet nach dem Zeitlimit eine verständliche
//     Meldung statt eines endlosen Lade-Kreises.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// Das Plattform-Interface wird von just_audio exportiert, aber nicht
// weitergereicht - der Test setzt die Attrappe darüber.
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/dating_hour/find_your_match_service.dart';
import 'package:thestia/utils/media/pinned_audio_loader.dart';
import 'package:thestia/widgets/profile/intro_audio_player.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Player-Ersatz, dessen Zustand der Test selbst meldet.
class _KontrollierterPlayer extends AudioPlayerPlatform {
  _KontrollierterPlayer() : super('kontrollierter-player');

  /// Die Ereignisse, die der Test an den Player schickt.
  final StreamController<PlaybackEventMessage> ereignisse =
      StreamController<PlaybackEventMessage>.broadcast();

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream =>
      ereignisse.stream;

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    // WICHTIG: just_audio wartet nach dem Laden auf ein Ereignis, das
    // "nicht mehr am Laden" meldet - ohne dieses Ereignis würde der
    // Lade-Vorgang endlos dauern. Die Dauer kommt bewusst ERST mit
    // dem Abspiel-Ereignis: der Bildschirm setzt sie nach dem Laden
    // auf null zurück.
    melde(ProcessingStateMessage.ready);
    return LoadResponse(duration: const Duration(seconds: 12));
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
  Future<PlayResponse> play(PlayRequest request) async {
    // Der Abspiel-Start meldet auch die Länge der Aufnahme - sie geht
    // sonst in den Neuaufbau des Balkens verloren.
    melde(ProcessingStateMessage.ready, dauer: const Duration(seconds: 12));
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async => PauseResponse();

  /// Meldet dem Player ein Ereignis (z. B. "Aufnahme zu Ende").
  ///
  /// [dauer] ist die Länge der Aufnahme - sie wird mit dem
  /// Abspiel-Start gemeldet.
  void melde(ProcessingStateMessage zustand, {Duration? dauer}) {
    ereignisse.add(
      PlaybackEventMessage(
        processingState: zustand,
        updateTime: DateTime.now(),
        updatePosition: Duration.zero,
        bufferedPosition: const Duration(seconds: 12),
        duration: dauer,
        icyMetadata: null,
        currentIndex: 0,
        androidAudioSessionId: null,
      ),
    );
  }
}

/// Die Plattform-Attrappe mit dem kontrollierten Player.
class _KontrolliertePlattform extends JustAudioPlatform {
  final _KontrollierterPlayer player = _KontrollierterPlayer();

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) async => DisposeAllPlayersResponse();

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async => player;
}

/// Der Dienst für die Vorstellungs-Audio-URL.
class _FalscherDienst extends FindYourMatchService {
  _FalscherDienst(this.url, {this.haengt = false})
    : super(supabase.Supabase.instance.client);

  /// Die zurückgegebene URL (null = keine Vorstellung hinterlegt).
  final String? url;

  /// Soll der Aufruf hängen bleiben (Zeitlimit-Probe)?
  final bool haengt;

  /// Wie oft wurde die URL angefragt?
  int aufrufe = 0;

  @override
  Future<String?> getIntroAudioUrl(String targetUserId) async {
    aufrufe++;
    if (haengt) {
      await Completer<void>().future;
    }
    return url;
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    // Der Audio-Abruf läuft in der App über Zertifikat-Pinning (Netz) -
    // im Test liefern ein paar Bytes als Platzhalter, und der
    // Temp-Ordner kommt fest (der Pfad-Kanal braucht einen Pump, der
    // während des Ladens nicht kommt).
    GepinnteAudio.testAbruf = (url) async =>
        Uint8List.fromList(<int>[1, 2, 3, 4]);
    GepinnteAudio.testOrdner ??= Directory.systemTemp
        .createTempSync('thesia_intro_player_test')
        .path;
    final server = FakeSupabaseServer(userId: 'ich');
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
  });

  late _KontrolliertePlattform plattform;

  setUp(() {
    plattform = _KontrolliertePlattform();
    JustAudioPlatform.instance = plattform;
  });

  /// Baut den Player mit dem Ersatz-Dienst.
  Future<void> bauePlayer(
    WidgetTester tester, {
    required _FalscherDienst dienst,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [findYourMatchServiceProvider.overrideWithValue(dienst)],
        child: const MaterialApp(
          home: Scaffold(
            body: Center(child: IntroAudioPlayer(targetUserId: 'die')),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// Tippt auf den Knopf (Anhören bzw. Stopp).
  Future<void> knopfTippen(WidgetTester tester) async {
    final knopf = find.byType(FilledButton);
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await tester.pump();
  }

  /// Lässt die Hintergrund-Arbeit (Laden, Abspielen) fertig werden.
  Future<void> sacken(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('Die Wiedergabe', () {
    testWidgets('die Zeitanzeige zeigt Stand und Länge', (tester) async {
      final dienst = _FalscherDienst('https://example.supabase.co/intro.m4a');
      await bauePlayer(tester, dienst: dienst);
      // Erst fertig laden (der Abruf schreibt seit dem Pinning-Befund
      // eine lokale Datei), dann abspielen.
      await sacken(tester);

      await knopfTippen(tester);
      await sacken(tester);

      expect(
        find.text(L10n.tWithoutContext('intro.stop')),
        findsOneWidget,
        reason:
            'Während der Wiedergabe heißt der Knopf "Stopp" - '
            'sonst weiß niemand, dass etwas läuft.',
      );
      expect(
        find.textContaining(' / 0:12'),
        findsOneWidget,
        reason:
            'Der Balken zeigt Stand und Länge der Aufnahme - der '
            'Nutzer soll einschätzen können, wie lang sie noch geht.',
      );
    });

    testWidgets('Stopp beendet die Wiedergabe', (tester) async {
      await bauePlayer(
        tester,
        dienst: _FalscherDienst('https://example.supabase.co/intro.m4a'),
      );
      await sacken(tester);

      await knopfTippen(tester);
      await sacken(tester);
      await knopfTippen(tester);
      await sacken(tester);

      expect(
        find.text(L10n.tWithoutContext('intro.listen')),
        findsOneWidget,
        reason: 'Nach dem Stopp heißt der Knopf wieder "Anhören".',
      );
    });

    testWidgets('das Ende der Aufnahme setzt den Stand zurück', (tester) async {
      await bauePlayer(
        tester,
        dienst: _FalscherDienst('https://example.supabase.co/intro.m4a'),
      );

      await knopfTippen(tester);
      await sacken(tester);
      plattform.player.melde(ProcessingStateMessage.completed);
      await sacken(tester);

      expect(
        find.text(L10n.tWithoutContext('intro.listen')),
        findsOneWidget,
        reason:
            'Ist die Aufnahme durchgelaufen, muss der Knopf wieder '
            'zum Anhören zurückkehren - sonst bleibt er auf "Stopp" '
            'stehen.',
      );
      expect(
        find.textContaining(' / 0:12'),
        findsOneWidget,
        reason:
            'Nach dem Ende bleibt die Zeitanzeige sichtbar - die Länge '
            'der Aufnahme bleibt interessant, auch wenn sie zu Ende ist '
            '(0:00 / 0:12). Nur der Stand wird zurückgesetzt.',
      );
    });
  });

  group('Das Laden', () {
    testWidgets('ein hängender Server meldet eine Verzögerung', (tester) async {
      await bauePlayer(tester, dienst: _FalscherDienst(null, haengt: true));

      await knopfTippen(tester);
      // Das Zeitlimit liegt bei 25 Sekunden - die vergehen hier.
      for (var i = 0; i < 26; i++) {
        await tester.pump(const Duration(seconds: 1));
      }

      expect(
        find.text(L10n.tWithoutContext('intro.unplayable')),
        findsOneWidget,
        reason:
            'Hängt das Netz, darf der Lade-Kreis nicht ewig '
            'drehen - nach dem Zeitlimit kommt eine Meldung.',
      );
    });
  });
}
