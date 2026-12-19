// Die eingebaute llama.cpp-Version: die EINE Quelle für die Anzeige.
//
// WARUM ES DIESE KONSTANTE GIBT (NUTZERWUNSCH 19.12.2026): "Baue bei
// der Sanctuary unauffällig die aktuelle Versionsnummer ein, also
// einfach nur die in dieser App version verwendete llama.cpp version."
// Die verwendete Version steht im nativen Bau in
// third_party/llama_flutter_android/android/CMakeLists.txt als
// LLAMA_CPP_TAG (der Git-Tag, mit dem llama.cpp in den Fork gebaut
// wird). Die Dart-Seite kann die CMakeLists zur Laufzeit nicht lesen
// (die Datei kommt nicht ins Bundle), deshalb steht derselbe Wert hier
// als Konstante.
//
// DAS SYNC-GATE: Der Test
// test/technical/llama_version_sync_test.dart liest die CMakeLists und
// vergleicht LLAMA_CPP_TAG mit [llamaCppTag]. Wird die Engine gehoben,
// ohne die Anzeige mitzuziehen, schlägt der Test rot an - die Anzeige
// darf nie still eine falsche Version zeigen.

import 'dart:convert';

/// Der Release-Tag der eingebauten llama.cpp.
///
/// Muss zum LLAMA_CPP_TAG in
/// third_party/llama_flutter_android/android/CMakeLists.txt passen -
/// der Sync-Test achtet darauf.
const String llamaCppTag = 'b13501';

/// Ob [wert] die Form eines llama.cpp-Release-Tags hat ("b" + Ziffern).
bool istLlamaCppTag(String wert) => llamaCppTagZahl(wert) != null;

/// Die Zahl im llama.cpp-Tag ("b13501" -> 13501).
///
/// Nur die Zahl ist vergleichbar: die Tags sind fortlaufend vergeben,
/// "b13501" ist also kleiner als "b13502". Alles ohne die Form
/// "b + Ziffern" ergibt null.
int? llamaCppTagZahl(String tag) {
  final treffer = RegExp(r'^b(\d+)$').firstMatch(tag.trim());
  return treffer == null ? null : int.tryParse(treffer.group(1)!);
}

/// Der Tag aus der Antwort der GitHub-API.
///
/// Beide Formen werden verstanden: das einzelne Release-Objekt
/// (`releases/latest`, Feld "tag_name") und die Tag-Liste
/// (`tags?per_page=1`, erstes Element, Feld "name"). Alles andere
/// (Fehlerseite, kaputtes JSON) ergibt null - der Aufrufer kann dann
/// "keine brauchbare Antwort" melden, statt eine Zahl zu erfinden.
String? llamaCppTagAusAntwort(String koerper) {
  try {
    final daten = jsonDecode(koerper);
    if (daten is Map<String, dynamic>) {
      final tag = daten['tag_name'];
      return tag is String ? tag : null;
    }
    if (daten is List && daten.isNotEmpty) {
      final erste = daten.first;
      if (erste is Map<String, dynamic>) {
        final tag = erste['name'];
        return tag is String ? tag : null;
      }
    }
    return null;
  } catch (_) {
    // Kein JSON - dann ist die Antwort nicht lesbar, und null sagt
    // genau das.
    return null;
  }
}
