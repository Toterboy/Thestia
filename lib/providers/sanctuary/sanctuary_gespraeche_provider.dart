// Die gespeicherten Gespräche des Sanctuary (NUTZERWUNSCH 19.12.2026).
//
// DER NUTZERWUNSCH: "Man soll Chats erstellen können. Wenn ich ein
// Gespräch starte, soll es entweder nach dem Rausgehen gelöscht werden
// (oder das kann man am Anfang auswählen) oder es bleibt auf dem Gerät,
// bis man es selbst löscht. Wo man dann unter 'Chats' die Chats sehen
// kann."
//
// DAS KONZEPT: Am Anfang eines Gesprächs entscheidet eine kleine Wahl
// im Reflexions-Chat ("Dieses Gespräch auf dem Gerät behalten"):
//   * AUS (Vorgabe): nach dem Verlassen des Chats wird das Gespräch
//     gelöscht - nichts wird geschrieben,
//   * AN: das Gespräch bleibt verschlüsselt auf diesem Gerät, bis es
//     selbst gelöscht wird (einzeln oder alle auf einmal).
// Die gespeicherten Gespräche stehen im Sanctuary unter "Deine
// Gespräche" - ein Tippen öffnet den Chat wieder mit dem Verlauf.
//
// WARUM VERSCHLÜSSELT: Reflexions-Texte sind persönliche Gedanken.
// Wie der optionale Chat-Verlauf der Personen-Chats liegen sie deshalb
// AES-verschlüsselt in SecureHive (Schlüssel im Keystore des Geräts)
// und nie auf einem Server - der Sanctuary bleibt ein Ort, der nur auf
// dem Gerät lebt.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart' show Box;

import 'package:thestia/services/sanctuary/sanctuary_engine.dart';
import 'package:thestia/services/sanctuary/sanctuary_gedankengang.dart';
import 'package:thestia/services/sanctuary/sanctuary_prompt.dart';
import 'package:thestia/services/storage/secure_hive.dart';
import 'package:thestia/utils/common/best_effort.dart';

/// Ein gespeichertes Gespräch (der Verlauf mit seinen Blasen).
class SanctuaryGespraech {
  SanctuaryGespraech({
    required this.id,
    required this.geaendertAm,
    required this.rolle,
    required this.nachrichten,
    String? titel,
    this.denkstufe = false,
  }) : titel = titel ?? _titelAus(nachrichten);

  /// Das gespeicherte Gespräch aus seinem JSON-Text (null, wenn kaputt).
  ///
  /// NUTZERWUNSCH (20.12.2026): "Auch in gespeicherten Gesprächen soll
  /// der Gedankengang mit wiederhergestellt werden." Die KI-Nachrichten
  /// tragen deshalb ihren Gedankengang ([gedanke]), ihre Dauer
  /// ([gedankeDauer]) und ihren Absender ([modell], das schreibende
  /// Modell) mit - alte Einträge ohne diese Felder bleiben gültig
  /// (dann ohne Gedankengang).
  static SanctuaryGespraech? ausJson(String roh) {
    try {
      final daten = jsonDecode(roh) as Map<String, dynamic>;
      final nachrichten = <SanctuaryChatNachricht>[];
      for (final eintrag in (daten['nachrichten'] as List<dynamic>? ?? [])) {
        final karte = eintrag as Map<String, dynamic>;
        final text = karte['text'] as String? ?? '';
        final gedanke = karte['gedanke'] as String?;
        // EINE REINE DENK-NACHRICHT (abgebrochener Lauf) hat Text ''
        // und darf trotzdem nicht verloren gehen.
        if (text.isEmpty && (gedanke == null || gedanke.trim().isEmpty)) {
          continue;
        }
        nachrichten.add(
          karte['nutzer'] == true
              ? SanctuaryChatNachricht.nutzer(text)
              : _kiAusSpeicher(
                  text,
                  gedanke: gedanke,
                  gedankeDauer: karte['gedankeDauer'] as int?,
                  absender: karte['modell'] as String?,
                ),
        );
      }
      return SanctuaryGespraech(
        id: daten['id'] as String? ?? '',
        geaendertAm: DateTime.fromMillisecondsSinceEpoch(
          daten['geaendert'] as int? ?? 0,
        ),
        rolle: _rolleAus(daten['rolle'] as String?),
        nachrichten: nachrichten,
        titel: daten['titel'] as String?,
        denkstufe: daten['denkstufe'] == true,
      );
    } catch (fehler) {
      // GEMELDET statt verschluckt (M4): ein kaputter Eintrag darf den
      // Rest der Liste nicht mitreißen.
      debugPrint('[SanctuaryGespraeche] kaputter Eintrag: $fehler');
      return null;
    }
  }

