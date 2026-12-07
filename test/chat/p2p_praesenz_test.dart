// Die P2P-Präsenz über den App-Lebenszyklus (07.12.2026).
//
// BETREIBERWUNSCH: "P2P soll immer dann laufen, wenn eine Person im
// Chat eines anderer ist ... sie muss nicht im Chat sein. P2P niemals
// wenn jemand nicht in der App ist. Wenn App minimiert nach 5 Sekunden
// P2P unterbrechen."
//
// WAS HIER GEPRÜFT WIRD:
//   * im Vordergrund hält die Präsenz die Kanäle der Matches offen,
//   * nach 5 Sekunden im Hintergrund wird unterbrochen,
//   * wer nur kurz umschaut, verliert nichts,
//   * ein laufender Anruf bleibt verschont.
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/chat/p2p_presence_provider.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';
import 'package:thestia/services/chat/encryption_service.dart';

/// Der WebRTC-Dienst im Test: merkt sich die Präsenz-Aufrufe.
class _AufnahmeWebRtc extends WebRTCService {
  _AufnahmeWebRtc(super.service);

  final List<String> startetPeers = <String>[];
  int stoppAufrufe = 0;

  @override
  Future<void> praezenzStarten({
    required String myUserId,
    required List<String> peerIds,
  }) async {
    startetPeers.addAll(peerIds);
  }

  @override
  Future<void> praezenzStoppen() async {
    stoppAufrufe++;
  }
}

void main() {
  /// Baut einen Container mit EINEM Match (Partner "partner-1") und
  /// dem aufnehmenden WebRTC-Dienst.
  ({
    ProviderContainer container,
    _AufnahmeWebRtc webRtc,
    P2pLebenszyklus zyklus,
  })
  behaelter() {
    final service = ChatService();
    service.restoreServerMatch(
      '7',
      UserProfile(
        id: 'partner-1',
        name: 'Mira',
        bio: '',
        birthDate: DateTime.now().subtract(const Duration(days: 365 * 24)),
      ),
      DateTime.now(),
    );
    final webRtc = _AufnahmeWebRtc(EncryptionService());
    final container = ProviderContainer(
      overrides: [
        chatProvider.overrideWith((ref) => ChatNotifier(service)),
        webRTCServiceProvider.overrideWithValue(webRtc),
      ],
    );
    addTearDown(container.dispose);
    return (
      container: container,
      webRtc: webRtc,
      zyklus: P2pLebenszyklus(container.read),
    );
  }

  testWidgets('im Vordergrund hält die Präsenz die Kanäle offen', (
    tester,
  ) async {
    final sache = behaelter();
    await sache.zyklus.praezenzEin();

    expect(
      sache.webRtc.startetPeers,
      contains('partner-1'),
      reason:
          'Betreiberwunsch: "wenn ich im Chat von jemandem bin, soll '
          'P2P laufen, wenn die Person in der App ist - sie muss nicht '
          'im Chat sein." Dafür hält die App im Vordergrund die Kanäle '
          'ihrer Matches offen.',
    );
  });

  testWidgets('nach 5 Sekunden im Hintergrund wird unterbrochen', (
    tester,
  ) async {
    final sache = behaelter();
    await sache.zyklus.praezenzEin();

    sache.zyklus.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 4));
    expect(sache.webRtc.stoppAufrufe, 0, reason: 'Noch nicht - erst nach 5 s.');

    await tester.pump(const Duration(seconds: 2));
    expect(
      sache.webRtc.stoppAufrufe,
      1,
      reason:
          'Betreiberwunsch: "Wenn App minimiert nach 5 Sekunden P2P '
          'unterbrechen." Und: "P2P niemals wenn jemand nicht in der '
          'App ist."',
    );
  });

  testWidgets('wer nur kurz umschaut, verliert nichts', (tester) async {
    final sache = behaelter();
    await sache.zyklus.praezenzEin();

    sache.zyklus.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 2));
    sache.zyklus.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 10));

    expect(
      sache.webRtc.stoppAufrufe,
      0,
      reason:
          'Das Zurückkommen hebt die geplante Unterbrechung auf - nur '
          'wer wirklich geht, wird unterbrochen.',
    );
    expect(sache.webRtc.startetPeers, contains('partner-1'));
  });

  testWidgets('ein laufender Anruf bleibt verschont', (tester) async {
    final sache = behaelter();
    await sache.zyklus.praezenzEin();

    // Der Anruf-Merker (setzt der Anruf-Screen): der Ton soll im
    // Hintergrund weiterlaufen ("P2P soll funktionieren, wenn
    // telefoniert wird").
    sache.webRtc.anrufAktiv = true;
    sache.zyklus.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 6));

    expect(
      sache.webRtc.stoppAufrufe,
      0,
      reason: 'Ein laufender Anruf wird von der Unterbrechung verschont.',
    );
  });
}
