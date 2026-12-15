/// Die Hülle einer Chat-Nachricht auf dem Draht.
///
/// WARUM ES SIE GIBT (11.11.2026): "Nachricht für alle löschen" - wie
/// bei WhatsApp. Damit das überhaupt geht, muss BEIDEN Seiten dieselbe
/// Nachrichten-ID kennen: die löschende Seite markiert eine ID, die
/// empfangende Seite muss genau diese Nachricht ersetzen.
///
/// Bisher hatte jede Nachricht eine lokale ID:
///   - im Relay: `relay_<serverzeile>` (die ID der Relay-Zeile)
///   - im P2P-Kanal: `p2p_<millisekunde>_<zaehler>` (lokal erzeugt)
///
/// Zwei Geräte hatten damit zwei verschiedene IDs für dieselbe Nachricht
/// - ein Löschen hätte beim Empfänger nichts gefunden. Und dieselbe
/// Nachricht, die über BEIDE Wege kam (P2P und Relay), sahen die
/// Geräte auch als zwei verschiedene an.
///
/// DIE HULLE: `__T2__|<id>|<art>|<text>`
///   - `id`   die Nachrichten-ID des SENDERS (auf beiden Seiten gleich)
///   - `art`  `t` = Text, `i` = Eisbrecher
///   - `text` der Text (darf `|` enthalten - es wird nur an den ersten
///     drei Trennern getrennt)
///
/// DIE ANTWORT-HÜLLE (Audit 15.12.2026): `__T3__|<id>|<art>|<replyId>|<replyBis>|<text>`
///   - nur bei ANTWORTEN, alles andere bleibt bei `__T2__` (damit
///     sprechen sich die Apps weiter über alles ohne Antwort zu
///     verstehen), `replyBis` ist bei Antworten auf Sprachnachrichten
///     das Ende des bespielten Bereichs ("von Anfang bis hierher"),
///     sonst leer.
///
/// RUECKWAERTSKOMPATIBILITAET: Eine Nachricht ohne `__T2__|` ist von
/// einer älteren App. Sie wird wie bisher behandelt (lokale ID, der
/// Eisbreker-Präfix wird erkannt). Da die App noch nicht im Store ist,
/// gibt es solche alten Clients nur auf den Geräten des Betreibers -
/// beide Handys brauchen den neuen Build.
library;

/// Der Anfang jeder neuen Hülle.
const String envelopePrefix = '__T2__|';

/// Der Anfang der Antwort-Hülle (mit Antwort-Ziel, Audit 15.12.2026).
const String envelopePrefixAntwort = '__T3__|';

/// Die Art einer Nachricht auf dem Draht.
enum WireKind {
  /// Ein normaler Text.
  text('t'),

  /// Ein Eisbrecher (die gemeinsame Frage in der Mitte).
  icebreaker('i');

  const WireKind(this.code);

  /// Das Kürzel im Drahtformat.
  final String code;

  /// Aus dem Kürzel die Art machen (null bei unbekannt).
  static WireKind? fromCode(String code) {
    for (final k in WireKind.values) {
      if (k.code == code) return k;
    }
    return null;
  }
}

/// Eine auseinandergepackte Nachricht.
class WireMessage {
  const WireMessage({
    required this.id,
    required this.kind,
    required this.text,
    this.fromNewFormat = false,
    this.replyId,
    this.replyBis,
  });

  /// Die Nachrichten-ID des Senders (bei der alten Form: leer).
  final String id;

  /// Die Art.
  final WireKind kind;

  /// Der Text.
  final String text;

  /// Kommt die Nachricht aus der neuen Hülle?
  ///
  /// Bei `false` muss die aufrufende Seite selbst eine ID vergeben (so wie
  /// es vor der Hülle war).
  final bool fromNewFormat;

  /// Die ID der Nachricht, auf die geantwortet wird (Audit 15.12.2026).
  final String? replyId;

  /// Bei Antworten auf Sprachnachrichten: das Ende des bespielten
  /// Bereichs in Sekunden.
  final int? replyBis;
}

/// Baut die Hülle für eine Nachricht.
///
/// [id] muss die ID des Senders sein - sie wird auf beiden Seiten
/// benutzt. Mit [replyId] wird es eine ANTWORT-Hülle (`__T3__`), die
/// zusätzlich das Antwort-Ziel trägt - ohne Antwort bleibt es bei
/// `__T2__` und damit für alle verständlich.
String buildEnvelope({
  required String id,
  required WireKind kind,
  required String text,
  String? replyId,
  int? replyBis,
}) {
  if (replyId != null && replyId.isNotEmpty) {
    final bis = replyBis == null ? '' : '$replyBis';
    return '$envelopePrefixAntwort$id|${kind.code}|$replyId|$bis|$text';
  }
  return '$envelopePrefix$id|${kind.code}|$text';
}

/// Zerlegt eine Nachricht aus dem Draht.
///
/// Ist die Nachricht nicht in der neuen Form, kommt
/// [WireMessage.fromNewFormat] zurück - der Aufrufer vergibt dann wie
/// bisher eine lokale ID.
WireMessage parseEnvelope(String wire) {
  final istAntwort = wire.startsWith(envelopePrefixAntwort);
  if (!istAntwort && !wire.startsWith(envelopePrefix)) {
    return WireMessage(
      id: '',
      kind: WireKind.text,
      text: wire,
      fromNewFormat: false,
    );
  }
  final prefix = istAntwort ? envelopePrefixAntwort : envelopePrefix;
  final rest = wire.substring(prefix.length);
  // Nur die ersten Trenner trennen - der Text darf '|' enthalten.
  final teile = rest.split('|');
  // Die Antwort-Hülle braucht fünf Teile (id, art, replyId, bis, text),
  // die einfache drei.
  final mindestTeile = istAntwort ? 5 : 3;
  if (teile.length < mindestTeile) {
    // Unvollständige Hülle: als Text behandeln (lieber anzeigen als
    // verlieren).
    return WireMessage(
      id: '',
      kind: WireKind.text,
      text: wire,
      fromNewFormat: false,
    );
  }
  final id = teile[0];
  final art = WireKind.fromCode(teile[1]);
  String? replyId;
  String? replyBisRoh;
  String text;
  if (istAntwort) {
    replyId = teile[2];
    replyBisRoh = teile[3];
    text = teile.sublist(4).join('|');
  } else {
    text = teile.sublist(2).join('|');
  }
  if (art == null || id.isEmpty) {
    return WireMessage(
      id: '',
      kind: WireKind.text,
      text: wire,
      fromNewFormat: false,
    );
  }
  // Die Antwort-Ziele sind toleranter als der Rest: Müll dort macht die
  // Nachricht nicht unlesbar, sondern nur zur normalen Nachricht.
  final replyBis = int.tryParse(replyBisRoh ?? '');
  return WireMessage(
    id: id,
    kind: art,
    text: text,
    fromNewFormat: true,
    replyId: (replyId == null || replyId.isEmpty) ? null : replyId,
    replyBis: replyBis,
  );
}