  /// Der eindeutige Schlüssel (für Speichern und Löschen).
  final String id;

  /// Baut eine KI-Nachricht aus dem Speicher - MIT Trennung.
  ///
  /// NUTZERWUNSCH (21.12.2026): "Auch wiederhergestellte Gespräche
  /// zeigen den Gedankengang korrekt getrennt." ALTE Einträge tragen
  /// den Denk-Text noch IM Antwort-Text (mit Marke, aus der Zeit vor
  /// dem Fix der Trennung) - hier wird auch für sie getrennt. Bereits
  /// getrennte Nachrichten bleiben unverändert (ohne Marke ändert die
  /// Zerlegung nichts).
  static SanctuaryChatNachricht _kiAusSpeicher(
    String text, {
    String? gedanke,
    int? gedankeDauer,
    String? absender,
  }) {
    final teile = sanctuaryTrenneAntwort(text);
    final trennung = <String>[
      if (gedanke != null && gedanke.trim().isNotEmpty) gedanke.trim(),
      if (teile.gedanke.trim().isNotEmpty) teile.gedanke.trim(),
    ];
    return SanctuaryChatNachricht.ki(
      teile.antwort,
      gedanke: trennung.isEmpty ? null : trennung.join('\n'),
      gedankeDauer: gedankeDauer,
      absender: absender,
    );
  }

  /// Der Name in der Liste (die erste eigene Nachricht).
  final String titel;

  /// Wann zuletzt geschrieben wurde (für die Sortierung).
  final DateTime geaendertAm;

  /// Die Gesprächsrolle dieses Gesprächs (der System-Prompt).
  final SanctuaryGespraechsrolle rolle;

  /// War die Denkstufe in diesem Gespräch eingeschaltet?
  ///
  /// NUTZERWUNSCH (20.12.2026): "Die Einstellung … bleibt pro Gespräch
  /// gespeichert." Beim Wiederherstellen gilt sie wieder.
  final bool denkstufe;

  /// Die Nachrichten des Gesprächs (in der Reihenfolge).
  final List<SanctuaryChatNachricht> nachrichten;

  /// Der Text für den Speicher.
  ///
  /// NUTZERWUNSCH (20.12.2026): Der Gedankengang und der schreibende
  /// Modell-Name jeder KI-Nachricht werden mitgeschrieben - das
  /// wiederhergestellte Gespräch sieht aus wie vor dem Verlassen.
  String get alsJson => jsonEncode(<String, dynamic>{
    'id': id,
    'titel': titel,
    'geaendert': geaendertAm.millisecondsSinceEpoch,
    'rolle': rolle.name,
    'denkstufe': denkstufe,
    'nachrichten': [
      for (final n in nachrichten)
        <String, dynamic>{
          'text': n.text,
          'nutzer': n.istNutzer,
          if (n.gedanke != null) 'gedanke': n.gedanke,
          if (n.gedankeDauer != null) 'gedankeDauer': n.gedankeDauer,
          if (n.absender != null) 'modell': n.absender,
        },
    ],
  });

  /// Der Titel aus der ersten eigenen Nachricht (kurz für die Liste).
  static String _titelAus(List<SanctuaryChatNachricht> nachrichten) {
    var text = '';
    for (final n in nachrichten) {
      if (n.istNutzer && n.text.trim().isNotEmpty) {
        text = n.text.trim();
        break;
      }
    }
    if (text.isEmpty) return '';
    return text.length <= 40 ? text : '${text.substring(0, 40)}…';
  }

