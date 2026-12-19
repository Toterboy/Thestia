// Das Sync-Gate für die angezeigte llama.cpp-Version.
//
// WARUM (NUTZERWUNSCH 19.12.2026): Die App zeigt die eingebaute
// llama.cpp-Version an (Sanctuary-Fußzeile und Admin-Update-Check).
// Die WIRKLICHE Version steht im nativen Bau in
// third_party/llama_flutter_android/android/CMakeLists.txt als
// LLAMA_CPP_TAG. Zwei Stellen, ein Wert - und genau das kann
// auseinanderlaufen.
//
// DESHALB DIESER TEST: Er liest die CMakeLists und vergleicht
// LLAMA_CPP_TAG mit der Konstanten [llamaCppTag]. Wird die Engine
// gehoben, ohne die Anzeige mitzuziehen, ist dieser Test rot - die
// Anzeige darf nie still eine falsche Version zeigen. Zusätzlich wird
// geprüft, dass BEIDE Seiten überhaupt die Form "bXXXXX" haben: ein
// Tippfehler in der CMakeLists wird sonst still zur "Version".
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/utils/common/llama_version.dart';

/// Die CMakeLists des nativen Forks - die Quelle der Wahrheit.
const String cmakePfad =
    'third_party/llama_flutter_android/android/CMakeLists.txt';

/// Sucht den gesetzten LLAMA_CPP_TAG in der CMakeLists.
///
/// Kommentarzeilen zählen nicht: dort steht das Tag als Beispiel,
/// gesetzt wird es an genau einer Stelle.
String? llamaCppTagAusCmake(String inhalt) {
  for (final zeile in inhalt.split('\n')) {
    final ohneKommentar = zeile.split('#').first;
    final treffer = RegExp(r'set\(\s*LLAMA_CPP_TAG\s+(\S+)\s*\)')
        .firstMatch(ohneKommentar);
    if (treffer != null) return treffer.group(1);
  }
  return null;
}

void main() {
  group('Die eingebaute llama.cpp-Version', () {
    test('llamaCppTag hat die Form bXXXXX', () {
      expect(
        istLlamaCppTag(llamaCppTag),
        isTrue,
        reason:
            'llamaCppTag in lib/utils/common/llama_version.dart muss wie '
            '"b13501" aussehen (b + Ziffern) - sonst ist er mit dem '
            'Release-Tag der CMakeLists nicht vergleichbar.',
      );
    });

    test('steht genauso in der CMakeLists (Sync-Gate)', () {
      final datei = File(cmakePfad);
      expect(
        datei.existsSync(),
        isTrue,
        reason:
            'Die CMakeLists des Forks ($cmakePfad) muss da sein - '
            'sie ist die Quelle der eingebauten Version.',
      );
      final cmakeTag = llamaCppTagAusCmake(datei.readAsStringSync());
      expect(
        cmakeTag,
        isNotNull,
        reason:
            'In der CMakeLists muss LLAMA_CPP_TAG gesetzt sein '
            '(set(LLAMA_CPP_TAG bXXXXX)).',
      );
      expect(
        istLlamaCppTag(cmakeTag!),
        isTrue,
        reason:
            'Auch das Tag in der CMakeLists muss die Form bXXXXX '
            'haben - sonst stimmt die Anzeige nur zufällig.',
      );
      expect(
        llamaCppTag,
        cmakeTag,
        reason:
            'Wenn die Engine gehoben wird (LLAMA_CPP_TAG in der '
            'CMakeLists), muss die Anzeige mit: llamaCppTag in '
            'lib/utils/common/llama_version.dart auf denselben Wert '
            'setzen.',
      );
    });

    test('die Zahl im Tag wird herausgeholt', () {
      expect(llamaCppTagZahl('b13501'), 13501);
      expect(llamaCppTagZahl(' b13502 '), 13502);
      expect(llamaCppTagZahl('13501'), isNull);
      expect(llamaCppTagZahl('b'), isNull);
      expect(llamaCppTagZahl('main'), isNull);
    });

    test('der Tag wird aus der GitHub-Antwort gelesen', () {
      expect(
        llamaCppTagAusAntwort('{"tag_name": "b13520"}'),
        'b13520',
        reason: 'releases/latest liefert ein Objekt mit "tag_name".',
      );
      expect(
        llamaCppTagAusAntwort('[{"name": "b13520"}]'),
        'b13520',
        reason: 'tags?per_page=1 liefert eine Liste mit "name".',
      );
      expect(llamaCppTagAusAntwort('<html>Fehlerseite</html>'), isNull);
      expect(llamaCppTagAusAntwort('{"tag_name": 5}'), isNull);
      expect(llamaCppTagAusAntwort('[]'), isNull);
    });
  });
}
