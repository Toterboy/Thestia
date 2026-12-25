// Der Modell-Import: die gemeinsamen Wege für alle Bildschirme.
//
// WARUM GEMEINSAM (NUTZERWUNSCH 20.12.2026): Der Weg "Gefällt mir,
// herunterladen, importieren" lebt auf ZWEI Wegen - in "Deine Modelle"
// (solange dort nichts steht) und auf dem Vorschläge-Screen. Beide
// importieren genauso: Datei wählen, prüfen, kopieren, melden. Eine
// Kopie dieser Wege wäre irgendwann still auseinander gelaufen
// (die Fehler-Meldungen müssen überall gleich klingen), deshalb liegt
// alles hier und die Bildschirme zeigen nur noch.
//
// DER WEG: Die Dateiauswahl ist eine eigene Funktion, damit die Tests
// sie ersetzen können (die echte Auswahl braucht das Betriebssystem).
// Der Import selbst läuft über den Dienst (sanctuary_modell_service).
// Am Ende gibt es IMMER eine Meldung: den Erfolg, den bekannten Fehler
// mit seinem Grund und den unerwarteten Fehler mit dem Grund aus der
// Ausnahme (M4: der wahre Grund bleibt gemeldet).
import 'package:file_selector/file_selector.dart';

import 'package:flutter/material.dart'
    show
        BuildContext,
        ScaffoldMessenger,
        SnackBar,
        SnackBarAction,
        SnackBarBehavior,
        Text;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/utils/common/app_log.dart';

/// Die Dateiauswahl für den Import.
///
/// DER WEG: Der Weg ist eine eigene Funktion, damit der Test sie
/// ersetzen kann (die echte Auswahl braucht das Betriebssystem). Der
/// Import selbst bleibt derselbe.
typedef SanctuaryDateiWaehler = Future<String?> Function();

/// Die Standard-Auswahl: die Datei-Auswahl des Geräts.
///
/// DER WEG: Die Auswahl liefert den Pfad der GGUF-Datei. Auf Android legt
/// sie die gewählte Datei in den Cache der App - von dort liest der
/// Import sie (und kopiert sie dann in das eigene Verzeichnis).
Future<String?> standardDateiWaehler() async {
  final datei = await openFile(
    acceptedTypeGroups: const <XTypeGroup>[
      XTypeGroup(label: 'GGUF', extensions: <String>['gguf']),
    ],
  );
  return datei?.path;
}

/// Die Meldung zu einem Import: ein Text-Schlüssel mit seinen Angaben.
///
/// DER WEG: Der Text wird erst im Bildschirm gebaut (der hat den
/// Kontext für die Sprache) - dieser Weg bleibt der Logik der Meldung
/// treu: nie ein roher Code, immer ein Grund.
class SanctuaryImportMeldung {
  const SanctuaryImportMeldung(this.key, [this.params = const {}]);

  /// Der Text-Schlüssel (in den Textdateien).
  final String key;

  /// Die Angaben für {platzhalter} im Text.
  final Map<String, String> params;

  /// Der Meldungstext in der Sprache des Bildschirms.
  String text(BuildContext context) =>
      params.isEmpty ? L10n.t(context, key) : L10n.tf(context, key, params);
}

/// Der Text-Schlüssel zu einem Importfehler.
///
/// DER WEG: Die Fehler des Dienstes haben einen Code - hier wird er
/// fest auf einen Text-Schlüssel abgebildet. So steht in der Oberfläche
/// nie ein roher Code.
String sanctuaryImportFehlerKey(SanctuaryImportFehler? fehler) {
  switch (fehler?.code) {
    case 'kein_gguf':
      return 'sanctuary.importFehler.kein_gguf';
    case 'zu_klein':
      return 'sanctuary.importFehler.zu_klein';
    case 'zu_gross':
      return 'sanctuary.importFehler.zu_gross';
    case 'kopieren_fehlt':
      return 'sanctuary.importFehler.kopieren_fehlt';
    default:
      return 'sanctuary.importFehler.datei_fehlt';
  }
}

