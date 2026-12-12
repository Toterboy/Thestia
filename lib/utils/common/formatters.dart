// Hilfsfunktionen zur Formatierung von Werten in der UI.

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/utils/location/age_calculator.dart';
import 'package:thestia/utils/location/distance_bucket.dart';

class Formatters {
  Formatters._();

  /// Formatiert eine Distanz in km.
  ///
  /// AUDIT 4 (L-3): NIEMALS exakte Kilometer ("< 1 km", "3 km"). Die
  /// alte Umsetzung war eine Anzeige-Falle - jede zukünftige Stelle
  /// hätte Rohwerte gezeigt, obwohl die Datenschutzerklärung nur
  /// 10-km-Stufen verspricht. Jetzt IMMER über [DistanceBucket],
  /// wie auf allen echten Anzeigen (Null unter 5 km: kein Wert).
  static String distance(double km) {
    return DistanceBucket.labelForKm(km, L10n.tWithoutContext) ?? '';
  }

  /// Formatiert einen Zeitstempel als Uhrzeit (HH:MM).
  static String time(DateTime time) {
    final h = time.hour.toString().padLeft(2, '0');
    final m = time.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  /// Relative Zeitangabe (z. B. "vor 5 Min.", "gestern").
  static String relative(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return 'gerade eben';
    if (diff.inMinutes < 60) return 'vor ${diff.inMinutes} Min.';
    if (diff.inHours < 24) return 'vor ${diff.inHours} Std.';
    if (diff.inDays == 1) return 'gestern';
    return 'vor ${diff.inDays} Tagen';
  }

  /// Formatiert eine Dauer als mm:ss - ab einer Stunde mit Stunden.
  ///
  /// DER WEG (Betreiber, 27.11.2026): "Im Anruf Screen soll aber gezeigt
  /// werden, wie lange man schon telefoniert." Die Anzeige braucht
  /// Tabellenziffern (sonst springt die Anzeige jede Sekunde) - die
  /// setzt der Bildschirm, hier kommt nur der Text heraus.
  static String dauer(Duration d) {
    final stunden = d.inHours;
    final minuten = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final sekunden = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (stunden > 0) return '$stunden:$minuten:$sekunden';
    return '$minuten:$sekunden';
  }

  /// Berechnet das Alter aus einem Geburtsdatum.
  ///
  /// Delegiert an die zentrale [calculateAge]-Funktion in age_calculator.dart.
  static int? ageFromBirthDate(DateTime? birthDate) => calculateAge(birthDate);

  /// Alter aus einem Geburtsjahr berechnen (veraltet - nutze ageFromBirthDate).
  @Deprecated('Nutze ageFromBirthDate mit DateTime statt Jahr')
  static int ageFromYear(int birthYear) => DateTime.now().year - birthYear;
}
