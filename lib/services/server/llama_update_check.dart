// Der Versions-Check gegen das OFFIZIELLE llama.cpp-Release.
//
// ANLASS (NUTZERWUNSCH 19.12.2026): "Baue im Adminscreen ein, dass
// dort angezeigt wird, wenn es ein llama.cpp update gibt."
//
// DER WEG: ausschließlich auf Abruf (der Knopf "Nach llama.cpp-
// Updates suchen" in der Karte des Admin-Screens) - die App macht
// dafür KEINEN Hintergrund-Verkehr. Gefragt wird die öffentliche
// GitHub-API des offiziellen Repos (ggml-org/llama.cpp). Der Tag des
// neuesten Release wird gegen die eingebaute Version ([llamaCppTag])
// verglichen; die Tags sind so benannt wie "b13501".
//
// NIE ABSTÜRZEN: Kein Netz, Timeout, Serverfehler, kaputte Antwort -
// jeder Fall endet in [LlamaUpdateStatus.keineVerbindung] ("Keine
// Verbindung - bitte später erneut prüfen"). Gesendet wird nichts
// außer der Anfrage: die Prüfung ist ein reines Lese-Werkzeug.
//
// WARUM KEIN ZERTIFIKATS-PINNING (cert_pinning.dart): Der gepinnte
// Client ist für die EIGENEN Hosts gebaut und für alles andere
// fail-closed (leerer Root-Store) - api.github.com hätte nie eine
// Verbindung bekommen. Hier läuft deshalb der gewöhnliche Client.

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import 'package:thestia/utils/common/llama_version.dart';

/// Die drei Zustände des Checks - genau die drei Anzeigefälle im
/// Admin-Screen.
enum LlamaUpdateStatus {
  /// Das Eingebaute ist so neu wie das offizielle Release.
  aktuell,

  /// Es gibt ein neueres offizielle Release als das Eingebaute.
  updateVerfuegbar,

  /// Keine brauchbare Antwort (kein Netz, Fehler, unlesbare Antwort).
  keineVerbindung,
}

/// Das Ergebnis eines Checks.
class LlamaUpdateErgebnis {
  /// Erzeugt ein Ergebnis. [neuerTag] ist nur bei
  /// [LlamaUpdateStatus.updateVerfuegbar] gesetzt.
  const LlamaUpdateErgebnis(this.status, {this.neuerTag});

  /// Der Zustand nach der Prüfung.
  final LlamaUpdateStatus status;

  /// Der gefundene neue Release-Tag (z. B. "b13520").
  final String? neuerTag;
}

/// Die Prüfung selbst: eine Anfrage an die offizielle GitHub-API und
/// der Vergleich mit der eingebauten Version.
class LlamaUpdateCheck {
  /// Erzeugt die Prüfung.
  LlamaUpdateCheck();

  /// Test-Naht: liefert den HTTP-Client für die Anfrage.
  ///
  /// DER GRUND (wie bei PasskeyAuth.challengeClientFactory): Im Test
  /// gibt es kein Netz und keinen GitHub-Server - der Test setzt hier
  /// einen MockClient, der die API nachbildet. In der Produktion bleibt
  /// der Wert null, und die Prüfung baut ihren gewöhnlichen Client.
  static http.Client Function()? clientFactory;

  /// Das neueste offizielle Release - die Tag-Form "bXXXXX" steht im
  /// Feld "tag_name".
  static final Uri _adresse = Uri.parse(
    'https://api.github.com/repos/ggml-org/llama.cpp/releases/latest',
  );

  /// Kurzer Timeout: der Knopf hängt nie lange auf eine tote Verbindung.
  static const Duration _timeout = Duration(seconds: 8);

  /// Fragt das neueste offizielle Release ab und vergleicht es mit der
  /// eingebauten Version.
  ///
  /// Wirft nie: jeder Fehler ergibt
  /// [LlamaUpdateStatus.keineVerbindung].
  Future<LlamaUpdateErgebnis> suchen() async {
    http.Client? client;
    try {
      // Der Client gehört DIESEM Aufruf - er wird am Ende geschlossen,
      // auch wenn die Anfrage scheitert.
      client = clientFactory?.call() ?? http.Client();
      final antwort = await client.get(_adresse).timeout(_timeout);
      if (antwort.statusCode != 200) {
        return const LlamaUpdateErgebnis(LlamaUpdateStatus.keineVerbindung);
      }
      final neuerTag = llamaCppTagAusAntwort(antwort.body);
      final neu = neuerTag == null ? null : llamaCppTagZahl(neuerTag);
      final eingebaut = llamaCppTagZahl(llamaCppTag);
      if (neu == null || eingebaut == null) {
        // Ohne vergleichbare Zahlen ist nichts Sagbares möglich -
        // besser "Keine Verbindung" als eine gelogene Aktualität.
        return const LlamaUpdateErgebnis(LlamaUpdateStatus.keineVerbindung);
      }
      if (neu > eingebaut) {
        return LlamaUpdateErgebnis(
          LlamaUpdateStatus.updateVerfuegbar,
          neuerTag: neuerTag,
        );
      }
      return const LlamaUpdateErgebnis(LlamaUpdateStatus.aktuell);
    } catch (fehler) {
      // Kein Netz, Timeout, kaputte Antwort: für den Admin ist das
      // derselbe Fall - "bitte später erneut prüfen". Der Fehler bleibt
      // aber im Log sichtbar (Hausregel: kein totes catch).
      debugPrint('[LlamaUpdateCheck] Prüfung fehlgeschlagen: $fehler');
      return const LlamaUpdateErgebnis(LlamaUpdateStatus.keineVerbindung);
    } finally {
      client?.close();
    }
  }
}