/// Der kurze Grund eines unerwarteten Fehlers (für die Meldung).
///
/// NUTZERBEFUND (18.12.2026): "Es kommt auch keine Bestätigung oder
/// so." Der Grund darf angesagt werden - er wird deshalb als kurzer
/// Text aufbereitet (nie ein roher Code ohne Erklärung).
String sanctuaryImportFehlerGrund(Object fehler) {
  if (fehler is PlatformException) {
    return fehler.message ?? fehler.code;
  }
  // SICHERHEITSLINIE (25.12.2026): kein roher Exception-Text auf dem
  // Bildschirm (der kann Pfade und Technik enthalten) - genannt wird
  // die Art des Fehlers. Der Roh-Text steht im internen Protokoll
  // (appLog im Aufrufer).
  return 'unerwarteter Fehler (${fehler.runtimeType})';
}

/// Zeigt die Meldung zu einem Import (schwebend, mit "Verstanden").
///
/// DER WEG (NUTZERBEFUND 18.12.2026, "Es kommt auch keine Bestätigung
/// oder so."): Die Meldung ist schwebend sichtbar und trägt einen
/// eigenen Knopf ("Verstanden") - wer sie gelesen hat, schließt sie
/// selbst. BLEIBEN darf sie nicht: eine Meldung mit Knopf würde sonst
/// ewig stehen (Flutter hält sie dann fest) und die nächste Meldung
/// käme nie an. Sie blendet deshalb wie üblich von selbst aus, nur mit
/// dem Knopf als Abkürzung. Die importierten Modelle stehen zusätzlich
/// sofort in der Liste "Deine Modelle".
void sanctuaryMeldungZeigen(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(text),
      behavior: SnackBarBehavior.floating,
      // EIGENS AUS: eine Meldung mit Knopf hält Flutter sonst fest
      // (persist = action != null) - die nächste Meldung käme dann nie
      // an (live in den Tests gesehen).
      persist: false,
      action: SnackBarAction(
        label: L10n.t(context, 'sanctuary.meldungSchliessen'),
        onPressed: () {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
        },
      ),
    ),
  );
}

/// Importiert eine selbst gewählte Datei und liefert die Meldung dazu.
///
/// DER WEG: Die Funktion gibt den Text-Schlüssel zurück (null, wenn der
/// Nutzer die Auswahl abgebrochen hat) - der Bildschirm zeigt die
/// Meldung in seiner Sprache. Jede Auswahl endet sichtbar: der Erfolg,
/// der bekannte Fehler mit seinem Grund und der unerwartete Fehler mit
/// dem Grund aus der Ausnahme (M4: der wahre Grund bleibt gemeldet).
Future<SanctuaryImportMeldung?> sanctuaryImportiereModell(
  WidgetRef ref, {
  SanctuaryDateiWaehler? dateiWaehler,
}) async {
  try {
    final waehler = dateiWaehler ?? standardDateiWaehler;
    final pfad = await waehler();
    if (pfad == null || pfad.isEmpty) return null;
    final ergebnis = await ref
        .read(sanctuaryModelleProvider.notifier)
        .importieren(pfad);
    if (ergebnis.ok) {
      return const SanctuaryImportMeldung('sanctuary.importOk');
    }
    return SanctuaryImportMeldung(sanctuaryImportFehlerKey(ergebnis.fehler));
  } catch (fehler) {
    // GEMELDET bleibt der wahre Grund (M4: kein stilles Verschlucken)
    // - angezeigt wird er als kurzer, ruhiger Text.
    appLog('[SanctuaryImport] Modell-Import: $fehler');
    return SanctuaryImportMeldung('sanctuary.importFehler.unerwartet', {
      'grund': sanctuaryImportFehlerGrund(fehler),
    });
  }
}
