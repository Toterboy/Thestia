// Fuzzing der Ziele, die der erste Fuzzer noch nicht kannte.
//
// ANLASS (01.12.2026, Betreiber: "Fuzzer bitte auch einmal starten und
// checken, ob er was entdeckt"): Der Fuzzer vom 22.11.2026 deckte die
// Modelle des Servers und die Peer-Hülle ab. Diese Datei nimmt die
// Ziele dazu, die zwischenzeitlich dazukamen - und sie ist so gebaut,
// dass ein TIEFER Lauf möglich ist, ohne dass die Testsuite dadurch
// langsam wird.
//
// DIE ZIELE (alle bekommen Daten von fremder Hand):
//   * die Nachrichten-Hülle des Drahts (`parseEnvelope`) - sie kommt
//     von der GEGENSEITE über P2P oder Relay,
//   * der QR-Kontakt (`ContactShareProfile.fromJsonString`) - er kommt
//     von einem fremden Gerät beim Scannen,
//   * das Captcha-Token (`isTurnstileToken`) - es kommt von der
//     eingebetteten Captcha-Seite,
//   * die JSON-Leser der Server-Antworten (json_leser.dart),
//   * der Einstellungs-Cache (`AppSettings.fromJson`) - er kann
//     beschaedigt sein (abgebrochener Schreibvorgang, Handy-Aus),
//   * die Melde-Modelle (Report, Foto-Moderation) - sie kommen vom
//     Server,
//   * die Prueffunktionen (Peer-ID, E-Mail, Pin-Host, Token).
//
// DER MARATHON: Die Zahl der Läufe kommt aus der Umgebung, damit ein
// tiefer Suchlauf EINMAL möglich ist, ohne die Testsuite dauerhaft zu
// belasten:
//
//     $env:FUZZ_RUNS = '5000'
//     flutter test test/fuzzing/
//
// Ohne FUZZ_RUNS gilt der Normalwert aus dem Harness (300).
//
// DER ORACLE: Kein Parser darf werfen. Was er zurückgibt, ist
// zweitrangig - entscheidend ist, dass die App weiterläuft. Wo das
// Ergebnis eine Aussage macht (Hülle, Token), wird zusätzlich die
// Aussage geprüft.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/models/chat/random_chat_session.dart';
import 'package:thestia/models/profile/contact_share_profile.dart';
import 'package:thestia/models/settings/app_settings.dart';
import 'package:thestia/providers/settings/user_preferences_provider.dart';
import 'package:thestia/services/chat/message_envelope.dart';
import 'package:thestia/services/profile/report_service.dart';
import 'package:thestia/services/transit/transit_encounter_service.dart';
import 'package:thestia/services/verification/verification_service.dart';
import 'package:thestia/utils/chat/captcha_token.dart';
import 'package:thestia/utils/chat/peer_id.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/utils/common/json_leser.dart';
import 'package:thestia/utils/security/cert_pinning.dart';
import 'package:thestia/utils/security/validators.dart';

import 'fuzz_harness.dart';

/// Die Seeds der Läufe.
const _seeds = <int>[1, 7, 42, 1337, 20261122, 99991];

/// Wie viele Läufe je Fall? (Umgebung FUZZ_RUNS für tiefe Suchlaeufe.)
int _laeufe() {
  final ausUmgebung = int.tryParse(Platform.environment['FUZZ_RUNS'] ?? '');
  return ausUmgebung ?? Fuzz.durchlaeufe;
}

/// Die Eingaben, die ein Feld im String-Fall annehmen kann.
///
/// DAS SIND DIE FEHLERKLASSEN FÜR TEXT: leere Zeichenketten,
/// Steuerzeichen (als Escape geschrieben, damit die Quelle selbst
/// lesbar bleibt), die Trennzeichen der Hülle, kaputte JSON-Texte.
List<String> _boeseStrings() => <String>[
  '',
  ' ',
  '\u0000\u0001\u001f\u007f',
  '__T2__|',
  '__T2__|id|t',
  '__T2__|||||',
  '__T2__|${'a|' * 500}x',
  '|' * 4096,
  '0.',
  '1.abc',
  '{}',
  '[]',
  '{"entries": 5}',
  '{"entries": [{"phone": 1}]}',
  'null',
  'NaN',
  '\u00fc\u00f1\u00ef' * 200,
  'x' * 5000,
];

