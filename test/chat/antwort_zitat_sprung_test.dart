// Der Sprung zum Antwort-Zitat (BEFUND 20.12.2026).
//
// DER FEHLER: Der Tap auf ein Antwort-Zitat ("Antwort bis 0:42")
// reichte zwar das "bis"-Sekunde durch alle Schichten - und warf es
// dann an der letzten Stelle weg (`springeZu(..., bisSekunden: 0)`).
// Der Parameter war toter Code, die Zusage "es geht an die zitierte
// Stelle" wurde nicht gehalten.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Koordinator gibt die Ziel-Sekunde an den Player weiter,
//   * bei unbekannten Nachrichten wird nichts berührt (false),
//   * nach einem Sprung spielt nicht dauerhaft etwas anderes weiter
//     (die Registrierung bleibt bestehen).
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'package:thestia/widgets/chat/audio_wiedergabe.dart';

import '../support/plugin_mocks.dart';

void main() {
  late AudioPlayer player;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  setUp(() {
    // Der Player redet mit der Plattform - die ist hier nachgebaut.
    mockAudioPlayer();
    player = AudioPlayer();
    AudioWiedergabe.zuruecksetzen();
  });

  tearDown(() {
    AudioWiedergabe.zuruecksetzen();
    player.dispose();
  });

  /// Ein Player-Eintrag, der sich das Springen merkt.
  WiedergabeEintrag eintrag({
    required String msgId,
    void Function(int bisSekunden)? onSpringen,
  }) => WiedergabeEintrag(
    msgId: msgId,
    player: player,
    pausieren: () async {},
    springen: (bisSekunden) async => onSpringen?.call(bisSekunden),
  );

  group('Der Sprung zum Zitat', () {
    test('die Ziel-Sekunde geht an den Player', () async {
      int? gesprungen;
      AudioWiedergabe.anmelden(
        eintrag(msgId: 'voice_1', onSpringen: (bis) => gesprungen = bis),
      );

      final ok = await AudioWiedergabe.springeZu('voice_1', bisSekunden: 42);
      expect(ok, isTrue);
      expect(
        gesprungen,
        42,
        reason:
            'BEFUND 20.12.2026: das "bis"-Sekunde des Zitats wurde an der '
            'letzten Stelle verworfen - es muss bis zum Player kommen.',
      );
    });

    test('ohne Angabe wird bis zum Ende gespielt', () async {
      int? gesprungen;
      AudioWiedergabe.anmelden(
        eintrag(msgId: 'voice_2', onSpringen: (bis) => gesprungen = bis),
      );

      await AudioWiedergabe.springeZu('voice_2');
      expect(gesprungen, 0, reason: '0 heißt: kein Anhalten am Zitat-Ende.');
    });

    test('eine unbekannte Nachricht wird nicht beruehrt', () async {
      expect(
        await AudioWiedergabe.springeZu('gibt_es_nicht', bisSekunden: 10),
        isFalse,
      );
    });

    test('die Registrierung bleibt nach einem Sprung bestehen', () async {
      int aufrufe = 0;
      AudioWiedergabe.anmelden(
        eintrag(msgId: 'voice_3', onSpringen: (_) => aufrufe++),
      );

      await AudioWiedergabe.springeZu('voice_3', bisSekunden: 5);
      await AudioWiedergabe.springeZu('voice_3', bisSekunden: 8);
      expect(aufrufe, 2, reason: 'Auch ein zweiter Tap muss greifen.');
    });
  });
}
