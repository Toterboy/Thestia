// Der Koordinator der Sprach-Wiedergabe (Audit 15.12.2026).
//
// NUTZERWUNSCH: "Wenn Sprachnachricht abgespielt kann man auf
// Sprachaufnahme drücken, wobei das Abspielen pausiert wird und es
// eine Antwort auf den bisher abgespielten Bereich der Audio gibt,
// womit erkannt werden kann um welchen Teil der Audio es sich handelt."
//
// DER WEG: Jede Sprachnachricht hat ihren eigenen Player - bisher ohne
// jeden Zusammenhang. Der Koordinator kennt den GERADE SPIELENDEN
// Eintrag und kann zwei Dinge, die allein niemand kann:
//   * die Wiedergabe ANHALTEN, wenn eine Aufnahme startet (dann gibt
//     es nur EIN Mikrofon und EIN Lautsprecher),
//   * sagen, WO angehalten wurde - der "bisher abgespielte Bereich"
//     wird zum Antwort-Ziel (0:00 bis zur Position).
//
// Das hier ist reine Koordination: kein Player gehört diesem Klasse,
// nichts wird gespeichert, nichts verlässt das Gerät.
import 'package:just_audio/just_audio.dart';

/// Ein registrierter Player einer Sprachnachricht.
class WiedergabeEintrag {
  const WiedergabeEintrag({
    required this.msgId,
    required this.player,
    required this.pausieren,
    required this.springen,
  });

  /// Die Nachricht, die dieser Player abspielt.
  final String msgId;

  /// Der Player selbst (für Position und Springen).
  final AudioPlayer player;

  /// Hält diese Wiedergabe an (der Besitzer des Players macht das -
  /// er hält auch den Zustand richtig).
  final Future<void> Function() pausieren;

  /// Springt an den Anfang des bespielten Bereichs und hält bei der
  /// übergebenen Sekunde an (0 = kein Anhalten; der Besitzer lädt die
  /// Quelle, wenn sie noch nicht geladen ist).
  final Future<void> Function(int bisSekunden) springen;
}

/// Die laufende Sprach-Wiedergabe der App (eine pro Chat-Bildschirm).
class AudioWiedergabe {
  AudioWiedergabe._();

  static final Map<String, WiedergabeEintrag> _eintraege =
      <String, WiedergabeEintrag>{};

  /// Was gerade spielt (die Nachricht-ID) - oder null.
  static String? _spielend;

  /// Registriert einen Player (beim Bauen der Blase).
  static void anmelden(WiedergabeEintrag eintrag) {
    _eintraege[eintrag.msgId] = eintrag;
  }

  /// Entfernt einen Player (beim Abbauen der Blase).
  static void abmelden(String msgId) {
    _eintraege.remove(msgId);
    if (_spielend == msgId) _spielend = null;
  }

  /// Diese Nachricht spielt gerade.
  static void spielt(String msgId) => _spielend = msgId;

  /// Diese Nachricht hat angehalten (Pause oder Ende).
  static void hieltAn(String msgId) {
    if (_spielend == msgId) _spielend = null;
  }

  /// Was gerade spielt (oder null).
  static String? get spielend => _spielend;

  /// Hält die laufende Wiedergabe an und sagt, WO sie stand.
  ///
  /// Der Rückgabewert ist das Antwort-Ziel: die Nachricht und der
  /// "bisher abgespielte Bereich" in Sekunden. Ohne laufende
  /// Wiedergabe kommt null - dann gibt es nichts zu beantworten.
  static Future<({String msgId, int bisSekunden})?>
  pausiereFuerAufnahme() async {
    final id = _spielend;
    if (id == null) return null;
    final eintrag = _eintraege[id];
    if (eintrag == null) {
      _spielend = null;
      return null;
    }
    final position = eintrag.player.position;
    await eintrag.pausieren();
    _spielend = null;
    return (msgId: id, bisSekunden: position.inSeconds);
  }

  /// Die Position einer Nachricht (für das Antwort-Ziel beim
  /// Antworten per Langdruck) - oder null, wenn die Nachricht nicht
  /// (mehr) geladen ist.
  static Duration? positionVon(String msgId) {
    final eintrag = _eintraege[msgId];
    return eintrag?.player.position;
  }

  /// Springt zu einer Position (der Tap auf ein Antwort-Zitat springt
  /// an den Anfang des bespielten Bereichs und hält bei [bisSekunden]
  /// an - genau der zitierte Bereich wird vorgespielt; 0 = bis zum
  /// Ende).
  static Future<bool> springeZu(String msgId, {int bisSekunden = 0}) async {
    final eintrag = _eintraege[msgId];
    if (eintrag == null) return false;
    await eintrag.springen(bisSekunden);
    return true;
  }

  /// Für Tests: alles vergessen.
  static void zuruecksetzen() {
    _eintraege.clear();
    _spielend = null;
  }
}
