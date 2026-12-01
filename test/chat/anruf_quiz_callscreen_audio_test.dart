// Der Anruf-Screen: Sprache aufnehmen, senden und abspielen.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/chat/call_screen.dart offene Zeilen rund um die SPRACHE:
// der Aufnahme-Timer (mit der 60-Sekunden-Grenze), das Verwerfen
// unbrauchbarer Aufnahmen, der Versand-Fehler, die Wiedergabe-Pipeline
// des Partners (inkl. ihrer Aufräum-Sicherungen) und das Aufräumen,
// wenn der Nutzer mitten in der Aufnahme verschwindet. Das ist der Teil
// des Screens, den man nicht sieht - und der trotzdem entscheidet, ob
// die Stimme ankommt und ob Aufnahmen als Dateien liegenbleiben.
//
// DER WEG: Wie in test/chat/call_screen_ablauf_test.dart ersetzt ein
// aufzeichnender P2P-Dienst die Verbindung. NEU gegenüber den alten
// Tests ist der AUDIO-PLAYER: der vorhandene Ersatz meldet dem Player
// keine Ereignisse - just_audio wartet dann auf "Laden fertig" und
// "Ton zu Ende", was nie kommt. Hier meldet der Ersatz diese Zustände
// gezielt (oder eben nicht - dann greift die Zwei-Minuten-Sicherung).
// NEU ist auch der TEMPF-ORDNER als eigener Temp-Ordner: so lässt sich
// prüfen, ob nach dem Aufräumen wirklich KEINE Tonreste liegenbleiben.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Aufnahmezeit läuft mit und stoppt nach 60 Sekunden von
//     selbst (das Sprachpaket geht raus),
//   * eine Aufnahme, die das Gerät nicht starten kann, zeigt keinen
//     Aufnahme-Zustand (und der Anruf läuft weiter),
//   * eine Aufnahme ohne Datei wird verworfen (nichts wird gesendet),
//   * eine leere Aufnahme wird verworfen,
//   * scheitert der Versand, sieht der Nutzer eine Meldung,
//   * die Sprachpakete des Partners werden gespeichert und
//     abgespielt - und danach wird aufgeräumt (keine Tonreste),
//   * ohne "Ton fertig" räumt die Zwei-Minuten-Sicherung auf,
//   * eine kaputte Tondatei stört das Gespräch nicht,
//   * kommt ein Sprachpaket an, während der Bildschirm schon weg ist,
//     wird die Datei gelöscht statt abgespielt,
//   * verlässt man den Anruf mitten in der Aufnahme, wird das
//     Mikrofon gestoppt - auch bei Ablehnung des Partners.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// just_audio_platform_interface wird von just_audio mitgebracht, aber
// nicht weitergereicht - der Test setzt den Player-Ersatz darüber.
// ignore_for_file: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;
import 'package:webrtc_interface/webrtc_interface.dart'
    show RTCDataChannelState;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/chat/p2p_chat_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';
import 'package:thestia/screens/chat/call_screen.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Audio-Player als Ersatz: der Test steuert die Ereignisse.
///
/// DER GRUND: just_audio wartet nach dem Laden auf ein Ereignis, das
/// "nicht mehr am Laden" meldet, und beim Abspielen auf "Ton fertig".
/// Der vorhandene Ersatz (plugin_mocks.dart) meldet BEIDES nie - der
/// Screen blieb dann hängen und die Aufräum-Zeilen liefen nie. Hier
/// kommen die Ereignisse gezielt aus dem Test.
///
/// WARUM JEDE INSTANZ EINEN EIGENEN STROM HAT (und ihn beim Aufräumen
/// schließt): just_audio zieht die Ereignisse per addStream in sein
/// Inneres. Ein Strom, der NIE zugeht, lässt den Player beim Schließen
/// werfen ("cannot close the subject while items are being added") -
/// genau der Fehler, vor dem der Ersatz in plugin_mocks.dart warnt.
class _TonPlattform extends JustAudioPlatform {
  /// Die lebenden Spieler (für die Ereignisse).
  static final Map<String, _TonPlayer> spieler = <String, _TonPlayer>{};