void main() {
  final laeufe = _laeufe();

  /// Der Test: [ziel] darf bei keiner Mutation werfen.
  ///
  /// [name] steht im Fehlerbericht, [korpus] ist der normale Fall.
  Future<void> ueberlebt(
    String name,
    Object? korpus,
    void Function(Object? eingabe) ziel,
  ) async {
    for (final seed in _seeds) {
      final f = Fuzz(seed);
      for (var i = 0; i < laeufe; i++) {
        final eingabe = i.isEven
            ? f.mutiere(korpus)
            : f.choice(_boeseStrings());
        try {
          ziel(eingabe);
        } catch (e) {
          fail(
            '$name wirft bei Eingabe #$i (Seed $seed): $e\n'
            'Eingabe: ${eingabe is Map || eingabe is List ? jsonEncode(eingabe) : eingabe}',
          );
        }
      }
    }
  }

  group('Die Hülle auf dem Draht', () {
    test('parseEnvelope ueberlebt jede Eingabe', () async {
      final korpus = buildEnvelope(
        id: 'msg-1',
        kind: WireKind.text,
        text: 'hi',
      );
      await ueberlebt('parseEnvelope', korpus, (eingabe) {
        final nachricht = parseEnvelope('$eingabe');
        // AUSSAGE: Der Text ist nie null, die Art ist immer eine
        // bekannte - sonst würde die Anzeige abstürzen.
        expect(nachricht.text, isNotNull);
        expect(WireKind.values.contains(nachricht.kind), isTrue);
      });
    });

    test('eine Hülle mit Trennern im Text bleibt ganz', () {
      final huelle = buildEnvelope(
        id: 'msg-2',
        kind: WireKind.icebreaker,
        text: 'a|b|c',
      );
      final nachricht = parseEnvelope(huelle);
      expect(nachricht.fromNewFormat, isTrue);
      expect(nachricht.id, 'msg-2');
      expect(nachricht.kind, WireKind.icebreaker);
      expect(nachricht.text, 'a|b|c');
    });
  });

  group('Der QR-Kontakt von einem fremden Gerät', () {
    test('fromJsonString ueberlebt jede Eingabe', () async {
      const korpus = '{"phone": "+49 170 1234567", "entries": []}';
      await ueberlebt('ContactShareProfile.fromJsonString', korpus, (eingabe) {
        final profil = ContactShareProfile.fromJsonString('$eingabe');
        // AUSSAGE: Es kommt IMMER ein Profil zurück (fail-safe) -
        // nie null, nie eine Exception.
        expect(profil, isNotNull);
      });
    });

    test('ein kaputter Stand liefert ein leeres Profil', () {
      expect(ContactShareProfile.fromJsonString('kaputt').entries, isEmpty);
    });
  });

  group('Das Token der Captcha-Seite', () {
    test('isTurnstileToken ueberlebt jede Eingabe', () async {
      await ueberlebt('isTurnstileToken', '1.lAbV5RcI1e', (eingabe) {
        final gueltig = isTurnstileToken('$eingabe');
        // AUSSAGE: Was durchgeht, sieht auch aus wie ein Token -
        // Formatversion, Punkt, Payload.
        if (gueltig) {
          expect(RegExp(r'^\d\.[A-Za-z0-9_.-]+$').hasMatch('$eingabe'), isTrue);
        }
      });
    });
  });

  group('Die JSON-Leser der Server-Antworten', () {
    test('die Leser ueberleben jede Eingabe', () async {
      final korpus = <String, Object?>{
        'text': 'name',
        'zahl': 42,
        'kommazahl': 1.5,
        'schalter': true,
        'liste': <Object?>['a', 'b'],
        'datum': '2026-01-01T00:00:00Z',
      };
      await ueberlebt('json_leser', korpus, (eingabe) {
        if (eingabe is! Map<String, dynamic>) return;
        textOf(eingabe, ['text', 'name']);
        intOf(eingabe, ['zahl']);
        numOf(eingabe, ['kommazahl', 'zahl']);
        boolOf(eingabe, ['schalter']);
        textListOf(eingabe, ['liste', 'text']);
        dateOf(eingabe, ['datum']);
      });
    });
  });

  group('Der Einstellungs-Cache', () {
    test('AppSettings.fromJson ueberlebt jede Eingabe', () async {
      final korpus = AppSettings.defaults().toJson();
      await ueberlebt('AppSettings.fromJson', korpus, (eingabe) {
        if (eingabe is! Map<String, dynamic>) return;
        final settings = AppSettings.fromJson(eingabe);
        // AUSSAGE: Es gibt immer einen vollständigen Stand.
        expect(settings, isNotNull);
      });
    });

    test('typfremde Felder bekommen ihre Vorgabewerte', () {
      // DER FUND (01.12.2026, Fuzzing): Genau diese Eingabe ließ
      // AppSettings.fromJson werfen ("_Map ist kein String?") - der
      // Cast auf das Feld `nachrichtPruefModus` hielt eine Map nicht
      // aus. Der Satz kommt aus dem Cache, aus dem Server-Spiegel
      // ui_prefs und aus Backups - ein einziger kaputter Wert konnte
      // die Wiederherstellung ALLER Einstellungen verhindern.
      final settings = AppSettings.fromJson(<String, dynamic>{
        'nachrichtPruefModus': <String, dynamic>{'x': 'aus'},
        'themeName': 42,
        'useDarkMode': 'vielleicht',
        'maxDistanceKm': 'weit',
        'tastaturFarbe': <dynamic>[1, 2],
        'nachrichtPruefAusnahmen': 'keine-Map',
      });
      expect(settings.nachrichtPruefModus, 'aus');
      expect(settings.themeName, 'classic');
      expect(settings.useDarkMode, isNull);
      expect(settings.maxDistanceKm, AppConstants.defaultDistanceKm);
      expect(settings.tastaturFarbe, isNull);
      expect(settings.nachrichtPruefAusnahmen, isEmpty);
    });

    test('UserPreferences.fromJson ueberlebt jede Eingabe', () async {
      final korpus = <String, Object?>{
        'max_distance_km': 25,
        'age_range_min': 18,
        'age_range_max': 99,
        'relationship_type': 'friends',
        'preferred_state': 'Berlin',
        'distance_filter_mode': 'km',
      };
      await ueberlebt('UserPreferences.fromJson', korpus, (eingabe) {
        if (eingabe is! Map<String, dynamic>) return;
        final prefs = UserPreferences.fromJson(eingabe);
        expect(prefs, isNotNull);
      });
    });
  });

  group('Die Modelle der Meldungen', () {
    test('die Meldemodelle ueberleben jede Eingabe', () async {
      final korpus = <String, Object?>{
        'id': 'r-1',
        'reporter_id': 'u-2',
        'reported_user_id': 'u-1',
        'reason': 'spam',
        'created_at': '2026-01-01T00:00:00Z',
        'status': 'offen',
        'blocked': 'u-3',
        'challenge_type': 'lacheln',
        'challenge_data': '{}',
        'file_path': '/tmp/video.mp4',
        'submitted_at': '2026-01-01T00:00:00Z',
      };
      await ueberlebt('MeldeModelle', korpus, (eingabe) {
        if (eingabe is! Map<String, dynamic>) return;
        // Alle vier lesen Server-Antworten - und der Server kann
        // kaputt oder feindlich sein.
        MyReportEntry.fromJson(eingabe);
        BlockedUserEntry.fromJson(eingabe);
        VerificationVideo.fromJson(eingabe);
        RandomChatSession.fromJson(eingabe);
      });
    });
  });

  group('Die Prueffunktionen', () {
    test(
      'Peer-ID, E-Mail, Pin-Host und Token ueberleben jede Eingabe',
      () async {
        const korpus = 'a1b2c3d4-e5f6-7890-abcd-ef1234567890';
        await ueberlebt('Prueffunktionen', korpus, (eingabe) {
          final text = '$eingabe';
          isValidPeerId(text);
          Validators.isValidEmail(text);
          CertPinning.isPinnedHost(text);
          TransitEncounterService.isValidToken(text);
        });
      },
    );
  });
}
