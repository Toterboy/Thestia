// Die Teilung großer Chat-Nachrichten (Bilder, Sprachnachrichten).
//
// BEFUND (03.12.2026, Betreiber): "Sprachnachrichten, Nachrichten und
// Bilder sollen nicht limitiert werden (zumindest nicht so schnell -
// viel später)."
//
// DAVOR war die Grenze pro Hülle (512 KB) gleichzeitig die Grenze der
// Nachricht: ein 2048-px-Foto wurde still verworfen oder auf die Größe
// heruntergedrückt, eine lange Sprachnachricht abgelehnt.
//
// JETZT: Die Grenze pro Rahmen BLEIBT (sie ist ein Schutz für DoS und
// das SCTP-Laufwerk), aber eine Nachricht darf bis
// [maxChatNachrichtBytes] (20 MB) groß sein - sie wird in Rahmen
// zerlegt und beim Empfänger wieder zusammengesetzt.
//
// KOMPATIBILITÄT: Klein Nachrichten (der Normalfall) bleiben EIN
// Rahmen mit unveränderten Metadaten - das Draht-Format ist exakt das
// alte.
library;

import 'dart:typed_data';

import 'package:thestia/services/chat/signal_envelope.dart';

/// Ein Sendeteil: die Nutzlast der einen Hülle samt Metadaten.
typedef Sendeteil = ({Uint8List daten, Map<String, dynamic>? metadata});

/// Ein eingehender, wieder zusammengesetzter Rahmen.
typedef ZusammengesetzterRahmen = ({
  Uint8List data,
  String contentType,
  Map<String, dynamic>? metadata,
});

/// Erzeugt eine frische Kennung für einen Teilungs-Satz.
///
/// Bewusst einfach: Die Kennung muss nur innerhalb EINER Sitzung
/// eindeutig sein (dort entscheidet der Empfänger, was zusammengehört).
String neueTeilungsId() =>
    DateTime.now().microsecondsSinceEpoch.toRadixString(36);

/// Zerlegt [data] in Rahmen von je höchstens [maxRohbytes].
///
/// Der Normalfall ist der erste Zweig: passt alles in EINEN Rahmen,
/// kommen die Daten unverändert und OHNE Teilungs-Metadaten zurück -
/// das Draht-Format bleibt wie vor dieser Änderung.
///
/// [gruppe] ist die Kennung, die der Empfänger zum Zusammensetzen
/// braucht; [metadata] (z. B. `durationSeconds` einer Sprachnachricht)
/// wird bei jedem Teil mitgeführt.
List<Sendeteil> zerlegeNachricht(
  Uint8List data, {
  required String gruppe,
  Map<String, dynamic>? metadata,
  int maxRohbytes = maxChunkRohbytes,
}) {
  assert(maxRohbytes > 0);
  if (data.length <= maxRohbytes) {
    return [(daten: data, metadata: metadata)];
  }
  final anzahl = (data.length + maxRohbytes - 1) ~/ maxRohbytes;
  final teile = <Sendeteil>[];
  for (var i = 0; i < anzahl; i++) {
    final start = i * maxRohbytes;
    final ende = start + maxRohbytes < data.length
        ? start + maxRohbytes
        : data.length;
    teile.add((
      daten: data.sublist(start, ende),
      metadata: <String, dynamic>{
        ...?metadata,
        chunkGroupKey: gruppe,
        chunkIndexKey: i,
        chunkCountKey: anzahl,
      },
    ));
  }
  return teile;
}

/// Setzt eingehende Teil-Rahmen wieder zu einer Nachricht zusammen.
///
/// DIE GRENZEN (der Empfänger bestimmt nicht, wie viel Speicher die
/// Gegenseite belegt):
///   * höchstens [maxOffeneGruppen] gleichzeitig - die älteste wird
///     verworfen, wenn eine neue dazukommt,
///   * höchstens [maxAlter] alt - ein unvollständiger Satz verschwindet
///     von selbst,
///   * widersprüchliche Angaben (andere Teilezahl) werden nicht geraten.
class TeilungsEmpfaenger {
  TeilungsEmpfaenger({
    this.maxOffeneGruppen = 4,
    this.maxAlter = const Duration(minutes: 10),
  });