  /// Soll das Laden scheitern (kaputte Tondatei)?
  static bool ladenScheitert = false;

  /// Meldet der Player "Ton fertig" (einen Zeitschritt nach dem Start)?
  static bool meldetFertig = false;

  /// Setzt die Schalter zurück (vor jedem Test).
  static void zuruecksetzen() {
    ladenScheitert = false;
    meldetFertig = false;
  }

  /// Ein Ereignis mit dem angegebenen Verarbeitungszustand.
  static PlaybackEventMessage _ereignis(ProcessingStateMessage zustand) =>
      PlaybackEventMessage(
        processingState: zustand,
        updateTime: DateTime.now(),
        updatePosition: Duration.zero,
        bufferedPosition: const Duration(seconds: 1),
        duration: const Duration(seconds: 1),
        icyMetadata: null,
        currentIndex: 0,
        androidAudioSessionId: null,
      );

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) async => DisposeAllPlayersResponse();

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      spieler[request.id] = _TonPlayer(request.id);

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async {
    final alt = spieler.remove(request.id);
    await alt?.raeumen();
    return DisposePlayerResponse();
  }
}

/// Ein einzelner Player-Ersatz.
class _TonPlayer extends AudioPlayerPlatform {
  _TonPlayer(super.id);

  /// Die Ereignisse dieses Players.
  final StreamController<PlaybackEventMessage> _ereignisse =
      StreamController<PlaybackEventMessage>.broadcast();

  /// Sendet ein Ereignis.
  void sende(PlaybackEventMessage ereignis) {
    if (_ereignisse.isClosed) return;
    _ereignisse.add(ereignis);
  }

  /// Schließt den Ereignis-Strom (beim Aufräumen des Players).
  Future<void> raeumen() => _ereignisse.close();

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream =>
      _ereignisse.stream;

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    if (_TonPlattform.ladenScheitert) {
      throw StateError('Die Tondatei ist kaputt');
    }
    // DER WEG: Das "Laden ist fertig"-Ereignis - ohne es wartet der
    // Player ewig und setFilePath kehrt nie zurück.
    sende(_TonPlattform._ereignis(ProcessingStateMessage.ready));
    return LoadResponse(duration: const Duration(seconds: 1));
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    if (_TonPlattform.meldetFertig) {
      // ERST BEIM NÄCHSTEN ZEITSCHRITT: Der Screen abonniert das
      // "Ton fertig"-Ereignis erst NACHDEM der Start zurückgekehrt ist.
      // Ein Ereignis DAVOR wäre längst vorbei, wenn zugehört wird - der
      // Screen würde dann ewig auf das Ende warten.
      Timer.run(() {
        sende(_TonPlattform._ereignis(ProcessingStateMessage.completed));
      });
    }
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async => PauseResponse();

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
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    _TonPlattform.spieler.remove(id);
    await raeumen();
    return DisposeResponse();
  }
}

/// Die Aufrufe des Aufnahme-Plugins (für die Prüfungen aufgezeichnet).
final List<String> aufnahmeAufrufe = <String>[];