  /// Die Rolle aus ihrem Namen (unbekannt fällt auf die Vorgabe zurück).
  static SanctuaryGespraechsrolle _rolleAus(String? name) {
    for (final rolle in SanctuaryGespraechsrolle.values) {
      if (rolle.name == name) return rolle;
    }
    return sanctuaryStandardRolle;
  }
}

/// Der Ort, an dem die Gespräche liegen (im Test eine Nachbildung).
abstract class SanctuaryGespraecheSpeicher {
  /// Alle gespeicherten Gespräche (die jüngsten zuerst).
  Future<List<SanctuaryGespraech>> alle();

  /// Schreibt (oder aktualisiert) ein Gespräch.
  Future<void> schreiben(SanctuaryGespraech gespraech);

  /// Löscht ein Gespräch.
  Future<void> loeschen(String id);

  /// Löscht alle Gespräche.
  Future<void> alleLoeschen();
}

/// Der echte Speicher: AES-verschlüsselt in SecureHive (Schlüssel im
/// Keystore des Geräts) - wie der optionale Verlauf der Personen-Chats.
class SecureHiveGespraecheSpeicher implements SanctuaryGespraecheSpeicher {
  static const String _boxName = 'sanctuary_gespraeche';

  Future<Box<String>>? _box;

  Future<Box<String>> _oeffne() =>
      _box ??= SecureHive.instance.openBox<String>(_boxName);

  @override
  Future<List<SanctuaryGespraech>> alle() {
    return bestEffortOr('Sanctuary-Gespräche lesen', () async {
      final box = await _oeffne();
      final liste = <SanctuaryGespraech>[];
      for (final roh in box.values) {
        final gespraech = SanctuaryGespraech.ausJson(roh);
        if (gespraech != null && gespraech.id.isNotEmpty) {
          liste.add(gespraech);
        }
      }
      liste.sort((a, b) => b.geaendertAm.compareTo(a.geaendertAm));
      return liste;
    }, <SanctuaryGespraech>[]);
  }

  @override
  Future<void> schreiben(SanctuaryGespraech gespraech) {
    return bestEffort('Sanctuary-Gespräch schreiben', () async {
      final box = await _oeffne();
      await box.put(gespraech.id, gespraech.alsJson);
    });
  }

  @override
  Future<void> loeschen(String id) {
    return bestEffort('Sanctuary-Gespräch löschen', () async {
      final box = await _oeffne();
      await box.delete(id);
    });
  }

  @override
  Future<void> alleLoeschen() {
    return bestEffort('Sanctuary-Gespräche löschen', () async {
      final box = await _oeffne();
      await box.clear();
    });
  }
}

