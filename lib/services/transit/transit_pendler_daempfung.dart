/// Pendler-Dämpfung für Transit Spark (Punkt 2 der Härtung
/// "Transit-Schutz").
///
/// DER BEFUND: Wer jeden Tag denselben Zug nimmt, sieht jeden Tag
/// dieselben Menschen. Ohne Bremse entsteht daraus ein tägliches
/// Automatik-Feuerwerk: dieselbe Person wird erneut gefunden
/// (Kandidatenliste), erneut gepaart (Signal-Pipeline) und erneut
/// "entfacht" (Re-Funke nach Kühlung). Genau das soll nicht passieren.
///
/// DIE REGEL: Nach einer Begegnung, einem Funken oder einer Kühlung mit
/// Person X wird X für den REST DES TAGES nicht mehr automatisch
/// gefunden oder gematcht. Ab Mitternacht ist alles neu - der Merker
/// verfällt von selbst, ohne Timer und ohne Aufräum-Lauf.
///
/// BEWUSST CLIENTSEITIG: Der Server verhindert bereits doppelte
/// Match-Zeilen (ON CONFLICT DO NOTHING) und prüft die Block-Liste;
/// was er nicht kennt, ist der TAGES-Kontext dieses Geräts. Die
/// automatischen Oberflächen (Kandidatenliste, Signal-Auswertung,
/// Zuwinken) liegen ohnehin im Client - dort greift der Merker ohne
/// Server-Migration und ist direkt testbar. Bewusstes erneutes Liken
/// bleibt möglich: gedämpft wird nur das AUTOMATISCHE Wiederfinden.
///
/// Der Merker enthält, mit wem man sich heute schon begegnet ist - ein
/// Ortungsdatum (DSGVO Art. 9). Deshalb liegt er wie der
/// Begegnungs-Cache im verschlüsselten Keystore
/// ([SecurePreferencesStorage]), nicht im Klartext-Speicher.
///
/// WICHTIG: Die Bestandsschichten bleiben unangetastet - die
/// Kühlung/der Re-Funke (cooled match) und der Soft-Ping-Dedup
/// (1x pro Token, 48 h) gelten weiter. Der Merker erweitert sie um die
/// Tages-Grenze, er ersetzt sie nicht.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/utils/common/best_effort.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Die Tages-Merker-Liste: welche Personen heute nicht mehr
/// automatisch gefunden/gematcht werden.
class TransitPendlerDaempfung {
  TransitPendlerDaempfung({LocalStorage? storage, DateTime Function()? uhr})
    : _storage = storage ?? SecurePreferencesStorage(),
      _uhr = uhr ?? DateTime.now;

  /// Der gemeinsame Stand im Betrieb (die Tests setzen eine Attrappe
  /// mit Fake-Speicher und Fake-Uhr ein).
  static TransitPendlerDaempfung instance = TransitPendlerDaempfung();

  final LocalStorage _storage;
  final DateTime Function() _uhr;

  static const String _key = 'transit_pendler_daempfung';

  /// Person-ID -> lokales Datum ('YYYY-MM-DD'), an dem sie gemerkt
  /// wurde. Einträge anderer Tage verfallen beim Zugriff.
  final Map<String, String> _merker = <String, String>{};

  /// Das lokale Kalenderdatum als Schlüssel (Mitternacht-Grenze).
  String get _heute => _datumsschluessel(_uhr());

  static String _datumsschluessel(DateTime t) =>
      '${t.year.toString().padLeft(4, '0')}-'
      '${t.month.toString().padLeft(2, '0')}-'
      '${t.day.toString().padLeft(2, '0')}';

  /// Wirft alles, was nicht mehr heute ist.
  ///
  /// DER WEG: kein Timer, kein Aufräum-Job - die Grenze wird bei jedem
  /// Zugriff hart gegen das heutige Datum geprüft. Damit ist der
  /// "Neustart am nächsten Tag" auch dann sauber, wenn die App über
  /// Mitternacht offen bleibt oder wochenlang nicht lief.
  void _verfalteNichtHeute() {
    _merker.removeWhere((_, tag) => tag != _heute);
  }

  /// Lädt den Merker aus dem Keystore (best-effort, kaputte Einträge
  /// einzelner Personen werden übersprungen).
  Future<void> laden() async {
    try {
      final roh = await _storage.getString(_key);
      if (roh == null || roh.isEmpty) return;
      final daten = jsonDecode(roh);
      if (daten is! Map<String, dynamic>) return;
      for (final eintrag in daten.entries) {
        if (eintrag.value is! String) continue;
        _merker[eintrag.key] = eintrag.value as String;
      }
      _verfalteNichtHeute();
    } catch (e) {
      appLog('[PendlerDaempfung] Laden fehlgeschlagen: $e');
    }
  }

  /// Merkt Person [personId] für den heutigen Tag.
  ///
  /// Wird bei Begegnung, Funke und Kühlung aufgerufen - und hält die
  /// Person dann bis Mitternacht aus den automatischen Flüssen draußen.
  void merkeHeute(String personId) {
    if (personId.isEmpty) return;
    _verfalteNichtHeute();
    if (_merker[personId] == _heute) return;
    _merker[personId] = _heute;
    unawaited(_speichern());
  }

  /// Ist die Person heute gedämpft (nicht automatisch wiederfindbar)?
  bool istGedaempft(String personId) {
    _verfalteNichtHeute();
    return _merker.containsKey(personId);
  }

  /// Alle heute gedämpften Personen (z. B. zum Filtern von Listen).
  Set<String> gedaempfteIds() {
    _verfalteNichtHeute();
    return _merker.keys.toSet();
  }

  Future<void> _speichern() async {
    await bestEffort('PendlerDaempfung.speichern', () async {
      await _storage.saveString(_key, jsonEncode(_merker));
    });
  }

  /// Alles verwerfen (Tests, Abmelden).
  @visibleForTesting
  Future<void> zuruecksetzen() async {
    _merker.clear();
    await bestEffort('PendlerDaempfung.zuruecksetzen', () async {
      await _storage.remove(_key);
    });
  }
}
