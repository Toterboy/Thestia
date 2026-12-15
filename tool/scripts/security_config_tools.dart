// Das Werkzeug für Sicherheits-Updates (Nutzerwunsch 15.12.2026:
// "Sicherheitsupdates in der App statt jedes Mal ein neues Release").
//
// ZWEI FUNKTIONEN:
//
//   dart run tool/scripts/security_config_tools.dart keys
//       Erzeugt ein ML-DSA-65-Schlüsselpaar (post-quanten-sicher,
//       FIPS 204). Der PRIVATE Schlüssel landet in
//       `security_config_key.private` (git-ignoriert! NIEMALS
//       committen, NIEMALS in die App). Der ÖFFENTLICHE Schlüssel
//       wird ausgegeben und in
//       `lib/utils/security/sicherheits_config_trust.dart`
//       eingetragen - dann und nur dann ist das Feature aktiv.
//
//   dart run tool/scripts/security_config_tools.dart sign <payload.json>
//       Signiert eine Sicherheits-Konfiguration und gibt alles aus,
//       was in die app_config-Tabelle gehört (als SQL zum Einfügen im
//       Supabase-Dashboard).
//
// DAS PAYLOAD (Beispiel payload.json):
//   {
//     "version": 2,
//     "protokollVersion": 1,
//     "minProtokollVersion": 1,
//     "brauchtNeustart": false,
//     "certPins": {
//       "jftuigjbmmuvrckbchqo.supabase.co": {
//         "pins": ["<base64-sha256 des neuen Leafs>"],
//         "leafNotBeforeEpoch": 1767225600,
//         "leafNotAfterEpoch": 1774051200,
//         "issuer": ["CN=R11", "O=Let's Encrypt"]
//       }
//     },
//     "features": {}
//   }
//
// Die version MUSS größer sein als die zuletzt ausgerollte - die App
// zeigt sonst kein Update an.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pqcrypto/pqcrypto.dart';

import 'package:thestia/services/security/sicherheits_config.dart';

const String _standardSchluesselDatei = 'security_config_key.private';

Future<void> main(List<String> args) async {
  if (args.isEmpty || args.first == 'keys') {
    await _schluesselErzeugen();
    return;
  }
  if (args.first == 'sign' && args.length >= 2) {
    final pfad = args[1];
    String schluesselDatei = _standardSchluesselDatei;
    for (var i = 2; i + 1 < args.length; i++) {
      if (args[i] == '--key') schluesselDatei = args[i + 1];
    }
    await _signieren(pfad, schluesselDatei);
    return;
  }
  stderr.writeln('Aufruf:');
  stderr.writeln('  dart run tool/scripts/security_config_tools.dart keys');
  stderr.writeln(
    '  dart run tool/scripts/security_config_tools.dart sign <payload.json> '
    '[--key <datei>]',
  );
  exit(64);
}

/// Erzeugt das Schlüsselpaar und schreibt den privaten Teil in die
/// (git-ignorierte) Datei.
Future<void> _schluesselErzeugen() async {
  final (oeffentlich, privat) = MlDsa.generateKeyPair(DilithiumParams.mlDsa65);
  final datei = File(_standardSchluesselDatei);
  if (datei.existsSync()) {
    stderr.writeln(
      'ACHTUNG: $_standardSchluesselDatei existiert schon - nicht '
      'überschrieben. Wer den privaten Schlüssel verliert, kann keine '
      'Sicherheits-Updates mehr signieren (dann neu erzeugen und den '
      'öffentlichen Schlüssel in der App aktualisieren).',
    );
    exit(73);
  }
  datei.writeAsStringSync(base64Encode(privat));
  stdout.writeln(
    'Privater Schlüssel: $_standardSchluesselDatei (git-ignoriert!)',
  );
  stdout.writeln('');
  stdout.writeln(
    'Öffentlicher Schlüssel für '
    'lib/utils/security/sicherheits_config_trust.dart:',
  );
  stdout.writeln('');
  stdout.writeln(base64Encode(oeffentlich));
}

/// Signiert das Payload und gibt die app_config-Zeilen als SQL aus.
Future<void> _signieren(String payloadPfad, String schluesselDatei) async {
  final payloadDatei = File(payloadPfad);
  if (!payloadDatei.existsSync()) {
    stderr.writeln('Payload nicht gefunden: $payloadPfad');
    exit(66);
  }
  final keyDatei = File(schluesselDatei);
  if (!keyDatei.existsSync()) {
    stderr.writeln(
      'Privater Schlüssel nicht gefunden: $schluesselDatei '
      '(zuerst "keys" aufrufen)',
    );
    exit(66);
  }
  final Uint8List privat;
  try {
    privat = base64Decode(keyDatei.readAsStringSync().trim());
  } on FormatException catch (e) {
    stderr.writeln('Schlüsseldatei ist kein Base64: $e');
    exit(65);
  }

  // Die KANONISCHE Form wird signiert - exakt die Bytes, die später
  // in der Tabelle stehen. Derselbe Code wie in der App.
  final Map<String, dynamic> daten;
  try {
    daten = (jsonDecode(payloadDatei.readAsStringSync()) as Map)
        .cast<String, dynamic>();
  } on FormatException catch (e) {
    stderr.writeln('Payload ist kein JSON: $e');
    exit(65);
  }
  final rohtext = SicherheitsConfig.kanonisch(daten);
  final signatur = MlDsa.sign(
    privat,
    Uint8List.fromList(utf8.encode(rohtext)),
    DilithiumParams.mlDsa65,
  );

  // SQL-Escaping: Werte können Apostrophe enthalten (z. B. "Let's
  // Encrypt") - in SQL verdoppeln sie sich.
  String sqlWert(String wert) => wert.replaceAll("'", "''");
  final sql =
      'insert into app_config (key, value) values\n'
      "  ('security_config', '${sqlWert(rohtext)}'),\n"
      "  ('security_config_sig', '${sqlWert(base64Encode(signatur))}')\n"
      'on conflict (key) do update set value = excluded.value;';

  stdout.writeln('-- Kanonischer Klartext (steht so in der Tabelle):');
  stdout.writeln(rohtext);
  stdout.writeln('');
  stdout.writeln('-- Signatur (ML-DSA-65, base64):');
  stdout.writeln(base64Encode(signatur));
  stdout.writeln('');
  stdout.writeln('-- Zum Einfügen im Supabase-Dashboard:');
  stdout.writeln(sql);
}