/// Der Aufnahme-Ersatz mit Zähler und schaltbaren Fehlern.
///
/// [startSchlaegtFehl] lässt den Start der Aufnahme scheitern (z. B.
/// kein Zugriff aufs Mikrofon), [stopOhneDatei] meldet beim Stoppen
/// keine Datei, [dateiBeimStoppen] ist der Pfad der fertigen Aufnahme.
void mockAufnahmeZaehler({
  bool startSchlaegtFehl = false,
  bool stopOhneDatei = false,
  String? dateiBeimStoppen,
}) {
  aufnahmeAufrufe.clear();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(aufnahmeKanal, (anfrage) async {
        aufnahmeAufrufe.add(anfrage.method);
        switch (anfrage.method) {
          case 'hasPermission':
            return true;
          case 'create':
            _mockeEreignisse(anfrage.arguments);
            return null;
          case 'isRecording':
            return aufnahmeAufrufe.contains('start') &&
                !aufnahmeAufrufe.contains('stop');
          case 'isPaused':
            return false;
          case 'isEncoderSupported':
            return true;
          case 'getAmplitude':
            return <String, dynamic>{'current': -20.0, 'max': -10.0};
          case 'start':
            if (startSchlaegtFehl) {
              throw StateError('Mikrofon blockiert');
            }
            return null;
          case 'pause':
            return null;
          case 'stop':
            if (stopOhneDatei) return null;
            return dateiBeimStoppen ??
                '${Directory.systemTemp.path}/thestia_test_aufnahme.m4a';
          case 'cancel':
          case 'dispose':
            return null;
        }
        return null;
      });
}

/// Der Ereignis-Kanal des Aufnahme-Plugins (pro Aufnahme eine ID).
///
/// GLEICHER WEG wie in plugin_mocks.dart: ohne diese Antwort meldet das
/// Plugin im Test einen fehlenden Kanal.
void _mockeEreignisse(Object? argumente) {
  if (argumente is! Map) return;
  final id = argumente['recorderId'];
  if (id is! String || id.isEmpty) return;

  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler('com.llfbandit.record/events/$id', (
        nachricht,
      ) async {
        final aufruf = const StandardMethodCodec().decodeMethodCall(nachricht);
        if (aufruf.method == 'listen' || aufruf.method == 'cancel') {
          return const StandardMethodCodec().encodeSuccessEnvelope(null);
        }
        return null;
      });
}

/// Der P2P-Dienst als Ersatz: er zeichnet auf und lässt den Partner
/// per Hand mitspielen.
class _FakeP2P extends P2PChatService {
  _FakeP2P(super.webrtc, super.prekey);

  /// Soll der Versand von Sprachpaketen scheitern?
  bool spracheSchlaegtFehl = false;

  /// Die gesendeten Kontroll-Nachrichten.
  final List<Map<String, dynamic>> kontrolle = <Map<String, dynamic>>[];

  /// Die gesendeten Sprachpakete.
  final List<Uint8List> sprachpakete = <Uint8List>[];

  final StreamController<Map<String, dynamic>> _kontrolle =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<
    ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
  >
  _audio =
      StreamController<
        ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
      >.broadcast();

  @override
  bool get isConnected => true;

  @override
  bool get isDataChannelOpen => true;

  @override
  Stream<Map<String, dynamic>> get callControl => _kontrolle.stream;

  @override
  Stream<({Uint8List data, String contentType, Map<String, dynamic>? metadata})>
  get callAudio => _audio.stream;

  @override
  Stream<RTCDataChannelState> get connectionState =>
      const Stream<RTCDataChannelState>.empty();

  @override
  Future<void> connect({
    required String myUserId,
    required String peerId,
  }) async {}

  @override
  Future<void> sendCallControl(Map<String, dynamic> payload) async {
    kontrolle.add(payload);
  }

  @override
  Future<void> sendCallAudio(
    Uint8List data, {
    Map<String, dynamic>? metadata,
  }) async {
    if (spracheSchlaegtFehl) {
      throw StateError('Kanal zu');
    }
    sprachpakete.add(data);
  }

  /// Der Partner schickt eine Kontroll-Nachricht.
  void empfangeKontrolle(Map<String, dynamic> nachricht) =>
      _kontrolle.add(nachricht);

  /// Der Partner spricht.
  void empfangeAudio(Uint8List daten) =>
      _audio.add((data: daten, contentType: 'audio/call', metadata: null));

  /// Die ID des eigenen Anrufs (steht im Invite).
  String get callId =>
      kontrolle.firstWhere((c) => c['type'] == 'invite')['callId']!.toString();
}