  /// Wie viele unvollständige Sätze gleichzeitig liegen dürfen.
  final int maxOffeneGruppen;

  /// Wie lange ein unvollständiger Satz liegen darf.
  final Duration maxAlter;

  /// Höchste Zahl der Teile je Nachricht ([maxChatNachrichtBytes]
  /// eingeteilt durch die Rahmengröße, mit einem Rand).
  static const int maxTeile =
      (maxChatNachrichtBytes + maxChunkRohbytes - 1) ~/ maxChunkRohbytes + 2;

  final Map<String, _OffeneGruppe> _gruppen = {};

  /// Wie viele Sätze gerade offen sind (für Tests).
  int get offeneGruppen => _gruppen.length;

  /// Nimmt einen Rahmen entgegen.
  ///
  /// Rückgabe: die KOMPLETTE Nachricht, sobald alle Teile da sind -
  /// sonst null (weiter warten). Teile dürfen in beliebiger Reihenfolge
  /// eintreffen.
  ZusammengesetzterRahmen? nimm(String gruppe, ZusammengesetzterRahmen rahmen) {
    _alteWeg();
    final meta = rahmen.metadata;
    final index = meta?[chunkIndexKey];
    final anzahl = meta?[chunkCountKey];
    if (index is! int ||
        anzahl is! int ||
        index < 0 ||
        anzahl < 1 ||
        index >= anzahl ||
        anzahl > maxTeile) {
      // Unlesbare Angaben - nicht raten. Der Satz wird über [_alteWeg]
      // bereinigt, der Speicher bleibt also begrenzt.
      return null;
    }

    final vorhanden = _gruppen[gruppe];
    final _OffeneGruppe g;
    if (vorhanden == null) {
      if (_gruppen.length >= maxOffeneGruppen) {
        _gruppen.remove(_gruppen.keys.first); // Die älteste weicht.
      }
      g = _OffeneGruppe(
        anzahl: anzahl,
        contentType: rahmen.contentType,
        metadata: _ohneTeilungsschluessel(meta),
        begonnen: DateTime.now(),
      );
      _gruppen[gruppe] = g;
    } else if (vorhanden.anzahl != anzahl) {
      return null; // Widersprüchlich - nicht raten.
    } else {
      g = vorhanden;
    }

    g.teile[index] = rahmen.data;
    if (g.teile.any((t) => t == null)) return null; // Noch nicht vollständig.

    _gruppen.remove(gruppe);
    final daten = <int>[];
    for (final t in g.teile) {
      daten.addAll(t!);
    }
    return (
      data: Uint8List.fromList(daten),
      contentType: g.contentType,
      metadata: g.metadata,
    );
  }

  /// Entfernt zu alte unvollständige Sätze (Zähler der Gegenseite).
  void _alteWeg() {
    final grenze = DateTime.now().subtract(maxAlter);
    _gruppen.removeWhere((_, g) => g.begonnen.isBefore(grenze));
  }

  /// Die Metadaten ohne die drei Teilungs-Schlüssel - danach sieht der
  /// Verbraucher genau die Metadaten wie bei einer ungeteilten Nachricht
  /// (z. B. `durationSeconds`).
  static Map<String, dynamic>? _ohneTeilungsschluessel(
    Map<String, dynamic>? meta,
  ) {
    if (meta == null) return null;
    final rest = Map<String, dynamic>.from(meta)
      ..remove(chunkGroupKey)
      ..remove(chunkIndexKey)
      ..remove(chunkCountKey);
    return rest.isEmpty ? null : rest;
  }
}

class _OffeneGruppe {
  _OffeneGruppe({
    required this.anzahl,
    required this.contentType,
    required this.metadata,
    required this.begonnen,
  }) : teile = List<Uint8List?>.filled(anzahl, null);

  final int anzahl;
  final String contentType;
  final Map<String, dynamic>? metadata;
  final DateTime begonnen;
  final List<Uint8List?> teile;
}
