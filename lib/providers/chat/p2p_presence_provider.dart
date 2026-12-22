// Die P2P-Präsenz über den App-Lebenszyklus (07.12.2026).
//
// BETREIBERWUNSCH: "P2P soll immer dann laufen, wenn eine Person im
// Chat eines anderen ist. Also wenn ich in einem Chat von einem
// Mädchen z.B. bin, dann soll eine P2P-Verbindung hergestellt werden,
// wenn sie in der App ist. Sie muss nicht im Chat sein. P2P niemals
// wenn jemand nicht in der App ist. Wenn App minimiert nach 5 Sekunden
// P2P unterbrechen."
//
// DER WEG: Wer in der App ist, hält die Signal-Kanäle seiner Matches
// offen (das WebRTC-Modell hält einen Kanal je Paar). Damit kommt ein
// Angebot auch dann an, wenn die andere Person nur in der App ist und
// nicht im selben Chat. Die Präsenz ist bewusst NICHT sichtbar - sie
// steuert nur Verbindungen, sie zeigt niemandem, wer online ist.
//
// Nach 5 Sekunden im Hintergrund fallen Kanäle und Verbindung -
// "niemand in der App" heißt dann auch wirklich: kein P2P. AUSGENOMMEN
// ist ein laufender Anruf (Ton/Video), der soll im Hintergrund
// weiterlaufen.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/services/chat/webrtc_service.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Steuert die P2P-Präsenz über den App-Lebenszyklus.
class P2pLebenszyklus extends WidgetsBindingObserver {
  P2pLebenszyklus(this._lese);

  /// Der Provider-Zugang (Ref.read oder ProviderContainer.read).
  final T Function<T>(ProviderListenable<T>) _lese;

  /// Die geplante Unterbrechung nach dem Minimieren.
  Timer? _unterbrechung;

  /// Registriert den Beobachter und startet die Präsenz.
  void starten() {
    WidgetsBinding.instance.addObserver(this);
    unawaited(praezenzEin());
  }

  /// Meldet ab (Logout/Dispose): Beobachter weg, Kanäle zu.
  void abmelden() {
    WidgetsBinding.instance.removeObserver(this);
    _unterbrechung?.cancel();
    _unterbrechung = null;
    unawaited(_lese(webRTCServiceProvider).praezenzStoppen());
  }

  /// Hält die Signal-Kanäle aller Matches offen.
  ///
  /// Kann beliebig oft gerufen werden: fehlende Kanäle kommen dazu,
  /// bestehende bleiben. Fehler sind hier nie schlimm - Präsenz ist
  /// eine Verbesserung, kein Pfad (der Chat läuft immer noch über das
  /// Relay weiter).
  Future<void> praezenzEin() async {
    try {
      final myId = AppConstants.currentUserId;
      if (myId.isEmpty) return;
      final matches = _lese(chatProvider);
      final peerIds = <String>{
        for (final match in matches)
          if (match.partner.id != myId) match.partner.id,
      };
      // AUDIT 4 (M7/H4): Gegen BEIDE Block-Richtungen filtern. Solange
      // die Match-Liste lokal noch den Blockierten zeigte (Server hat
      // das Match gelöscht), wurde sein Kanal bei jedem Resume wieder
      // geöffnet - Dauer-Signalisierung an jemanden, der den Kontakt
      // abgebrochen hat. Fehler: Präsenz bleibt aus (kein Pfad).
      if (peerIds.isNotEmpty && SupabaseService.isInitialized) {
        final sperren = await SupabaseService.client
            .from('blocked_users')
            .select('blocker, blocked')
            .or('blocker.eq.$myId,blocked.eq.$myId')
            .timeout(const Duration(seconds: 8));
        final gesperrt = <String>{
          for (final row in sperren)
            if (row['blocker']?.toString() == myId && row['blocked'] != null)
              row['blocked'].toString()
            else if (row['blocked']?.toString() == myId &&
                row['blocker'] != null)
              row['blocker'].toString(),
        };
        peerIds.removeAll(gesperrt);
      }
      if (peerIds.isEmpty) return;
      await _lese(webRTCServiceProvider)
          .praezenzStarten(myUserId: myId, peerIds: peerIds.toList());
    } catch (e) {
      if (kDebugMode) {
        appLog('[P2P-Präsenz] Die Kanäle bleiben zu: $e');
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Zurück in der App: Unterbrechung abblasen, Kanäle nachziehen.
      _unterbrechung?.cancel();
      _unterbrechung = null;
      unawaited(praezenzEin());
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      // BETREIBERWUNSCH: "Wenn App minimiert nach 5 Sekunden P2P
      // unterbrechen." Erst nach 5 Sekunden - wer nur kurz umschaut,
      // verliert die Verbindung nicht.
      _unterbrechung?.cancel();
      _unterbrechung = Timer(const Duration(seconds: 5), () {
        final webRtc = _lese(webRTCServiceProvider);
        // AUSGENOMMEN ein laufender Anruf: "P2P soll funktionieren,
        // wenn telefoniert wird."
        if (webRtc.anrufAktiv) return;
        unawaited(webRtc.praezenzStoppen());
      });
    }
  }
}

/// Der Lebenszyklus als Provider: beim ersten Lesen gestartet.
///
/// Gestartet wird bewusst in main.dart (beim Mounten der App) und
/// NICHT in einem Provider-Builder, den auch Tests bauen - sonst
/// würden Tests echte Signal-Kanäle aufmachen.
final p2pLebenszyklusProvider = Provider<P2pLebenszyklus>((ref) {
  final zyklus = P2pLebenszyklus(ref.read);
  zyklus.starten();
  ref.onDispose(zyklus.abmelden);
  return zyklus;
});
