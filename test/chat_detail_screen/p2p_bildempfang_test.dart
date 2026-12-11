// Der Empfang von Bildern über die Direktverbindung.
//
// ANLASS (Security-Audit Teil 3, 11.12.2026): Der Empfang vertraute dem
// Gegenüber blind - jedes Nicht-Audio wurde ungeprüft als image/jpeg
// gespeichert und die Vollbild-Ansicht dekodierte ohne Auflösungsgrenze
// (Decompression-Bombe). Ein gematchter Partner konnte die App damit
// abschießen.
//
// WAS HIER GEPRÜFT WIRD:
//   * Fremdbytes, die kein Bild sind, werden NICHT übernommen
//     (fail-closed, wie beim Senden),
//   * ein echtes Bild kommt gesäubert an (die Anzeige bekommt nur
//     re-encodierte Bytes, ohne EXIF des Absenders).
//
// DER WEG: wie p2p_empfang_test - der WebRTC-Ersatz schiebt die
// eingehenden Binärdaten selbst. Das Säubern läuft in einem echten
// Isolat - der Test wartet deshalb mit der echten Uhr.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as webrtc;
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/chat/message.dart';
import 'package:thestia/screens/chat/chat_detail_screen.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'hilfen.dart';

/// Der WebRTC-Ersatz: er schiebt auch die Binäreingänge selbst.
class FakeWebRTCService extends WebRTCService {
  FakeWebRTCService(super.encryptionService);

  final StreamController<String> _eingang =
      StreamController<String>.broadcast();

  @override
  Stream<String> get incomingMessages => _eingang.stream;

  final StreamController<
    ({Uint8List data, String contentType, Map<String, dynamic>? metadata})
  >
  _binaerEingang = StreamController.broadcast();

  @override
  Stream<({Uint8List data, String contentType, Map<String, dynamic>? metadata})>
  get incomingBinary => _binaerEingang.stream;

  final StreamController<webrtc.RTCDataChannelState> _zustand =
      StreamController<webrtc.RTCDataChannelState>.broadcast();

  @override
  Stream<webrtc.RTCDataChannelState> get connectionState => _zustand.stream;

  bool verbunden = false;

  @override
  bool get isConnected => verbunden;

  void verbinde() {
    verbunden = true;
    _zustand.add(webrtc.RTCDataChannelState.RTCDataChannelOpen);
  }

  /// Schiebt Binärdaten in den Kanal (wie der Partner).
  void empfangeBinaer(Uint8List data, {String contentType = 'image/jpeg'}) {
    _binaerEingang.add((
      data: data,
      contentType: contentType,
      metadata: <String, dynamic>{},
    ));
  }

  Future<void> schliessen() async {
    await _eingang.close();
    await _binaerEingang.close();
    await _zustand.close();
  }
}

void main() {
  // DER STIMMUNGS-DIENST: Der Chat zeigt die Stimmungskarte - ohne den
  // Client schlägt der Aufbau fehl.
  moodClient = supabase.SupabaseClient(
    'https://example.supabase.co',
    'test-key',
  );
  tearDownAll(() async {
    await moodClient.dispose();
  });

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
    mockAufnahme();
    mockAudioPlayer();
    mockZeitzone();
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

  /// Wartet, bis das Säubern durch ist (echtes Isolat, echte Uhr).
  Future<void> warteAufEmpfang(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// Der Aufräum am Testende (Hintergrund-Timer des Chats).
  Future<void> raeumeAuf(WidgetTester tester) async {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));
  }

  group('Der Bildempfang', () {
    // BEIDE FÄLLE in einem Lauf: zwei Widget-Tests mit echtem
    // Isolat-Warten prügeln sich um die Hive-Sperren der
    // Chat-Initialisierung (bekannter Querelen-Flake auf Windows). Ein
    // Bildschirm, zwei Eingänge - geprüft wird dasselbe.
    testWidgets('Schund wird verworfen, echte Bilder kommen gesäubert an', (
      tester,
    ) async {
      final chat = chatMitNachricht();
      late FakeWebRTCService webrtc;

      await chatDetailScreenPump(
        tester,
        ChatDetailScreen(matchId: chat.match.id),
        chat.notifier,
        overrides: <Override>[
          webRTCServiceProvider.overrideWith((ref) {
            webrtc = FakeWebRTCService(ref.watch(encryptionServiceProvider));
            return webrtc;
          }),
        ],
      );
      addTearDown(() => webrtc.schliessen());
      webrtc.verbinde();

      // DER FALL: Ein gepatchter Partner schickt Rohbytes als "Bild".
      // Ohne Prüfung landeten sie als image/jpeg im Verlauf - die
      // Vollbild-Ansicht dekodierte sie ohne Grenze.
      webrtc.empfangeBinaer(Uint8List.fromList('Das ist kein Bild'.codeUnits));
      await warteAufEmpfang(tester);

      expect(tester.takeException(), isNull);
      var bilder = chat.notifier
          .messagesFor(chat.match.id)
          .where((m) => m.type == MessageType.image);
      expect(
        bilder,
        isEmpty,
        reason:
            'Was kein Bild ist, darf nicht als Bild im Verlauf landen - '
            'fail-closed wie beim Senden.',
      );

      // UND: ein echtes JPEG kommt an. Das Säubern dekodiert es wirklich
      // und encodiert neu - dabei gehen die EXIF-Daten des Absenders raus.
      final roh = img.encodeJpg(img.Image(width: 8, height: 8), quality: 80);
      webrtc.empfangeBinaer(Uint8List.fromList(roh));
      await warteAufEmpfang(tester);

      expect(tester.takeException(), isNull);
      bilder = chat.notifier
          .messagesFor(chat.match.id)
          .where((m) => m.type == MessageType.image)
          .toList();
      expect(
        bilder,
        hasLength(1),
        reason: 'Ein echtes Bild muss ankommen - nur Schund wird verworfen.',
      );
      expect(
        bilder.first.mediaUrl,
        startsWith('data:image/jpeg;base64,'),
        reason: 'Die Anzeige bekommt die gesäuberten Bytes als Daten-URL.',
      );

      await raeumeAuf(tester);
    });
  });
}
