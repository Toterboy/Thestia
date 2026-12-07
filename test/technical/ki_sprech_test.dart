// Schutz vor KI-Sprech in den Nutzertexten (07.12.2026).
//
// ANLASS (Betreiberbefund): "Thestia schweigt bis morgen" klingt
// gestelzt nach KI, "Thestia bis morgen stummschalten" klingt normal.
// Und in einem Popup nach dem Treffen stand "Genießt die Zeit
// zusammen" - richtig zeitlich wäre "Wir hoffen, ihr hattet eine
// schöne Zeit". Solche Muster sollen nicht wieder einsickern.
//
// WAS HIER GEPRÜFT WIRD:
//   * in KEINEM Nutzertext kommt eine der bekannten KI-Floskeln vor,
//   * geprüft werden die Texte (lib/l10n/strings) UND der System-
//     Prompt des Sanctuary (die KI selbst darf auch nicht klingen
//     wie eine Werbebroschüre).
//
// WIE ERGÄNZEN: Wer eine neue Floskel entdeckt, hängt sie in
// [verbote] an - mit dem Grund, damit niemand sie "bereinigt".
// Der Test soll bewusst engstirnig sein: er schützt vor MUSTERN,
// nicht vor Inhalten.
//
// NICHT HIER: die langen Rechtstexte (lib/generated) - dort sind
// Floskeln des Amtsdeutsch erlaubt und teils vorgeschrieben.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Die verbotenen Muster (kleingeschrieben) mit ihrer Begründung.
  const Map<String, String> verbote = <String, String>{
    // Personifizierungen der App, die nach KI-Kurzgeschichte klingen.
    'thestia schweigt': 'Die App "schweigt" nicht - sie wird stumm geschaltet.',
    'thestia flüstert': 'Die App flüstert nicht.',
    'thestia träumt': 'Die App träumt nicht.',
    'genießt die zeit zusammen':
        'Der Satz kam nach dem Treffen - und klingt wie ein Grußwort.',
    // Werbefloskeln, die Sprachmodellen gern rausrutschen.
    'tauche ein': 'Werbefloskel.',
    'begib dich auf': 'Werbefloskel.',
    'entfessele': 'Werbefloskel.',
    'entdecke die kraft': 'Werbefloskel.',
    'lass dich verzaubern': 'Werbefloskel.',
    'währenddessen': 'Erzählton, kein Ton einer App.',
    'möge dein weg': 'Grußformel, kein Text einer App.',
    'im einklang mit dir': 'Werbefloskel.',
    'auf eine reise': 'Werbefloskel.',
    'dive into': 'Werbefloskel.',
    'embark on': 'Werbefloskel.',
    'unleash': 'Werbefloskel.',
    'seamless': 'Werbefloskel.',
    'game-changer': 'Werbefloskel.',
    'elevate your': 'Werbefloskel.',
    'unlock the power': 'Werbefloskel.',
    'unlock your potential': 'Werbefloskel.',
    'look no further': 'Werbefloskel.',
    'vibrant community': 'Werbefloskel.',
    'tapestry': 'Werbefloskel.',
    'realm of': 'Werbefloskel.',
  };

  group('Kein KI-Sprech', () {
    test('keine der üblichen Floskeln in den Nutzertexten', () {
      final quellen = <String>[
        'lib/l10n/strings',
        'lib/services/sanctuary/sanctuary_prompt.dart',
      ];
      final treffer = <String>[];
      for (final quelle in quellen) {
        final ziel = File(quelle);
        final dateien = ziel.existsSync()
            ? <FileSystemEntity>[ziel]
            : Directory(quelle).listSync();
        for (final datei in dateien) {
          if (datei is! File || !datei.path.endsWith('.dart')) continue;
          final text = datei.readAsStringSync().toLowerCase();
          for (final muster in verbote.keys) {
            if (text.contains(muster)) {
              treffer.add('${datei.path}: "$muster" (${verbote[muster]})');
            }
          }
        }
      }

      expect(
        treffer,
        isEmpty,
        reason:
            'Diese Muster klingen nach KI statt nach einer App:\n'
            '${treffer.join('\n')}\n\n'
            'Texte umschreiben - oder wenn ein Muster doch in Ordnung '
            'ist, in test/technical/ki_sprech_test.dart begründet '
            'streichen.',
      );
    });

    test('die Liste der Floskeln ist begründet', () {
      for (final eintrag in verbote.entries) {
        expect(
          eintrag.value.trim().isNotEmpty,
          isTrue,
          reason:
              'Jede verbotene Floskel braucht einen Grund - sonst '
              'räuht jemand die Liste ab, weil er sie nicht versteht.',
        );
      }
      expect(verbote.length, greaterThan(10));
    });
  });
}