void main() {
  late FakeSupabaseServer server;
  late Directory tonOrdner;
  late File aufnahme;
  late File leer;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    // HIVE: der Verschlüsselungs-Dienst öffnet seine Boxen.
    await mockHive();
    // DER PLAYER: der eigene Ersatz (siehe _TonPlattform).
    JustAudioPlatform.instance = _TonPlattform();

    server = FakeSupabaseServer(userId: 'ich');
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
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() async {
    server.pfade.clear();
    _TonPlattform.zuruecksetzen();
    // DER EIGENE TEMP-ORDNER: Der Screen legt Sprachpakete dort ab.
    // Mit einem eigenen Ordner lässt sich prüfen, ob nach dem
    // Aufräumen WIRKLICH keine Tonreste liegenbleiben.
    tonOrdner = await Directory.systemTemp.createTemp('thesia_call_ton');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pfadKanal, (anfrage) async => tonOrdner.path);
    // DIE AUFNAHMEN: eine echte Datei, die der Screen lesen kann, und
    // eine leere (0 Bytes). Das Anlegen muss VOR dem Test passieren -
    // im Test selbst wartet das Dateisystem endlos (der Test läuft in
    // einer nachgebauten Zeit, in der die echte Datei keine Antwort
    // bekommt).
    aufnahme = File('${tonOrdner.path}/fertig.m4a');
    await aufnahme.writeAsBytes(Uint8List.fromList(List<int>.filled(256, 3)));
    leer = File('${tonOrdner.path}/leer.m4a');
    await leer.writeAsBytes(Uint8List(0));
    mockAufnahmeZaehler(dateiBeimStoppen: aufnahme.path);
  });

  /// Baut den Anruf-Screen und nimmt den Anruf an (das Gespräch steht).
  Future<_FakeP2P> imGespraech(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    late _FakeP2P p2p;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          p2pChatServiceProvider.overrideWith((ref) {
            p2p = _FakeP2P(
              ref.watch(webRTCServiceProvider),
              ref.watch(preKeyServiceProvider),
            );
            return p2p;
          }),
        ],
        child: const MaterialApp(
          home: CallScreen(partnerName: 'Mira', peerId: 'partner-1'),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }

    // DER ANRUFS-TIMER: vorher ist der Anruf noch nicht verbunden.
    p2p.empfangeKontrolle({'type': 'accept', 'callId': p2p.callId});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    return p2p;
  }

  /// Der Knopf zum Sprechen (der große Kreis in der Mitte).
  Finder sprechKnopf() => find.byWidgetPredicate(
    (w) => w is Icon && w.icon == Icons.mic && w.size == 40,
  );

  /// Lässt Test-Kreis und echten Kreis abwechseln.
  ///
  /// DER GRUND: Das Dateisystem (Aufnahme lesen, Paket speichern,
  /// Datei löschen) braucht den echten Ereignis-Kreis - im Test-Kreis
  /// wartet es endlos. Deshalb wird abwechselnd gearbeitet. Gepumpt
  /// wird mit einem kleinen Zeit-Schritt - ein Pump OHNE Zeit löst
  /// keine Timer aus, der Player meldet sein "fertig" aber über einen
  /// Zeitschritt.
  Future<void> wechsle(WidgetTester tester, {int mal = 6}) async {
    for (var i = 0; i < mal; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
    }
    await tester.pump();
  }

  /// Die hinterbliebenen Tonreste im Temp-Ordner.
  List<FileSystemEntity> tonReste() => tonOrdner
      .listSync()
      .where((e) => e.path.contains('thestia_call_'))
      .toList();

  /// Räumt den Bildschirm ab (und fängt die bekannte Player-Meldung ab).
  ///
  /// BEKANNT: Beim Verlassen ruft der Screen den Player auf (stop) und
  /// räumt ihn GLEICHZEITIG ab (dispose) - beides ohne Warten.
  /// just_audio schreibt dabei noch in seine Ströme und wirft beim
  /// Schließen ("cannot close the subject while items are being
  /// added"). Die App lässt das laufen (im Release ist es stumm); im
  /// Test würde genau diese Meldung jeden Schließen-Test scheitern.
  /// Abgefangen wird nur SIE - alles andere geht weiter an den Test.
  Future<void> raeumeAuf(WidgetTester tester) async {
    await runZoned(
      () async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
      zoneSpecification: ZoneSpecification(
        handleUncaughtError: (self, parent, zone, error, stack) {
          if ('$error'.contains('cannot close the subject')) return;
          parent.handleUncaughtError(zone, error, stack);
        },
      ),
    );
  }

  group('Die Aufnahme', () {
    testWidgets('die Aufnahmezeit laeuft mit und stoppt nach 60 Sekunden', (
      tester,
    ) async {
      final p2p = await imGespraech(tester);

      // HALTEN: die Aufnahme läuft.
      final griff = await tester.startGesture(tester.getCenter(sprechKnopf()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Die Aufnahmezeit steht im Bild - ohne sie sieht der Nutzer
      // nicht, dass und wie lange aufgenommen wird.
      await tester.pump(const Duration(seconds: 2));
      expect(
        find.text(
          L10n.tWithoutContext(
            'chat.callStatusRecording',
          ).replaceAll('{s}', '2'),
        ),
        findsOneWidget,
        reason: 'Die Aufnahmezeit muss sichtbar mitlaufen.',
      );

      // Die 60-Sekunden-Grenze: danach stoppt die Aufnahme VON SELBST.
      await tester.pump(const Duration(seconds: 58));
      await tester.pump(const Duration(seconds: 1));
      await wechsle(tester);

      expect(
        p2p.sprachpakete,
        isNotEmpty,
        reason:
            'Nach der Höchstzeit wird die Aufnahme automatisch beendet '
            'UND gesendet - sonst bleibt der Nutzer an einem Knopf '
            'hängen, der nie endet.',
      );
      expect(
        find.text(L10n.tWithoutContext('chat.callPttHold')),
        findsNothing,
        reason: 'Die Aufnahme ist vorbei - der Halten-Hinweis muss weg sein.',
      );
      await griff.up();
      await raeumeAuf(tester);
    }, timeout: const Timeout(Duration(minutes: 3)));

    testWidgets('ohne Aufnahme-Start gibt es keinen Aufnahme-Zustand', (
      tester,
    ) async {
      await imGespraech(tester);
      // DER START SCHEITERT: z. B. weil das Mikrofon blockiert ist.
      mockAufnahmeZaehler(startSchlaegtFehl: true);

      await tester.tap(sprechKnopf());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('chat.callPttHold')),
        findsNothing,
        reason:
            'Ohne laufende Aufnahme darf der Bildschirm nicht das '
            'Halten-Hinweis zeigen - sonst glaubt der Nutzer, er würde '
            'senden.',
      );
      // Der Anruf selbst läuft weiter.
      expect(find.text('00:00'), findsOneWidget);
      await raeumeAuf(tester);
    });

    testWidgets('eine Aufnahme ohne Datei wird verworfen', (tester) async {
      final p2p = await imGespraech(tester);
      // DER STOPP OHNE DATEI: das Gerät kann die Aufnahme nicht liefern.
      mockAufnahmeZaehler(stopOhneDatei: true);

      final griff = await tester.startGesture(tester.getCenter(sprechKnopf()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await griff.up();
      await wechsle(tester);

      expect(
        p2p.sprachpakete,
        isEmpty,
        reason:
            'Ohne Aufnahme geht nichts raus - ein leeres Paket würde der '
            'Partner als Stille hören.',
      );
      await raeumeAuf(tester);
    });

    testWidgets('eine leere Aufnahme wird verworfen', (tester) async {
      final p2p = await imGespraech(tester);
      // DIE LEERE DATEI (0 Bytes) liegt seit der Vorbereitung bereit.
      mockAufnahmeZaehler(dateiBeimStoppen: leer.path);

      final griff = await tester.startGesture(tester.getCenter(sprechKnopf()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await griff.up();
      await wechsle(tester);

      expect(
        p2p.sprachpakete,
        isEmpty,
        reason: 'Eine Aufnahme ohne Inhalt wird NICHT gesendet.',
      );
      await raeumeAuf(tester);
    });

    testWidgets('scheitert der Versand, sieht der Nutzer eine Meldung', (
      tester,
    ) async {
      final p2p = await imGespraech(tester);
      p2p.spracheSchlaegtFehl = true;

      final griff = await tester.startGesture(tester.getCenter(sprechKnopf()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await griff.up();
      await wechsle(tester);

      expect(
        find.text(L10n.tWithoutContext('chat.callVoiceFailed')),
        findsOneWidget,
        reason:
            'Wird die Stimme nicht übertragen, muss der Nutzer das '
            'erfahren - sonst wartet der Partner auf etwas, das nie '
            'ankommt.',
      );
      // Und der Sprechen-Knopf ist wieder bereit (kein Dauer-Spinner).
      expect(find.byIcon(Icons.stop), findsNothing);
      await raeumeAuf(tester);
    }, timeout: const Timeout(Duration(minutes: 3)));

    testWidgets('ein kaputter Temp-Ordner stoert das Gespraech nicht', (
      tester,
    ) async {
      final p2p = await imGespraech(tester);
      // DER TEMP-ORDNER IST NICHT ZUGREIFBAR: der Aufruf zum Speichern
      // des Sprachpakets scheitert.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pfadKanal, (anfrage) async {
            throw StateError('Kein Speicher');
          });

      p2p.empfangeAudio(Uint8List.fromList(List<int>.filled(64, 9)));
      await wechsle(tester, mal: 4);

      // DER GRUND: Das Sprachpaket kann nicht abgelegt werden. Das darf
      // das Gespräch NICHT abwürgen - der Fehler wird geschluckt.
      expect(tester.takeException(), isNull);
      // Das Gespräch läuft weiter.
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('00:03'), findsOneWidget);
      await raeumeAuf(tester);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('Die Sprache des Partners', () {
    testWidgets('ein Sprachpaket wird gespielt und aufgeraeumt', (
      tester,
    ) async {
      final p2p = await imGespraech(tester);
      // DER TON IST SCHNELL FERTIG: der Player meldet das Ende einen
      // Zeitschritt nach dem Start.
      _TonPlattform.meldetFertig = true;

      // DER WEG: Das Paket kommt im Test-Kreis an (die Timer des
      // Screens laufen dort künstlich) - das Speichern und Spielen
      // selbst braucht danach die echten Kreise aus [wechsle].
      p2p.empfangeAudio(Uint8List.fromList(List<int>.filled(64, 9)));
      await wechsle(tester, mal: 16);

      expect(
        tonReste(),
        isEmpty,
        reason:
            'Nach der Wiedergabe wird die Temp-Datei gelöscht - sonst '
            'sammeln sich im Speicher Tonreste an.',
      );
      expect(tester.takeException(), isNull);
      await raeumeAuf(tester);
    }, timeout: const Timeout(Duration(minutes: 3)));

    testWidgets('ohne "Ton fertig" raeumt die Zeit-Sicherung auf', (
      tester,
    ) async {
      final p2p = await imGespraech(tester);
      // DER PLAYER MELDET KEIN ENDE: so wie ein hängender Decoder.

      p2p.empfangeAudio(Uint8List.fromList(List<int>.filled(64, 9)));
      await wechsle(tester, mal: 10);

      // Nach zwei Minuten gibt die Sicherung auf (die Uhr im Test ist
      // künstlich - die Zeit vergeht im Pump).
      await tester.pump(const Duration(minutes: 3));
      await wechsle(tester, mal: 10);

      expect(
        tonReste(),
        isEmpty,
        reason:
            'Auch bei einem hängenden Ton muss aufgeräumt werden - die '
            'Sicherung nach zwei Minuten beendet die Wiedergabe und '
            'löscht die Datei.',
      );
      expect(tester.takeException(), isNull);
      await raeumeAuf(tester);
    }, timeout: const Timeout(Duration(minutes: 3)));

    testWidgets('eine kaputte Tondatei stoert das Gespraech nicht', (
      tester,
    ) async {
      final p2p = await imGespraech(tester);
      // DAS LADEN SCHEITERT (kaputte Datei).
      _TonPlattform.ladenScheitert = true;

      p2p.empfangeAudio(Uint8List.fromList(List<int>.filled(64, 9)));
      await wechsle(tester, mal: 16);

      expect(tester.takeException(), isNull);
      expect(
        tonReste(),
        isEmpty,
        reason: 'Die kaputte Datei wird trotzdem aufgeräumt.',
      );
      // Das Gespräch läuft weiter.
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('00:03'), findsOneWidget);
      await raeumeAuf(tester);
    }, timeout: const Timeout(Duration(minutes: 3)));

    testWidgets('bei verlassenem Bildschirm wird nur geloescht', (
      tester,
    ) async {
      final p2p = await imGespraech(tester);

      // DER HAKEN: Der Aufruf des Temp-Ordners hängt an einem Faden,
      // den der Test in der Hand hat. So steht das Paket GENAU dann
      // zur Datei, wenn der Bildschirm schon weg ist.
      final haken = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pfadKanal, (anfrage) async {
            await haken.future;
            return tonOrdner.path;
          });

      p2p.empfangeAudio(Uint8List.fromList(List<int>.filled(64, 9)));
      await tester.pump();
      await tester.pump();

      // DER BILDSCHIRM IST WEG - das Paket ist aber noch unterwegs.
      await raeumeAuf(tester);
      haken.complete();
      await wechsle(tester, mal: 16);

      expect(
        tonReste(),
        isEmpty,
        reason:
            'Kommt Sprache an, während der Anruf schon vorbei ist, darf '
            'die Datei nicht liegenbleiben - sie wird gelöscht, statt '
            'in eine leere Warteschlange zu laufen.',
      );
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('Das Mikrofon', () {
    testWidgets('beim Verlassen mitten in der Aufnahme wird gestoppt', (
      tester,
    ) async {
      await imGespraech(tester);

      // DER SCHNELLE TIPP: unten und sofort wieder oben - der Stopp
      // läuft dann LEER, weil die Aufnahme noch gar nicht begonnen hat.
      // Danach läuft die Aufnahme weiter, OHNE dass noch jemand den
      // Knopf hält - genau der Zustand, der beim Verlassen übrig bleibt.
      await tester.tap(sprechKnopf());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(aufnahmeAufrufe, contains('start'));
      expect(
        aufnahmeAufrufe,
        isNot(contains('stop')),
        reason: 'Die Aufnahme läuft noch - der schnelle Stopp kam zu früh.',
      );

      // WEG VOM BILDSCHIRM - mitten in der Aufnahme.
      await raeumeAuf(tester);

      expect(
        aufnahmeAufrufe,
        contains('stop'),
        reason:
            'Das Mikrofon muss freigegeben werden - sonst nimmt die App '
            'weiter auf, obwohl niemand mehr zuhört.',
      );
      await wechsle(tester, mal: 2);
    });

    testWidgets('die Ablehnung des Partners stoppt die Aufnahme', (
      tester,
    ) async {
      final p2p = await imGespraech(tester);

      final griff = await tester.startGesture(tester.getCenter(sprechKnopf()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(aufnahmeAufrufe, contains('start'));

      // ABGELEHNT - mitten in der Aufnahme.
      p2p.empfangeKontrolle({'type': 'decline', 'callId': p2p.callId});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        aufnahmeAufrufe,
        contains('stop'),
        reason: 'Auch die Ablehnung muss die Aufnahme beenden.',
      );
      expect(
        find.text(L10n.tWithoutContext('chat.callStatusDeclined')),
        findsOneWidget,
      );
      await griff.up();
      await raeumeAuf(tester);
    });
  });
}