/// Die gespeicherten Gespräche und die Wahl des laufenden Gesprächs.
///
/// DER WEG: Die Liste lebt hier (für "Deine Gespräche"), die WAHL ob
/// "behalten" liegt ebenfalls hier - sie wird beim Verlassen des
/// Reflexions-Chats gebraucht ([gespraechBeenden]) und muss deshalb den
/// Bildschirm überleben.
class SanctuaryGespraecheNotifier
    extends StateNotifier<List<SanctuaryGespraech>> {
  SanctuaryGespraecheNotifier(this._speicher)
    : super(const <SanctuaryGespraech>[]) {
    unawaited(_lade());
  }

  final SanctuaryGespraecheSpeicher _speicher;

  /// Wird das laufende Gespräch auf dem Gerät behalten?
  bool _aufbewahren = false;

  /// Die offene Id (ein geöffnetes gespeichertes Gespräch, sonst neu).
  String? _offeneId;

  /// Zähler für die Kennungen (siehe [gespraechBeenden]).
  int _kennungen = 0;

  Future<void> _lade() async {
    final geladen = await _speicher.alle();
    if (!mounted) return;
    state = geladen;
  }

  /// Die Wahl am Anfang des Gesprächs ("auf dem Gerät behalten").
  ///
  /// NUTZERWUNSCH (20.12.2026): Die Vorgabe ist jetzt "NICHT
  /// SPEICHERN" (Datenschutz-Vorgabe vom 19.12.: nichts wird ohne
  /// ausdrückliche Zustimmung gespeichert) - der Nutzer schaltet über
  /// das Inkognito-Symbol im Chat aktiv auf "behalten".
  void aufbewahrenWaehlen(bool an) {
    _aufbewahren = an;
  }

  /// Wird das laufende Gespräch auf dem Gerät behalten?
  ///
  /// DER WEG (20.12.2026): Das Inkognito-Symbol im Chat zeigt diesen
  /// Stand an und schaltet ihn um - deshalb gehört die Frage in die
  /// Schnittstelle.
  bool get wirdAufbewahrt => _aufbewahren;

  /// Öffnet ein gespeichertes Gespräch (es wird weitergeführt).
  Future<SanctuaryGespraech?> oeffnen(String id) async {
    _offeneId = id;
    _aufbewahren = true;
    // Der Speicher kann noch am Laden sein - dann eben neu fragen.
    await _lade();
    for (final gespraech in state) {
      if (gespraech.id == id) return gespraech;
    }
    return null;
  }

  /// Beendet das laufende Gespräch: behalten (dann speichern) oder
  /// vergessen. Danach beginnt der nächste Besuch mit einer neuen Wahl.
  ///
  /// DER WEG: Das Gespräch wird nur geschrieben, wenn es überhaupt
  /// Nachrichten UND die Wahl "behalten" hat - sonst hat der Nutzer
  /// sich für "nach dem Verlassen gelöscht" entschieden, und genau das
  /// passiert: es wird nie auf die Festplatte geschrieben.
  ///
  /// [denkstufe] (NUTZERWUNSCH 20.12.2026): die Einstellung der
  /// Denkstufe bleibt pro Gespräch gespeichert.
  Future<void> gespraechBeenden({
    required List<SanctuaryChatNachricht> nachrichten,
    required SanctuaryGespraechsrolle rolle,
    bool denkstufe = false,
  }) async {
    if (!mounted) return;
    final behalten = _aufbewahren;
    final id = _offeneId;
    // Die Wahl endet mit dem Gespräch (die nächste Frage kommt neu).
    _aufbewahren = false;
    _offeneId = null;
    if (!behalten || nachrichten.isEmpty) return;
    final gespraech = SanctuaryGespraech(
      // DIE KENNUNG: Zeit + Zähler - zwei Gespräche in derselben
      // Millisekunde dürfen sich nicht dieselbe Kennung teilen (die
      // Taktung des Geräts ist gröber als die Angabe in Mikrosekunden).
      id: id ?? '${DateTime.now().microsecondsSinceEpoch}-${_kennungen++}',
      geaendertAm: DateTime.now(),
      rolle: rolle,
      nachrichten: nachrichten,
      denkstufe: denkstufe,
    );
    await _speicher.schreiben(gespraech);
    if (!mounted) return;
    state = [
      gespraech,
      for (final alt in state)
        if (alt.id != gespraech.id) alt,
    ];
  }

  /// Löscht ein Gespräch (in der Liste und im Speicher).
  Future<void> loeschen(String id) async {
    if (!mounted) return;
    await _speicher.loeschen(id);
    if (!mounted) return;
    state = [
      for (final g in state)
        if (g.id != id) g,
    ];
  }

  /// Löscht alle Gespräche.
  Future<void> alleLoeschen() async {
    if (!mounted) return;
    await _speicher.alleLoeschen();
    if (!mounted) return;
    state = const <SanctuaryGespraech>[];
  }
}

/// Der Speicher der Gespräche (im Test eine Nachbildung).
final sanctuaryGespraecheSpeicherProvider =
    Provider<SanctuaryGespraecheSpeicher>((ref) {
      return SecureHiveGespraecheSpeicher();
    });

/// Die gespeicherten Gespräche ("Deine Gespräche").
final sanctuaryGespraecheProvider =
    StateNotifierProvider<
      SanctuaryGespraecheNotifier,
      List<SanctuaryGespraech>
    >((ref) {
      return SanctuaryGespraecheNotifier(
        ref.watch(sanctuaryGespraecheSpeicherProvider),
      );
    });
